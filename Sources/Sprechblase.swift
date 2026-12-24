// Glubschi – Sprech- und Gedankenblase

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

final class BubbleView: NSView {
    var text = ""
    /// Gedankenblase: Wolke mit kleinen Kreisen statt Zipfel, Schrift kursiv
    var thought = false
    var tailUp = false
    var tailX: CGFloat = 40
    static var hud: Bool { Prefs.shared.style == .hud }
    static var font: NSFont {
        hud ? NSFont.monospacedSystemFont(ofSize: 12, weight: .medium) : NSFont.systemFont(ofSize: 13, weight: .semibold)
    }
    static let tail: CGFloat = 9, padX: CGFloat = 12, padY: CGFloat = 7, margin: CGFloat = 6

    static var thoughtFont: NSFont {
        hud ? font : NSFontManager.shared.convert(NSFont.systemFont(ofSize: 13, weight: .medium), toHaveTrait: .italicFontMask)
    }

    /// Unsichtbare Markierungen im Text: richtiges Wort (grün), falsches Wort (durchgestrichen)
    static let markRight = "\u{2}", markWrong = "\u{4}", markEnd = "\u{3}"
    /// Hinweis hinter Korrekturen – zeigt die gewählte Übernehmen-Taste
    static var tabHint: String { "  " + AcceptKey.current.symbol + " " + AcceptKey.current.name }

    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: markRight, with: "").replacingOccurrences(of: markWrong, with: "")
            .replacingOccurrences(of: markEnd, with: "")
    }

    static func attributed(_ text: String, thought: Bool) -> NSAttributedString {
        let base: NSColor = hud ? EyesView.cyan : .labelColor
        let f = thought ? thoughtFont : font
        let out = NSMutableAttributedString()
        var body = text, hint = ""
        if body.hasSuffix(tabHint) { body.removeLast(tabHint.count); hint = tabHint }
        var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: base]
        var piece = ""
        func flush() { if !piece.isEmpty { out.append(NSAttributedString(string: piece, attributes: attrs)); piece = "" } }
        for ch in body {
            switch String(ch) {
            case markRight:
                flush()
                attrs = [.font: NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask),
                         .foregroundColor: hud ? NSColor(srgbRed: 0.35, green: 1, blue: 0.55, alpha: 1) : NSColor.systemGreen]
            case markWrong:
                flush()
                attrs = [.font: f, .foregroundColor: base.withAlphaComponent(0.6),
                         .strikethroughStyle: NSUnderlineStyle.single.rawValue]
            case markEnd:
                flush()
                attrs = [.font: f, .foregroundColor: base]
            default:
                piece.append(ch)
            }
        }
        flush()
        if !hint.isEmpty {
            out.append(NSAttributedString(string: hint, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: base.withAlphaComponent(0.55),
                .baselineOffset: 1]))
        }
        return out
    }

    static func size(for text: String, thought: Bool = false) -> NSSize {
        let s = attributed(text, thought: thought).size()
        // Gedankenblase: mehr Platz für die Wolken-Buckel (oben/unten je 8) und die Gedankenkreise
        let extraX: CGFloat = thought ? 11 : 0, extraY: CGFloat = thought ? 18 : 0, extraTail: CGFloat = thought ? 8 : 0
        return NSSize(width: ceil(s.width) + (padX + extraX) * 2 + margin * 2,
                      height: ceil(s.height) + padY * 2 + tail + extraTail + extraY + margin * 2)
    }

    /// Blase und Nase als eine einzige Umrisslinie. Zwei übereinandergelegte Formen heben sich auf, wenn sie
    /// verschieden herum gezeichnet sind – das gab bei der Nase nach oben einen Strich zwischen Nase und Blase.
    static func outline(_ b: NSRect, tailX: CGFloat, tailUp: Bool, tail t: CGFloat) -> NSBezierPath {
        let r: CGFloat = 11, w: CGFloat = 7
        let x = min(max(tailX, b.minX + r + w), b.maxX - r - w)
        let p = NSBezierPath()
        p.move(to: CGPoint(x: b.minX + r, y: b.minY))
        if !tailUp {
            p.line(to: CGPoint(x: x - w, y: b.minY))
            p.line(to: CGPoint(x: x, y: b.minY - t))
            p.line(to: CGPoint(x: x + w, y: b.minY))
        }
        p.line(to: CGPoint(x: b.maxX - r, y: b.minY))
        p.appendArc(withCenter: CGPoint(x: b.maxX - r, y: b.minY + r), radius: r, startAngle: 270, endAngle: 0)
        p.line(to: CGPoint(x: b.maxX, y: b.maxY - r))
        p.appendArc(withCenter: CGPoint(x: b.maxX - r, y: b.maxY - r), radius: r, startAngle: 0, endAngle: 90)
        if tailUp {
            p.line(to: CGPoint(x: x + w, y: b.maxY))
            p.line(to: CGPoint(x: x, y: b.maxY + t))
            p.line(to: CGPoint(x: x - w, y: b.maxY))
        }
        p.line(to: CGPoint(x: b.minX + r, y: b.maxY))
        p.appendArc(withCenter: CGPoint(x: b.minX + r, y: b.maxY - r), radius: r, startAngle: 90, endAngle: 180)
        p.line(to: CGPoint(x: b.minX, y: b.minY + r))
        p.appendArc(withCenter: CGPoint(x: b.minX + r, y: b.minY + r), radius: r, startAngle: 180, endAngle: 270)
        p.close()
        return p
    }

    override func draw(_ dirtyRect: NSRect) {
        if thought { drawThought(); return }
        let m = BubbleView.margin, t = BubbleView.tail
        var body = bounds.insetBy(dx: m, dy: m)
        if tailUp { body.size.height -= t } else { body.origin.y += t; body.size.height -= t }

        let path = BubbleView.outline(body, tailX: tailX, tailUp: tailUp, tail: t)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowColor = BubbleView.hud ? EyesView.cyan.withAlphaComponent(0.6) : NSColor.black.withAlphaComponent(0.3)
        shadow.set()
        (BubbleView.hud ? EyesView.hudDark.withAlphaComponent(0.92) : NSColor.windowBackgroundColor).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        if BubbleView.hud {
            EyesView.cyan.withAlphaComponent(0.8).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        let a = BubbleView.attributed(text, thought: false)
        let s = a.size()
        a.draw(at: CGPoint(x: body.midX - s.width / 2, y: body.midY - s.height / 2))
    }
}

extension BubbleView {
    /// Wolkige Blase mit zwei kleinen Gedankenkreisen in Richtung der Augen
    func drawThought() {
        let m = BubbleView.margin, t = BubbleView.tail + 8
        var body = bounds.insetBy(dx: m, dy: m)
        if tailUp { body.size.height -= t } else { body.origin.y += t; body.size.height -= t }
        body = body.insetBy(dx: 5, dy: 9)          // Platz für die Buckel und den Rand

        let path = NSBezierPath(roundedRect: body, xRadius: body.height / 2, yRadius: body.height / 2)
        // Wölkchen-Buckel oben und unten (im HUD-Stil eine glatte Kapsel)
        if !BubbleView.hud {
            let inner = body.width - body.height
            let bumps = max(2, Int(inner / 26) + 1)
            for i in 0..<bumps {
                let x = body.minX + body.height / 2 + inner * CGFloat(i) / CGFloat(bumps - 1)
                let r: CGFloat = i % 2 == 0 ? 9 : 7.5
                path.append(NSBezierPath(ovalIn: NSRect(x: x - r, y: body.maxY - r * 1.05, width: r * 2, height: r * 2)))
                let xb = min(x + 9, body.maxX - body.height / 2)
                path.append(NSBezierPath(ovalIn: NSRect(x: xb - r, y: body.minY - r * 0.95, width: r * 2, height: r * 2)))
            }
        }
        // Gedankenkreise: groß nahe der Blase, klein nahe den Augen
        let dir: CGFloat = tailUp ? 1 : -1
        let edge = (tailUp ? body.maxY : body.minY) + dir * 8
        let c1 = NSRect(x: tailX - 5, y: edge + dir * 7 - 5, width: 10, height: 10)
        let c2 = NSRect(x: tailX - 3 - 4, y: edge + dir * (t - 1) - 3, width: 6, height: 6)
        path.append(NSBezierPath(ovalIn: c1))
        path.append(NSBezierPath(ovalIn: c2))
        path.windingRule = .nonZero

        // Gut sichtbar: kräftiger Schatten, ein Rand rundherum (zuerst dick zeichnen, dann füllen –
        // so bleibt nur die Außenkante stehen) und eine Füllung, die sich vom Fenster abhebt
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill: NSColor = BubbleView.hud ? EyesView.hudDark.withAlphaComponent(0.95)
            : (dark ? NSColor(white: 0.27, alpha: 1) : NSColor(white: 1, alpha: 1))
        let rim: NSColor = BubbleView.hud ? EyesView.cyan.withAlphaComponent(0.85)
            : (dark ? NSColor(white: 1, alpha: 0.45) : NSColor(white: 0, alpha: 0.22))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = BubbleView.hud ? EyesView.cyan.withAlphaComponent(0.6) : NSColor.black.withAlphaComponent(0.45)
        shadow.set()
        rim.setStroke()
        path.lineWidth = 2.6
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
        fill.setFill()
        path.fill()

        let a = BubbleView.attributed(text, thought: true)
        let s = a.size()
        a.draw(at: CGPoint(x: body.midX - s.width / 2, y: body.midY - s.height / 2))
    }
}

final class Bubble {
    static let debug = ProcessInfo.processInfo.environment["GLUBSCHI_BUBBLE_TEST"] != nil
    private let panel: NSPanel
    private let view = BubbleView()
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view
    }

    private var anchor: (() -> (NSRect, NSScreen)?)?
    private var size = NSSize.zero

    /// Zeigt den Text neben dem Anker (Bildschirmkoordinaten) – darüber, wenn Platz ist, sonst darunter.
    /// Der Anker wird laufend neu abgefragt, damit die Blase mit fliegenden Augen mitwandert.
    func show(_ text: String, thought: Bool = false, avoid: (() -> NSRect?)? = nil,
              anchor: @escaping () -> (NSRect, NSScreen)?) {
        guard let (rect, screen) = anchor() else { return }
        self.anchor = anchor
        self.avoid = avoid
        mouseAtShow = Bubble.mouse()
        size = BubbleView.size(for: text, thought: thought)
        view.text = text
        view.thought = thought
        view.needsDisplay = true
        place(near: rect, on: screen)

        hideWork?.cancel()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; self.panel.animator().alphaValue = 0 },
                                                 completionHandler: { [weak self] in
                                                     self?.panel.orderOut(nil)
                                                     self?.anchor = nil
                                                 })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (thought ? 3.2 : 2.4) + Double(text.count) * 0.06, execute: work)
    }

    /// Sofort ausblenden (z. B. beim Wechsel ins Vollbild)
    func hideNow() {
        hideWork?.cancel()
        panel.orderOut(nil)
        anchor = nil
    }

    /// Pro Frame aufrufen: Blase dem Anker nachführen – oder sofort weg, wenn die Maus darüberfährt.
    func follow() {
        guard panel.isVisible, let anchor, let (rect, screen) = anchor() else { return }
        place(near: rect, on: screen)
        let mouse = Bubble.mouse()
        if Prefs.shared.bubbleHoverHide, Bubble.touched(panel.frame, by: mouse, atShow: mouseAtShow) {
            hideNow()
            onMouseDismiss?()
        }
    }

    /// Wo die Maus ist (im Test gespielt)
    static var mouse: () -> NSPoint = { NSEvent.mouseLocation }
    var frame: NSRect? { panel.isVisible ? panel.frame : nil }
    /// Für den Test: wohin die Nase zeigt (Bildschirm-x) und ob nach oben
    var nose: (x: CGFloat, up: Bool) { (panel.frame.minX + view.tailX, view.tailUp) }

    /// Von der Maus weggewischt
    var onMouseDismiss: (() -> Void)?
    /// Wo die Maus lag, als die Blase aufging
    private var mouseAtShow = NSPoint.zero

    /// Liegt die Maus auf der Blase? Eine Maus, die beim Tippen nur daliegt, zählt nicht – sonst wäre eine Korrektur
    /// weg, bevor man sie lesen kann. Sobald sie sich bewegt, zählt sie.
    static func touched(_ frame: NSRect, by mouse: NSPoint, atShow: NSPoint) -> Bool {
        frame.insetBy(dx: BubbleView.margin, dy: BubbleView.margin).contains(mouse) && hypot(mouse.x - atShow.x, mouse.y - atShow.y) > 2
    }

    /// Bereich, den die Blase nicht verdecken soll (die Zeile, in der gerade geschrieben wird)
    private var avoid: (() -> NSRect?)?

    private func place(near anchor: NSRect, on screen: NSScreen) {
        let vis = screen.visibleFrame
        let keepFree = avoid?()
        let m = BubbleView.margin
        func centeredX(_ x: CGFloat) -> CGFloat { min(max(x - size.width / 2, vis.minX + 4), vis.maxX - size.width - 4) }
        // Kandidaten in dieser Reihenfolge: über den Augen, darunter, rechts daneben, links daneben
        let above = NSRect(x: centeredX(anchor.midX), y: anchor.maxY - m, width: size.width, height: size.height)
        // Augen in der Menüleiste liegen knapp über dem nutzbaren Bereich – die Blase dann direkt unter der Menüleiste
        let below = NSRect(x: centeredX(anchor.midX), y: min(anchor.minY, vis.maxY) - size.height + m, width: size.width, height: size.height)
        let sideY = min(max(anchor.minY - 6, vis.minY + 4), vis.maxY - size.height)
        let right = NSRect(x: anchor.maxX - 2, y: sideY, width: size.width, height: size.height)
        let left = NSRect(x: anchor.minX - size.width + 2, y: sideY, width: size.width, height: size.height)
        // Nach rechts bzw. links gerückt, die Nase zeigt dabei weiter genau auf die Augen
        func shifted(_ r: NSRect, _ x: CGFloat) -> NSRect { NSRect(x: min(max(x, vis.minX + 4), vis.maxX - size.width - 4), y: r.minY, width: r.width, height: r.height) }
        let toRight = anchor.midX - 24, toLeft = anchor.midX - size.width + 24
        var options: [(NSRect, Bool, CGFloat?)] = [(above, false, nil), (below, true, nil),
                                                   (shifted(above, toRight), false, nil), (shifted(above, toLeft), false, nil),
                                                   (shifted(below, toRight), true, nil), (shifted(below, toLeft), true, nil)]
        // Daneben nur bei schwebenden Augen: Neben der Menüleiste ist kein Platz, die Blase rutschte darunter
        // und die Nase zeigte nach unten statt zu den Augen
        if anchor.midY < vis.maxY { options += [(right, false, 24), (left, false, size.width - 24)] }
        func fits(_ r: NSRect) -> Bool { vis.insetBy(dx: -1, dy: -1).contains(r.insetBy(dx: m, dy: m)) }
        func free(_ r: NSRect) -> Bool { !(keepFree?.intersects(r.insetBy(dx: m, dy: m)) ?? false) }
        // Am liebsten gar nicht erst dort aufgehen, wo die Maus gerade liegt
        func offMouse(_ r: NSRect) -> Bool { !Prefs.shared.bubbleHoverHide || !r.contains(mouseAtShow) }
        // (nur über oder unter den Augen – wegen der Maus nie daneben, dort zeigt die Nase nicht zu den Augen)
        let pick = options.prefix(6).first { fits($0.0) && free($0.0) && offMouse($0.0) }
            ?? options.first { fits($0.0) && free($0.0) }
            ?? options.first { fits($0.0) }
            ?? options[anchor.maxY + size.height <= vis.maxY ? 0 : 1]
        let (frameRect, tailUp, fixedTail) = pick
        let tailX = (fixedTail ?? min(max(anchor.midX - frameRect.minX, 24), size.width - 24)).rounded()
        if Bubble.debug {
            let names = ["über", "unter", "über →", "über ←", "unter →", "unter ←", "rechts", "links"]
            let i = options.firstIndex { $0.0 == frameRect } ?? -1
            fputs(String(format: "Anker x %.0f–%.0f y %.0f–%.0f · Blase %@ bei x %.0f y %.0f %.0f×%.0f · Zipfel x %.0f · frei: %@\n",
                         anchor.minX, anchor.maxX, anchor.minY, anchor.maxY, i >= 0 ? names[i] : "?", frameRect.minX, frameRect.minY,
                         size.width, size.height, tailX, keepFree.map { NSStringFromRect($0) } ?? "–"), stderr)
        }
        if tailUp != view.tailUp || tailX != view.tailX {
            view.tailUp = tailUp
            view.tailX = tailX
            view.needsDisplay = true
        }
        let frame = NSRect(x: frameRect.minX.rounded(), y: frameRect.minY.rounded(), width: size.width, height: size.height)
        if frame != panel.frame {
            if Chase.test, let k = keepFree {
                fputs(String(format: "  Blase bei (%.0f,%.0f) %.0f×%.0f · Zeile y %.0f–%.0f · %@\n", frame.minX, frame.minY, frame.width, frame.height, k.minY, k.maxY,
                             k.intersects(frame.insetBy(dx: m, dy: m)) ? "VERDECKT ✗" : "frei ✓"), stderr)
            }
            panel.setFrame(frame, display: true)
        }
    }
}
