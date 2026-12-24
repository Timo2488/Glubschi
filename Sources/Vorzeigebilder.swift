// Glubschi – Bilder für README und GitHub, gezeichnet mit den echten Augen und Blasen der App
// Aufruf: ./bilder.sh (setzt GLUBSCHI_PRESS=ordner)

import AppKit
import ImageIO
import UniformTypeIdentifiers

enum PressImages {
    static let night = CGColor(srgbRed: 0.11, green: 0.09, blue: 0.25, alpha: 1)

    /// Ein Paar Augen an einer Stelle der Szene. Das Fenster liegt unsichtbar weit neben dem Bildschirm,
    /// aber genauso versetzt wie im Bild – so schauen die Pupillen wirklich zum gezeichneten Mauszeiger.
    private final class Pair {
        static let origin = NSPoint(x: -6000, y: -6000), size = NSSize(width: 200, height: 120)
        let style: EyeStyle, at: NSPoint, brain = Brain(), win: NSWindow, view: EyesView
        init(_ style: EyeStyle, center: NSPoint) {
            self.style = style
            at = NSPoint(x: center.x - Pair.size.width / 2, y: center.y - Pair.size.height / 2)
            Prefs.styleOverride = style
            win = NSWindow(contentRect: NSRect(origin: NSPoint(x: Pair.origin.x + at.x, y: Pair.origin.y + at.y), size: Pair.size),
                           styleMask: .borderless, backing: .buffered, defer: false)
            view = EyesView(brain: brain, large: true)
            win.contentView = view
            win.orderFrontRegardless()
            brain.anchor = CGPoint(x: win.frame.midX, y: win.frame.midY)
        }
        func step(_ mouse: NSPoint, _ dt: Double) {
            Prefs.styleOverride = style
            brain.tick(dt: dt, mouse: NSPoint(x: Pair.origin.x + mouse.x, y: Pair.origin.y + mouse.y))
            view.step(dt: dt)
            brain.endFrame()
        }
        func draw(in ctx: CGContext) {
            Prefs.styleOverride = style
            view.flush()
            ctx.saveGState()
            ctx.translateBy(x: at.x, y: at.y)
            view.layer?.render(in: ctx)
            ctx.restoreGState()
        }
    }

    private static func canvas(_ w: CGFloat, _ h: CGFloat, scale: CGFloat) -> CGContext {
        let c = CGContext(data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: scale, y: scale)
        c.setFillColor(night)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return c
    }

    private static func inside(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func text(_ s: String, center: NSPoint, size: CGFloat, weight: NSFont.Weight = .medium, color: NSColor = .white) {
        let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
        a.draw(at: NSPoint(x: center.x - a.size().width / 2, y: center.y - a.size().height / 2))
    }

    /// Echte Sprech- oder Gedankenblase, Nase bei `nose`
    private static func bubble(_ s: String, thought: Bool = false, nose: NSPoint, tailX: CGFloat = 40, in ctx: CGContext) {
        Prefs.styleOverride = .classic
        let v = BubbleView(frame: NSRect(origin: .zero, size: BubbleView.size(for: s, thought: thought)))
        v.text = s; v.thought = thought; v.tailX = tailX; v.tailUp = false
        v.appearance = NSAppearance(named: .aqua)
        ctx.saveGState()
        ctx.translateBy(x: nose.x - tailX, y: nose.y - BubbleView.margin)
        inside(ctx) { v.appearance?.performAsCurrentDrawingAppearance { v.draw(v.bounds) } }
        ctx.restoreGState()
    }

    private static func save(_ ctx: CGContext, _ path: String) {
        let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(d)
    }

    static func render(to dir: String) {
        defer { Prefs.styleOverride = nil }
        looks("\(dir)/looks.png")
        bubbles("\(dir)/sprechblasen.png")
        correction("\(dir)/korrektur.png")
        social("\(dir)/social-preview.png")
        header("\(dir)/header.gif")
    }

    /// App-Icon, 1024 × 1024: eigener Nachthimmel, Augen und Zeiger ganz aus Code (kein fremdes Bild)
    static func icon(_ path: String) {
        let n: CGFloat = 1024, tile = CGRect(x: 100, y: 100, width: 824, height: 824), space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
        func radial(_ c: CGPoint, _ r: CGFloat, _ stops: [(CGFloat, CGColor)], from: CGPoint? = nil) {
            let g = CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
            ctx.drawRadialGradient(g, startCenter: from ?? c, startRadius: 0, endCenter: c, endRadius: r, options: [])
        }
        let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0, 0, 0, 0.35))
        ctx.addPath(shape); ctx.setFillColor(night); ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape); ctx.clip()
        let sky = CGGradient(colorsSpace: space, colors: [rgb(0.36, 0.22, 0.80), rgb(0.20, 0.13, 0.50), rgb(0.09, 0.07, 0.24)] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: n / 2, y: tile.maxY), end: CGPoint(x: n / 2, y: tile.minY), options: [])
        radial(CGPoint(x: n / 2, y: 470), 520, [(0, rgb(0.62, 0.40, 1, 0.55)), (1, rgb(0.62, 0.40, 1, 0))])
        var seed: UInt64 = 11
        func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
        for _ in 0..<46 {
            let r = 2 + rnd() * 4
            ctx.setFillColor(rgb(1, 1, 1, 0.25 + rnd() * 0.5))
            ctx.fillEllipse(in: CGRect(x: tile.minX + rnd() * tile.width, y: tile.minY + rnd() * tile.height, width: r, height: r))
        }
        ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil))
        ctx.setStrokeColor(rgb(1, 1, 1, 0.16)); ctx.setLineWidth(6); ctx.strokePath()

        let look = CGPoint(x: 640, y: 830)     // dorthin schauen die Augen
        let R: CGFloat = 176
        for x in [n / 2 - 186, n / 2 + 186] {
            let c = CGPoint(x: x, y: 470), box = CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0.03, 0.01, 0.12, 0.7))
            ctx.setFillColor(rgb(0.80, 0.80, 0.88)); ctx.fillEllipse(in: box)
            ctx.restoreGState()
            ctx.saveGState(); ctx.addEllipse(in: box); ctx.clip()
            radial(c, R, [(0, rgb(1, 1, 1)), (0.72, rgb(0.96, 0.96, 0.99)), (0.9, rgb(0.84, 0.84, 0.92)), (1, rgb(0.66, 0.65, 0.78))], from: CGPoint(x: c.x - 40, y: c.y + 50))
            ctx.restoreGState()
            let d = hypot(look.x - c.x, look.y - c.y), pr: CGFloat = 78, far = R - pr - 22
            let p = CGPoint(x: c.x + (look.x - c.x) / d * far, y: c.y + (look.y - c.y) / d * far)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 14, color: rgb(0.05, 0.03, 0.15, 0.5))
            ctx.setFillColor(rgb(0.05, 0.05, 0.08)); ctx.fillEllipse(in: CGRect(x: p.x - pr, y: p.y - pr, width: 2 * pr, height: 2 * pr))
            ctx.restoreGState()
            ctx.saveGState(); ctx.addEllipse(in: CGRect(x: p.x - pr, y: p.y - pr, width: 2 * pr, height: 2 * pr)); ctx.clip()
            radial(p, pr, [(0, rgb(0.27, 0.26, 0.36)), (0.7, rgb(0.07, 0.07, 0.11)), (1, rgb(0.02, 0.02, 0.05))], from: CGPoint(x: p.x - 18, y: p.y + 24))
            ctx.restoreGState()
            ctx.setFillColor(rgb(1, 1, 1, 0.95)); ctx.fillEllipse(in: CGRect(x: p.x - 46, y: p.y + 14, width: 38, height: 38))
            // Spiegelung auf der Kuppel
            ctx.saveGState(); ctx.setLineCap(.round); ctx.setLineWidth(16); ctx.setStrokeColor(rgb(1, 1, 1, 0.9))
            ctx.addArc(center: c, radius: R - 24, startAngle: .pi * 0.72, endAngle: .pi * 0.92, clockwise: false); ctx.strokePath(); ctx.restoreGState()
        }

        // Mauszeiger, selbst gezeichnet
        let tip = CGPoint(x: 606, y: 846), k: CGFloat = 1.55
        let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, -92), (21, -73), (38, -110), (56, -102), (40, -66), (68, -64)]
        let arrow = CGMutablePath()
        arrow.addLines(between: pts.map { CGPoint(x: tip.x + $0.0 * k, y: tip.y + $0.1 * k) }); arrow.closeSubpath()
        ctx.setLineJoin(.round)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: rgb(0, 0, 0, 0.45))
        ctx.addPath(arrow); ctx.setStrokeColor(rgb(1, 1, 1)); ctx.setLineWidth(22); ctx.strokePath()
        ctx.restoreGState()
        ctx.addPath(arrow); ctx.setFillColor(rgb(0.07, 0.06, 0.12)); ctx.fillPath()
        ctx.restoreGState()
        save(ctx, path)
    }

    private static func looks(_ path: String) {
        let all = EyeStyle.sorted, cols = 5, cw: CGFloat = 200, ch: CGFloat = 165
        let rows = (all.count + cols - 1) / cols
        let w = cw * CGFloat(cols), h = ch * CGFloat(rows) + 20
        let ctx = canvas(w, h, scale: 2)
        for (i, s) in all.enumerated() {
            let row = i / cols, inRow = min(cols, all.count - row * cols)
            let x = (w - CGFloat(inRow) * cw) / 2 + (CGFloat(i % cols) + 0.5) * cw, y = h - 10 - (CGFloat(row) + 0.5) * ch
            let p = Pair(s, center: NSPoint(x: x, y: y + 14))
            for _ in 0..<90 { p.step(NSPoint(x: x + 260, y: y + 130), 1.0 / 60) }
            p.draw(in: ctx)
            inside(ctx) { text(s.title, center: NSPoint(x: x, y: y - 64), size: 15, color: NSColor(white: 1, alpha: 0.8)) }
            p.win.orderOut(nil)
        }
        save(ctx, path)
    }

    private static func bubbles(_ path: String) {
        let ctx = canvas(1000, 250, scale: 2)
        let scenes: [(EyeStyle, CGFloat, String)] = [(.classic, 170, "Hab dich! 😄"), (.grumpy, 500, "Morgen. Leider."), (.cat, 830, "Miau, miau!")]
        for (s, x, line) in scenes {
            let p = Pair(s, center: NSPoint(x: x, y: 85))
            for _ in 0..<90 { p.step(NSPoint(x: x + (x < 400 ? 200 : -160), y: 190), 1.0 / 60) }
            p.draw(in: ctx)
            ctx.saveGState(); ctx.translateBy(x: x, y: 150); ctx.scaleBy(x: 1.35, y: 1.35)
            bubble(line, nose: .zero, in: ctx)
            ctx.restoreGState()
            p.win.orderOut(nil)
        }
        save(ctx, path)
    }

    private static func correction(_ path: String) {
        let ctx = canvas(1000, 330, scale: 2)
        let f = NSFont.systemFont(ofSize: 26)
        func line(_ parts: [(String, NSColor)], y: CGFloat) -> [CGFloat] {
            var x: CGFloat = 330, starts: [CGFloat] = []
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: 300, y: y - 12, width: 640, height: 56), xRadius: 12, yRadius: 12).fill()
            for (s, c) in parts {
                starts.append(x)
                let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
                a.draw(at: NSPoint(x: x, y: y)); x += a.size().width
            }
            NSColor.controlAccentColor.setFill()
            NSRect(x: x + 1, y: y, width: 2, height: 32).fill()
            return starts
        }
        let ink = NSColor(white: 0.12, alpha: 1)
        inside(ctx) {
            _ = line([("Soll ich ", ink), ("dier", .systemRed), (" was mitbringen ", ink)], y: 130)
            text("Tab ⇥", center: NSPoint(x: 620, y: 90), size: 17, weight: .semibold, color: NSColor(white: 1, alpha: 0.75))
            _ = line([("Soll ich ", ink), ("dir", NSColor(srgbRed: 0.1, green: 0.6, blue: 0.25, alpha: 1)), (" was mitbringen ", ink)], y: 32)
        }
        let p = Pair(.classic, center: NSPoint(x: 160, y: 160))
        for _ in 0..<90 { p.step(NSPoint(x: 460, y: 140), 1.0 / 60) }
        p.draw(in: ctx)
        p.win.orderOut(nil)
        // Ein echter Spruch, nur nicht zu lang fürs Bild
        let lines = (0..<60).map { _ in Lines.spelling(wrong: "dier", right: "dir") }
        let say = (lines.filter { (24...44).contains(BubbleView.plain($0).count) }.first ?? lines[0]) + BubbleView.tabHint
        ctx.saveGState(); ctx.translateBy(x: 190, y: 215); ctx.scaleBy(x: 1.4, y: 1.4)
        bubble(say, thought: true, nose: .zero, in: ctx)
        ctx.restoreGState()
        save(ctx, path)
    }

    /// 1280 × 640 für GitHub → Settings → Social preview
    private static func social(_ path: String) {
        let ctx = canvas(640, 320, scale: 2)
        for (i, s) in [EyeStyle.cat, .classic, .astronaut].enumerated() {
            let p = Pair(s, center: NSPoint(x: 120 + CGFloat(i) * 200, y: 205))
            for _ in 0..<90 { p.step(NSPoint(x: 400, y: 300), 1.0 / 60) }
            p.draw(in: ctx)
            p.win.orderOut(nil)
        }
        inside(ctx) {
            text("Glubschi", center: NSPoint(x: 320, y: 98), size: 46, weight: .bold)
            text("Kulleraugen für die Menüleiste deines Macs", center: NSPoint(x: 320, y: 52), size: 18, color: NSColor(white: 1, alpha: 0.8))
        }
        save(ctx, path)
    }

    /// Kopf der README: Glubschi schaut dem Mauszeiger nach, wechselt den Look, die Buchstaben hüpfen (Endlosschleife)
    private static func header(_ path: String) {
        let w: CGFloat = 900, h: CGFloat = 300, scale: CGFloat = 4.0 / 3, fps = 25.0, seconds = 8.0, n = Int(fps * seconds)
        let eyes = NSPoint(x: 185, y: 125), zoom: CGFloat = 1.45
        let looks: [EyeStyle] = [.classic, .cat, .astronaut, .octopus]
        let pairs = looks.map { Pair($0, center: eyes) }
        func mouse(_ t: Double) -> NSPoint {
            let a = 2 * Double.pi * t / seconds
            return NSPoint(x: 605 + 235 * cos(a), y: 165 + 95 * sin(2 * a + 0.4))
        }
        // Schriftzug: jeder Buchstabe einzeln, damit er hüpfen kann
        let base = NSFont.systemFont(ofSize: 104, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 104) } ?? base
        let word = "Glubschi", attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: attrs).width }
        let left = 610 - width(word) / 2
        let letters = word.indices.map { i in (String(word[i]), left + width(String(word[..<i]))) }
        // Sterne: feste Plätze, jeder funkelt in seinem Takt (ganze Schwingungen, damit die Schleife schließt)
        var seed: UInt64 = 7
        func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
        let stars = (0..<34).map { _ in (x: rnd() * w, y: rnd() * h, r: 0.8 + rnd() * 1.2, k: Double(Int(1 + rnd() * 3)), p: Double(rnd()) * 6.28) }

        let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.gif.identifier as CFString, n, nil)!
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let arrow = NSCursor.arrow
        // Erst eine Runde ohne Bild, damit Anfang und Ende zusammenpassen
        for k in 0..<(2 * n) {
            let t = Double(k) / fps + 1   // Start mitten im ersten Look: Das erste Bild ist auch die stehende Vorschau
            // Die Augen werden vergrößert gezeichnet – der Zeiger rückt für sie entsprechend näher
            func seen(_ m: NSPoint) -> NSPoint { NSPoint(x: eyes.x + (m.x - eyes.x) / zoom, y: eyes.y + (m.y - eyes.y) / zoom) }
            for s in 0..<2 { for p in pairs { p.step(seen(mouse(t + Double(s) / fps / 2)), 1 / fps / 2) } }
            guard k >= n else { continue }
            autoreleasepool {
                let now = t.truncatingRemainder(dividingBy: seconds), m = mouse(t)
                let ctx = canvas(w, h, scale: scale)
                for s in stars {
                    ctx.setFillColor(CGColor(gray: 1, alpha: 0.12 + 0.4 * (0.5 + 0.5 * sin(2 * .pi * s.k * now / seconds + s.p))))
                    ctx.fillEllipse(in: CGRect(x: s.x - s.r, y: s.y - s.r, width: 2 * s.r, height: 2 * s.r))
                }
                // Look-Wechsel: kurz zusammenkneifen, mit neuem Look wieder auf
                let slot = seconds / Double(looks.count), into = now.truncatingRemainder(dividingBy: slot), blink = 0.16
                let squeeze = max(0.04, min(1, min(into, slot - into) / blink))
                ctx.saveGState()
                ctx.translateBy(x: eyes.x, y: eyes.y); ctx.scaleBy(x: zoom * (1 + 0.08 * (1 - squeeze)), y: zoom * squeeze); ctx.translateBy(x: -eyes.x, y: -eyes.y)
                pairs[Int(now / slot) % looks.count].draw(in: ctx)
                ctx.restoreGState()
                inside(ctx) {
                    for (s, x) in letters {
                        let near = exp(-pow(Double((x + width(s) / 2 - m.x) / 46), 2)) * exp(-pow(Double((m.y - 170) / 110), 2))
                        (s as NSString).draw(at: NSPoint(x: x, y: 100 + 22 * near), withAttributes: attrs)
                    }
                    text("Kulleraugen für die Menüleiste deines Macs", center: NSPoint(x: 610, y: 74), size: 20, color: NSColor(white: 1, alpha: 0.75))
                }
                // Ganz nah dran: „Hab dich!“
                let pop = min(1, max(0, (1.05 - abs(now - seconds / 2)) / 0.14))
                if pop > 0.05 {
                    ctx.saveGState()
                    ctx.translateBy(x: eyes.x, y: eyes.y + 92); ctx.scaleBy(x: 1.5 * pop, y: 1.5 * pop)
                    bubble(Lines.caught[0], nose: .zero, in: ctx)
                    ctx.restoreGState()
                }
                let size = NSSize(width: arrow.image.size.width * 1.8, height: arrow.image.size.height * 1.8)
                inside(ctx) {
                    arrow.image.draw(in: NSRect(x: m.x - arrow.hotSpot.x * 1.8, y: m.y - size.height + arrow.hotSpot.y * 1.8, width: size.width, height: size.height))
                }
                CGImageDestinationAddImage(d, ctx.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary)
                if let still = ProcessInfo.processInfo.environment["GLUBSCHI_PRESS_FRAMES"], (k - n) % 20 == 0 { save(ctx, "\(still)/\(String(format: "%03d", k - n)).png") }
            }
        }
        CGImageDestinationFinalize(d)
        pairs.forEach { $0.win.orderOut(nil) }
    }
}
