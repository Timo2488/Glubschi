// Glubschi – Funkeln, Durchstreichen und das Vorschlagsfenster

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

/// Kurzes Funkeln über einem Wort, das Glubschi verbessert (gold) oder ergänzt (Akzentfarbe) hat:
/// Buchstabe für Buchstabe leuchtet auf, ein Funke läuft vorneweg, am Ende ein paar Sternchen.
/// Ein durchsichtiges Fenster über dem Text, klickt man nicht an, nach gut einer Sekunde wieder weg.
final class Sparkle {
    static let shared = Sparkle()
    enum Kind { case fix, add }
    /// Ein Buchstabe: wo er steht (Bildschirm) und ob er neu/geändert ist (leuchtet stärker)
    struct Letter { var rect: NSRect; var strong: Bool; var index: Int = 0 }
    /// Was am Wort falsch war – bekommt jeweils eine eigene kleine Animation (Positionen im richtigen Wort)
    enum Edit {
        case swap(Int)                  // zwei Nachbarn vertauscht: rihctig
        case extra(Int, Character)      // ein Buchstabe zu viel, er stand vor Position n: faltsch
        case missing(Int)               // ein Buchstabe fehlte an Position n: richig
        case replace(Int, Character)    // ein falscher Buchstabe an Position n: rochtig
    }
    static let showEdits = ProcessInfo.processInfo.environment["GLUBSCHI_SPARKLE_EDIT"] != "0"

    /// Farben: Leuchten/Sternchen, gezeigte richtige Buchstaben, gezeigte falsche Buchstaben, Stärke des Leuchtens
    struct Palette { var tint: NSColor; var ink: NSColor; var wrong: NSColor; var glow: CGFloat }
    static var colorTest: String? = ProcessInfo.processInfo.environment["GLUBSCHI_SPARKLE_COLOR"]
    static let darkTest = ProcessInfo.processInfo.environment["GLUBSCHI_SPARKLE_DARK"] != nil
    /// Dunkler Hintergrund (Dunkelmodus) – dann bekommen gezeigte Buchstaben einen dunklen statt hellen Rand
    static var darkBackdrop: Bool {
        darkTest || NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    static func palette(_ kind: Kind) -> Palette {
        let gold = NSColor(srgbRed: 1.0, green: 0.76, blue: 0.18, alpha: 1)
        let red = NSColor.systemRed.blended(withFraction: 0.15, of: .black) ?? .systemRed
        switch colorTest ?? Prefs.shared.sparkleColor {
        case "akzent":      // alles in deiner Akzentfarbe
            return Palette(tint: .controlAccentColor, ink: .controlAccentColor, wrong: .systemGray, glow: 1)
        case "dezent":      // grau, leichtes Leuchten
            return Palette(tint: .systemGray, ink: .systemGray, wrong: .systemGray.withAlphaComponent(0.6), glow: 0.6)
        case "leise":       // nur Bewegung, kein Leuchten
            return Palette(tint: .systemGray, ink: .systemGray, wrong: .systemGray.withAlphaComponent(0.6), glow: 0)
        default:            // „bunt“: gold bei Korrekturen, Akzentfarbe bei Vorschlägen
            return kind == .fix
                ? Palette(tint: gold, ink: NSColor(srgbRed: 0.93, green: 0.55, blue: 0.0, alpha: 1), wrong: red, glow: 1)
                : Palette(tint: .controlAccentColor, ink: .controlAccentColor, wrong: red, glow: 1)
        }
    }
    /// Übernommene Vorschläge wie mit der Schreibmaschine getippt zeigen
    static var typewriter: Bool { Prefs.shared.typewriter }
    private static func typeStep(_ n: Int) -> Double { min(0.06, 0.7 / Double(max(n, 1))) }
    static func typeLength(_ n: Int) -> Double { (typeStep(n) * Double(n) + 0.75) * slow }

    /// Genau ein einfacher Fehler? Sonst nil (dann das normale Funkeln)
    static func edit(from wrong: String, to right: String) -> Edit? {
        let a = Array(wrong), b = Array(right)
        if a.count == b.count {
            let d = a.indices.filter { a[$0] != b[$0] }
            if d.count == 1 { return .replace(d[0], a[d[0]]) }
            if d.count == 2, d[1] == d[0] + 1, a[d[0]] == b[d[1]], a[d[1]] == b[d[0]] { return .swap(d[0]) }
            return nil
        }
        if a.count == b.count + 1 {
            let p = b.indices.first { a[$0] != b[$0] } ?? b.count
            var x = a; x.remove(at: p)
            return x == b && !a[p].isWhitespace ? .extra(p, a[p]) : nil
        }
        if b.count == a.count + 1 {
            let p = a.indices.first { a[$0] != b[$0] } ?? a.count
            var x = b; x.remove(at: p)
            return x == a && !b[p].isWhitespace ? .missing(p) : nil
        }
        return nil
    }
    private var live: [NSPanel] = []
    /// Zum Anschauen im Test: GLUBSCHI_SPARKLE_SLOW=Faktor
    static let slow = ProcessInfo.processInfo.environment["GLUBSCHI_SPARKLE_SLOW"].flatMap(Double.init) ?? 1
    /// Zuletzt gezeigt (Bildschirm) – für Tests und das Protokoll
    private(set) var lastScreenRect: NSRect = .zero

    static func duration(_ n: Int) -> Double { (step(n) * Double(max(n, 1)) + 0.75) * slow }
    private static func step(_ n: Int) -> Double { min(0.055, 0.5 / Double(max(n, 1))) }

    func show(_ letters: [Letter], kind: Kind, word: String = "", edit: Edit? = nil) {
        let real = letters.filter { $0.rect.width > 0.5 && $0.rect.height > 1 }
        guard let first = real.first else { return }
        let union = real.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        guard union.width < 1600, union.height < 300 else { return }
        lastScreenRect = union
        let pad: CGFloat = 18
        let frame = union.insetBy(dx: -pad, dy: -pad)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: frame.size))
        v.wantsLayer = true
        p.contentView = v
        guard let root = v.layer else { return }
        lastRoot = root
        let local = real.map { Letter(rect: $0.rect.offsetBy(dx: -frame.minX, dy: -frame.minY), strong: $0.strong, index: $0.index) }
        lastLocal = local
        Sparkle.build(in: root, letters: local, kind: kind, start: CACurrentMediaTime(),
                      reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, word: word, edit: edit)
        p.orderFrontRegardless()
        live.append(p)
        let life = max(Sparkle.duration(local.count), edit != nil ? 1.1 * Sparkle.slow : 0,
                       kind == .add && Sparkle.typewriter ? Sparkle.typeLength(local.count) : 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + life + 0.15) { [weak self] in
            p.orderOut(nil)
            self?.live.removeAll { $0 === p }
        }
    }

    /// Die Ebenen der Animation (auch vom Test benutzt)
    static func build(in root: CALayer, letters: [Letter], kind: Kind, start now: CFTimeInterval, reduce: Bool,
                      word: String = "", edit: Edit? = nil) {
        guard let first = letters.first else { return }
        let k = slow
        let pal = palette(kind)
        let tint = pal.tint
        let union = letters.dropFirst().reduce(first.rect) { $0.union($1.rect) }

        if reduce {
            // „Bewegung reduzieren“: nur einmal sanft aufleuchten
            let glow = CALayer()
            glow.frame = union.insetBy(dx: -3, dy: -1)
            glow.cornerRadius = 4
            glow.backgroundColor = tint.withAlphaComponent(0.3 * max(pal.glow, 0.5)).cgColor
            glow.opacity = 0
            root.addSublayer(glow)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.2, 0.6, 1]
            fade.duration = 0.8 * k; fade.beginTime = now
            glow.add(fade, forKey: "fade")
            return
        }

        if let edit, let end = buildEdit(edit, in: root, letters: letters, word: Array(word), pal: pal, start: now) {
            stars(in: root, around: union, tint: tint, at: end)
            return
        }
        if kind == .add, typewriter, !word.isEmpty {
            buildTypewriter(in: root, letters: letters, word: Array(word), pal: pal, start: now)
            return
        }

        let n = letters.count
        let step = Sparkle.step(n) * k

        // 1. Jeder Buchstabe leuchtet der Reihe nach auf – wie frisch geschrieben
        for (i, l) in letters.enumerated() {
            let box = CALayer()
            box.frame = l.rect.insetBy(dx: -1.5, dy: -1)
            box.cornerRadius = min(4, box.frame.height / 4)
            box.backgroundColor = tint.withAlphaComponent((l.strong ? 0.5 : 0.22) * pal.glow).cgColor
            box.opacity = 0
            root.addSublayer(box)
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [0.2, 1.25, 1, 1]
            pop.keyTimes = [0, 0.18, 0.32, 1]
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0, 1, 1, 0]
            op.keyTimes = [0, 0.12, 0.55, 1]
            let g = CAAnimationGroup()
            g.animations = [pop, op]
            g.duration = 0.7 * k
            g.beginTime = now + Double(i) * step
            g.fillMode = .backwards
            box.add(g, forKey: "letter")
        }

        // 2. Ein Funke läuft über die Buchstaben, wie eine Feder
        let pen = CAShapeLayer()
        pen.path = starPath(5.5)
        pen.fillColor = NSColor.white.blended(withFraction: 0.3, of: tint)?.cgColor ?? tint.cgColor
        pen.shadowColor = tint.cgColor; pen.shadowOpacity = 1; pen.shadowRadius = 3; pen.shadowOffset = .zero
        pen.opacity = 0
        root.addSublayer(pen)
        let pts = letters.map { NSValue(point: NSPoint(x: $0.rect.maxX, y: $0.rect.maxY - 1)) }
        let path = CAKeyframeAnimation(keyPath: "position")
        path.values = pts.count == 1 ? [pts[0], pts[0]] : pts
        let penOp = CAKeyframeAnimation(keyPath: "opacity")
        penOp.values = [0, 1, 1, 0]; penOp.keyTimes = [0, 0.1, 0.8, 1]
        let penSpin = CABasicAnimation(keyPath: "transform.rotation.z")
        penSpin.toValue = CGFloat.pi * 1.5
        let pg = CAAnimationGroup()
        pg.animations = [path, penOp, penSpin]
        pg.duration = max(0.2 * k, step * Double(n) + 0.12 * k)
        pg.beginTime = now
        pg.fillMode = .backwards
        pen.add(pg, forKey: "pen")

        // 3. Zum Schluss ein paar Sternchen rund ums Wort
        stars(in: root, around: union, tint: tint, at: now + step * Double(n))
    }

    static func stars(in root: CALayer, around union: NSRect, tint: NSColor, at end: CFTimeInterval) {
        let k = slow
        let count = min(7, max(3, Int(union.width / 20)))
        for i in 0..<count {
            let r = CGFloat.random(in: 3...5.5)
            let star = CAShapeLayer()
            star.path = starPath(r)
            star.fillColor = (i % 3 == 2 ? NSColor.white.blended(withFraction: 0.35, of: tint) ?? tint : tint).cgColor
            star.shadowColor = tint.cgColor; star.shadowOpacity = 0.8; star.shadowRadius = 2; star.shadowOffset = .zero
            let x = union.minX + union.width * (CGFloat(i) + CGFloat.random(in: 0.2...0.8)) / CGFloat(count)
            let top = i % 2 == 0
            let y = top ? union.maxY + CGFloat.random(in: 0...4) : union.minY - CGFloat.random(in: 0...4)
            star.position = CGPoint(x: x, y: y)
            star.opacity = 0
            root.addSublayer(star)
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.1, 1.15, 0.2]; scale.keyTimes = [0, 0.4, 1]
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.toValue = (top ? 1 : -1) * CGFloat.pi / 2
            let drift = CABasicAnimation(keyPath: "position.y")
            drift.fromValue = y; drift.toValue = y + (top ? 7 : -7)
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0, 1, 1, 0]; op.keyTimes = [0, 0.2, 0.7, 1]
            let g = CAAnimationGroup()
            g.animations = [scale, spin, drift, op]
            g.duration = 0.5 * k
            g.beginTime = end + Double(i) * 0.04 * k
            g.fillMode = .backwards
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            star.add(g, forKey: "twinkle")
        }
    }

    // MARK: Fehler-Animationen

    /// Ein Buchstabe zum Zeigen – fett, in der Funkelfarbe, nur für einen Moment über dem echten Text
    static func ghost(_ ch: Character, over r: NSRect, color: NSColor) -> CATextLayer {
        let t = CATextLayer()
        let size = max(9, r.height * 0.8)
        t.string = NSAttributedString(string: String(ch), attributes: [.font: NSFont.systemFont(ofSize: size, weight: .heavy),
                                                                       .foregroundColor: color])
        t.alignmentMode = .center
        t.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        t.bounds = CGRect(x: 0, y: 0, width: max(r.width, size * 0.75) + 6, height: r.height + 2)
        t.position = CGPoint(x: r.midX, y: r.midY)
        t.shadowColor = (darkBackdrop ? NSColor.black : NSColor.white).cgColor
        t.shadowOpacity = 0.9
        t.shadowRadius = 1.5
        t.shadowOffset = .zero
        t.opacity = 0
        return t
    }

    /// Leuchtfeld unter einem Buchstaben
    private static func glow(_ r: NSRect, in root: CALayer, pal: Palette, from: CFTimeInterval, length: Double) {
        guard pal.glow > 0 else { return }
        let tint = pal.tint
        let box = CALayer()
        box.frame = r.insetBy(dx: -2, dy: -1)
        box.cornerRadius = min(4, box.frame.height / 4)
        box.backgroundColor = tint.withAlphaComponent(0.4 * pal.glow).cgColor
        box.opacity = 0
        root.addSublayer(box)
        let op = CAKeyframeAnimation(keyPath: "opacity")
        op.values = [0, 1, 1, 0]; op.keyTimes = [0, 0.15, 0.7, 1]
        op.duration = length; op.beginTime = from; op.fillMode = .backwards
        box.add(op, forKey: "glow")
    }

    static func group(_ anims: [CAAnimation], from: CFTimeInterval, length: Double) -> CAAnimationGroup {
        let g = CAAnimationGroup()
        g.animations = anims
        g.beginTime = from
        g.duration = length
        g.fillMode = .backwards
        return g
    }

    /// Gibt zurück, wann die Sternchen kommen sollen – nil, wenn die Lage der Buchstaben fehlt
    private static func buildEdit(_ edit: Edit, in root: CALayer, letters: [Letter], word: [Character], pal: Palette,
                                  start now: CFTimeInterval) -> CFTimeInterval? {
        let k = slow
        func rect(_ i: Int) -> NSRect? { letters.first { $0.index == i }?.rect }
        func ch(_ i: Int) -> Character? { i >= 0 && i < word.count ? word[i] : nil }
        let color = pal.ink

        switch edit {
        case let .swap(i):
            // Die zwei Buchstaben springen im Bogen übereinander und tauschen die Plätze
            guard let a = rect(i), let b = rect(i + 1), let ca = ch(i), let cb = ch(i + 1) else { return nil }
            let lift = max(10, a.height * 0.9)
            for (c, from, to, up) in [(ca, b, a, true), (cb, a, b, false)] {
                let g = ghost(c, over: to, color: color)
                root.addSublayer(g)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: from.midX, y: from.midY))
                path.addQuadCurve(to: CGPoint(x: to.midX, y: to.midY),
                                  control: CGPoint(x: (from.midX + to.midX) / 2, y: from.midY + (up ? lift : -lift)))
                let move = CAKeyframeAnimation(keyPath: "position")
                move.path = path
                move.duration = 0.45 * k
                move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                let op = CAKeyframeAnimation(keyPath: "opacity")
                op.values = [0, 1, 1, 0]; op.keyTimes = [0, 0.1, 0.65, 1]; op.duration = 0.75 * k
                let pop = CAKeyframeAnimation(keyPath: "transform.scale")
                pop.values = [1, 1, 1.3, 1]; pop.keyTimes = [0, 0.55, 0.65, 0.8]; pop.duration = 0.75 * k
                g.add(group([move, op, pop], from: now, length: 0.75 * k), forKey: "swap")
            }
            glow(a.union(b), in: root, pal: pal, from: now + 0.35 * k, length: 0.5 * k)
            return now + 0.45 * k

        case let .extra(p, c):
            // Der überflüssige Buchstabe zwängt sich aus der Lücke und purzelt nach unten weg
            let gapX: CGFloat
            let base: NSRect
            if let r = rect(p) { gapX = r.minX; base = r } else if let r = rect(p - 1) { gapX = r.maxX; base = r } else { return nil }
            let g = ghost(c, over: NSRect(x: gapX - base.width / 2, y: base.minY, width: base.width, height: base.height),
                          color: pal.wrong)
            root.addSublayer(g)
            let y0 = base.midY
            let fall = CAKeyframeAnimation(keyPath: "position.y")
            fall.values = [y0, y0, y0 + base.height * 0.35, y0 - base.height * 1.8]
            fall.keyTimes = [0, 0.12, 0.24, 1]
            fall.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeOut),
                                    CAMediaTimingFunction(name: .easeIn)]
            let drift = CABasicAnimation(keyPath: "position.x")
            drift.fromValue = gapX; drift.toValue = gapX + base.width * 0.9
            let spin = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            spin.values = [0, 0, -1.6]; spin.keyTimes = [0, 0.3, 1]
            let squeeze = CAKeyframeAnimation(keyPath: "transform.scale")
            squeeze.values = [0.2, 1.15, 1, 0.7]; squeeze.keyTimes = [0, 0.18, 0.3, 1]
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0, 1, 1, 0]; op.keyTimes = [0, 0.12, 0.6, 1]
            g.add(group([fall, drift, spin, squeeze, op], from: now, length: 0.8 * k), forKey: "extra")
            for i in [p - 1, p] { if let r = rect(i) { glow(r, in: root, pal: pal, from: now + 0.25 * k, length: 0.5 * k) } }
            return now + 0.3 * k

        case let .missing(p):
            // Der fehlende Buchstabe fällt von oben in die Lücke und federt nach
            guard let r = rect(p), let c = ch(p) else { return nil }
            let g = ghost(c, over: r, color: color)
            root.addSublayer(g)
            let y0 = r.midY, h = max(10, r.height)
            let drop = CAKeyframeAnimation(keyPath: "position.y")
            drop.values = [y0 + h * 1.4, y0, y0 + h * 0.25, y0, y0]
            drop.keyTimes = [0, 0.35, 0.47, 0.58, 1]
            drop.timingFunctions = [CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .easeOut),
                                    CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .linear)]
            let squash = CAKeyframeAnimation(keyPath: "transform.scale.y")
            squash.values = [1.1, 1.1, 0.75, 1.05, 1]; squash.keyTimes = [0, 0.33, 0.38, 0.5, 0.6]
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0, 1, 1, 0]; op.keyTimes = [0, 0.1, 0.7, 1]
            g.add(group([drop, squash, op], from: now, length: 0.8 * k), forKey: "missing")
            glow(r, in: root, pal: pal, from: now + 0.25 * k, length: 0.55 * k)
            return now + 0.35 * k

        case let .replace(p, old):
            // Der falsche Buchstabe dreht sich wie eine Karte um – auf der Rückseite steht der richtige
            guard let r = rect(p), let c = ch(p) else { return nil }
            let front = ghost(old, over: r, color: pal.wrong)
            let back = ghost(c, over: r, color: color)
            root.addSublayer(front); root.addSublayer(back)
            let half = 0.16 * k
            let shut = CAKeyframeAnimation(keyPath: "transform.scale.x")
            shut.values = [1, 1, 0]; shut.keyTimes = [0, 0.5, 1]
            shut.timingFunction = CAMediaTimingFunction(name: .easeIn)
            let fo = CAKeyframeAnimation(keyPath: "opacity")
            fo.values = [0, 1, 1]; fo.keyTimes = [0, 0.2, 1]
            front.add(group([shut, fo], from: now, length: half * 2), forKey: "flip")
            let open = CAKeyframeAnimation(keyPath: "transform.scale.x")
            open.values = [0, 1.15, 1, 1]; open.keyTimes = [0, 0.3, 0.4, 1]
            let bo = CAKeyframeAnimation(keyPath: "opacity")
            bo.values = [1, 1, 0]; bo.keyTimes = [0, 0.6, 1]
            back.add(group([open, bo], from: now + half * 2, length: 0.55 * k), forKey: "flip")
            glow(r, in: root, pal: pal, from: now + half * 2, length: 0.5 * k)
            return now + half * 2 + 0.15 * k
        }
    }

    /// Schreibmaschine: Buchstabe für Buchstabe schlägt ein (von oben, mit kleinem Ruck), der Funke fährt
    /// wie der Wagen mit, am Ende macht es „Ding“ – ein paar Sternchen am letzten Buchstaben
    private static func buildTypewriter(in root: CALayer, letters: [Letter], word: [Character], pal: Palette, start now: CFTimeInterval) {
        let tint = pal.tint
        guard let last = letters.last else { return }
        let k = slow
        let step = typeStep(letters.count) * k
        for (i, l) in letters.enumerated() {
            guard l.index < word.count else { continue }
            strike(word[l.index], at: l.rect, in: root, pal: pal, start: now + Double(i) * step)
        }
        // Der Wagen: ein Funke knapp unter der Zeile, springt von Buchstabe zu Buchstabe
        let pen = CAShapeLayer()
        pen.path = starPath(4.5)
        pen.fillColor = NSColor.white.blended(withFraction: 0.3, of: tint)?.cgColor ?? tint.cgColor
        pen.shadowColor = tint.cgColor; pen.shadowOpacity = 1; pen.shadowRadius = 3; pen.shadowOffset = .zero
        pen.opacity = 0
        root.addSublayer(pen)
        let pts = letters.map { NSValue(point: NSPoint(x: $0.rect.maxX + 1, y: $0.rect.minY + 1)) }
        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = pts.count == 1 ? [pts[0], pts[0]] : pts
        move.calculationMode = .discrete                       // ruckweise wie ein Schreibmaschinenwagen
        let po = CAKeyframeAnimation(keyPath: "opacity")
        po.values = [0, 1, 1, 0]; po.keyTimes = [0, 0.05, 0.85, 1]
        pen.add(group([move, po], from: now, length: max(0.15 * k, step * Double(letters.count))), forKey: "carriage")
        // „Ding!“
        stars(in: root, around: last.rect.insetBy(dx: -4, dy: 0), tint: tint, at: now + step * Double(letters.count))
    }

    /// Ein Buchstabe schlägt ein wie ein Typenhebel: kommt von oben, Ruck, Abdruck verblasst
    static func strike(_ ch: Character, at r: NSRect, in root: CALayer, pal: Palette, start t0: CFTimeInterval) {
        let k = slow
        let tint = pal.tint
        let box = CALayer()
        box.frame = r.insetBy(dx: -1, dy: -1)
        box.cornerRadius = min(3, box.frame.height / 5)
        box.backgroundColor = tint.withAlphaComponent(0.28 * pal.glow).cgColor
        box.opacity = 0
        root.addSublayer(box)
        let bo = CAKeyframeAnimation(keyPath: "opacity")
        bo.values = [0, 1, 0]; bo.keyTimes = [0, 0.15, 1]
        box.add(group([bo], from: t0, length: 0.5 * k), forKey: "ink")
        let g = ghost(ch, over: r, color: pal.ink)
        root.addSublayer(g)
        let y0 = r.midY, h = max(8, r.height)
        let fall = CAKeyframeAnimation(keyPath: "position.y")
        fall.values = [y0 + h * 0.55, y0 - h * 0.08, y0, y0]
        fall.keyTimes = [0, 0.14, 0.24, 1]
        fall.timingFunctions = [CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .easeOut),
                                CAMediaTimingFunction(name: .linear)]
        let hit = CAKeyframeAnimation(keyPath: "transform.scale")
        hit.values = [1.35, 0.92, 1, 1]; hit.keyTimes = [0, 0.14, 0.24, 1]
        let go = CAKeyframeAnimation(keyPath: "opacity")
        go.values = [0, 1, 1, 0]; go.keyTimes = [0, 0.08, 0.4, 1]
        g.add(group([fall, hit, go], from: t0, length: 0.55 * k), forKey: "strike")
    }

    /// Takt beim sichtbaren Tippen: höchstens 45 ms je Buchstabe, insgesamt höchstens 0,6 s
    static func liveStep(_ n: Int) -> Double { min(0.045, 0.6 / Double(max(n, 1))) * slow }

    /// Buchstaben gleichmäßig nach Schriftbreite auf einen Rahmen verteilen (wenn die App die Lage nicht verrät)
    static func spread(_ text: String, over rect: NSRect, strong: [Bool]) -> [Letter] {
        let font = NSFont.systemFont(ofSize: max(10, rect.height * 0.8))
        let total = max(1, (text as NSString).size(withAttributes: [.font: font]).width)
        var x: CGFloat = 0, out: [Letter] = []
        for (i, ch) in text.enumerated() {
            let w = (String(ch) as NSString).size(withAttributes: [.font: font]).width * rect.width / total
            if !ch.isWhitespace {
                out.append(Letter(rect: NSRect(x: rect.minX + x, y: rect.minY, width: w, height: rect.height),
                                  strong: i < strong.count ? strong[i] : true, index: i))
            }
            x += w
        }
        return out
    }

    /// Welche Buchstaben von `right` gegenüber `wrong` neu sind (gleicher Anfang und gleiches Ende bleiben schwach).
    /// Nur gelöscht (faltsch → falsch)? Dann leuchten die beiden Buchstaben an der Lücke.
    static func changed(from wrong: String, to right: String) -> [Bool] {
        let a = Array(wrong.lowercased()), b = Array(right.lowercased())
        var pre = 0
        while pre < a.count, pre < b.count, a[pre] == b[pre] { pre += 1 }
        var suf = 0
        while suf < a.count - pre, suf < b.count - pre, a[a.count - 1 - suf] == b[b.count - 1 - suf] { suf += 1 }
        var out = (0..<b.count).map { $0 >= pre && $0 < b.count - suf }
        if !out.contains(true), !b.isEmpty {
            if pre > 0 { out[pre - 1] = true }
            if pre < b.count { out[pre] = true }
        }
        return out
    }

    /// Test: den gerade sichtbaren Zustand der letzten Animation als Bild speichern (ohne Bildschirmaufnahme)
    private(set) var lastRoot: CALayer?
    private(set) var lastLocal: [Letter] = []
    func snapshot(to path: String, label: String) {
        guard let root = lastRoot, let pres = root.presentation(), let first = lastLocal.first else { return }
        let sc: CGFloat = 2, size = root.bounds.size
        guard let ctx = CGContext(data: nil, width: Int(size.width * sc), height: Int(size.height * sc), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: sc, y: sc)
        let dark = Sparkle.darkTest
        ctx.setFillColor((dark ? NSColor(white: 0.12, alpha: 1) : NSColor.white).cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
        (label as NSString).draw(at: NSPoint(x: first.rect.minX, y: first.rect.minY + 1),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: dark ? NSColor.white : NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        pres.render(in: ctx)
        if let img = ctx.makeImage() {
            try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    /// Vierzackiger Stern
    static func starPath(_ r: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let inner = r * 0.32
        for i in 0..<8 {
            let a = CGFloat(i) * .pi / 4 + .pi / 2
            let len = i % 2 == 0 ? r : inner
            let pt = CGPoint(x: cos(a) * len, y: sin(a) * len)
            i == 0 ? path.move(to: pt) : path.addLine(to: pt)
        }
        path.closeSubpath()
        return path
    }
}

/// Schreibmaschine beim echten Tippen eines Vorschlags: ein durchsichtiges Fenster rechts vom Cursor,
/// jeder Buchstabe schlägt ein, sobald er im Text steht; der Funke springt wie der Wagen mit, am Ende „Ding“.
final class LiveStrike {
    private let panel: NSPanel
    private let root: CALayer
    private let frame: NSRect
    private let pen = CAShapeLayer()
    private var last: NSRect?
    private let pal = Sparkle.palette(.add)
    private var tint: NSColor { pal.tint }
    private(set) var hits = 0

    init?(near caret: NSRect, width: CGFloat) {
        guard caret.height > 2, width > 0 else { return nil }
        let f = NSRect(x: caret.minX - 24, y: caret.minY - 24, width: width + 80, height: caret.height + 48)
        let p = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: f.size))
        v.wantsLayer = true
        p.contentView = v
        guard let r = v.layer else { return nil }
        panel = p; root = r; frame = f
        pen.path = Sparkle.starPath(4.5)
        pen.fillColor = NSColor.white.blended(withFraction: 0.3, of: tint)?.cgColor ?? tint.cgColor
        pen.shadowColor = tint.cgColor; pen.shadowOpacity = 1; pen.shadowRadius = 3; pen.shadowOffset = .zero
        pen.opacity = 0
        root.addSublayer(pen)
        p.orderFrontRegardless()
    }

    /// Ein Buchstabe steht jetzt im Text (Bildschirm-Rahmen)
    func hit(_ r: NSRect, _ ch: Character) {
        guard frame.insetBy(dx: 2, dy: 2).contains(NSPoint(x: r.midX, y: r.midY)) else { return }   // z. B. neue Zeile
        let l = r.offsetBy(dx: -frame.minX, dy: -frame.minY)
        Sparkle.strike(ch, at: l, in: root, pal: pal, start: CACurrentMediaTime())
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pen.position = CGPoint(x: l.maxX + 1, y: l.minY + 1)       // der Wagen ruckt weiter
        pen.opacity = 1
        CATransaction.commit()
        last = l
        hits += 1
    }

    /// Weg ohne „Ding“ (z. B. weil doch getippt wird und dafür eine eigene Animation läuft)
    func cancel() { panel.orderOut(nil) }

    func finish() {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.25 * Sparkle.slow)
        pen.opacity = 0
        CATransaction.commit()
        if let last { Sparkle.stars(in: root, around: last.insetBy(dx: -4, dy: 0), tint: tint, at: CACurrentMediaTime()) }   // „Ding!“
        let p = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9 * Sparkle.slow) { p.orderOut(nil) }
    }
}

/// Grauer Vorschlag direkt hinter dem Textcursor – klickt man nicht an, Tab übernimmt
final class SuggestionPanel {
    private var panel: NSPanel?
    private var label: NSTextField?

    func show(_ text: String, at caret: NSRect) {
        let size = max(11, min(22, caret.height * 0.78))
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let box = NSVisualEffectView()
            box.material = .popover
            box.state = .active
            box.wantsLayer = true
            box.layer?.cornerRadius = 6
            p.contentView = box
            let l = NSTextField(labelWithString: "")
            box.addSubview(l)
            label = l
            panel = p
            return p
        }()
        let str = NSMutableAttributedString(string: text.trimmingCharacters(in: .whitespaces),
                                            attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.secondaryLabelColor])
        str.append(NSAttributedString(string: "  " + AcceptKey.current.symbol, attributes: [.font: NSFont.systemFont(ofSize: size * 0.75, weight: .medium),
                                                                  .foregroundColor: NSColor.tertiaryLabelColor]))
        label?.attributedStringValue = str
        let ts = str.size()
        let w = ceil(ts.width) + 14, h = ceil(max(ts.height, caret.height)) + 4
        label?.frame = NSRect(x: 7, y: (h - ceil(ts.height)) / 2, width: ceil(ts.width) + 2, height: ceil(ts.height))
        var frame = NSRect(x: caret.maxX + 3, y: caret.midY - h / 2, width: w, height: h)
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(caret) }) {
            // Rechts kein Platz? Dann unter den Cursor
            if frame.maxX > screen.visibleFrame.maxX { frame.origin = NSPoint(x: caret.minX - w / 2, y: caret.minY - h - 4) }
            frame.origin.x = min(max(frame.minX, screen.visibleFrame.minX), screen.visibleFrame.maxX - w)
        }
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }
    var visible: Bool { panel?.isVisible ?? false }
}
