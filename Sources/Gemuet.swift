// Glubschi – Gemeinsamer Gemütszustand: müde, erschrocken, schwindelig, Laune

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

final class Brain {
    var time: Double = 0
    var mouse = NSPoint.zero
    var speed: CGFloat = 0
    var kick = CGVector.zero          // Stoß für die Wackel-Physik (gilt nur für diesen Frame)
    var anchor: NSPoint?              // wo die Augen sind (für den Schwindel)
    var say: ((String) -> Void)?      // Sprechblase anzeigen
    var thinkBubble: ((String) -> Void)?   // Gedankenblase anzeigen

    private(set) var blink: CGFloat = 0
    private var blinkStart: Double = -1
    private var flutterStart: Double = -1
    private var nextBlink: Double = 2
    private var didDouble = false

    private(set) var sleep: CGFloat = 0
    private var surprisedUntil: Double = 0
    private var dizzyUntil: Double = 0
    private var pokedUntil: Double = 0

    private var mouseVel = CGVector.zero
    private var hasMouse = false
    private var angleAccum: CGFloat = 0
    private var lastAngle: CGFloat?
    private var idle: Double = 0
    /// Sekunden seit der letzten Eingabe (Maus oder Tastatur)
    var idleSeconds: Double { idle }
    private var lastIdleCheck: Double = -1
    private var idleStage = 0

    // Woanders hinschauen (Mitteilung, Textcursor)
    private var lookPoint: NSPoint?
    private var lookUntil: Double = 0

    // Tageszeit
    private var drowsy: CGFloat = 0
    private var drowsyTarget: CGFloat = 0
    private var lastClockCheck: Double = -25      // erster Blick auf die Uhr nach ~5 s
    private var yawnStart: Double = -1
    private var nextYawn: Double = 120
    private var yawn: CGFloat = 0

    private var lastSaid: Double = -100

    // Mauszeiger suchen (nach oben schauen, hin und her)
    private var lastMouseMove: Double = 0
    private var searchStart: Double = -1
    private var nextSearch: Double = 60

    // Mittagspause
    private var pauseStart: Double = -1

    // Kleine Spielereien: Herzaugen und Sonnenbrille
    private var heartsUntil: Double = 0
    private var shadesUntil: Double = 0
    /// 0 = keine Brille, 1 = Brille sitzt (gleitet weich auf und ab)
    private(set) var shades: CGFloat = 0
    var hearts: Bool { time < heartsUntil && !privacy && sleep < 0.5 }
    private var lastFun: [String: Double] = [:]
    /// Höchstens alle `every` Sekunden dieselbe Reaktion
    private func fun(_ key: String, every: Double) -> Bool {
        if let t = lastFun[key], time - t < every { return false }
        lastFun[key] = time
        return true
    }
    func showHearts(_ seconds: Double = 2.5) { heartsUntil = time + seconds }

    // Schluckauf: selten, die Augen hüpfen alle paar Sekunden hoch – Anstupsen erschreckt ihn weg
    private(set) var hiccupUntil: Double = 0
    private var nextHic: Double = 0
    private var nextHiccupChance = Double.random(in: 2400...5400)
    var hasHiccups: Bool { time < hiccupUntil }
    func startHiccups() {
        guard !privacy, sleep < 0.3 else { return }
        hiccupUntil = time + 45
        nextHic = time + 1.2
        speak(Lines.hiccupStart, force: true)
    }
    private func stepHiccups(active: Bool) {
        if !hasHiccups {
            if hiccupUntil > 0 {                         // gerade von selbst vorbei
                hiccupUntil = 0
                speak(Lines.hiccupOver, force: true)
            }
            // ab und zu (alle ~40–90 min, nur wenn jemand da ist)
            if Prefs.shared.hiccups && active && time > nextHiccupChance {
                nextHiccupChance = time + Double.random(in: 2400...5400)
                startHiccups()
            }
            return
        }
        guard time >= nextHic else { return }
        nextHic = time + Double.random(in: 2.4...4)
        kick = CGVector(dx: kick.dx, dy: kick.dy + 5.5)     // Pupillen hüpfen hoch
        triggerBlink()
        if Double.random(in: 0...1) < 0.7 { speak(Lines.hiccup, force: true) }
    }
    func putOnShades(_ seconds: Double = 25) { shadesUntil = time + seconds }
    /// Helligkeit alle 3 s prüfen: über 90 % → Sonnenbrille (beim Hochdrehen, und solange es hell bleibt alle 20 min)
    private var lastBrightCheck: Double = -100
    private var wasBright = false
    private func checkBrightness() {
        guard time - lastBrightCheck > 3 else { return }
        lastBrightCheck = time
        guard let b = Brightness.current else { return }
        let bright = b > 0.9
        defer { wasBright = bright }
        guard bright, !privacy, sleep < 0.5, time >= shadesUntil, Prefs.shared.style != .astronaut else { return }
        if !wasBright ? fun("bright", every: 120) : fun("bright", every: 1200) {
            Debug.log("Spaß", "Helligkeit \(Int(b * 100)) % – Sonnenbrille auf")
            putOnShades()
            speak(Lines.bright, force: true)
        }
    }

    /// Feststelltaste beim Tippen
    func reactCaps() {
        guard !privacy, fun("caps", every: 90) else { return }
        surprise(1.2)
        speak(Lines.caps, force: true)
    }
    /// Viel gelöscht in kurzer Zeit
    func reactErasing() {
        guard !privacy, fun("erase", every: 120) else { return }
        speak(Lines.erasing, force: true)
    }
    /// „Glubschi“ getippt: zum Cursor schauen
    func reactCalled() {
        guard !privacy, fun("called", every: 20) else { return }
        sleep = 0
        if let c = caret { lookAt(NSPoint(x: c.midX, y: c.midY), for: 2.5) }
        surprise(0.5)
        speak(Lines.called, force: true)
    }
    /// Glubschi hat etwas verbessert oder ergänzt: zufrieden hinschauen und kurz hüpfen
    func reactTidy(at p: NSPoint) {
        guard !privacy, sleep < 0.5 else { return }
        lookAt(p, for: 0.9)
        kick = CGVector(dx: kick.dx, dy: kick.dy + 3)
    }
    /// „danke“, „super“ … : kurz Herzaugen
    func reactLove() {
        guard !privacy, fun("love", every: 30) else { return }
        showHearts()
        if Double.random(in: 0...1) < 0.35 { speak(Lines.loved, cooldown: 20) }
    }

    var isSurprised: Bool { time < surprisedUntil }
    var isDizzy: Bool { time < dizzyUntil }
    var isPoked: Bool { time < pokedUntil }
    /// Wo zuletzt getippt wurde (nur die Position, nie der Text)
    private(set) var caret: NSRect?
    private(set) var caretAt: Double = -100
    var typingRecently: Bool { caret != nil && time - caretAt < 4 }
    /// Tipp-Tempo in Zeichen pro Sekunde (geglättet)
    private var keyLevel: Double = 0
    var typingSpeed: Double { keyLevel / 1.5 }
    func noteKey() {
        keyLevel += 1
        if time - burstKeyAt > 2.5 { burstKeys = 0 }   // längere Pause: neu zählen
        burstKeys += 1
        burstKeyAt = time
    }
    /// Anschläge am Stück (zählt nur, wovon keine Pause über 2,5 s unterbrochen wurde)
    private var burstKeys = 0
    private var burstKeyAt: Double = -100
    var typingBurst: Int { time - burstKeyAt < 2.5 ? burstKeys : 0 }
    /// Passwortfeld aktiv: Augen zu, nichts anschauen
    private(set) var privacy = false

    func noteCaret(_ r: NSRect) {
        guard !privacy else { return }
        caret = r
        caretAt = time
        lookAt(NSPoint(x: r.midX, y: r.midY), for: 1.5)
    }

    private var lastPrivacyLine: Double = -100
    /// Gerade still sein (z. B. Vollbild-Video): keine Sprechblasen
    var quiet = false
    func setPrivacy(_ on: Bool) {
        guard on != privacy else { return }
        Debug.log("Schutz", on ? "Passwortfeld: Augen zu, nichts wird gelesen" : "Passwortfeld verlassen")
        privacy = on
        if on {
            caret = nil
            lookUntil = 0
            speak(Lines.privacy, force: time - lastPrivacyLine > 20)
            lastPrivacyLine = time
        }
    }

    /// Opa hat die Lider immer halb unten, Grummel schaut leicht zusammengekniffen
    private var styleLid: CGFloat {
        switch Prefs.shared.style {
        case .grandpa: return 0.32
        case .grumpy: return 0
        default: return 0
        }
    }
    var lid: CGFloat {
        max(blink, min(0.96, sleep), isSurprised ? 0 : max(drowsy, styleLid), yawn, isPoked ? 1 : 0, pauseLid, privacy ? 1 : 0, flutterLid)
    }
    /// Glubschiline klimpert mit den Wimpern: drei schnelle, halbe Lidschläge
    func flutter() { if sleep < 0.5 && !privacy { flutterStart = time } }
    private var flutterLid: CGFloat {
        guard flutterStart >= 0 else { return 0 }
        let p = time - flutterStart, beat = 0.2
        guard p < beat * 3 else { return 0 }
        return CGFloat(0.8 * sin(.pi * p.truncatingRemainder(dividingBy: beat) / beat))
    }
    /// Augen kurz zu: 0,3 s schließen, 3 s Pause, 0,3 s öffnen
    private var pauseLid: CGFloat {
        guard pauseStart >= 0 else { return 0 }
        let p = time - pauseStart
        return CGFloat(min(1, p / 0.3, max(0, (3.6 - p) / 0.3)))
    }
    /// Blickrichtung beim Suchen (normiert, y nach oben)
    var searchGaze: CGPoint? {
        guard searchStart >= 0 else { return nil }
        let t = CGFloat(time - searchStart)
        return CGPoint(x: sin(t * 2.0) * 0.85, y: 0.7 + 0.2 * sin(t * 3.3))
    }
    var gaze: NSPoint {
        if time < lookUntil, let p = lookPoint { return p }
        return mouse
    }

    func surprise(_ seconds: Double) { surprisedUntil = max(surprisedUntil, time + seconds) }
    func triggerBlink() { if blinkStart < 0 { blinkStart = time } }

    func speak(_ lines: [String], cooldown: Double = 10, force: Bool = false) {
        guard Prefs.shared.bubbles, !quiet, var line = Lines.styled(lines).randomElement() else { return }
        if !force && time - lastSaid < cooldown { return }
        // Ab und zu mit Namen
        let name = Prefs.shared.userName
        if !name.isEmpty, Double.random(in: 0...1) < 0.4, let personal = Lines.personal(lines)?.randomElement() {
            line = personal.replacingOccurrences(of: "%@", with: name)
        }
        lastSaid = time
        if Seasons.test {
            let f = DateFormatter(); f.dateFormat = "dd.MM. HH:mm:ss"
            fputs("[\(f.string(from: Seasons.now))] \(line)\n", stderr)
        }
        // Katzenaugen hängen ab und zu ein Miau an
        if Prefs.shared.style == .cat, lines != Lines.meow, lines != Lines.purr,
           Double.random(in: 0...1) < 0.4, let tail = Lines.meowTail.randomElement() {
            line += " " + tail
        }
        // Glubschiline klimpert beim Reden gern mit den Wimpern und setzt ab und zu ein Küsschen dazu
        if Prefs.shared.style == .lady {
            if Double.random(in: 0...1) < 0.5 { flutter() }
            if Double.random(in: 0...1) < 0.3, let tail = Lines.ladyTail.randomElement() { line += " " + tail }
        }
        say?(line)
    }

    /// Kurze Rückmeldung als Gedankenblase (z. B. nach dem Korrigieren)
    func thinkNow(_ text: String) {
        guard Prefs.shared.bubbles, !quiet, !privacy else { return }
        if Prefs.shared.style == .lady && Double.random(in: 0...1) < 0.6 { flutter() }
        thinkBubble?(text)
    }

    /// Gedankenblase – wird nie im Vollbild oder bei Passwortfeldern gezeigt
    func think(_ text: String) {
        guard Prefs.shared.bubbles, !quiet, !privacy else { return }
        lastSaid = time
        thinkBubble?(text)
    }

    func lookAt(_ p: NSPoint, for seconds: Double) {
        lookPoint = p
        lookUntil = time + seconds
    }

    func poke(talk: Bool = false) {
        if time < shadesUntil { shadesUntil = time }     // Anstupsen nimmt die Brille ab
        if hasHiccups {                                  // Erschrecken hilft gegen Schluckauf
            hiccupUntil = 0
            pokedUntil = time + 0.45
            surprisedUntil = time + 1.2
            speak(Lines.hiccupCured, force: true)
            return
        }
        pokedUntil = time + 0.45
        surprisedUntil = time + 1.0
        sleep = 0
        if talk && Double.random(in: 0...1) < 0.6 { speak(Lines.poked, cooldown: 4) }
    }

    func click() {
        if Prefs.shared.blinkOnClick { triggerBlink() }
        let a = CGFloat.random(in: 0..<(2 * .pi))
        kick = CGVector(dx: cos(a) * 2.5, dy: sin(a) * 2.5)
    }

    /// Eine Mitteilung ist erschienen.
    func notice(at p: NSPoint) {
        lookAt(p, for: 2.5)
        surprise(0.5)
        if Double.random(in: 0...1) < 0.4 { speak(Lines.mail, cooldown: 30) }
    }

    /// Nächstes spontanes Miau der Katzenaugen (alle paar Minuten)
    private var nextMeow = Double.random(in: 90...240)

    func tick(dt: Double, mouse m: NSPoint) {
        time += dt
        if time > nextMeow {
            nextMeow = time + (Chase.test ? 3 : Double.random(in: 180...480))
            if Prefs.shared.style == .cat && !privacy {
                if sleep > 0.5 { speak(Lines.purr, cooldown: 60) }       // im Schlaf schnurren
                else { speak(Lines.meow, cooldown: 30) }
            }
        }
        let fdt = CGFloat(dt)
        checkBrightness()
        let wantShades: CGFloat = time < shadesUntil && !privacy && sleep < 0.5 && Prefs.shared.style != .astronaut ? 1 : 0
        if shades != wantShades { shades = wantShades > shades ? min(1, shades + fdt * 2.5) : max(0, shades - fdt * 3) }

        // Maus: Geschwindigkeit + Ruck (für Überschwingen der Pupillen)
        if hasMouse {
            let v = CGVector(dx: (m.x - mouse.x) / fdt, dy: (m.y - mouse.y) / fdt)
            var k = CGVector(dx: -(v.dx - mouseVel.dx) * 0.0004, dy: -(v.dy - mouseVel.dy) * 0.0004)
            let kl = hypot(k.dx, k.dy)
            if kl > 3 { k = CGVector(dx: k.dx / kl * 3, dy: k.dy / kl * 3) }
            kick = CGVector(dx: kick.dx + k.dx, dy: kick.dy + k.dy)
            mouseVel = v
            speed = speed * 0.85 + hypot(v.dx, v.dy) * 0.15
        }
        if !hasMouse || hypot(m.x - mouse.x, m.y - mouse.y) > 0.5 {
            lastMouseMove = time
            if searchStart >= 0 {
                searchStart = -1
                surprise(0.6)
                speak(Lines.found, force: true)
            }
        }
        hasMouse = true
        mouse = m

        // Erschrecken, wenn die Maus durch den Bildschirm fegt
        if speed > 6000 {
            if !isSurprised && Double.random(in: 0...1) < 0.3 { speak(Lines.fast, cooldown: 25) }
            surprise(0.6)
        }

        // Blinzeln (manchmal doppelt)
        if blinkStart < 0 && time >= nextBlink && sleep < 0.5 {
            // Glubschiline klimpert ab und zu einfach so
            if Prefs.shared.style == .lady && Double.random(in: 0...1) < 0.12 {
                flutter()
                nextBlink = time + Double.random(in: 3...7)
            } else {
                blinkStart = time
            }
        }
        if blinkStart >= 0 {
            let p = (time - blinkStart) / 0.17
            if p >= 1 {
                blink = 0
                blinkStart = -1
                if !didDouble && Double.random(in: 0...1) < 0.15 {
                    didDouble = true
                    nextBlink = time + 0.1
                } else {
                    didDouble = false
                    nextBlink = time + Double.random(in: 2.5...7)
                }
            } else {
                blink = CGFloat(sin(.pi * p))
            }
        }

        // Wie lange war niemand am Rechner? (Systemabfrage nur 4× pro Sekunde)
        if time - lastIdleCheck > 0.25 {
            lastIdleCheck = time
            idle = CGEventSource.secondsSinceLastEventType(
                .combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            if Seasons.test { idle = 0 }               // Test: jemand ist immer da
        }
        let active = idle < 1

        // Mauszeiger suchen: Es wird getippt, aber die Maus steht seit 20 s still
        if searchStart < 0 && sleep == 0 && idle < 2 && time - lastMouseMove > 20 && time > nextSearch {
            searchStart = time
            nextSearch = time + Double.random(in: 240...480)
            speak(Lines.searching, force: true)
        }
        if searchStart >= 0 && time - searchStart > 5 { searchStart = -1 }

        // Mittagspause vorbei
        if pauseStart >= 0 && time - pauseStart > 3.6 {
            pauseStart = -1
            speak(Lines.afterPause, force: true)
        }

        // Erst rufen, dann einschlafen
        if Prefs.shared.sleepy {
            let f = Prefs.shared.style == .grandpa ? 0.6 : 1.0     // Opa nickt schneller ein
            let idle = idle / f
            if idle > 25 && idleStage == 0 { idleStage = 1; speak(Lines.hello, force: true) }
            if idle > 38 && idleStage == 1 { idleStage = 2; speak(Lines.anyoneThere, force: true) }
            if idle > 51 && idleStage == 2 { idleStage = 3; speak(Lines.fallingAsleep, force: true) }

            if idle > 60 {
                sleep = min(1, sleep + fdt / 8)
            } else if active && sleep > 0.6 {
                sleep = 0
                surprise(1.2)
                speak(Lines.wokeUp, force: true)
            } else {
                sleep = max(0, sleep - fdt * 2)
            }
            if active && idleStage > 0 {
                if sleep == 0 && time - lastSaid > 1.5 && time - lastSaid < 40 { speak(Lines.backEarly, force: true) }
                idleStage = 0
            }
        } else {
            sleep = 0
            idleStage = 0
        }

        // Tageszeit: Morgenmuffel, Nachteule, Grüße
        if time - lastClockCheck > 30 {
            lastClockCheck = time
            updateClock(active: active)
        }
        if time - lastSeasonCheck > 1 {
            lastSeasonCheck = time
            updateSeasons(active: active)
            updateWorkEnd(active: active)
        }
        stepHiccups(active: active)
        drowsy += (drowsyTarget - drowsy) * min(1, fdt * 0.5)
        keyLevel *= exp(-dt / 1.5)
        if drowsyTarget > 0.1 && sleep == 0 && yawnStart < 0 && time > nextYawn && active {
            yawnStart = time
            nextYawn = time + Double.random(in: 240...480)
            speak(Lines.yawn, cooldown: 20)
        }
        if yawnStart >= 0 {
            let p = (time - yawnStart) / 2.4
            if p >= 1 { yawn = 0; yawnStart = -1 } else { yawn = 0.85 * CGFloat(pow(sin(.pi * p), 0.6)) }
        }

        // Schwindelig werden, wenn man die Maus um die Augen kreisen lässt
        if let a = anchor {
            let dx = m.x - a.x, dy = m.y - a.y
            let dist = hypot(dx, dy)
            if dist > 20 && dist < 700 {
                let ang = atan2(dy, dx)
                if let la = lastAngle {
                    var d = ang - la
                    if d > .pi { d -= 2 * .pi }
                    if d < -.pi { d += 2 * .pi }
                    angleAccum += d
                }
                lastAngle = ang
            } else {
                lastAngle = nil
            }
            angleAccum *= CGFloat(pow(0.75, dt))
            if abs(angleAccum) > 4 * .pi {
                if !isDizzy { speak(Lines.dizzy, force: true) }
                dizzyUntil = time + 3.5
                angleAccum = 0
            }
        }
    }

    private var lastSeasonCheck: Double = -100

    /// Festtage: Heiligabend, Silvester-Countdown, Neujahr um Mitternacht, Ostern, Halloween
    private func updateSeasons(active: Bool) {
        guard Prefs.shared.seasons, !privacy else { return }
        let p = Prefs.shared
        let c = Calendar.current.dateComponents([.month, .day, .hour, .minute, .second], from: Seasons.now)
        let month = c.month ?? 0, day = c.day ?? 0, hour = c.hour ?? 0, minute = c.minute ?? 0, second = c.second ?? 0
        // Silvester: Countdown in den letzten 10 Sekunden, um Mitternacht große Augen
        if month == 12 && day == 31 && hour == 23 && minute == 59 && second >= 50, p.takeGreeting("countdown") {
            sleep = 0
            speak(Lines.newYearCountdown, force: true)
        }
        if month == 1 && day == 1 && hour == 0 && minute < 5, p.takeGreeting("newyear") {
            sleep = 0
            surprise(2)
            speak(Lines.newYear, force: true)
            return
        }
        guard active, sleep == 0 else { return }
        if month == 12 && day == 24 && hour >= 8, p.takeGreeting("xmas") { speak(Lines.christmasEve, force: true); return }
        if month == 10 && day == 31 && hour >= 8, p.takeGreeting("halloween") { surprise(1); speak(Lines.halloween, force: true); return }
        if month == 1 && day == 1 && hour >= 8, p.takeGreeting("newyearday") { speak(Lines.newYear, force: true); return }
        if Seasons.isEaster && hour >= 8 {
            if p.takeGreeting("easter") { speak(Lines.easter, force: true); return }
            if Double.random(in: 0...1) < 1.0 / 1800 { speak(Lines.easterEgg, cooldown: 60) }   // ab und zu ein Ei
        }
        if Seasons.festive && hour >= 8, p.takeGreeting("advent") {
            speak(Lines.advent, force: true)
        }
    }

    /// Feierabend-Zähler: werktags 60, 30, 15 und 5 Minuten vorher – und pünktlich zum Feierabend
    private func updateWorkEnd(active: Bool) {
        let p = Prefs.shared
        guard p.workEndOn, active, !privacy, sleep == 0 else { return }
        let cal = Calendar.current
        let now = Seasons.now
        let weekday = cal.component(.weekday, from: now)          // 1 = Sonntag, 7 = Samstag
        guard weekday != 1 && weekday != 7 else { return }
        let c = cal.dateComponents([.hour, .minute, .second], from: now)
        let nowMin = Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
        let left = Double(p.workEnd) - nowMin
        for (mark, lines) in [(60.0, Lines.workEnd60), (30, Lines.workEnd30), (15, Lines.workEnd15), (5, Lines.workEnd5), (0, Lines.workEndNow)] {
            // jedes Signal nur in der Minute davor, damit es nach einer Pause nicht verspätet kommt
            if left <= mark && left > mark - 1, p.takeGreeting("workend\(Int(mark))") {
                if mark == 0 { surprise(1.2) }
                speak(lines, force: true)
                return
            }
        }
    }

    private func updateClock(active: Bool) {
        guard Prefs.shared.timeMoods else { drowsyTarget = 0; return }
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let hour = now.hour ?? 0, minute = now.minute ?? 0
        switch hour {
        case 0...4: drowsyTarget = 0.4
        case 5: drowsyTarget = 0.3
        case 6: drowsyTarget = 0.2
        case 22: drowsyTarget = 0.15
        case 23: drowsyTarget = 0.28
        default: drowsyTarget = 0
        }
        let p = Prefs.shared
        // Punkt 12: „Pause!“ und kurz die Augen zu
        if hour == 12 && minute < 5 && sleep == 0 && pauseStart < 0 && p.takeGreeting("pause") {
            pauseStart = time
            speak(Lines.pause, force: true)
        }
        guard active, sleep == 0 else { return }
        if (hour == 12 && minute >= 15) || hour == 13 || hour == 14, !quiet, p.style != .astronaut, Double.random(in: 0...1) < 0.15,
           p.takeGreeting("shades") {
            putOnShades()
            speak(Lines.shades, force: true)
        }
        switch hour {
        case 5...10: if p.takeGreeting("morning") { speak(Lines.morning, force: true) }
        case 17...19: if !p.workEndOn, p.takeGreeting("evening") { speak(Lines.evening, force: true) }
        case 0...3: if p.takeGreeting("night") { speak(Lines.night, force: true) }
        default: break
        }
    }

    func endFrame() { kick = .zero }
}
