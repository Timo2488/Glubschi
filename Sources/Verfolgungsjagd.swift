// Glubschi – Verfolgungsjagd: Augen fliegen hinter der Maus oder zum Cursor her

import AppKit
import SwiftUI
import ServiceManagement
import NaturalLanguage   // Wortarten (Nomen, Verb …) für die Großschreibung
import IOKit.ps
import UniformTypeIdentifiers   // „Andere App …“: nur Programme auswählbar
import CryptoKit          // Prüfsumme heruntergeladener Modelle
import Carbon.HIToolbox   // IsSecureEventInputEnabled: erkennt Passwort-Eingaben
#if canImport(FoundationModels)
import FoundationModels    // Apples Sprachmodell auf dem Mac (macOS 26+, Apple Intelligence)
#endif

/// Wo die Augen zu Hause sind – und wie man sie dort ausblendet, solange sie unterwegs sind.
struct ChaseHome {
    let centers: () -> [CGPoint]          // Augenmitten in Bildschirmkoordinaten
    let setHidden: (Bool) -> Void
    let eyeDiameter: () -> CGFloat         // Augengröße am Heimatplatz (zum Schrumpfen beim Heimflug)
}

/// Bei schnellen Mausbewegungen lösen sich die Augen, fliegen einzeln hinter dem Zeiger her
/// und kehren zurück, wenn die Maus eine Weile stillsteht.
final class Chase {
    private final class Flyer {
        let panel: NSPanel
        let eyes: EyesView
        var pos: CGPoint
        var vel = CGVector.zero
        let stiffness: CGFloat, damping: CGFloat, maxSpeed: CGFloat
        let side: CGFloat                  // −1 links vom Zeiger, +1 rechts
        var scale: CGFloat = 1             // wird beim Heimflug kleiner
        var holdUntil: Double = 0          // Nachzügler: wartet unsichtbar am Rand
        var slipUntil: Double = 0          // ausgerutscht: kaum Bremse, prallt von den Rändern ab
        var slipHits = 0
        var boost: (k: CGFloat, d: CGFloat, v: CGFloat, until: Double)?   // gemeinsamer Anflug: gleiche Werte
        /// Augengröße bei `scale` 1 in pt. Meist 72; beim Astronauten kleiner, weil der Helm Platz braucht
        var eyeAt1: CGFloat = 72
        var halfW: CGFloat { panel.frame.width / 2 }
        var pair: Bool { panel.frame.width > Chase.size + 1 }             // Opa: beide Augen zusammen mit Brille
        init(panel: NSPanel, eyes: EyesView, pos: CGPoint, stiffness: CGFloat, damping: CGFloat, maxSpeed: CGFloat, side: CGFloat) {
            self.panel = panel; self.eyes = eyes; self.pos = pos
            self.stiffness = stiffness; self.damping = damping; self.maxSpeed = maxSpeed; self.side = side
        }
    }
    enum State { case home, chasing, returning }

    /// Fenstergröße eines fliegenden Auges – Platz für bis zu 160 % Augengröße
    static let size: CGFloat = 150
    /// Ein Auge füllt das Fenster bis auf 14 pt Rand; `scale` 1 entspricht 72 pt
    static let base: CGFloat = 72 / (size - 28)
    static let maxSize: CGFloat = 1.6
    static let minSize: CGFloat = 0.3

    /// Größenregler aus den Einstellungen
    private var sizeMax: CGFloat { CGFloat(min(Double(Chase.maxSize), max(Double(Chase.minSize), Prefs.shared.chaseSize))) }
    private var sizeMin: CGFloat { min(sizeMax, CGFloat(max(Double(Chase.minSize), Prefs.shared.chaseMinSize))) }
    /// Empfindlichkeit 0 … 1: wie schnell die Maus sein muss, wie lange am Stück und wie weit weg von den Augen
    private var sensitivity: CGFloat { CGFloat(min(1, max(0, Prefs.shared.chaseSensitivity))) }
    /// träge 4500 px/s … Mitte 1500 … flink 500 px/s (gleichmäßig auf einer logarithmischen Skala)
    private var triggerSpeed: CGFloat { 4500 * pow(500.0 / 4500.0, sensitivity) }
    /// so lange muss die Maus am Stück so schnell sein: träge 0,35 s … flink 0,03 s
    private var triggerHold: Double { Double(0.35 - 0.32 * sensitivity) }
    private var triggerDistance: CGFloat { 420 - 290 * sensitivity }
    /// Wie lange die Maus schon schneller als die Schwelle ist
    private var fastFor: Double = 0

    private func applyScale(_ f: Flyer) {
        let c = Chase.size / 2, k = f.scale * Chase.base
        var t = CATransform3DMakeTranslation(f.halfW, c, 0)
        t = CATransform3DScale(t, k, k, 1)
        t = CATransform3DTranslate(t, -f.halfW, -c, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        f.eyes.layer?.sublayerTransform = t
        CATransaction.commit()
    }
    static let test = ProcessInfo.processInfo.environment["GLUBSCHI_CHASE_TEST"] != nil

    let brain: Brain
    var pickHome: () -> ChaseHome? = { nil }
    private(set) var state = State.home
    private var home: ChaseHome?
    private var flyers: [Flyer] = []
    private var time: Double = 0
    private var lastMouse = NSPoint.zero
    private var hasMouse = false
    private var lastMove: Double = 0
    private var mouseVel = CGVector.zero
    private var cooldownUntil: Double = 3
    /// Nach dem Heimkommen kurz Ruhe, bevor Tippen die Augen wieder rauslockt
    private var typeCooldownUntil: Double = 0
    private var caughtSaid = false
    private var bumping = false
    private var stateSince: Double = 0

    init(brain: Brain) { self.brain = brain }

    /// Rahmen um die fliegenden Augen (für Sprechblasen)
    var anchorRect: NSRect? {
        let visible = flyers.filter { time >= $0.holdUntil }
        guard state != .home, let first = visible.first else { return nil }
        func eye(_ f: Flyer) -> NSRect {
            let r = 36 * f.scale, w = f.pair ? r * 2.4 : r     // Opa-Paar ist breiter
            return NSRect(x: f.pos.x - w, y: f.pos.y - r, width: 2 * w, height: 2 * r)
        }
        return visible.dropFirst().reduce(eye(first)) { $0.union(eye($1)) }
    }

    func step(dt: Double) {
        time += dt
        let fdt = CGFloat(dt)
        let m = brain.mouse
        if hasMouse {
            let v = CGVector(dx: (m.x - lastMouse.x) / fdt, dy: (m.y - lastMouse.y) / fdt)
            // Glätten unabhängig von der Bildrate (30 oder 60 fps): Zeitkonstante 80 ms
            let a = CGFloat(1 - exp(-dt / 0.08))
            mouseVel = CGVector(dx: mouseVel.dx + (v.dx - mouseVel.dx) * a, dy: mouseVel.dy + (v.dy - mouseVel.dy) * a)
            if hypot(m.x - lastMouse.x, m.y - lastMouse.y) > 0.5 { lastMove = time }
        }
        hasMouse = true
        lastMouse = m
        let speed = hypot(mouseVel.dx, mouseVel.dy)
        fastFor = speed > triggerSpeed ? fastFor + dt : max(0, fastFor - dt * 2)
        let fast = fastFor >= triggerHold
        let still = time - lastMove
        let awake = brain.sleep == 0 || Chase.test
        // Tippen zählt nur, wenn die Jagd beim Tippen mitfliegen darf
        // In Apps auf der Ausnahmeliste bleibt er beim Tippen zu Hause (Einstellung)
        let typing = (Prefs.shared.followCaret || Chase.test) && brain.typingRecently && !brain.privacy
            && !(Prefs.shared.excludedStayHome && Watcher.frontExcluded)

        switch state {
        case .home:
            guard Prefs.shared.chase, awake, let h = pickHome() else { return }
            let centers = h.centers()
            guard !centers.isEmpty else { return }
            let mid = CGPoint(x: centers.map(\.x).reduce(0, +) / CGFloat(centers.count),
                              y: centers.map(\.y).reduce(0, +) / CGFloat(centers.count))
            if fast && time > cooldownUntil && hypot(m.x - mid.x, m.y - mid.y) > triggerDistance {
                if Chase.test { fputs(String(format: "  ### Start: Maus %.0f px/s (Schwelle %.0f, %.2f s lang)\n", speed, triggerSpeed, fastFor), stderr) }
                start(home: h, from: centers, lines: Lines.chaseStart)
            } else if typing, time > typeCooldownUntil, brain.typingBurst >= max(1, Prefs.shared.typeStart),
                      let c = brain.caret, hypot(c.midX - mid.x, c.midY - mid.y) > 120 {
                if Chase.test { fputs("  ### Start: \(brain.typingBurst) Anschläge am Stück\n", stderr) }
                start(home: h, from: centers, lines: Lines.typing)   // zur Schreibstelle fliegen
            }
            return
        case .chasing:
            if !Prefs.shared.chase || (still > 6 && !typing) || !awake || brain.privacy {
                enter(.returning)
                if !brain.privacy { brain.speak(Lines.chaseEnd, force: true) }   // sonst bleibt „Ich guck weg!“ stehen
            }
        case .returning:
            if Prefs.shared.chase && awake && !brain.privacy && (fast || typing) && time - stateSince > 1 {
                enter(.chasing)
                brain.speak(Lines.chaseStart, cooldown: 8)
            }
        }

        updateZoom(dt: dt)
        runScheduledLines()
        let homes = home?.centers() ?? []
        let homeDiameter = home?.eyeDiameter() ?? 72
        let dir: CGVector = speed > 1 ? CGVector(dx: mouseVel.dx / speed, dy: mouseVel.dy / speed) : CGVector(dx: 1, dy: 0)
        let perp = CGVector(dx: -dir.dy, dy: dir.dx)

        for (i, f) in flyers.enumerated() {
            var target: CGPoint
            var gliding = false
            if state == .returning {
                let h = f.pair && homes.count >= 2
                    ? CGPoint(x: (homes[0].x + homes[1].x) / 2, y: (homes[0].y + homes[1].y) / 2)
                    : (i < homes.count ? homes[i] : (homes.first ?? f.pos))
                let dist = hypot(h.x - f.pos.x, h.y - f.pos.y)
                // Erst unter den Platz fliegen, dann von unten hinauf in die Leiste schweben
                if dist > 150 && f.pos.y > h.y - 60 && abs(f.pos.x - h.x) > 60 {
                    target = CGPoint(x: h.x, y: h.y - 90)
                } else {
                    target = h
                    gliding = dist < 260
                }
            } else if typing, let c = brain.caret {
                // Zur Schreibstelle: über der Zeile schweben, damit kein Text verdeckt wird.
                // Je schneller getippt wird, desto kleiner und näher („ranzoomen“).
                let zoom = zoomLevel
                let lift = 62 - 30 * zoom
                let spread = (42 - 16 * zoom) * max(1, f.scale)
                let screenTop = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: c.midX, y: c.midY)) })?.visibleFrame.maxY ?? .infinity
                let above = c.maxY + lift < screenTop - 40
                target = CGPoint(x: c.midX + f.side * spread,
                                 y: (above ? c.maxY + lift : c.minY - lift) + sin(CGFloat(time) * 2 + f.side) * 4 * (1 - zoom))
            } else if still > 1.2 {
                // Zeiger steht: nebeneinander über dem Zeiger schweben und hinunterschauen
                let screenTop = NSScreen.screens.first(where: { $0.frame.contains(m) })?.visibleFrame.maxY ?? .infinity
                let lift: CGFloat = m.y + 100 < screenTop - 40 ? 95 : -95
                target = CGPoint(x: m.x + f.side * 42 * f.scale,
                                 y: m.y + lift * max(0.6, f.scale) + sin(CGFloat(time) * 2.2) * 5)
            } else {
                // Hinterher: etwas hinter dem Zeiger, seitlich versetzt
                let g = max(0.7, f.scale)
                target = CGPoint(x: m.x - dir.dx * 70 * g + perp.dx * f.side * 45 * g,
                                 y: m.y - dir.dy * 70 * g + perp.dy * f.side * 45 * g)
            }

            // Drittes Alien-Auge: schwebt eigensinnig oberhalb der anderen und kreist dabei ein wenig
            if flyers.count == 3 && i == 2 && state != .returning {
                target.x += sin(CGFloat(time) * 2.3) * 34 * f.scale
                target.y += (48 + cos(CGFloat(time) * 1.7) * 16) * f.scale
            }

            // Nachzügler wartet noch unsichtbar am Rand
            if time < f.holdUntil { continue }

            var k = f.stiffness, d = f.damping, vmax = f.maxSpeed
            if let b = f.boost { if time < b.until { k = b.k; d = b.d; vmax = b.v } else { f.boost = nil } }
            let slipping = time < f.slipUntil
            if slipping { k = 3; d = 0.35; vmax = 4200 }
            if gliding {
                // Endanflug: kritisch gedämpft und immer langsamer – kein Überschießen, kein Aufploppen
                let dist = hypot(target.x - f.pos.x, target.y - f.pos.y)
                k = 16; d = 8
                vmax = min(vmax, 40 + dist * 3.2)
            }

            var a = CGVector(dx: (target.x - f.pos.x) * k - f.vel.dx * d,
                             dy: (target.y - f.pos.y) * k - f.vel.dy * d)
            // Gegenseitig abstoßen – der Abstand richtet sich nach der aktuellen Augengröße,
            // so passen die Augen zu Hause wieder dicht nebeneinander
            for (j, o) in flyers.enumerated() where j != i && !gliding {
                let dx = f.pos.x - o.pos.x, dy = f.pos.y - o.pos.y
                let d = max(1, hypot(dx, dy))
                let minD = 39 * (f.scale + o.scale)
                if d < minD {
                    let push = (minD - d) * 70
                    a.dx += dx / d * push
                    a.dy += dy / d * push
                }
            }
            f.vel.dx += a.dx * fdt
            f.vel.dy += a.dy * fdt
            let limit = state == .returning && !gliding ? vmax * 0.7 : vmax
            let v = hypot(f.vel.dx, f.vel.dy)
            if v > limit { f.vel = CGVector(dx: f.vel.dx / v * limit, dy: f.vel.dy / v * limit) }
            f.pos.x += f.vel.dx * fdt
            f.pos.y += f.vel.dy * fdt
            // Ausgerutscht: voll gegen den Bildschirmrand und zurückprallen
            if slipping, let arena {
                let r = 36 * f.scale
                var hit = false
                if f.pos.x < arena.minX + r && f.vel.dx < 0 { f.pos.x = arena.minX + r; f.vel.dx = -f.vel.dx * 0.7; hit = true }
                if f.pos.x > arena.maxX - r && f.vel.dx > 0 { f.pos.x = arena.maxX - r; f.vel.dx = -f.vel.dx * 0.7; hit = true }
                if f.pos.y < arena.minY + r && f.vel.dy < 0 { f.pos.y = arena.minY + r; f.vel.dy = -f.vel.dy * 0.7; hit = true }
                if f.pos.y > arena.maxY - r && f.vel.dy > 0 { f.pos.y = arena.maxY - r; f.vel.dy = -f.vel.dy * 0.7; hit = true }
                if hit {
                    f.slipHits += 1
                    brain.click()
                    brain.surprise(0.6)
                    if f.slipHits == 1 { brain.speak(Lines.bump, force: true) }   // erster Aufprall immer mit Kommentar
                    if Chase.test { fputs(String(format: "  !!! Aufprall %d bei (%.0f, %.0f)\n", f.slipHits, f.pos.x, f.pos.y), stderr) }
                }
            }

            // Trägheit: beim Beschleunigen schwappen die Pupillen nach hinten
            f.eyes.extraKick = CGVector(dx: -a.dx * fdt * 0.0012, dy: -a.dy * fdt * 0.0012)
            f.panel.setFrameOrigin(CGPoint(x: (f.pos.x - f.halfW).rounded(), y: (f.pos.y - Chase.size / 2).rounded()))

            // Beim Heimflug auf die Größe am Heimatplatz schrumpfen (in den letzten 220 px)
            let big = sizeMax, small = sizeMin
            // nach dem Start schnell auf die eingestellte Größe aufblasen (oder sanft schrumpfen, wenn der Regler kleiner wird)
            var wanted: CGFloat = f.scale < big ? min(big, f.scale + CGFloat(dt) * 2.5 * big) : f.scale + (big - f.scale) * min(1, CGFloat(dt) * 5)
            if state == .chasing && typing {
                let goal = big - (big - small) * zoomLevel               // schnelles Tippen: bis zur kleinsten Größe
                wanted = f.scale + (goal - f.scale) * min(1, CGFloat(dt) * 5)
            }
            if state == .returning, i < homes.count || !homes.isEmpty {
                let h = f.pair && homes.count >= 2
                    ? CGPoint(x: (homes[0].x + homes[1].x) / 2, y: (homes[0].y + homes[1].y) / 2)
                    : (i < homes.count ? homes[i] : homes[0])
                let near = min(1, max(0, 1 - hypot(f.pos.x - h.x, f.pos.y - h.y) / 260))
                let e = near * near * (3 - 2 * near)          // weich ein- und auslaufen
                // genau so groß landen, wie die Augen zu Hause sind (auch wenn ein Helm Platz wegnimmt)
                let landScale = min(1, max(0.1, homeDiameter / f.eyeAt1))
                wanted = big + (landScale - big) * e
            }
            if abs(wanted - f.scale) > 0.005 {
                f.scale = wanted
                applyScale(f)
            }
            f.eyes.step(dt: dt)
        }

        // Beide Augen schauen parallel vom gemeinsamen Mittelpunkt aus – kein Schielen
        let pairMid: CGPoint? = flyers.count == 2 && state == .chasing &&
            hypot(flyers[0].pos.x - flyers[1].pos.x, flyers[0].pos.y - flyers[1].pos.y) < 250
            ? CGPoint(x: (flyers[0].pos.x + flyers[1].pos.x) / 2, y: (flyers[0].pos.y + flyers[1].pos.y) / 2) : nil
        for f in flyers { f.eyes.gazeOrigin = pairMid }

        // Zusammenstoß
        if flyers.count == 2 {
            let d = hypot(flyers[0].pos.x - flyers[1].pos.x, flyers[0].pos.y - flyers[1].pos.y)
            if d < 33 * (flyers[0].scale + flyers[1].scale) && !bumping {
                bumping = true
                brain.click()      // Pupillen wackeln, Augen blinzeln
                if state == .chasing && Double.random(in: 0...1) < 0.5 { brain.speak(Lines.bump, cooldown: 6) }
            } else if d > 45 * (flyers[0].scale + flyers[1].scale) {
                bumping = false
            }
        }

        // Erwischt: Maus steht und das flinke Auge ist dran
        if state == .chasing && still > 1.2 && !caughtSaid, let f = flyers.first, hypot(f.pos.x - m.x, f.pos.y - m.y) < 120 {
            caughtSaid = true
            brain.speak(Lines.caught, cooldown: 3)
        }

        // Wieder zu Hause?
        if state == .returning && !homes.isEmpty &&
            flyers.enumerated().allSatisfy({ i, f in
                let h = f.pair && homes.count >= 2      // Paar (Brille, Helm, Rentier) landet in der Mitte
                    ? CGPoint(x: (homes[0].x + homes[1].x) / 2, y: (homes[0].y + homes[1].y) / 2)
                    : (i < homes.count ? homes[i] : homes[0])
                return hypot(f.pos.x - h.x, f.pos.y - h.y) < 1.5 && hypot(f.vel.dx, f.vel.dy) < 25
            }) {
            finish()
        }
    }

    func stopNow() { if state != .home { finish() } }

    enum Arrival: String, CaseIterable { case stagger, together, slip, late }
    /// Bildschirmbereich, in dem ausgerutschte Augen abprallen
    private var arena: CGRect?
    /// Sprüche, die zu einem späteren Zeitpunkt kommen
    private var scheduled: [(at: Double, lines: [String])] = []
    static let forcedArrival = ProcessInfo.processInfo.environment["GLUBSCHI_ARRIVAL"].flatMap(Arrival.init(rawValue:))

    /// Nach dem Wischen auf einen anderen Schreibtisch: Augen vom Rand (−1 links, +1 rechts, 0 oben)
    /// auf den neuen Schreibtisch holen. Jedes Mal ein bisschen anders:
    /// nacheinander, gemeinsam, eins rutscht aus und prallt ab, oder eins kommt viel zu spät.
    func spaceChanged(from dir: Int, on screen: NSScreen) {
        guard state != .home, !flyers.isEmpty else { return }
        let s = screen.frame
        arena = screen.visibleFrame
        scheduled.removeAll()
        let pair = flyers.count == 2
        var kind: Arrival = .stagger
        if pair {
            let r = Double.random(in: 0...1)
            kind = r < 0.35 ? .stagger : r < 0.55 ? .together : r < 0.78 ? .slip : .late
        }
        if let forced = Chase.forcedArrival, pair || forced == .stagger { kind = forced }
        if flyers.count < 2 && (kind == .late || kind == .together) { kind = .stagger }   // Opa fliegt als Paar
        lastArrival = kind

        for (i, f) in flyers.enumerated() {
            let stagger: CGFloat = kind == .stagger ? CGFloat(i) * 70 : 0
            let lane: CGFloat = kind == .together ? [-45, 45, 0][min(i, 2)] : 0   // gemeinsam: nebeneinander
            let y = min(max(f.pos.y + lane, s.minY + 60), s.maxY - 60)
            let x = min(max(f.pos.x + lane, s.minX + 60), s.maxX - 60)
            switch dir {
            case -1: f.pos = CGPoint(x: s.minX - Chase.size / 2 - stagger, y: y)
            case 1:  f.pos = CGPoint(x: s.maxX + Chase.size / 2 + stagger, y: y)
            default: f.pos = CGPoint(x: x, y: s.maxY + Chase.size / 2 + stagger)
            }
            f.vel = .zero
            f.holdUntil = 0; f.slipUntil = 0; f.slipHits = 0; f.boost = nil
            f.panel.setFrameOrigin(CGPoint(x: f.pos.x - f.halfW, y: f.pos.y - Chase.size / 2))
            f.panel.orderOut(nil)
            f.panel.orderFrontRegardless()                      // neu einblenden = auf dem aktiven Schreibtisch
        }

        let mouse = brain.mouse
        switch kind {
        case .stagger:
            brain.speak(Lines.spaceSwitch, force: true)
        case .together:
            for f in flyers { f.boost = (14, 5.5, 2000, time + 1.6) }
            brain.speak(Lines.spaceSwitch, force: true)
            scheduled.append((time + 1.0, Lines.together))
        case .slip:
            // Das flinke Auge kommt mit viel zu viel Schwung, schießt am Zeiger vorbei und prallt vom Rand ab
            let f = flyers[0]
            let dx = mouse.x - f.pos.x, dy = mouse.y - f.pos.y
            let dist = max(1, hypot(dx, dy))
            f.vel = CGVector(dx: dx / dist * 4200, dy: dy / dist * 4200 + 500)
            f.slipUntil = time + 2.2
            brain.speak(Lines.slip, force: true)
        case .late:
            // Das gemütliche Auge kommt erst viel später
            let wait = Double.random(in: 2.6...3.6)
            flyers[1].holdUntil = time + wait
            brain.speak(Lines.spaceSwitch, force: true)
            scheduled.append((time + 1.5, Lines.missing))
            scheduled.append((time + wait + 1.0, Lines.lateArrival))
        }
        if state == .returning { enter(.chasing) }
        stateSince = time
        lastMove = time                                         // nicht sofort wieder heimfliegen
    }
    private(set) var lastArrival: Arrival = .stagger

    private func runScheduledLines() {
        guard let next = scheduled.first, time >= next.at else { return }
        scheduled.removeFirst()
        if state != .home && !brain.privacy { brain.speak(next.lines, force: true) }
    }

    /// 0 = gemütlich (≤ 2 Zeichen/s) … 1 = schnell (≥ 7 Zeichen/s), sanft nachgeführt
    private var zoomSmooth: CGFloat = 0
    private var zoomLevel: CGFloat { zoomSmooth }
    private func updateZoom(dt: Double) {
        let goal = CGFloat(min(1, max(0, (brain.typingSpeed - 2) / 5)))
        zoomSmooth += (goal - zoomSmooth) * min(1, CGFloat(dt) * 3)
    }

    var debugPositions: String {
        flyers.map { String(format: "(%.0f,%.0f ×%.2f)", $0.pos.x, $0.pos.y, $0.scale) }.joined(separator: " ")
    }

    private func enter(_ s: State) {
        state = s
        stateSince = time
    }

    private func start(home h: ChaseHome, from centers: [CGPoint], lines: [String]) {
        home = h
        caughtSaid = false
        bumping = false
        // Erstes Auge flink, zweites gemütlich, drittes (Alien) federnd und eigensinnig obendrüber
        let specs: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(20, 6.5, 2300, -1), (8, 4.2, 1100, 1), (12, 2.6, 1700, 0)]
        // Opa trägt eine Brille: beide Augen fliegen zusammen in einem Fenster
        let together = Prefs.shared.style.fliesAsPair && centers.count == 2
        let starts = together ? [CGPoint(x: (centers[0].x + centers[1].x) / 2, y: (centers[0].y + centers[1].y) / 2)] : centers
        for (i, c) in starts.enumerated() {
            let sp = together ? (CGFloat(14), CGFloat(5.5), CGFloat(1800), CGFloat(0)) : specs[min(i, specs.count - 1)]
            let w = together ? Chase.size * 2 : Chase.size
            let panel = NSPanel(contentRect: NSRect(x: c.x - w / 2, y: c.y - Chase.size / 2, width: w, height: Chase.size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            // über der Menüleiste, damit die Augen sichtbar hinein- und herausschweben
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]   // rutscht beim Wischen mit weg
            let eyes = EyesView(brain: brain, large: true, single: !together)
            eyes.isLeftEye = sp.3 < 0
            panel.contentView = eyes
            panel.orderFrontRegardless()
            let f = Flyer(panel: panel, eyes: eyes, pos: c, stiffness: sp.0, damping: sp.1, maxSpeed: sp.2,
                          side: starts.count == 1 ? (together ? 0 : 1) : sp.3)
            if let r = eyes.eyeRects().first?.width, r > 1 { f.eyeAt1 = r * Chase.base }
            flyers.append(f)
        }
        // Am Start so groß wie zu Hause, dann aufblasen
        for f in flyers {
            f.scale = min(sizeMax, max(0.1, h.eyeDiameter() / f.eyeAt1))
            applyScale(f)
        }
        h.setHidden(true)
        enter(.chasing)
        brain.speak(lines, force: true)
    }

    private func finish() {
        if Chase.test, let d = home?.eyeDiameter() {
            for f in flyers { fputs(String(format: "  ### Landung: Auge %.1f pt, zu Hause %.1f pt\n", f.scale * f.eyeAt1, d), stderr) }
        }
        flyers.forEach { $0.panel.orderOut(nil) }
        flyers = []
        home?.setHidden(false)
        home = nil
        enter(.home)
        cooldownUntil = time + (Chase.test ? 1 : 15)
        typeCooldownUntil = time + 1.5
    }
}
