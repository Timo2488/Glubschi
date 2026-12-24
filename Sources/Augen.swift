// Glubschi – Die Augen: Zeichnen aller Looks und Bewegungen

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

//
// Augapfel, Pupille und Lid werden einmal als Bild vorgezeichnet. Pro Frame werden
// nur noch Ebenen verschoben/skaliert – das erledigt die Grafikkarte, fast ohne CPU.

private final class EyeLayers {
    let group = CALayer()     // ganzes Auge (für „große Augen“ beim Schreck)
    let shadow = CALayer()
    let clip = CALayer()      // schneidet Pupille und Lid auf die Augenform zu
    let ball = CALayer()
    let pupil = CALayer()
    let lid = CALayer()
    let outline = CAShapeLayer()
    var rings: [CAShapeLayer] = []   // nur HUD
    let lashes = CAShapeLayer()      // nur Glubschiline: Wimpern, wurzeln immer auf der sichtbaren Oberkante
    let liner = CAShapeLayer()       // nur Glubschiline: Lidstrich bei offenem Auge
    let brows = CAShapeLayer()       // Grummel und Opa: Augenbrauen
    let browsBack = CAShapeLayer()   // Opa: grauer Rand hinter der weißen Wolke
    let specs = CAShapeLayer()       // Opa: runde Brillenfassung
    let tint = CALayer()             // Krake: Farbwechsel beim Schreck
    var mask: CAShapeLayer?          // Augenform (Grummel: oben schräg angeschnitten)
    var raised = false               // Grummel: Brauen gerade oben (Schreck)
    let lens = CAShapeLayer()        // Sonnenbrillen-Glas (nur sichtbar, wenn die Brille sitzt)
    let glint = CAShapeLayer()       // Lichtreflex auf dem Glas
}

final class EyesView: NSView {
    let brain: Brain
    let large: Bool
    var menuProvider: (() -> NSMenu?)?
    var onMoved: (() -> Void)?
    let single: Bool                    // nur ein Auge (für die Verfolgungsjagd)
    var extraKick = CGVector.zero       // eigener Stoß, z. B. wenn das Auge selbst fliegt
    /// Gemeinsamer Blick-Ursprung für ein Augenpaar aus zwei Fenstern – verhindert Schielen
    var gazeOrigin: CGPoint?
    /// Einzelnes fliegendes Auge: sitzt es links? (für Brauen und Wimpern, die nach außen zeigen)
    var isLeftEye = false
    private var eyeCount: Int { single ? 1 : style.count }

    private var pupils: [CGPoint] = []
    private var vels: [CGVector] = []
    private var lastKey: [CGFloat] = []

    private var eyes: [EyeLayers] = []
    private var zzz: [CATextLayer] = []
    private var layoutKey = ""
    private var pupilImages: (normal: NSImage, surprised: NSImage)?
    private var heartImage: NSImage?
    private let bridge = CAShapeLayer()   // Steg der Sonnenbrille zwischen beiden Augen
    private let specBridge = CAShapeLayer()   // Steg von Opas Brille
    private let reindeerNose = CAShapeLayer() // rote Leuchtnase
    private let noseShine = CAShapeLayer()
    private let visorGlass = CAShapeLayer()   // Astronaut: goldene Scheibe über beiden Augen
    private let visorStars = CAShapeLayer()   // gespiegelte Sterne, wandern gegen den Blick
    private let visorShine = CAShapeLayer()   // Lichtreflex oben links
    private let sunShield = CALayer()         // goldenes Sonnenvisier: fährt statt der Lider herunter (wie ein Lid gebaut)
    private var visorBox: CGRect?
    private var tintOn = false
    private var layoutMirror: [Int: Bool] = [:]
    private var surprisedNow = false
    private var lidDepth: CGFloat = 0

    private var style: EyeStyle { Prefs.shared.style }
    private var ringSpeed: Float = 1
    private var lastApply: CFTimeInterval = 0
    static let cyan = NSColor(calibratedRed: 0.25, green: 0.9, blue: 1, alpha: 1)
    static let alarm = NSColor(calibratedRed: 1, green: 0.42, blue: 0.12, alpha: 1)
    static let hudDark = NSColor(calibratedRed: 0.02, green: 0.07, blue: 0.14, alpha: 1)
    static let debug = ProcessInfo.processInfo.environment["GLUBSCHI_DEBUG"] != nil
    static var applyCount = 0
    static let bench = ProcessInfo.processInfo.environment["GLUBSCHI_BENCH"] != nil
    /// Nur für Vorschaubilder: Lid fest einstellen
    static var forceLid: CGFloat? = ProcessInfo.processInfo.environment["GLUBSCHI_SNAPSHOT_LID"].flatMap { Double($0) }.map { CGFloat($0) }

    init(brain: Brain, large: Bool, single: Bool = false) {
        self.single = single
        self.brain = brain
        self.large = large
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { large ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    override func mouseDown(with event: NSEvent) {
        brain.poke(talk: true)           // anstupsen: Augen zukneifen
        window?.performDrag(with: event) // und gleichzeitig verschiebbar
        onMoved?()
    }

    func eyeRects() -> [CGRect] {
        let n = eyeCount
        var b = large ? bounds.insetBy(dx: 14, dy: 14) : bounds.insetBy(dx: 2, dy: 3)
        if style == .astronaut && !single { b = b.insetBy(dx: large ? 24 : 4, dy: large ? 20 : 3) }   // Platz für den Helm
        let gap: CGFloat = style == .grandpa ? (large ? 26 : 5) : style == .reindeer ? (large ? 22 : 4) : (large ? 8 : 2)   // Platz für Nasenbügel / Nase
        let lashRoom: CGFloat = style == .reindeer ? 0.7 : style.needsHeadroom ? 0.8 : 1     // oben Platz für Wimpern, Brauen, Geweih
        let d = min(b.height * lashRoom, (b.width - gap * CGFloat(n - 1)) / CGFloat(n))
        let total = d * CGFloat(n) + gap * CGFloat(n - 1)
        var x = b.midX - total / 2
        var rects: [CGRect] = []
        let midY = style.needsHeadroom ? b.minY + d / 2 + (b.height - d) * (style == .reindeer ? 0.12 : 0.25) : b.midY
        for _ in 0..<n {
            rects.append(CGRect(x: x, y: midY - d / 2, width: d, height: d).integral)
            x += d + gap
        }
        return rects
    }

    // MARK: Physik

    func step(dt: Double) {
        let n = eyeCount
        if pupils.count != n {
            pupils = Array(repeating: .zero, count: n)
            vels = Array(repeating: .zero, count: n)
        }
        guard let win = window, win.isVisible else { return }
        rebuildIfNeeded()
        let fdt = CGFloat(dt)
        let rects = eyeRects()
        guard rects.count == n else { return }

        for i in 0..<n {
            let local = CGPoint(x: rects[i].midX, y: rects[i].midY)
            let c = gazeOrigin ?? win.convertPoint(toScreen: convert(local, to: nil))

            var target: CGPoint
            if brain.isDizzy {
                let a = CGFloat(brain.time) * 9 + (i == 0 ? 0 : .pi)
                target = CGPoint(x: cos(a) * 0.85, y: sin(a) * 0.85)
            } else if brain.sleep > 0.3 {
                target = CGPoint(x: 0, y: -0.7)
            } else if let s = brain.searchGaze {
                target = s
            } else {
                let g = brain.gaze
                let dx = g.x - c.x, dy = g.y - c.y
                let dist = hypot(dx, dy)
                let reach = min(1, dist / (large ? 140 : 70))
                target = dist < 0.5 ? .zero : CGPoint(x: dx / dist * reach, y: dy / dist * reach)
            }

            var p = pupils[i], v = vels[i]
            if Prefs.shared.mode == .follow || brain.isDizzy {
                let k = 1 - exp(-fdt * 14)
                p.x += (target.x - p.x) * k
                p.y += (target.y - p.y) * k
                v = .zero
            } else {
                // Lockere Feder, wenig Dämpfung, etwas Schwerkraft = echtes Glubschen
                // Alien: jedes der drei Augen hat seine eigene Federung
                let varies: CGFloat = style == .alien && !single ? [1, 0.62, 1.4][i % 3] : 1
                let stiff: CGFloat = 38 * varies, damp: CGFloat = 3.2 * (style == .alien ? 0.8 : 1), gravity: CGFloat = 6
                v.dx += ((target.x - p.x) * stiff - v.dx * damp) * fdt + brain.kick.dx + extraKick.dx
                v.dy += ((target.y - p.y) * stiff - v.dy * damp - gravity) * fdt + brain.kick.dy + extraKick.dy
                p.x += v.dx * fdt
                p.y += v.dy * fdt
            }
            let r = hypot(p.x, p.y)
            if r > 1 {
                let nx = p.x / r, ny = p.y / r
                p = CGPoint(x: nx, y: ny)
                let vn = v.dx * nx + v.dy * ny
                if vn > 0.6 { v.dx -= 1.6 * vn * nx; v.dy -= 1.6 * vn * ny }      // vom Rand abprallen
                else if vn > 0 { v.dx -= vn * nx; v.dy -= vn * ny }             // sanft anliegen
            }
            if abs(v.dx) < 0.01 && abs(v.dy) < 0.01 && hypot(target.x - p.x, target.y - p.y) < 0.003 {
                v = .zero
            }
            pupils[i] = p
            vels[i] = v
        }

        extraKick = .zero

        // Ebenen nur anfassen, wenn sich sichtbar etwas geändert hat
        var key = pupils.flatMap { [($0.x * 200).rounded(), ($0.y * 200).rounded()] }
        key += [(brain.lid * 100).rounded(), brain.isSurprised ? 1 : 0, brain.sleep > 0.3 ? 1 : 0]
        if style == .hud { key += [brain.isDizzy ? 1 : 0, (brain.sleep * 20).rounded()] }
        key.append((brain.shades * 40).rounded())
        if style == .love || brain.hearts || (large && brain.sleep > 0.9) {
            key.append(CGFloat((brain.time * (Prefs.shared.smooth ? 60 : 20)).rounded()))   // Herzschlag & zzz
        }
        // Höchstens 30 Ebenen-Updates pro Sekunde: flüssig genug, halbiert die WindowServer-Arbeit
        let now = CACurrentMediaTime()
        let minGap = Prefs.shared.smooth ? 1.0 / 62 : 1.0 / 30.5
        if (key != lastKey || EyesView.bench) && now - lastApply >= minGap {
            lastApply = now
            if EyesView.debug { EyesView.applyCount += 1 }
            lastKey = key
            applyState(rects: rects)
        }
    }

    /// Sofort aktualisieren, ohne 30-fps-Bremse (für die Vorschau)
    func flush() {
        lastApply = 0
        lastKey = []
        step(dt: 1.0 / 60)
    }

    // MARK: Ebenen aufbauen (nur bei Stil- oder Größenwechsel)

    private func rebuildIfNeeded() {
        guard let root = layer else { return }
        let scale = window?.backingScaleFactor ?? 2
        let key = "\(style.rawValue)|\(bounds.size)|\(scale)|\(Prefs.shared.smooth)"
        if key == layoutKey { return }
        layoutKey = key

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        eyes = []
        zzz = []
        layoutMirror = [:]
        visorBox = nil

        let rects = eyeRects()
        guard let r0 = rects.first, r0.width > 4 else { CATransaction.commit(); return }
        let size = r0.size
        let R = size.width / 2
        let lw = max(1, size.width * 0.07)
        let eyePath = shapePath(in: CGRect(origin: .zero, size: size).insetBy(dx: lw / 2, dy: lw / 2), R: R)

        let ballImage = image(size) { self.drawBall(in: CGRect(origin: .zero, size: size), path: eyePath) }
        pupilImages = makePupilImages(R: R)
        heartImage = image(CGSize(width: R * 1.1, height: R * 1.1)) {
            NSColor.systemPink.setFill()
            self.heart(center: CGPoint(x: R * 0.55, y: R * 0.55), size: R).fill()
            NSColor.white.withAlphaComponent(0.7).setFill()
            NSBezierPath(ovalIn: self.circle(CGPoint(x: R * 0.36, y: R * 0.68), R * 0.09)).fill()
        }
        lidDepth = style == .hud ? size.height * 0.04 : style == .pixel ? 0 : size.height * 0.18
        let lidSize = CGSize(width: size.width + 2, height: size.height * 1.15 + lidDepth)
        let lidImage = image(lidSize) { self.drawLid(size: lidSize, lw: lw) }

        for r in rects {
            let e = EyeLayers()
            e.group.frame = r
            e.group.contentsScale = scale

            if large && style != .astronaut {
                e.shadow.frame = e.group.bounds
                e.shadow.shadowPath = style == .grumpy ? grumpyShape(mirror: rects.count >= 2 && eyes.count == 0, size: size, lw: lw, raised: false) : eyePath
                if style == .hud {      // Leuchten statt Schatten
                    e.shadow.shadowColor = EyesView.cyan.cgColor
                    e.shadow.shadowOpacity = 0.55
                    e.shadow.shadowRadius = 10
                    e.shadow.shadowOffset = .zero
                } else {
                    e.shadow.shadowColor = NSColor.black.cgColor
                    e.shadow.shadowOpacity = 0.35
                    e.shadow.shadowRadius = 6
                    e.shadow.shadowOffset = CGSize(width: 0, height: -2)
                }
                e.group.addSublayer(e.shadow)
            }

            e.clip.frame = e.group.bounds
            let mask = CAShapeLayer()
            mask.path = style == .grumpy ? grumpyShape(mirror: rects.count >= 2 && eyes.count == 0, size: size, lw: lw, raised: false) : eyePath
            e.mask = mask
            e.clip.mask = mask
            e.group.addSublayer(e.clip)

            e.ball.frame = e.clip.bounds
            e.ball.contents = ballImage
            e.ball.contentsScale = scale
            e.clip.addSublayer(e.ball)
            if style == .octopus {
                e.tint.frame = e.clip.bounds
                e.tint.opacity = 0
                e.clip.addSublayer(e.tint)
            }

            if style == .hud {
                e.rings = makeRings(in: e.clip.bounds, R: R, scale: scale)
                e.rings.forEach { e.clip.addSublayer($0) }
            }

            if let pi = pupilImages {
                e.pupil.bounds = CGRect(origin: .zero, size: pi.normal.size)
                e.pupil.contents = pi.normal
                e.pupil.contentsScale = scale
                e.clip.addSublayer(e.pupil)
            }

            e.lid.bounds = CGRect(origin: .zero, size: lidSize)
            e.lid.anchorPoint = .zero
            e.lid.contents = lidImage
            e.lid.contentsScale = scale
            e.lid.isHidden = true
            e.clip.addSublayer(e.lid)

            e.outline.frame = e.group.bounds
            e.outline.path = style == .grumpy ? grumpyShape(mirror: rects.count >= 2 && eyes.count == 0, size: size, lw: lw, raised: false) : eyePath
            e.outline.fillColor = nil
            e.outline.lineWidth = lw
            e.outline.strokeColor = (style == .robot ? NSColor(white: 0.5, alpha: 1)
                : style == .alien ? NSColor(calibratedRed: 0.08, green: 0.3, blue: 0.1, alpha: 1)
                : style == .octopus ? NSColor(calibratedRed: 0.05, green: 0.25, blue: 0.3, alpha: 1)
                : style == .reindeer ? NSColor(calibratedRed: 0.3, green: 0.17, blue: 0.08, alpha: 1)
                : NSColor(white: 0.12, alpha: 1)).cgColor
            if style == .pixel { e.outline.lineWidth = 0 }      // Rand steckt schon in den Pixeln
            if style == .hud {
                e.outline.strokeColor = EyesView.cyan.cgColor
                e.outline.lineWidth = max(1, lw * 0.6)
            }
            e.group.addSublayer(e.outline)

            if style == .lady {
                let ink = NSColor(white: 0.07, alpha: 1).cgColor
                e.liner.frame = e.group.bounds
                let arc = CGMutablePath()
                arc.addArc(center: CGPoint(x: R, y: R), radius: R * 0.97, startAngle: .pi * 150 / 180, endAngle: .pi * 30 / 180, clockwise: true)
                e.liner.path = arc
                e.liner.fillColor = nil
                e.liner.strokeColor = ink
                e.liner.lineWidth = max(1, R * 0.13)
                e.liner.lineCap = .round
                e.group.addSublayer(e.liner)
                e.lashes.frame = e.group.bounds
                e.lashes.fillColor = ink
                e.group.addSublayer(e.lashes)
            }

            if style == .grumpy || style == .grandpa {
                e.brows.frame = e.group.bounds
                if style == .grumpy {
                    e.brows.fillColor = NSColor(calibratedRed: 0.22, green: 0.14, blue: 0.08, alpha: 1).cgColor
                    e.brows.strokeColor = NSColor(calibratedRed: 0.22, green: 0.14, blue: 0.08, alpha: 1).cgColor
                    e.brows.lineWidth = max(0.5, R * 0.05)
                    e.brows.lineJoin = .round
                } else {
                    e.brows.fillColor = NSColor(white: 0.97, alpha: 1).cgColor
                    e.brows.strokeColor = nil
                    e.browsBack.frame = e.group.bounds
                    e.browsBack.fillColor = NSColor(white: 0.5, alpha: 1).cgColor
                    e.browsBack.strokeColor = NSColor(white: 0.5, alpha: 1).cgColor
                    e.browsBack.lineWidth = max(1, R * 0.09)
                    e.browsBack.lineJoin = .round
                }
            }
            if style == .grandpa {
                e.specs.frame = e.group.bounds
                let ring = CGMutablePath()
                ring.addEllipse(in: CGRect(x: R - R * 1.12, y: R - R * 1.12, width: R * 2.24, height: R * 2.24))
                e.specs.path = ring
                e.specs.fillColor = NSColor(white: 1, alpha: 0.08).cgColor
                e.specs.strokeColor = NSColor(calibratedRed: 0.72, green: 0.56, blue: 0.22, alpha: 1).cgColor
                e.specs.lineWidth = max(1, R * 0.1)
                let glint = CAShapeLayer()
                let arc = CGMutablePath()
                arc.addArc(center: CGPoint(x: R, y: R), radius: R * 0.85, startAngle: .pi * 0.6, endAngle: .pi * 0.85, clockwise: false)
                glint.path = arc
                glint.fillColor = nil
                glint.strokeColor = NSColor.white.withAlphaComponent(0.7).cgColor
                glint.lineWidth = max(0.8, R * 0.07)
                glint.lineCap = .round
                e.specs.addSublayer(glint)
                e.group.addSublayer(e.specs)
            }
            if style == .grandpa { e.group.addSublayer(e.browsBack) }
            if style == .grumpy || style == .grandpa { e.group.addSublayer(e.brows) }

            // Sonnenbrille: dunkles Glas über dem Auge, oben gerade, unten rund – mit Lichtreflex
            // Form wie eine klassische Sonnenbrille: oben gerade Kante, unten rund
            let W = size.width, H = size.height, top = H * 0.84, bottom = H * 0.2
            let glass = CGMutablePath()
            glass.move(to: CGPoint(x: W * 0.02, y: top))
            glass.addLine(to: CGPoint(x: W * 0.98, y: top))
            glass.addCurve(to: CGPoint(x: W * 0.5, y: bottom),
                           control1: CGPoint(x: W * 1.02, y: H * 0.42), control2: CGPoint(x: W * 0.84, y: bottom))
            glass.addCurve(to: CGPoint(x: W * 0.02, y: top),
                           control1: CGPoint(x: W * 0.16, y: bottom), control2: CGPoint(x: W * -0.02, y: H * 0.42))
            glass.closeSubpath()
            e.lens.frame = e.group.bounds
            e.lens.path = glass
            e.lens.fillColor = NSColor(white: 0.04, alpha: 0.9).cgColor
            e.lens.strokeColor = NSColor(white: 0.0, alpha: 1).cgColor
            e.lens.lineWidth = max(1, lw * 0.7)
            e.lens.isHidden = true
            let shine = CGMutablePath()
            shine.move(to: CGPoint(x: size.width * 0.18, y: size.height * 0.62))
            shine.addLine(to: CGPoint(x: size.width * 0.36, y: size.height * 0.8))
            shine.move(to: CGPoint(x: size.width * 0.2, y: size.height * 0.46))
            shine.addLine(to: CGPoint(x: size.width * 0.3, y: size.height * 0.56))
            e.glint.frame = e.group.bounds
            e.glint.path = shine
            e.glint.strokeColor = NSColor.white.withAlphaComponent(0.55).cgColor
            e.glint.lineWidth = max(1, size.width * 0.06)
            e.glint.lineCap = .round
            e.lens.addSublayer(e.glint)
            e.group.addSublayer(e.lens)

            root.addSublayer(e.group)
            eyes.append(e)
        }
        if style == .grandpa && rects.count == 2 {
            let y = rects[0].midY + R * 0.25
            let b = CGMutablePath()
            b.move(to: CGPoint(x: rects[0].midX + R * 1.1, y: y))
            b.addQuadCurve(to: CGPoint(x: rects[1].midX - R * 1.1, y: y), control: CGPoint(x: (rects[0].maxX + rects[1].minX) / 2, y: y + R * 0.45))
            specBridge.path = b
            specBridge.fillColor = nil
            specBridge.strokeColor = NSColor(calibratedRed: 0.72, green: 0.56, blue: 0.22, alpha: 1).cgColor
            specBridge.lineWidth = max(1, R * 0.1)
            specBridge.lineCap = .round
            specBridge.contentsScale = scale
            root.addSublayer(specBridge)
        }
        if style == .reindeer {
            // Geweih: wächst hinter jedem Auge oben außen heraus, mit zwei kleinen Sprossen
            let antlerColor = NSColor(calibratedRed: 0.48, green: 0.3, blue: 0.15, alpha: 1).cgColor
            for (i, r) in rects.enumerated() {
                let outer: CGFloat = rects.count == 1 ? -1 : (i == 0 ? -1 : 1)     // nach außen
                let ux = { (f: CGFloat) in r.midX + outer * R * f }
                let top = r.maxY
                let h = R * 0.62
                let a = CGMutablePath()
                let base = CGPoint(x: ux(0.3), y: top - R * 0.25)
                let tip = CGPoint(x: ux(0.95), y: top + h)
                a.move(to: base)
                a.addQuadCurve(to: tip, control: CGPoint(x: ux(0.35), y: top + h * 0.75))
                // Sprossen nach oben-innen
                a.move(to: CGPoint(x: ux(0.42), y: top + h * 0.38))
                a.addQuadCurve(to: CGPoint(x: ux(0.18), y: top + h * 0.95), control: CGPoint(x: ux(0.28), y: top + h * 0.55))
                a.move(to: CGPoint(x: ux(0.7), y: top + h * 0.72))
                a.addQuadCurve(to: CGPoint(x: ux(0.6), y: top + h * 1.12), control: CGPoint(x: ux(0.62), y: top + h * 0.85))
                let l = CAShapeLayer()
                l.path = a
                l.fillColor = nil
                l.strokeColor = antlerColor
                l.lineWidth = max(1.1, R * 0.15)
                l.lineCap = .round
                l.lineJoin = .round
                l.contentsScale = scale
                root.insertSublayer(l, at: 0)                       // hinter den Augen
            }
            // Rote Nase unten zwischen den Augen (beim Zyklop-Flug unter dem Auge)
            let nr = max(2.2, R * 0.36)
            let nc = rects.count >= 2
                ? CGPoint(x: (rects[0].maxX + rects[1].minX) / 2, y: rects[0].minY + R * 0.28)
                : CGPoint(x: rects[0].midX, y: rects[0].minY + R * 0.1)
            reindeerNose.path = CGPath(ellipseIn: CGRect(x: nc.x - nr, y: nc.y - nr * 0.86, width: nr * 2, height: nr * 1.72), transform: nil)
            reindeerNose.fillColor = NSColor(calibratedRed: 0.92, green: 0.1, blue: 0.12, alpha: 1).cgColor
            reindeerNose.strokeColor = NSColor(calibratedRed: 0.55, green: 0.02, blue: 0.05, alpha: 1).cgColor
            reindeerNose.lineWidth = max(0.6, nr * 0.12)
            reindeerNose.shadowColor = NSColor(calibratedRed: 1, green: 0.2, blue: 0.15, alpha: 1).cgColor
            reindeerNose.shadowOffset = .zero
            reindeerNose.shadowRadius = max(2, nr * 0.8)
            reindeerNose.shadowOpacity = 0.6
            reindeerNose.contentsScale = scale
            root.addSublayer(reindeerNose)
            noseShine.path = CGPath(ellipseIn: CGRect(x: nc.x - nr * 0.55, y: nc.y + nr * 0.1, width: nr * 0.5, height: nr * 0.38), transform: nil)
            noseShine.fillColor = NSColor.white.withAlphaComponent(0.75).cgColor
            noseShine.contentsScale = scale
            root.addSublayer(noseShine)
        }
        if style == .astronaut, let first = rects.first, let last = rects.last {
            // Raumhelm: weiße Helmschale, dahinter eine dunkelblaue Weltraum-Scheibe mit Sternen.
            // Die Augen schauen klar durch, oben liegt nur ein zarter goldener Schimmer.
            let pad = first.width * (large ? 0.22 : 0.2)
            let box = first.union(last).insetBy(dx: -pad, dy: -pad)
            let visor = CGPath(ellipseIn: box, transform: nil)
            let shellBox = box.insetBy(dx: -box.height * 0.13, dy: -box.height * 0.13)
            let shellPath = CGPath(ellipseIn: shellBox, transform: nil)

            let shell = CAShapeLayer()
            shell.path = shellPath
            shell.fillColor = NSColor(white: 0.96, alpha: 1).cgColor
            shell.strokeColor = NSColor(white: 0.55, alpha: 1).cgColor
            shell.lineWidth = max(1, box.height * 0.02)
            shell.contentsScale = scale
            if large {
                shell.shadowColor = NSColor.black.cgColor
                shell.shadowOpacity = 0.35
                shell.shadowRadius = 6
                shell.shadowOffset = CGSize(width: 0, height: -2)
                shell.shadowPath = shellPath
            }

            let space = CAGradientLayer()
            space.frame = root.bounds
            space.colors = [NSColor(calibratedRed: 0.16, green: 0.12, blue: 0.4, alpha: 1).cgColor,
                            NSColor(calibratedRed: 0.03, green: 0.06, blue: 0.2, alpha: 1).cgColor]
            space.startPoint = CGPoint(x: 0.3, y: 1)
            space.endPoint = CGPoint(x: 0.7, y: 0)
            let spaceMask = CAShapeLayer()
            spaceMask.path = visor
            space.mask = spaceMask

            let stars = CGMutablePath()
            let pts: [(CGFloat, CGFloat, CGFloat)] = [(0.08, 0.55, 1), (0.2, 0.18, 0.6), (0.5, 0.9, 0.8), (0.5, 0.1, 0.5),
                                                      (0.8, 0.82, 0.9), (0.92, 0.4, 0.7), (0.35, 0.95, 0.5), (0.66, 0.05, 0.6), (0.97, 0.62, 0.5)]
            for (fx, fy, k) in pts {
                let c = CGPoint(x: box.minX + box.width * fx, y: box.minY + box.height * fy)
                let r = max(0.6, box.height * 0.03 * k)
                stars.move(to: CGPoint(x: c.x, y: c.y + r * 2.2)); stars.addLine(to: CGPoint(x: c.x + r * 0.45, y: c.y + r * 0.45))
                stars.addLine(to: CGPoint(x: c.x + r * 2.2, y: c.y)); stars.addLine(to: CGPoint(x: c.x + r * 0.45, y: c.y - r * 0.45))
                stars.addLine(to: CGPoint(x: c.x, y: c.y - r * 2.2)); stars.addLine(to: CGPoint(x: c.x - r * 0.45, y: c.y - r * 0.45))
                stars.addLine(to: CGPoint(x: c.x - r * 2.2, y: c.y)); stars.addLine(to: CGPoint(x: c.x - r * 0.45, y: c.y + r * 0.45))
                stars.closeSubpath()
            }
            visorStars.path = stars
            visorStars.fillColor = NSColor.white.withAlphaComponent(0.85).cgColor
            visorStars.contentsScale = scale
            space.addSublayer(visorStars)

            // hinter die Augen legen: Schale, dann Weltraum
            root.insertSublayer(space, at: 0)
            root.insertSublayer(shell, at: 0)

            // vorn: zarter Goldschimmer oben und ein Lichtreflex
            visorGlass.path = visor
            visorGlass.fillColor = NSColor(calibratedRed: 1, green: 0.8, blue: 0.35, alpha: 0.1).cgColor
            visorGlass.strokeColor = NSColor(calibratedRed: 0.85, green: 0.65, blue: 0.25, alpha: 1).cgColor
            visorGlass.lineWidth = max(1, box.height * 0.035)
            visorGlass.contentsScale = scale
            root.addSublayer(visorGlass)

            // Sonnenvisier: goldene, spiegelnde Klappe – wartet oben unsichtbar und fährt zum Blinzeln herunter
            visorBox = box
            // als fertiges Bild (wie die Lider), positioniert über anchorPoint/position – so steht es
            // auch in der Menüleiste richtig herum, deren Ansicht intern gespiegelt ist
            let shieldSize = CGSize(width: box.width, height: box.height * 1.08)
            sunShield.contents = image(shieldSize) {
                let r = CGRect(origin: .zero, size: shieldSize)
                NSGradient(colors: [NSColor(calibratedRed: 1, green: 0.88, blue: 0.5, alpha: 1),
                                    NSColor(calibratedRed: 0.86, green: 0.6, blue: 0.16, alpha: 1),
                                    NSColor(calibratedRed: 0.6, green: 0.38, blue: 0.08, alpha: 1)],
                           atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: r, angle: -70)
                NSColor(calibratedRed: 0.45, green: 0.28, blue: 0.05, alpha: 1).setFill()
                NSBezierPath(rect: CGRect(x: 0, y: 0, width: r.width, height: max(1, box.height * 0.05))).fill()   // Unterkante
            }
            sunShield.bounds = CGRect(origin: .zero, size: shieldSize)
            sunShield.anchorPoint = .zero
            sunShield.contentsScale = scale
            let shieldMask = CAShapeLayer()
            shieldMask.path = visor
            let shieldHolder = CALayer()
            shieldHolder.frame = root.bounds
            shieldHolder.mask = shieldMask
            shieldHolder.addSublayer(sunShield)
            root.addSublayer(shieldHolder)

            // Lichtreflex: schräger Streifen oben links im Visier
            let shine = CGMutablePath()
            let sc = CGPoint(x: box.minX + box.width * 0.2, y: box.minY + box.height * 0.74)
            shine.addEllipse(in: CGRect(x: -box.width * 0.09, y: -box.height * 0.05, width: box.width * 0.18, height: box.height * 0.1),
                             transform: CGAffineTransform(translationX: sc.x, y: sc.y).rotated(by: 0.45))
            visorShine.path = shine
            visorShine.fillColor = NSColor.white.withAlphaComponent(0.4).cgColor
            visorShine.strokeColor = nil
            visorShine.contentsScale = scale
            root.addSublayer(visorShine)
        }
        bridge.fillColor = nil
        bridge.strokeColor = NSColor.black.cgColor
        bridge.lineWidth = max(1.2, R * 0.16)
        bridge.lineCap = .round
        bridge.contentsScale = scale
        bridge.isHidden = true
        if rects.count == 2 {
            let y = rects[0].minY + rects[0].height * 0.8
            let b = CGMutablePath()
            b.move(to: CGPoint(x: rects[0].maxX - rects[0].width * 0.04, y: y))
            b.addQuadCurve(to: CGPoint(x: rects[1].minX + rects[1].width * 0.04, y: y),
                           control: CGPoint(x: (rects[0].maxX + rects[1].minX) / 2, y: y + R * 0.2))
            bridge.path = b
            root.addSublayer(bridge)
        }

        if large {
            for i in 0..<3 {
                let t = CATextLayer()
                t.string = "z"
                t.font = NSFont.systemFont(ofSize: 10, weight: .heavy)
                t.fontSize = 10 + CGFloat(i) * 4
                t.foregroundColor = (style == .hud ? EyesView.cyan : NSColor.labelColor).cgColor
                t.contentsScale = scale
                t.bounds = CGRect(x: 0, y: 0, width: 20, height: 22)
                t.isHidden = true
                root.addSublayer(t)
                zzz.append(t)
            }
        }
        ringSpeed = 1
        CATransaction.commit()
        lastKey = []
    }

    /// Drei Skalen-Ringe: zwei drehen sich gegenläufig (Grafikkarte), einer steht.
    private func makeRings(in bounds: CGRect, R: CGFloat, scale: CGFloat) -> [CAShapeLayer] {
        let specs: [(radius: CGFloat, width: CGFloat, dash: [CGFloat], alpha: CGFloat, turn: Double)] = [
            (0.86, max(1.2, R * 0.1), [max(0.8, R * 0.025), R * 0.2], 0.55, 0),        // Skalenstriche
            (0.72, max(0.9, R * 0.06), [R * 0.42, R * 0.14], 0.85, 9),                 // großer Ring
            (0.52, max(0.6, R * 0.035), [R * 0.1, R * 0.09], 0.6, -5),                 // innerer Ring
        ]
        return specs.map { spec in
            let ring = CAShapeLayer()
            ring.frame = bounds
            let r = R * spec.radius
            ring.path = CGPath(ellipseIn: CGRect(x: bounds.midX - r, y: bounds.midY - r, width: r * 2, height: r * 2), transform: nil)
            ring.fillColor = nil
            ring.strokeColor = EyesView.cyan.withAlphaComponent(spec.alpha).cgColor
            ring.lineWidth = spec.width
            ring.lineDashPattern = spec.dash.map { NSNumber(value: Double($0)) }
            ring.contentsScale = scale
            if spec.turn != 0 {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = spec.turn > 0 ? 2 * Double.pi : -2 * Double.pi
                spin.duration = abs(spec.turn)
                spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                if #available(macOS 12.0, *) {   // 24 Bilder/s reichen für die Ringe – spart WindowServer-Arbeit
                    spin.preferredFrameRateRange = Prefs.shared.smooth
                        ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                        : CAFrameRateRange(minimum: 15, maximum: 24, preferred: 24)
                }
                ring.add(spin, forKey: "spin")
            }
            return ring
        }
    }

    /// Dreh-Tempo ändern, ohne dass die Ringe springen.
    private func setRingSpeed(_ speed: Float) {
        guard speed != ringSpeed else { return }
        ringSpeed = speed
        for e in eyes {
            for ring in e.rings {
                let now = CACurrentMediaTime()
                let local = ring.convertTime(now, from: nil)
                ring.timeOffset = local
                ring.beginTime = now
                ring.speed = speed
            }
        }
    }

    // MARK: Zustand auf die Ebenen übertragen (billig)

    private func applyState(rects: [CGRect]) {
        guard eyes.count == rects.count, let pi = pupilImages else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let surprised = brain.isSurprised
        surprisedNow = surprised
        let grow: CGFloat = surprised ? (large ? 1.08 : 1.04) : 1
        let lid = EyesView.forceLid ?? brain.lid

        for (i, e) in eyes.enumerated() {
            let size = rects[i].size
            let R = size.width / 2
            let lw = max(1, size.width * 0.07)
            e.group.setAffineTransform(CGAffineTransform(scaleX: grow, y: grow))

            // Pupille
            let travel: CGFloat
            var pupilScale = CGSize(width: 1, height: 1)
            switch style {
            case .classic, .astronaut:
                travel = R - R * 0.5 - lw * 0.8
                if surprised { pupilScale = CGSize(width: 0.72, height: 0.72) }
            case .cyclops:
                travel = R - R * 0.6 - lw * 0.6
                if surprised { pupilScale = CGSize(width: 0.92, height: 0.92) }
            case .cat:
                travel = R * 0.38
                if surprised || brain.sleep > 0.3 { pupilScale = CGSize(width: 2.5, height: 1) }
            case .robot:
                travel = R - R * 0.275 - lw * 1.2
                if surprised { pupilScale = CGSize(width: 1.27, height: 1.27) }
            case .love:
                let beat = (1 + 0.1 * CGFloat(sin(brain.time * 7))) * (surprised ? 1.2 : 1)
                travel = R - R * 0.5 - lw
                pupilScale = CGSize(width: beat, height: beat)
            case .hud:
                travel = R - R * 0.42 - lw
                if surprised { pupilScale = CGSize(width: 1.15, height: 1.15) }
            case .lady:
                travel = R - R * 0.55 - lw
            case .alien:
                travel = R - R * 0.44 - lw
                if surprised { pupilScale = CGSize(width: 1.25, height: 0.8) }
            case .grumpy:
                travel = R - R * 0.42 - lw * 0.8
            case .octopus:
                travel = R - R * 0.47 - lw
            case .grandpa:
                travel = R - R * 0.42 - lw
            case .pixel:
                travel = R - 2 * (2 * R / CGFloat(Self.pixelGrid))
            case .reindeer:
                travel = R - R * 0.54 - lw
            }
            let p = pupils[i]
            let hearty = brain.hearts && style != .love && heartImage != nil
            let reach = hearty ? R - R * 0.62 - lw : travel      // Herz ist größer: weniger weit wandern, sonst wird es abgeschnitten
            var pos = CGPoint(x: p.x * max(0, reach), y: p.y * max(0, reach))
            if style == .pixel && !hearty {
                // Pixel springen Kästchen für Kästchen
                let cell = 2 * R / CGFloat(Self.pixelGrid)
                pos = CGPoint(x: (pos.x / cell).rounded() * cell, y: (pos.y / cell).rounded() * cell)
            }
            e.pupil.position = CGPoint(x: R + pos.x, y: size.height / 2 + pos.y)
            if hearty, let heart = heartImage {
                // Herzaugen: pochendes Herz statt Pupille
                let beat = 1 + 0.12 * CGFloat(sin(brain.time * 9))
                e.pupil.bounds = CGRect(origin: .zero, size: heart.size)
                e.pupil.contents = heart
                e.pupil.setAffineTransform(CGAffineTransform(scaleX: beat, y: beat))
            } else {
                e.pupil.bounds = CGRect(origin: .zero, size: pi.normal.size)
                e.pupil.setAffineTransform(CGAffineTransform(scaleX: pupilScale.width, y: pupilScale.height))
                e.pupil.contents = surprised ? pi.surprised : pi.normal
            }

            // Sonnenbrille gleitet von oben auf die Augen und wandert ein Stück mit dem Blick mit,
            // damit die Augen nicht durch die Brille hindurchschielen
            let sh = brain.shades
            e.lens.isHidden = sh < 0.01
            if sh >= 0.01 {
                let look = shadesOffset(R: R)
                e.lens.opacity = Float(min(1, sh * 1.6))
                e.lens.setAffineTransform(CGAffineTransform(translationX: look.x, y: look.y + (1 - sh) * size.height * 0.9))
            }

            // Lid (der Astronaut blinzelt mit dem Visier statt mit den Lidern)
            if lid > 0.01 && style != .astronaut {
                let edge = size.height - lid * size.height * 1.05
                e.lid.isHidden = false
                e.lid.position = CGPoint(x: -1, y: edge - lidDepth)
            } else {
                e.lid.isHidden = true
            }

            // Wimpern wurzeln immer auf der sichtbaren Oberkante: Augenrand (offen) bzw. Lidrand (beim Schließen)
            if style == .lady {
                e.lashes.path = lashPath(mirror: single ? isLeftEye : (eyes.count == 2 && i == 0), size: size, lid: lid)
                e.liner.isHidden = lid > 0.02
            }

            if style == .grumpy {
                let mirror = single ? isLeftEye : (eyes.count >= 2 && i == 0)
                if e.raised != surprised || e.mask?.path == nil || layoutMirror[i] != mirror {
                    e.raised = surprised
                    layoutMirror[i] = mirror
                    let shape = grumpyShape(mirror: mirror, size: size, lw: lw, raised: surprised)
                    e.mask?.path = shape
                    e.outline.path = shape
                    e.shadow.shadowPath = shape
                }
            }
            if style == .grumpy || style == .grandpa {
                e.brows.path = browPath(mirror: single ? isLeftEye : (eyes.count >= 2 && i == 0), size: size, raised: surprised, lid: lid)
                if style == .grandpa { e.browsBack.path = e.brows.path }
            }

            // HUD: Warnfarbe beim Schreck, Standby beim Schlafen
            if style == .hud {
                let color = surprised ? EyesView.alarm : EyesView.cyan
                for (k, ring) in e.rings.enumerated() {
                    ring.strokeColor = color.withAlphaComponent([0.55, 0.85, 0.6][min(k, 2)]).cgColor
                }
                e.outline.strokeColor = color.cgColor
                e.shadow.shadowColor = color.cgColor
                e.group.opacity = Float(1 - 0.6 * brain.sleep)
            }
        }
        if style == .hud {
            setRingSpeed(brain.isDizzy ? 6 : (brain.sleep > 0.5 ? 0.15 : 1))
        }
        // Krake: Farbwechsel beim Schreck – schnell an, langsam wieder weg
        if style == .octopus && surprised != tintOn {
            tintOn = surprised
            let colors: [NSColor] = [.systemOrange, .systemPurple, .systemRed, .systemYellow, .systemPink]
            let color = (colors.randomElement() ?? .systemOrange).withAlphaComponent(0.8).cgColor
            for e in eyes {
                if surprised { e.tint.backgroundColor = color }
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = e.tint.presentation()?.opacity ?? e.tint.opacity
                fade.toValue = surprised ? 0.75 : 0
                fade.duration = surprised ? 0.2 : 1.4
                e.tint.opacity = surprised ? 0.75 : 0
                e.tint.add(fade, forKey: "fade")
            }
        }
        if style == .reindeer {
            let glow = surprisedNow ? 1.0 : 0.45 + 0.3 * sin(brain.time * 2.2)
            reindeerNose.shadowOpacity = Float(glow)
        }
        if style == .astronaut, let box = visorBox {
            // Visier: bei Lid 0 ganz oben versteckt, bei 1 deckt es die Scheibe ganz ab
            let drop = (1 - lid) * box.height * 1.1
            sunShield.position = CGPoint(x: box.minX, y: box.minY - box.height * 0.04 + drop)
            sunShield.isHidden = lid < 0.01
        }
        if style == .astronaut, let r0 = rects.first {
            let look = shadesOffset(R: r0.width / 2)
            visorStars.setAffineTransform(CGAffineTransform(translationX: -look.x * 1.6, y: -look.y * 1.6))
            visorShine.opacity = surprisedNow ? 1 : 0.75
        }
        bridge.isHidden = brain.shades < 0.01
        if !bridge.isHidden, let r0 = rects.first {
            let look = shadesOffset(R: r0.width / 2)
            bridge.opacity = Float(min(1, brain.shades * 1.6))
            bridge.setAffineTransform(CGAffineTransform(translationX: look.x, y: look.y + (1 - brain.shades) * r0.height * 0.9))
        }

        // zzz
        let sleeping = large && brain.sleep > 0.9
        for (i, t) in zzz.enumerated() {
            t.isHidden = !sleeping
            guard sleeping else { continue }
            let phase = (brain.time * 0.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            t.opacity = Float(1 - phase)
            t.position = CGPoint(x: bounds.maxX - 24 + CGFloat(phase) * 14 + CGFloat(i) * 4,
                                 y: bounds.maxY - 24 + CGFloat(phase) * 20)
        }
        CATransaction.commit()
    }

    /// Grummel: Kreis, oben von einer schrägen Kante abgeschnitten – zur Nase hin tiefer (= finsterer Blick).
    /// Beim Schreck rutscht die Kante nach oben, das Auge wird fast rund.
    private func grumpyCut(mirror: Bool, size: CGSize, raised: Bool) -> (CGFloat) -> CGFloat {
        let W = size.width, H = size.height
        let outer = H * (raised ? 1.05 : 0.86), inner = H * (raised ? 1.0 : 0.56)
        return { x in
            let t = mirror ? x / W : 1 - x / W               // 0 = außen, 1 = innen (zur Nase)
            return outer + (inner - outer) * t
        }
    }
    private func grumpyShape(mirror: Bool, size: CGSize, lw: CGFloat, raised: Bool) -> CGPath {
        let cut = grumpyCut(mirror: mirror, size: size, raised: raised)
        let c = CGPoint(x: size.width / 2, y: size.height / 2), r = size.width / 2 - lw / 2
        let path = CGMutablePath()
        for k in 0..<96 {
            let a = CGFloat(k) / 96 * 2 * .pi
            var p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            p.y = min(p.y, cut(p.x))
            k == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }

    /// Augenbrauen in Augen-Koordinaten. Grummel: dicke, schräge Striche (innen tief = genervt).
    /// Opa: buschig aus vielen weißen Flocken, außen hängend. Beim Schreck gehen beide hoch.
    private func browPath(mirror: Bool, size: CGSize, raised: Bool, lid: CGFloat) -> CGPath {
        let W = size.width, R = W / 2, H = size.height
        let lift: CGFloat = raised ? R * 0.28 : 0
        let sink = max(0, lid - 0.3) * R * 0.25             // beim Zukneifen senken sie sich etwas
        func x(_ f: CGFloat) -> CGFloat { mirror ? W - f * W : f * W }
        let path = CGMutablePath()
        if style == .grumpy {
            // Keil genau auf der Schnittkante des Auges: außen schmal, zur Nase hin dick.
            // Er deckt die Kante ab, sodass die Braue wie ein Teil des Auges wirkt.
            let cut = grumpyCut(mirror: mirror, size: size, raised: raised)
            var top: [CGPoint] = [], bottom: [CGPoint] = []
            for k in 0...14 {
                let t = CGFloat(k) / 14                                   // 0 = außen, 1 = innen
                // finster: etwas über den Augenrand hinaus · Schreck: kürzer, gewölbt und getrennt
                let px = raised ? x(0.88 - 0.76 * t) : x(1.02 - 1.04 * t)
                let edge = cut(px) - sink + (raised ? R * 0.14 + sin(t * .pi) * R * 0.14 : 0)
                let thick = R * (raised ? 0.16 + 0.06 * t : 0.14 + 0.2 * t)
                top.append(CGPoint(x: px, y: edge + thick * 0.62))
                bottom.append(CGPoint(x: px, y: edge - thick * 0.38))
            }
            path.addLines(between: top + bottom.reversed())
            path.closeSubpath()
        } else {
            // weiße Wolke aus überlappenden Flocken, außen (t = 1) hängt sie herab
            for k in 0..<8 {
                let t = CGFloat(k) / 7
                let fx = 0.12 + 0.8 * t
                let arc = sin(t * .pi * 0.8) * R * 0.14 - t * t * R * 0.22
                let y = H + R * 0.16 + arc + lift - sink + (k % 2 == 0 ? R * 0.06 : -R * 0.02)
                let r = R * (0.19 + 0.05 * sin(t * .pi))
                path.addEllipse(in: CGRect(x: x(fx) - r, y: y - r * 0.8, width: r * 2, height: r * 1.6))
            }
        }
        return path
    }

    /// Wohin die Brille gerade mitwandert: gemeinsamer Blick beider Augen, damit sie als ein Stück wackelt
    private func shadesOffset(R: CGFloat) -> CGPoint {
        guard !pupils.isEmpty else { return .zero }
        let x = pupils.map(\.x).reduce(0, +) / CGFloat(pupils.count)
        let y = pupils.map(\.y).reduce(0, +) / CGFloat(pupils.count)
        return CGPoint(x: x * R * 0.22, y: y * R * 0.16)
    }

    // MARK: Vorgezeichnete Bilder

    private func image(_ size: CGSize, _ draw: @escaping () -> Void) -> NSImage {
        NSImage(size: size, flipped: false) { _ in draw(); return true }
    }

    private func shapePath(in r: CGRect, R: CGFloat) -> CGPath {
        if style == .pixel { return pixelCircle(in: r) }
        return style == .robot
            ? CGPath(roundedRect: r, cornerWidth: R * 0.35, cornerHeight: R * 0.35, transform: nil)
            : CGPath(ellipseIn: r, transform: nil)
    }

    /// Pixel-Stil: Kreis aus 8 × 8 Kästchen
    static let pixelGrid = 8
    private func pixelCells(in r: CGRect) -> [(rect: CGRect, edge: Bool)] {
        let n = Self.pixelGrid, c = r.width / CGFloat(n)
        func inside(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, y >= 0, x < n, y < n else { return false }
            let dx = CGFloat(x) + 0.5 - CGFloat(n) / 2, dy = CGFloat(y) + 0.5 - CGFloat(n) / 2
            return dx * dx + dy * dy <= CGFloat(n * n) / 4 + 0.6
        }
        var cells: [(CGRect, Bool)] = []
        for y in 0..<n { for x in 0..<n where inside(x, y) {
            let edge = !inside(x - 1, y) || !inside(x + 1, y) || !inside(x, y - 1) || !inside(x, y + 1)
            cells.append((CGRect(x: r.minX + CGFloat(x) * c, y: r.minY + CGFloat(y) * c, width: c, height: c), edge))
        } }
        return cells
    }
    private func pixelCircle(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        pixelCells(in: r).forEach { p.addRect($0.rect.insetBy(dx: -0.25, dy: -0.25)) }
        return p
    }

    private func drawBall(in r: CGRect, path: CGPath) {
        let full = NSBezierPath(rect: r)
        switch style {
        case .classic, .love, .cyclops, .lady, .grumpy, .astronaut:
            NSColor.white.setFill()
            full.fill()
        case .reindeer:
            NSColor(calibratedRed: 1, green: 0.98, blue: 0.95, alpha: 1).setFill()
            full.fill()
        case .grandpa:
            NSColor(calibratedRed: 0.99, green: 0.97, blue: 0.9, alpha: 1).setFill()     // leicht vergilbt
            full.fill()
            // ein paar feine Äderchen
            NSColor(calibratedRed: 0.9, green: 0.45, blue: 0.45, alpha: 0.45).setStroke()
            for k in 0..<3 {
                let a = CGFloat(k) * 2.1 + 0.4
                let v = NSBezierPath()
                v.move(to: CGPoint(x: r.midX + cos(a) * r.width * 0.48, y: r.midY + sin(a) * r.width * 0.48))
                v.curve(to: CGPoint(x: r.midX + cos(a + 0.15) * r.width * 0.3, y: r.midY + sin(a + 0.15) * r.width * 0.3),
                        controlPoint1: CGPoint(x: r.midX + cos(a - 0.1) * r.width * 0.4, y: r.midY + sin(a - 0.1) * r.width * 0.4),
                        controlPoint2: CGPoint(x: r.midX + cos(a + 0.25) * r.width * 0.36, y: r.midY + sin(a + 0.25) * r.width * 0.36))
                v.lineWidth = max(0.5, r.width * 0.012)
                v.stroke()
            }
        case .alien:
            NSGradient(starting: NSColor(calibratedRed: 0.75, green: 1, blue: 0.45, alpha: 1),
                       ending: NSColor(calibratedRed: 0.2, green: 0.62, blue: 0.18, alpha: 1))!
                .draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: NSPoint(x: -0.2, y: 0.3))
        case .octopus:
            NSGradient(starting: NSColor(calibratedRed: 0.55, green: 0.95, blue: 0.9, alpha: 1),
                       ending: NSColor(calibratedRed: 0.08, green: 0.55, blue: 0.6, alpha: 1))!
                .draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: .zero)
            // Sprenkel
            NSColor(calibratedRed: 0.05, green: 0.4, blue: 0.45, alpha: 0.35).setFill()
            for (fx, fy, fr) in [(0.25, 0.7, 0.05), (0.72, 0.28, 0.04), (0.3, 0.3, 0.035), (0.78, 0.66, 0.045), (0.55, 0.85, 0.03), (0.5, 0.14, 0.035)] as [(CGFloat, CGFloat, CGFloat)] {
                NSBezierPath(ovalIn: circle(CGPoint(x: r.minX + r.width * fx, y: r.minY + r.height * fy), r.width * fr)).fill()
            }
        case .pixel:
            for cell in pixelCells(in: r) {
                (cell.edge ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 0.97, alpha: 1)).setFill()
                NSBezierPath(rect: cell.rect.insetBy(dx: -0.3, dy: -0.3)).fill()
            }
        case .cat:
            NSGradient(starting: NSColor(calibratedRed: 0.86, green: 0.95, blue: 0.35, alpha: 1),
                       ending: NSColor(calibratedRed: 0.85, green: 0.55, blue: 0.1, alpha: 1))!
                .draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: .zero)
        case .robot:
            NSColor(white: 0.12, alpha: 1).setFill()
            full.fill()
        case .hud:
            NSGradient(starting: NSColor(calibratedRed: 0.06, green: 0.22, blue: 0.32, alpha: 1),
                       ending: EyesView.hudDark)!
                .draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: .zero)
            // feines Fadenkreuz
            let cross = NSBezierPath()
            cross.move(to: CGPoint(x: r.minX, y: r.midY)); cross.line(to: CGPoint(x: r.maxX, y: r.midY))
            cross.move(to: CGPoint(x: r.midX, y: r.minY)); cross.line(to: CGPoint(x: r.midX, y: r.maxY))
            cross.lineWidth = max(0.5, r.width * 0.008)
            EyesView.cyan.withAlphaComponent(0.22).setStroke()
            cross.stroke()
        }
    }

    private func makePupilImages(R: CGFloat) -> (normal: NSImage, surprised: NSImage) {
        func make(_ surprised: Bool) -> NSImage {
            switch style {
            case .classic, .astronaut:
                let pr = R * 0.5
                return image(CGSize(width: pr * 2, height: pr * 2)) {
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn: CGRect(x: 0, y: 0, width: pr * 2, height: pr * 2)).fill()
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: pr * 0.65, y: pr * 1.35), pr * 0.25)).fill()
                }
            case .reindeer:
                let ir = R * 0.54
                return image(CGSize(width: ir * 2, height: ir * 2)) {
                    let c = CGPoint(x: ir, y: ir)
                    NSGradient(starting: NSColor(calibratedRed: 0.62, green: 0.38, blue: 0.18, alpha: 1),
                               ending: NSColor(calibratedRed: 0.3, green: 0.16, blue: 0.06, alpha: 1))!
                        .draw(in: NSBezierPath(ovalIn: self.circle(c, ir)), relativeCenterPosition: .zero)
                    NSColor(white: 0.05, alpha: 1).setFill()
                    NSBezierPath(ovalIn: self.circle(c, ir * (surprised ? 0.36 : 0.62))).fill()
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: ir * 0.66, y: ir * 1.34), ir * 0.28)).fill()
                    NSColor.white.withAlphaComponent(0.85).setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: ir * 1.36, y: ir * 0.7), ir * 0.12)).fill()
                }
            case .cyclops:
                let ir = R * 0.6
                return image(CGSize(width: ir * 2, height: ir * 2)) {
                    let c = CGPoint(x: ir, y: ir)
                    NSGradient(starting: NSColor(calibratedRed: 0.3, green: 0.8, blue: 0.55, alpha: 1),
                               ending: NSColor(calibratedRed: 0.05, green: 0.35, blue: 0.3, alpha: 1))!
                        .draw(in: NSBezierPath(ovalIn: self.circle(c, ir)), relativeCenterPosition: .zero)
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn: self.circle(c, ir * (surprised ? 0.3 : 0.5))).fill()
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: ir * 0.7, y: ir * 1.3), ir * 0.15)).fill()
                }
            case .cat:
                let w = R * 0.24, h = R * 1.3
                return image(CGSize(width: w, height: h)) {
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn: CGRect(x: 0, y: 0, width: w, height: h)).fill()
                }
            case .robot:
                let s = R * 0.55
                let color = surprised ? NSColor.systemOrange : NSColor(calibratedRed: 0.2, green: 0.95, blue: 1, alpha: 1)
                return image(CGSize(width: s, height: s)) {
                    color.setFill()
                    NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: s, height: s), xRadius: s * 0.2, yRadius: s * 0.2).fill()
                }
            case .love:
                let s = R
                return image(CGSize(width: s * 1.1, height: s * 1.1)) {
                    NSColor.systemPink.setFill()
                    self.heart(center: CGPoint(x: s * 0.55, y: s * 0.55), size: s).fill()
                }
            case .lady:
                // Violette Iris mit Glitzerpunkten
                let ir = R * 0.55
                return image(CGSize(width: ir * 2, height: ir * 2)) {
                    let c = CGPoint(x: ir, y: ir)
                    NSGradient(starting: NSColor(calibratedRed: 0.62, green: 0.42, blue: 0.95, alpha: 1),
                               ending: NSColor(calibratedRed: 0.27, green: 0.12, blue: 0.55, alpha: 1))!
                        .draw(in: NSBezierPath(ovalIn: self.circle(c, ir)), relativeCenterPosition: .zero)
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn: self.circle(c, ir * (surprised ? 0.32 : 0.5))).fill()
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: ir * 0.62, y: ir * 1.38), ir * 0.24)).fill()
                    NSColor.white.withAlphaComponent(0.85).setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: ir * 1.35, y: ir * 0.7), ir * 0.11)).fill()
                }
            case .alien:
                let w = R * 0.5, h = R * 0.84
                return image(CGSize(width: w, height: h)) {
                    NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.05, alpha: 1).setFill()
                    NSBezierPath(ovalIn: CGRect(x: 0, y: 0, width: w, height: h)).fill()
                    NSColor.white.withAlphaComponent(0.85).setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: w * 0.32, y: h * 0.72), w * 0.17)).fill()
                    NSColor(calibratedRed: 0.6, green: 1, blue: 0.5, alpha: 0.6).setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: w * 0.66, y: h * 0.3), w * 0.09)).fill()
                }
            case .grumpy:
                let pr = R * 0.42
                return image(CGSize(width: pr * 2, height: pr * 2)) {
                    NSColor(calibratedRed: 0.3, green: 0.2, blue: 0.12, alpha: 1).setFill()
                    NSBezierPath(ovalIn: CGRect(x: 0, y: 0, width: pr * 2, height: pr * 2)).fill()
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: pr, y: pr), pr * (surprised ? 0.35 : 0.55))).fill()
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: pr * 0.65, y: pr * 1.35), pr * 0.2)).fill()
                }
            case .octopus:
                let w = R * 0.9, h = surprised ? R * 0.52 : R * 0.3
                return image(CGSize(width: w, height: h)) {
                    NSColor(white: 0.04, alpha: 1).setFill()
                    NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), xRadius: h * 0.45, yRadius: h * 0.45).fill()
                }
            case .grandpa:
                let ir = R * 0.42
                return image(CGSize(width: ir * 2, height: ir * 2)) {
                    let c = CGPoint(x: ir, y: ir)
                    NSGradient(starting: NSColor(calibratedRed: 0.6, green: 0.7, blue: 0.82, alpha: 1),
                               ending: NSColor(calibratedRed: 0.35, green: 0.45, blue: 0.6, alpha: 1))!
                        .draw(in: NSBezierPath(ovalIn: self.circle(c, ir)), relativeCenterPosition: .zero)
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn: self.circle(c, ir * (surprised ? 0.3 : 0.48))).fill()
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: self.circle(CGPoint(x: ir * 0.66, y: ir * 1.34), ir * 0.18)).fill()
                }
            case .pixel:
                let c = 2 * R / CGFloat(Self.pixelGrid)
                return image(CGSize(width: c * 2, height: c * 2)) {
                    NSColor(white: 0.05, alpha: 1).setFill()
                    NSBezierPath(rect: CGRect(x: 0, y: 0, width: c * 2, height: c * 2)).fill()
                    NSColor.white.setFill()
                    NSBezierPath(rect: CGRect(x: c * 0.25, y: c * 1.25, width: c * 0.5, height: c * 0.5)).fill()
                }
            case .hud:
                // Leuchtender Lichtkern: weiß innen, nach außen in Cyan (bzw. Warnfarbe) auslaufend
                let gr = R * 0.42
                let color = surprised ? EyesView.alarm : EyesView.cyan
                return image(CGSize(width: gr * 2, height: gr * 2)) {
                    let c = CGPoint(x: gr, y: gr)
                    NSGradient(colors: [.white, color, color.withAlphaComponent(0.35), color.withAlphaComponent(0)],
                               atLocations: [0, 0.32, 0.62, 1], colorSpace: .sRGB)!
                        .draw(in: NSBezierPath(ovalIn: self.circle(c, gr)), relativeCenterPosition: .zero)
                    let ring = NSBezierPath(ovalIn: self.circle(c, gr * 0.62))
                    ring.lineWidth = max(0.6, gr * 0.07)
                    color.withAlphaComponent(0.9).setStroke()
                    ring.stroke()
                }
            }
        }
        return (make(false), make(true))
    }

    /// Wimpern als Pfad in Augen-Koordinaten. Jede Wimper sitzt auf der Kante, die gerade oben sichtbar ist:
    /// offen auf dem Augenrand (zeigt nach oben), beim Schließen auf dem Lidrand (hängt nach unten).
    /// Außen (rechtes Auge: rechts, linkes Auge: links) sind die Wimpern länger.
    private func lashPath(mirror: Bool, size: CGSize, lid: CGFloat) -> CGPath {
        let R = size.width / 2
        let d = lidDepth, w = size.width + 2
        let edge = size.height - lid * size.height * 1.05
        // Lidrand wie in drawLid: Bezier (0,d) → (w/4,0) → (3w/4,0) → (w,d), Lid-Ebene bei x = -1, y = edge - d
        func lidY(_ x: CGFloat) -> CGFloat {
            var lo: CGFloat = 0, hi: CGFloat = 1
            for _ in 0..<16 {
                let t = (lo + hi) / 2, u = 1 - t
                let xt = -1 + w * (0.75 * t * u * u + 2.25 * t * t * u + t * t * t)
                if xt < x { lo = t } else { hi = t }
            }
            let t = (lo + hi) / 2, u = 1 - t
            return edge - d + d * (u * u * u + t * t * t)
        }
        func norm(_ p: CGPoint) -> CGPoint { let l = max(0.0001, hypot(p.x, p.y)); return CGPoint(x: p.x / l, y: p.y / l) }
        let k = min(1, max(0, (lid - 0.08) / 0.17))        // 0 = offen, 1 = hängend
        let base = max(0.9, R * 0.11)
        let path = CGMutablePath()
        for fx in [0.2, 0.35, 0.5, 0.65, 0.8] as [CGFloat] {
            let x = fx * 2 * R, dx = x - R
            let outer = mirror ? 1 - fx : fx
            let side: CGFloat = abs(dx) < 0.01 ? (mirror ? -1 : 1) : (dx > 0 ? 1 : -1)
            let h = sqrt(max(0, R * R - dx * dx))
            var y = R + h
            if lid > 0.01 { y = min(y, lidY(x)) }
            y = max(y, R - h)
            let root = CGPoint(x: x, y: y)
            let open = norm(CGPoint(x: dx, y: h))
            let hang = norm(CGPoint(x: dx / R * 0.8, y: -1))
            let dir = norm(CGPoint(x: open.x * (1 - k) + hang.x * k + side * 0.02, y: open.y * (1 - k) + hang.y * k))
            let tipDir = norm(CGPoint(x: dir.x + side * 0.55, y: dir.y))      // nach außen geschwungen
            let len = R * (0.3 + 0.35 * outer)
            let ctrl = CGPoint(x: root.x + dir.x * len * 0.6, y: root.y + dir.y * len * 0.6)
            let tip = CGPoint(x: root.x + tipDir.x * len, y: root.y + tipDir.y * len)
            // spitz zulaufend: an der Wurzel breit, an der Spitze fein
            var left: [CGPoint] = [], right: [CGPoint] = []
            for i in 0...10 {
                let t = CGFloat(i) / 10, u = 1 - t
                let p = CGPoint(x: u * u * root.x + 2 * u * t * ctrl.x + t * t * tip.x,
                                y: u * u * root.y + 2 * u * t * ctrl.y + t * t * tip.y)
                let n = norm(CGPoint(x: -(2 * u * (ctrl.y - root.y) + 2 * t * (tip.y - ctrl.y)),
                                     y: 2 * u * (ctrl.x - root.x) + 2 * t * (tip.x - ctrl.x)))
                let half = base * (1 - t * 0.85) / 2
                left.append(CGPoint(x: p.x + n.x * half, y: p.y + n.y * half))
                right.append(CGPoint(x: p.x - n.x * half, y: p.y - n.y * half))
            }
            path.addLines(between: left + right.reversed())
            path.closeSubpath()
        }
        return path
    }

    private func drawLid(size: CGSize, lw: CGFloat) {
        let lidColor: NSColor
        switch style {
        case .robot: lidColor = NSColor(white: 0.3, alpha: 1)
        case .cat: lidColor = NSColor(calibratedRed: 0.8, green: 0.5, blue: 0.25, alpha: 1)
        case .cyclops: lidColor = NSColor(calibratedRed: 0.55, green: 0.75, blue: 0.45, alpha: 1)
        case .hud: lidColor = EyesView.hudDark.withAlphaComponent(0.94)
        case .lady: lidColor = NSColor(calibratedRed: 0.8, green: 0.62, blue: 0.92, alpha: 1)   // Lidschatten
        case .alien: lidColor = NSColor(calibratedRed: 0.3, green: 0.55, blue: 0.25, alpha: 1)
        case .octopus: lidColor = NSColor(calibratedRed: 0.75, green: 0.42, blue: 0.4, alpha: 1)
        case .grandpa: lidColor = NSColor(calibratedRed: 0.9, green: 0.74, blue: 0.66, alpha: 1)
        case .grumpy: lidColor = NSColor(calibratedRed: 0.86, green: 0.68, blue: 0.6, alpha: 1)
        case .pixel: lidColor = NSColor(white: 0.32, alpha: 1)
        case .reindeer: lidColor = NSColor(calibratedRed: 0.62, green: 0.42, blue: 0.26, alpha: 1)   // Fell
        default: lidColor = NSColor(calibratedRed: 0.95, green: 0.8, blue: 0.7, alpha: 1)
        }
        let d = lidDepth
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 0, y: size.height))
        path.line(to: CGPoint(x: 0, y: d))
        path.curve(to: CGPoint(x: size.width, y: d),
                   controlPoint1: CGPoint(x: size.width * 0.25, y: 0),
                   controlPoint2: CGPoint(x: size.width * 0.75, y: 0))
        path.line(to: CGPoint(x: size.width, y: size.height))
        path.close()
        lidColor.setFill()
        path.fill()

        let edge = NSBezierPath()
        let inset = max(0.8, lw * 0.6) / 2
        edge.move(to: CGPoint(x: 0, y: d + inset))
        edge.curve(to: CGPoint(x: size.width, y: d + inset),
                   controlPoint1: CGPoint(x: size.width * 0.25, y: inset),
                   controlPoint2: CGPoint(x: size.width * 0.75, y: inset))
        if style == .hud {
            // Scan-Linie: breites Glühen + heller Kern
            EyesView.cyan.withAlphaComponent(0.35).setStroke()
            edge.lineWidth = inset * 7
            edge.stroke()
            EyesView.cyan.setStroke()
            edge.lineWidth = inset * 2.4
            edge.stroke()
        } else {
            NSColor(white: style == .lady ? 0.07 : 0.15, alpha: style == .lady ? 1 : 0.8).setStroke()
            edge.lineWidth = style == .lady ? max(1, size.width * 0.06) : inset * 2
            edge.stroke()
        }
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    private func heart(center c: CGPoint, size s: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: CGPoint(x: c.x, y: c.y - s * 0.45))
        p.curve(to: CGPoint(x: c.x - s * 0.5, y: c.y + s * 0.1),
                controlPoint1: CGPoint(x: c.x - s * 0.1, y: c.y - s * 0.25),
                controlPoint2: CGPoint(x: c.x - s * 0.5, y: c.y - s * 0.12))
        p.curve(to: CGPoint(x: c.x, y: c.y + s * 0.28),
                controlPoint1: CGPoint(x: c.x - s * 0.5, y: c.y + s * 0.45),
                controlPoint2: CGPoint(x: c.x - s * 0.05, y: c.y + s * 0.48))
        p.curve(to: CGPoint(x: c.x + s * 0.5, y: c.y + s * 0.1),
                controlPoint1: CGPoint(x: c.x + s * 0.05, y: c.y + s * 0.48),
                controlPoint2: CGPoint(x: c.x + s * 0.5, y: c.y + s * 0.45))
        p.curve(to: CGPoint(x: c.x, y: c.y - s * 0.45),
                controlPoint1: CGPoint(x: c.x + s * 0.5, y: c.y - s * 0.12),
                controlPoint2: CGPoint(x: c.x + s * 0.1, y: c.y - s * 0.25))
        p.close()
        return p
    }
}
