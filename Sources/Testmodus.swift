// Glubschi – Testbänke und Vorschau-Bilder (nur zum Entwickeln)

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

enum CompleteBench {
    /// GLUBSCHI_BENCH_SENTENCES=Datei (ein Satz pro Zeile) ersetzt die eingebauten Sätze und schneidet nach jedem Wort
    static let custom: [String]? = ProcessInfo.processInfo.environment["GLUBSCHI_BENCH_SENTENCES"]
        .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        .map { $0.split(separator: "\n").map(String.init).filter { !$0.isEmpty } }
    static var sentences: [String] { custom ?? builtIn }
    static let builtIn = [
        "Vielen Dank für deine schnelle Antwort.", "Ich wünsche dir ein schönes Wochenende.",
        "Mit freundlichen Grüßen aus Hamburg.", "Kannst du mir bitte kurz Bescheid geben?",
        "Ich melde mich morgen noch einmal bei dir.", "Leider kann ich heute nicht zum Termin kommen.",
        "Wir sehen uns dann am Montag im Büro.", "Hast du schon etwas von Peter gehört?",
        "Das klingt nach einer sehr guten Idee.", "Ich hoffe, es geht dir gut.",
        "Entschuldigung für die späte Antwort.", "Bitte gib mir Bescheid, wenn du fertig bist.",
        "Ich habe die Datei im Anhang beigefügt.", "Lass uns das am besten telefonisch besprechen.",
        "Ich bin gerade unterwegs und rufe dich später an.", "Herzlichen Glückwunsch zum Geburtstag!",
        "Für Rückfragen stehe ich gerne zur Verfügung.", "Ich freue mich schon auf unser Treffen.",
        "Danke, das ist sehr nett von dir.", "Wie war dein Urlaub in Italien?",
        "Der Zug hat leider zwanzig Minuten Verspätung.", "Kannst du heute Abend noch einkaufen gehen?",
        "Ich brauche noch etwas Zeit zum Nachdenken.", "Die Besprechung wurde auf nächste Woche verschoben.",
        "Viele Grüße und bis bald!",
    ]

    /// Schnittstellen: nach einem Wort in der Satzmitte (Wortgrenze) und mitten in einem späteren langen Wort
    static var cuts: [(ctx: String, rest: String)] {
        var out: [(String, String)] = []
        if custom != nil {
            for s in sentences {
                let words = s.split(separator: " ")
                for k in stride(from: 2, to: words.count, by: 1) {
                    let head = words[0..<k].joined(separator: " ") + " "
                    out.append((head, String(s.dropFirst(head.count))))
                }
            }
            return out
        }
        for s in sentences {
            let words = s.split(separator: " ")
            guard words.count >= 3 else { continue }
            let k = words.count / 2
            let head = words[0..<k].joined(separator: " ") + " "
            out.append((head, String(s.dropFirst(head.count))))
            if let j = (k..<words.count).first(where: { words[$0].filter(\.isLetter).count >= 6 }) {
                let pre = words[0..<j].joined(separator: " ") + (j > 0 ? " " : "")
                let ctx = pre + words[j].prefix(2)
                out.append((ctx, String(s.dropFirst(ctx.count))))
            }
        }
        return out
    }

    static func firstWord(_ t: String) -> String {
        String(t.prefix { !$0.isWhitespace && !",.!?".contains($0) }).lowercased()
    }

    @MainActor static func run() async {
        var results: [(sug: Completer.Suggestion?, rest: String, ctx: String)] = []
        var times: [Double] = [], firstTimes: [Double] = []
        for (ctx, rest) in cuts {
            let t0 = CACurrentMediaTime()
            var tFirst: Double?
            let sug = await Completer.suggestion(ctx, minConfidence: 0) { _ in if tFirst == nil { tFirst = CACurrentMediaTime() - t0 } }
            times.append(CACurrentMediaTime() - t0)
            firstTimes.append(tFirst ?? times.last!)
            results.append((sug, rest, ctx))
            let mark = sug.map { hit($0.text, rest) ? "✓" : "✗" } ?? "–"
            fputs(String(format: "%@ „%@⟨%@⟩“ echt: „%@“  Sicherheit %.2f  (%.2f s)\n", mark, ctx, sug?.text ?? "", rest,
                         sug?.confidence ?? 0, times.last!), stderr)
        }
        let sorted = times.sorted()
        let avg = times.reduce(0, +) / Double(max(1, times.count))
        let p90 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        let firstAvg = firstTimes.reduce(0, +) / Double(max(1, firstTimes.count))
        fputs(String(format: "\nErstes Wort sichtbar nach %.2f s im Schnitt · ganzer Vorschlag %.2f s, langsamste 10 %%: %.2f s\n", firstAvg, avg, p90), stderr)
        // Satzzeichen: Stimmt das vorgeschlagene genau (Wörter davor eingeschlossen)?
        let withPunct = results.filter { $0.sug?.text.last.map { Completer.sentenceEnd.contains($0) } ?? false }
        let punctRight = withPunct.filter {
            let a = $0.sug!.text.drop(while: { $0 == " " }), b = $0.rest.drop(while: { $0 == " " })
            return b.hasPrefix(a)
        }
        let placeRight = withPunct.filter {
            let a = $0.sug!.text.drop(while: { $0 == " " }).dropLast(), b = $0.rest.drop(while: { $0 == " " })
            return b.hasPrefix(a) && b.dropFirst(a.count).first.map { Completer.sentenceEnd.contains($0) } == true
        }
        let couldEnd = results.filter { r in
            guard let s = r.sug?.text.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return false }
            let b = r.rest.trimmingCharacters(in: .whitespaces)
            let base = s.last.map { Completer.sentenceEnd.contains($0) } == true ? String(s.dropLast()) : s
            return b.count == base.count + 1 && b.hasPrefix(base)      // Vorschlag reicht genau bis ans Satzende
        }
        fputs("Satzzeichen: \(withPunct.count) vorgeschlagen, an der richtigen Stelle \(placeRight.count), davon auch das richtige Zeichen \(punctRight.count); Stellen, an denen der Vorschlag genau bis zum Satzende reicht: \(couldEnd.count)\n", stderr)
        for th in [0.0, 0.1, 0.2, 0.3, 0.4, 0.5] {
            let shown = results.filter { ($0.sug?.confidence ?? -1) >= th }
            let good = shown.filter { hit($0.sug!.text, $0.rest) }
            fputs(String(format: "Schwelle %.1f: %2d Vorschläge (%3.0f %% der Stellen), davon richtig %2d = %3.0f %%\n",
                         th, shown.count, Double(shown.count) / Double(results.count) * 100, good.count,
                         shown.isEmpty ? 0 : Double(good.count) / Double(shown.count) * 100), stderr)
        }
    }

    static func hit(_ sug: String, _ rest: String) -> Bool {
        let a = sug.first == " " ? String(sug.dropFirst()) : sug
        let b = rest.first == " " ? String(rest.dropFirst()) : rest
        return firstWord(a) == firstWord(b) && !firstWord(a).isEmpty
    }
}

/// Sätze mit bekannten Fehlern (und fehlerfreie Sätze). Mehrere erwartete Fehler: jeder Treffer zählt.
enum SpellBench {
    struct Case { let category: String; let sentence: String; let expected: [(wrong: String, right: String)]; var control = false }
    static let categories = ["Tippfehler", "Großschreibung", "Verwechsler", "Grammatik", "Fehlerfrei"]

    static let cases: [Case] = {
        var c: [Case] = []
        func add(_ cat: String, _ s: String, _ e: [(String, String)] = []) { c.append(Case(category: cat, sentence: s, expected: e.map { (wrong: $0.0, right: $0.1) })) }
        // Tippfehler
        add("Tippfehler", "Das ist faltsch.", [("faltsch", "falsch")])
        add("Tippfehler", "Kannst du mir das bitte schiken?", [("schiken", "schicken")])
        add("Tippfehler", "Halo was lauft bei dier?", [("dier", "dir"), ("Halo", "Hallo"), ("lauft", "läuft")])
        add("Tippfehler", "Wir sehen uns morgn früh.", [("morgn", "morgen")])
        add("Tippfehler", "Ich habe das Packet abgeholt.", [("Packet", "Paket")])
        add("Tippfehler", "Das war eine gute Entscheidunng.", [("Entscheidunng", "Entscheidung")])
        add("Tippfehler", "Er ist ziemlich agressiv geworden.", [("agressiv", "aggressiv")])
        add("Tippfehler", "Das ist nähmlich wichtig.", [("nähmlich", "nämlich")])
        add("Tippfehler", "Bitte seperat verpacken.", [("seperat", "separat")])
        add("Tippfehler", "Ich hab dir eine Nachicht geschrieben.", [("Nachicht", "Nachricht")])
        add("Tippfehler", "Der Rythmus ist super.", [("Rythmus", "Rhythmus")])
        add("Tippfehler", "Das Wetter ist heute wunderschöhn.", [("wunderschöhn", "wunderschön")])
        add("Tippfehler", "Er hatt keine Lust.", [("hatt", "hat")])
        // Großschreibung
        add("Großschreibung", "ich komme gleich.", [("ich", "Ich")])
        add("Großschreibung", "Ich habe hunger.", [("hunger", "Hunger")])
        add("Großschreibung", "Wir gehen morgen ins kino.", [("kino", "Kino")])
        add("Großschreibung", "Das Auto ist in der werkstatt.", [("werkstatt", "Werkstatt")])
        add("Großschreibung", "Hast du heute zeit?", [("zeit", "Zeit")])
        add("Großschreibung", "Das ist eine gute Idee. leider habe ich keine Zeit.", [("leider", "Leider")])
        add("Großschreibung", "Ich Gehe jetzt nach Hause.", [("Gehe", "gehe")])
        add("Großschreibung", "Wir treffen uns beim essen.", [("essen", "Essen")])
        add("Großschreibung", "Ich bin gestern nach hause gegangen.", [("hause", "Hause")])
        // Verwechsler
        add("Verwechsler", "Ich glaube, das er recht hat.", [("das", "dass")])
        add("Verwechsler", "Ich freue mich auf dass Wochenende.", [("dass", "das")])
        add("Verwechsler", "Seid wann bist du da?", [("Seid", "Seit")])
        add("Verwechsler", "Ihr seit echt die Besten.", [("seit", "seid")])
        add("Verwechsler", "Das ist Standart bei uns.", [("Standart", "Standard")])
        add("Verwechsler", "Ich habe garnicht gewusst, dass es so ist.", [("garnicht", "gar nicht")])
        add("Verwechsler", "Das spiegelt sich in den Zahlen wieder.", [("wieder", "wider")])
        add("Verwechsler", "Ich weis es nicht.", [("weis", "weiß")])
        add("Verwechsler", "Wen du Zeit hast, ruf an.", [("Wen", "Wenn")])
        add("Verwechsler", "Das Ergebnis viel besser aus als gedacht.", [("viel", "fiel")])
        // Grammatik
        add("Grammatik", "Ich wiederholen es nochmal.", [("wiederholen", "wiederhole")])
        add("Grammatik", "Wir hat das schon erledigt.", [("hat", "haben")])
        add("Grammatik", "Das sind ein gutes Beispiel.", [("sind", "ist")])
        add("Grammatik", "Ich habe den Buch gelesen.", [("den", "das")])
        add("Grammatik", "Er gibt mir der Stift.", [("der", "den")])
        add("Grammatik", "Kannst du mir helfe?", [("helfe", "helfen")])
        // Fehlerfrei – hier darf nichts kommen
        for s in ["Wie geht es dir heute?", "Ich wiederhole es nochmal.", "Wir treffen uns morgen um acht.",
                  "Er hat sich das Bein gebrochen.", "Das Wetter ist heute wirklich schön.", "Am Montag habe ich Urlaub.",
                  "Ich glaube, dass er recht hat.", "Seit wann bist du da?", "Das spiegelt sich in den Zahlen wider.",
                  "Ich weiß es nicht.", "Wir sehen uns beim Essen.", "Hast du heute Zeit?", "Das ist eine gute Idee.",
                  "Ich habe den Film schon gesehen.", "Kannst du mir bitte das Salz geben?", "Mein iPhone ist leer.",
                  "Schick mir die PDF per Mail.", "Lass uns das auf GitHub hochladen.", "Ich bin gleich wieder da.",
                  "Das Feature ist echt cool.", "Ihr seid echt die Besten.", "Wenn du Zeit hast, ruf an."] {
            add("Fehlerfrei", s)
        }
        // Kontrollsätze: nicht zum Nachbessern benutzt – zeigen, wie gut es bei Unbekanntem ist
        let before = c.count
        add("Tippfehler", "Ich habe keine Ahnug.", [("Ahnug", "Ahnung")])
        add("Tippfehler", "Das Esen war leider kalt.", [("Esen", "Essen")])
        add("Tippfehler", "Wir fahren am Wochenende in den Urlub.", [("Urlub", "Urlaub")])
        add("Großschreibung", "Am abend gehen wir spazieren.", [("abend", "Abend")])
        add("Großschreibung", "Ich habe angst vor Spinnen.", [("angst", "Angst")])
        add("Großschreibung", "Wir sind gestern im park gewesen.", [("park", "Park")])
        add("Großschreibung", "Das macht mir spaß.", [("spaß", "Spaß")])
        add("Verwechsler", "Ich hoffe, das du kommst.", [("das", "dass")])
        add("Verwechsler", "Seid gestern regnet es.", [("Seid", "Seit")])
        add("Verwechsler", "Wen ich Zeit habe, komme ich.", [("Wen", "Wenn")])
        add("Verwechsler", "Der Preis viel um zehn Prozent.", [("viel", "fiel")])
        add("Grammatik", "Die Kinder spielt im Garten.", [("spielt", "spielen")])
        add("Grammatik", "Ich bin mit den Auto gefahren.", [("den", "dem")])
        for s in ["Am Abend gehen wir spazieren.", "Ich hoffe, dass du kommst.", "Seit gestern regnet es.",
                  "Der Preis fiel um zehn Prozent.", "Die Kinder spielen im Garten.", "Ich habe viel zu tun.",
                  "Das Essen war lecker.", "Er schreibt eine Mail an das Team."] {
            add("Fehlerfrei", s)
        }
        for i in before..<c.count { c[i].control = true }
        return c
    }()

    struct Result {
        var right = 0, wrongFix = 0, missed = 0, falseAlarm = 0, total = 0
        var controlRight = 0, controlTotal = 0, controlFalseAlarm = 0
        var perCategory: [String: (ok: Int, n: Int)] = [:]
        var seconds = 0.0
        var details: [String] = []
        /// Anteil der richtig behandelten Sätze (richtig erkannt bzw. richtig still)
        var accuracy: Double { total == 0 ? 0 : Double(right) / Double(total) }
        var summary: String {
            let cats = SpellBench.categories.compactMap { c -> String? in
                guard let v = perCategory[c] else { return nil }
                return "\(c) \(v.ok)/\(v.n)"
            }.joined(separator: " · ")
            let control = controlTotal == 0 ? "" : String(format: "\nKontrollsätze (unbekannt): %.0f %% (%d von %d), %d Fehlalarme",
                                                          Double(controlRight) / Double(controlTotal) * 100, controlRight, controlTotal, controlFalseAlarm)
            return String(format: "%.0f %% richtig (%d von %d) · %d Fehlalarme · %d falsche Korrekturen · %d verpasst\n",
                          accuracy * 100, right, total, falseAlarm, wrongFix, missed) + cats + control
        }
    }

    /// Alle Sätze prüfen, wie beim Tippen am Satzende. progress(erledigt, gesamt)
    @MainActor static func run(progress: ((Int, Int) -> Void)? = nil) async -> Result {
        var r = Result()
        let t0 = CACurrentMediaTime()
        for (i, c) in cases.enumerated() {
            let f = await Speller.check(sentence: c.sentence)
            r.total += 1
            var ok = false
            let note: String
            if c.expected.isEmpty {
                ok = f == nil
                if !ok { r.falseAlarm += 1 }
                note = f.map { "FEHLALARM „\($0.wrong)“ → „\($0.right)“ (\($0.source))" } ?? "still ✓"
            } else if let f {
                if c.expected.contains(where: { $0.wrong == f.wrong && $0.right == f.right }) {
                    ok = true; note = "✓ „\(f.wrong)“ → „\(f.right)“ (\(f.source))"
                } else if c.expected.contains(where: { $0.wrong == f.wrong }) {
                    r.wrongFix += 1; note = "falsche Korrektur „\(f.wrong)“ → „\(f.right)“ (\(f.source))"
                } else {
                    r.falseAlarm += 1; note = "falsche Stelle „\(f.wrong)“ → „\(f.right)“ (\(f.source))"
                }
            } else {
                r.missed += 1; note = "verpasst (erwartet „\(c.expected[0].wrong)“ → „\(c.expected[0].right)“)"
            }
            if ok { r.right += 1 }
            if c.control {
                r.controlTotal += 1
                if ok { r.controlRight += 1 }
                if c.expected.isEmpty && !ok { r.controlFalseAlarm += 1 }
            }
            var pc = r.perCategory[c.category] ?? (0, 0)
            pc.n += 1; if ok { pc.ok += 1 }
            r.perCategory[c.category] = pc
            r.details.append("[\(c.category)\(c.control ? ", Kontrolle" : "")] \(c.sentence) → \(note)")
            progress?(i + 1, cases.count)
        }
        r.seconds = CACurrentMediaTime() - t0
        return r
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable struct GlubschiTypo {
    @Guide(description: "true, wenn der Satz einen Rechtschreib- oder Grammatikfehler enthält")
    var hasError: Bool
    @Guide(description: "das falsche Wort genau so, wie es im Satz steht, sonst leer")
    var wrong: String
    @Guide(description: "die richtige Schreibweise dieses Wortes, sonst leer")
    var right: String
}

@available(macOS 26.0, *)
@Generable struct GlubschiJudge {
    @Guide(description: "true, wenn der Satz in Rechtschreibung und Grammatik fehlerfrei ist")
    var flawless: Bool
}

@available(macOS 26.0, *)
@Generable struct GlubschiWhich {
    @Guide(description: "das Wort, das in den Satz passt – genau eines der beiden angebotenen Wörter")
    var word: String
}

@available(macOS 26.0, *)
@Generable struct GlubschiPick {
    @Guide(description: "das gemeinte Wort, genau so geschrieben wie in der Liste")
    var word: String
}
#endif

/// Nur für Tests: Menüleisten-Augen in einer gespiegelten Ansicht (wie im Statusknopf) als Bild
final class FlippedBox: NSView { override var isFlipped: Bool { true } }
enum BarSnapshot {
    static func render(to path: String, style: EyeStyle) {
        Prefs.styleOverride = style
        defer { Prefs.styleOverride = nil }
        let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 88), styleMask: .borderless, backing: .buffered, defer: false)
        let box = FlippedBox(frame: NSRect(x: 0, y: 0, width: 200, height: 88))
        box.wantsLayer = true
        box.layer?.backgroundColor = CGColor(gray: 0.85, alpha: 1)
        win.contentView = box
        let brain = Brain()
        let eyes = EyesView(brain: brain, large: false)
        eyes.frame = NSRect(x: 50, y: 0, width: 100, height: 88)
        box.addSubview(eyes)
        win.orderFrontRegardless()
        for _ in 0..<60 { brain.tick(dt: 1.0 / 60, mouse: NSPoint(x: win.frame.midX, y: win.frame.minY - 300)); eyes.step(dt: 1.0 / 60); brain.endFrame() }
        eyes.flush()
        guard let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) else { return }
        box.cacheDisplay(in: box.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        fputs("Leiste: geometryFlipped=\(eyes.layer?.isGeometryFlipped ?? false)\n", stderr)
    }
}

enum Snapshot {
    static func render(to path: String) {
        let styles = EyeStyle.sorted
        let w: CGFloat = 200, h: CGFloat = 120, scale: CGFloat = 2
        defer { Prefs.styleOverride = nil }

        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: Int(w * CGFloat(styles.count) * scale), height: Int(h * 2 * scale),
                            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)

        for (col, style) in styles.enumerated() {
            Prefs.styleOverride = style
            for row in 0..<2 {
                let brain = Brain()
                let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: w, height: h),
                                   styleMask: .borderless, backing: .buffered, defer: false)
                let view = EyesView(brain: brain, large: true)
                win.contentView = view
                win.orderFrontRegardless()
                let mouse = NSPoint(x: win.frame.maxX + 150, y: win.frame.maxY + 90)
                let funShots = ProcessInfo.processInfo.environment["GLUBSCHI_SNAPSHOT_FUN"] != nil
                if funShots { if row == 0 { brain.showHearts(10) } else { brain.putOnShades(10) } }
                for _ in 0..<90 {
                    brain.tick(dt: 1.0 / 60, mouse: mouse)
                    if row == 1 && !funShots { brain.surprise(1) }
                    view.step(dt: 1.0 / 60)
                    brain.endFrame()
                }
                view.flush()
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(col) * w, y: CGFloat(1 - row) * h)
                ctx.setFillColor(row == 0 ? CGColor(gray: 0.16, alpha: 1) : CGColor(gray: 0.9, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                view.layer?.render(in: ctx)
                ctx.restoreGState()
                win.orderOut(nil)
            }
        }
        let image = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}

/// Prüft „still im Vollbild“ und „Ausblenden unter der Maus“ mit gespielter Maus (GLUBSCHI_QUIET_TEST=1).
/// Braucht keine Freigabe und bewegt die echte Maus nicht.
enum QuietTest {
    static func run() {
        var bad = 0
        func check(_ name: String, _ ok: Bool) { if !ok { bad += 1 }; fputs("\(ok ? "✓" : "✗") \(name)\n", stderr) }

        let s = CGRect(x: 0, y: 0, width: 1512, height: 982)
        func fit(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Fullscreen.Fit { Fullscreen.fit(CGRect(x: x, y: y, width: w, height: h), on: s) }
        check("ganzer Bildschirm → Vollbild", fit(0, 0, 1512, 982) == .whole)
        check("unter der Notch (Safari, gemessen) → nachfragen", fit(0, 33, 1512, 949) == .belowMenuBar)
        check("groß gezogen, Dock sichtbar → kein Vollbild", fit(0, 33, 1512, 913) == .no)
        check("halber Bildschirm → kein Vollbild", fit(0, 33, 756, 949) == .no)
        check("niedriges Fenster ganz unten → kein Vollbild", fit(0, 400, 1512, 582) == .no)

        let on = Prefs.shared.bubbleHoverHide
        fputs("Option „Ausblenden, wenn die Maus darüberfährt“: \(on ? "an" : "aus")\n", stderr)
        guard let screen = NSScreen.main else { exit(1) }
        let eyes = NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 60, height: 40)
        let anchor: () -> (NSRect, NSScreen)? = { (eyes, screen) }
        var mouse = NSPoint(x: screen.frame.minX + 5, y: screen.frame.minY + 5)
        Bubble.mouse = { mouse }
        let b = Bubble()
        var dismissed = 0
        b.onMouseDismiss = { dismissed += 1 }

        b.show("Hallo, ich bin ein Test", anchor: anchor); b.follow()
        guard let usual = b.frame else { check("Blase erscheint", false); exit(1) }
        check("Maus weit weg: Blase bleibt", dismissed == 0)
        let inside = NSPoint(x: usual.midX, y: usual.midY)
        mouse = inside; b.follow()
        check(on ? "Maus fährt darüber: im selben Bild weg" : "Option aus: Blase bleibt", on ? b.frame == nil && dismissed == 1 : b.frame != nil && dismissed == 0)

        b.hideNow(); dismissed = 0
        b.show("Hallo, ich bin ein Test", anchor: anchor); b.follow()
        if let f = b.frame {
            check(on ? "Maus liegt schon da: Blase geht woanders auf" : "Option aus: gewohnter Platz", on ? !f.contains(inside) : f == usual)
        } else { check("Blase erscheint trotz ruhender Maus", false) }

        // Nase: zeigt immer auf die Augen – egal, wo die Maus beim Aufgehen liegt
        let vis = screen.visibleFrame
        func eyesAt(_ x: CGFloat, _ y: CGFloat) -> NSRect { NSRect(x: x, y: y, width: 40, height: 24) }
        let places: [(String, NSRect)] = [
            ("Menüleiste Mitte", eyesAt(vis.midX, screen.frame.maxY - 28)), ("Menüleiste rechts", eyesAt(vis.maxX - 120, screen.frame.maxY - 28)),
            ("schwebend Mitte", eyesAt(vis.midX, vis.midY)), ("schwebend oben", eyesAt(vis.midX, vis.maxY - 26)), ("schwebend unten", eyesAt(vis.midX, vis.minY + 2))]
        for (name, e) in places {
            var wrong = 0, tested = 0
            for dx in stride(from: CGFloat(-260), through: 260, by: 20) {
                for dy in stride(from: CGFloat(-90), through: 90, by: 10) {
                    mouse = NSPoint(x: e.midX + dx, y: e.midY + dy)
                    b.show("Zu viel Glühwein? Nein, zu viel Drehen!", anchor: { (e, screen) })
                    tested += 1
                    guard let f = b.frame, abs(b.nose.x - e.midX) <= 2, b.nose.up == (f.midY < e.midY) else { wrong += 1; continue }
                }
            }
            check("Nase zeigt auf die Augen: \(name) (\(tested) Mauspositionen\(wrong > 0 ? ", \(wrong) falsch" : ""))", wrong == 0)
        }
        b.hideNow()

        // Kein Strich zwischen Nase und Blase: Am Übergang müssen alle Bildpunkte dieselbe Farbe haben
        for thought in [false, true] {
            for up in [true, false] {
                for look in [NSAppearance.Name.aqua, .darkAqua] {
                    let v = BubbleView()
                    v.text = "Zu viel Glühwein? Nein, zu viel Drehen!"; v.thought = thought; v.tailUp = up; v.tailX = 40
                    v.appearance = NSAppearance(named: look)
                    v.frame = NSRect(origin: .zero, size: BubbleView.size(for: v.text, thought: thought))
                    let name = "\(thought ? "Gedankenblase" : "Sprechblase"), Nase \(up ? "oben" : "unten"), \(look == .aqua ? "hell" : "dunkel")"
                    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { check(name, false); continue }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    if let dir = ProcessInfo.processInfo.environment["GLUBSCHI_QUIET_IMAGES"] {
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(thought ? "gedanke" : "sprech")-\(up ? "oben" : "unten")-\(look == .aqua ? "hell" : "dunkel").png"))
                    }
                    guard !thought else { continue }          // Gedankenkreise liegen frei, da gibt es keinen Übergang
                    let scale = CGFloat(rep.pixelsHigh) / v.bounds.height
                    let edge = BubbleView.margin + BubbleView.tail      // Übergang, gemessen von der Seite der Nase
                    let rows = Int((edge - 4) * scale)...Int((edge + 4) * scale)
                    let colors = rows.compactMap { rep.colorAt(x: Int(40 * scale), y: up ? $0 : rep.pixelsHigh - 1 - $0)?.usingColorSpace(.deviceRGB) }
                    let first = colors.first
                    let same = colors.count == rows.count && colors.allSatisfy { c in
                        guard let f = first else { return false }
                        return c.alphaComponent > 0.99 && abs(c.redComponent - f.redComponent) < 0.02 && abs(c.blueComponent - f.blueComponent) < 0.02
                    }
                    check("kein Strich an der Nase: \(name)", same)
                }
            }
        }

        check("ruhende Maus zählt nicht", !Bubble.touched(usual, by: inside, atShow: inside))
        check("bewegte Maus zählt", Bubble.touched(usual, by: inside, atShow: NSPoint(x: inside.x + 5, y: inside.y)))
        fputs(bad == 0 ? "alles ✓\n" : "\(bad) Fehler\n", stderr)
        exit(bad == 0 ? 0 : 1)
    }
}
