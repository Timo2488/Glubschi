// Glubschi – Rechtschreibung: macOS-Wörterbücher und feste Regeln, alles lokal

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

enum Speller {
    static let test = ProcessInfo.processInfo.environment["GLUBSCHI_SPELL_TEST"] != nil
    /// Höchstens ein Kommentar in dieser Zeit (Sekunden), damit es lustig bleibt
    static var minInterval: Double { test ? 0 : Prefs.shared.spellPause }

    /// Leertaste, Return, Tab oder Satzzeichen beenden ein Wort
    static func endsWord(_ e: NSEvent) -> Bool {
        if [49, 36, 76, 48].contains(e.keyCode) { return true }
        guard let c = e.characters, c.count == 1 else { return false }
        return ".,;:!?)".contains(c)
    }

    /// Das letzte vollständige Wort am Ende des Textes – oder nil, wenn es nicht nach einem normalen Wort aussieht
    static func lastWord(in text: String) -> String? {
        var chars = Array(text)
        while let c = chars.last, !c.isLetter { chars.removeLast() }   // Leerzeichen/Satzzeichen hinten weg
        var word: [Character] = []
        while let c = chars.last, c.isLetter { word.insert(c, at: 0); chars.removeLast() }
        if let before = chars.last, before.isNumber || "@/\\_#.-'’".contains(before) { return nil }   // Adressen, Pfade, Kürzel
        let w = String(word)
        guard (3...30).contains(w.count) else { return nil }
        if w == w.uppercased() { return nil }                                    // Abkürzungen (HTML, ABC)
        if w.dropFirst().contains(where: \.isUppercase) { return nil }           // iPhone, macOS, GitHub
        return w
    }

    private static let checker = NSSpellChecker.shared
    private static func wrong(_ w: String, _ lang: String) -> Bool {
        checker.checkSpelling(of: w, startingAt: 0, language: lang, wrap: false,
                              inSpellDocumentWithTag: 0, wordCount: nil).location != NSNotFound
    }
    private static var languages: (de: String?, en: String?) {
        let all = checker.availableLanguages
        return (all.first { $0.hasPrefix("de") }, all.first { $0.hasPrefix("en") })
    }

    /// Wort steht im deutschen Wörterbuch (Englisch zählt hier nicht)
    static func isValidDE(_ w: String) -> Bool {
        guard let de = languages.de else { return true }
        return !wrong(w, de)
    }

    /// Grundform eines Wortes im Satz (hat → haben, sind → sein)
    static func lemma(of w: String, in s: String) -> String? {
        guard let r = lastRange(of: w, in: s) else { return nil }
        let t = NLTagger(tagSchemes: [.lemma])
        t.string = s
        t.setLanguage(.german, range: s.startIndex..<s.endIndex)
        return t.tag(at: r.lowerBound, unit: .word, scheme: .lemma).0?.rawValue.lowercased()
    }

    /// Wort steht im deutschen (oder englischen) Wörterbuch
    static func isValid(_ w: String) -> Bool {
        let (de, en) = languages
        guard let de else { return true }
        return !wrong(w, de) || (en.map { !wrong(w, $0) } ?? false)
    }

    /// Richtige Schreibweise, wenn das Wort weder auf Deutsch noch auf Englisch bekannt ist
    static func correction(for w: String) -> String? { options(for: w).first }

    /// Alle Vorschläge des Wörterbuchs, beste zuerst – leer, wenn das Wort richtig ist
    static func options(for w: String) -> [String] {
        let (de, en) = languages
        guard let de else { return [] }
        guard wrong(w, de), en.map({ wrong(w, $0) }) ?? true else { return [] }
        let r = NSRange(location: 0, length: (w as NSString).length)
        var options: [String] = []
        if let c = checker.correction(forWordRange: r, in: w, language: de, inSpellDocumentWithTag: 0) { options.append(c) }
        options += checker.guesses(forWordRange: r, in: w, language: de, inSpellDocumentWithTag: 0) ?? []
        // Nur echte Korrekturen: reine Groß-/Kleinschreibungs-Änderungen sind meist falsch („wiederspiegeln“ → „Wiederspiegeln“)
        options = options.filter { $0.lowercased() != w.lowercased() && !$0.contains(" ") }
        guard !options.isEmpty else { return [] }
        // Schreibweise des Anfangsbuchstabens beibehalten, wenn es eine passende Variante gibt
        let lowerStart = w.first?.isLowercase == true
        var fix = options.first { ($0.first?.isLowercase == true) == lowerStart } ?? options[0]
        if lowerStart, fix.first?.isUppercase == true, !wrong(fix.prefix(1).lowercased() + fix.dropFirst(), de) {
            fix = fix.prefix(1).lowercased() + fix.dropFirst()
        }
        var seen = Set<String>()
        return ([fix] + options).filter { seen.insert($0).inserted }
    }

    /// Wort, das nach Tippfehler aussieht: klein geschrieben und weder im deutschen noch im englischen Wörterbuch
    /// (macOS-eigene „Gelernte Wörter“ zählen als richtig). Groß geschriebene Unbekannte sind meist Namen und bleiben erlaubt.
    /// Sätze mit so einem Wort lernt Glubschi nicht – automatisch „verbessern“ ginge zu oft schief (knufflig → knifflig).
    private static let shortOK: Set<String> = ["ok", "okay", "lol", "btw", "xd", "hey", "yes", "no", "jo", "ne", "nö", "hm", "hmm", "äh", "ähm", "ah", "oh", "uh", "na", "ja", "nee", "aww"]
    static func typoForLearning(in sentence: String) -> String? {
        guard languages.de != nil else { return nil }
        let ns = sentence as NSString
        let rx = try! NSRegularExpression(pattern: "(?<![\\p{L}.])\\p{L}{2,}(?![\\p{L}.])")
        for m in rx.matches(in: sentence, range: NSRange(location: 0, length: ns.length)) {
            let w = ns.substring(with: m.range)
            guard !w.dropFirst().contains(where: \.isUppercase) else { continue }
            if w.first?.isUppercase == true {
                // Groß geschrieben und unbekannt: Name – außer macOS kennt eine sichere Korrektur („Ziet“ → „Zeit“)
                if !isValid(w), let de = languages.de,
                   checker.correction(forWordRange: NSRange(location: 0, length: (w as NSString).length), in: w,
                                      language: de, inSpellDocumentWithTag: 0) != nil { return w }
                continue
            }
            // kurze Wörter nur gegen Deutsch prüfen – Englisch kennt „un“, „ih“ & Co.
            let ok = w.count <= 3 ? (isValidDE(w) || shortOK.contains(w)) : isValid(w)
            if !ok { return w }
        }
        return nil
    }

    /// Abkürzungen, deren Punkt kein Satzende ist
    static let abbreviations: Set<String> = ["z", "b", "bzw", "usw", "etc", "ca", "d", "h", "u", "a", "o", "ä", "v", "s", "nr",
                                             "evtl", "ggf", "inkl", "max", "min", "mind", "vgl", "dr", "prof", "hr", "fr", "str", "bspw", "zb", "dh", "uvm", "sog"]

    /// Der letzte Satz zum Lernen – Punkte hinter Abkürzungen („z. B.“, „bzw.“) zählen nicht als Satzende.
    /// nil, wenn der Text selbst auf einer Abkürzung endet (Satz noch nicht fertig).
    static func lastSentenceForLearning(in text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func isAbbrevDot(_ i: String.Index) -> Bool {
            guard t[i] == "." else { return false }
            var j = i, word = "", before: Character = " "
            while j > t.startIndex {
                j = t.index(before: j)
                if t[j].isLetter { word = String(t[j]) + word } else { before = t[j]; break }
            }
            // nur echte Abkürzungen: davor Leerzeichen, Satzanfang oder ein weiterer Abkürzungspunkt („d.h.“) – nicht „:D.“
            return (before.isWhitespace || before == "." || before == "(") && abbreviations.contains(word.lowercased())
        }
        guard let lastIdx = t.indices.last, !isAbbrevDot(lastIdx) else { return nil }
        var start = t.startIndex
        var i = t.index(before: t.endIndex)
        // Satzzeichen am Ende überspringen
        while i > t.startIndex, ".!?".contains(t[i]) { i = t.index(before: i) }
        while i > t.startIndex {
            let c = t[i]
            if c == "\n" || "!?".contains(c) || (c == "." && !isAbbrevDot(i)) { start = t.index(after: i); break }
            i = t.index(before: i)
        }
        return String(t[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Satzende: Punkt, Ausrufe-, Fragezeichen oder Return
    static func endsSentence(_ e: NSEvent) -> Bool {
        if [36, 76].contains(e.keyCode) { return true }
        guard let c = e.characters, c.count == 1 else { return false }
        return ".!?".contains(c)
    }

    /// Der letzte (gerade beendete oder angefangene) Satz am Ende des Textes
    static func lastSentence(in text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var end = ""
        while let c = t.last, ".!?".contains(c) { end = String(c) + end; t.removeLast() }
        if let i = t.lastIndex(where: { ".!?\n".contains($0) }) { t = String(t[t.index(after: i)...]) }
        return (t.trimmingCharacters(in: .whitespacesAndNewlines) + end)
    }

    /// Unterscheiden sich die Wörter nur in einer Beugungsendung (e, en, n, st, t, s, er, es, em)?
    static func isInflection(_ a: String, _ b: String) -> Bool {
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        let endings = ["", "e", "en", "n", "st", "t", "s", "er", "es", "em", "et"]
        for e1 in endings where short.hasSuffix(e1) {
            let stem = String(short.dropLast(e1.count))
            guard stem.count >= 3 else { continue }
            for e2 in endings where e2 != e1 && long == stem + e2 { return true }
        }
        return false
    }

    /// Wie viele Buchstaben man ändern muss (Levenshtein-Abstand)
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        guard !x.isEmpty else { return y.count }
        guard !y.isEmpty else { return x.count }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var prev = row[0]; row[0] = i
            for j in 1...y.count {
                let old = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (x[i - 1] == y[j - 1] ? 0 : 1))
                prev = old
            }
        }
        return row[y.count]
    }

    /// Ersetzt das erste ganze Vorkommen des Wortes im Satz
    static func replace(word w: String, with r: String, in s: String) -> String? {
        var searchFrom = s.startIndex
        while let range = s.range(of: w, range: searchFrom..<s.endIndex) {
            let beforeOK = range.lowerBound == s.startIndex || !s[s.index(before: range.lowerBound)].isLetter
            let afterOK = range.upperBound == s.endIndex || !s[range.upperBound].isLetter
            if beforeOK && afterOK { return s.replacingCharacters(in: range, with: r) }
            searchFrom = range.upperBound
        }
        return nil
    }

    /// Letztes ganzes Vorkommen des Wortes im Text
    static func lastRange(of w: String, in s: String) -> Range<String.Index>? {
        var searchEnd = s.endIndex
        while let range = s.range(of: w, options: .backwards, range: s.startIndex..<searchEnd) {
            let beforeOK = range.lowerBound == s.startIndex || !s[s.index(before: range.lowerBound)].isLetter
            let afterOK = range.upperBound == s.endIndex || !s[range.upperBound].isLetter
            if beforeOK && afterOK { return range }
            searchEnd = range.lowerBound
        }
        return nil
    }

    /// Kommt das Wort als ganzes Wort im Satz vor?
    static func contains(word w: String, in sentence: String) -> Bool {
        sentence.split(whereSeparator: { !$0.isLetter }).contains { $0 == w }
    }

    /// Testmodus: Sätze wie beim Tippen prüfen (Wörterbuch, dann KI), Ergebnis ausgeben, danach beenden
    static func runSentenceTest() {
        let sentences = ["Halo was lauft bei dier?", "Das ist faltsch.", "Ich habe garnicht gewusst, das es so ist.",
                         "Das ist Standart bei uns.", "Wie geht es dir heute?", "Ich wiederhole es nochmal.",
                         "Wir treffen uns morgen um acht.", "Er hat sich das Bein gebrochen.", "Ich weis es nicht.",
                         "Kannst du mir das bitte schiken?", "Das Wetter ist heute wirklich schön.", "Seid wann bist du da?"]
        fputs("Apple-KI: \(SpellAI.statusText)\n", stderr)
        Task { @MainActor in
            for s in sentences {
                let t0 = CACurrentMediaTime()
                let r = await check(sentence: s)
                fputs(String(format: "%4.2fs  %@  →  %@\n", CACurrentMediaTime() - t0, s as NSString,
                             (r.map { "„\($0.wrong)“ → „\($0.right)“ (\($0.source))" } ?? "kein Kommentar") as NSString), stderr)
            }
            exit(0)
        }
    }

    /// Ergebnis einer Prüfung
    struct Finding { let wrong: String; let right: String; let source: String }

    /// Prüft den Satz so, wie es beim Tippen passiert: erst jedes Wort im Wörterbuch (die KI wählt bei mehreren
    /// Vorschlägen den passenden), danach – wenn verfügbar – den ganzen Satz mit der KI.
    @MainActor static func check(sentence s: String, onlyLastWord: Bool = false) async -> Finding? {
        let words = s.split(whereSeparator: { !$0.isLetter }).map(String.init)
        let toCheck = onlyLastWord ? Array(words.suffix(1)) : words
        for w in toCheck {
            guard lastWord(in: w + " ") == w else { continue }
            let opts = options(for: w)
            guard !opts.isEmpty else { continue }
            // Klein geschriebenes Nomen („abend“): das regelt die Großschreibungs-Regel, nicht das Wörterbuch („Abende“)
            if !onlyLastWord, w.first?.isLowercase == true, isValidDE(Rules.cap(w)), let rf = Rules.check(sentence: s),
               rf.wrong == w { return rf }
            if SpellAI.enabled, opts.count > 1, let pick = await SpellAI.pick(word: w, in: s, from: Array(opts.prefix(10))) {
                return Finding(wrong: w, right: pick, source: "Wörterbuch + KI")
            }
            return Finding(wrong: w, right: opts[0], source: "Wörterbuch")
        }
        if !onlyLastWord, let f = Rules.check(sentence: s) { return f }
        if !onlyLastWord, SpellAI.enabled, let f = await SpellAI.confusables(in: s) { return f }
        if !onlyLastWord, SpellAI.enabled, words.count >= 3, let f = await SpellAI.check(sentence: s) { return f }
        return nil
    }

    /// Testmodus: Wortliste prüfen und Gedankenblasen als Bild speichern
    static func runTest(snapshot path: String?) {
        let words = ["faltsch", "Haus", "Fehler", "Feature", "iPhone", "Rechtschreibunk", "Standart", "seperat",
                     "nähmlich", "wiederspiegeln", "Lebenmittel", "agressiv", "Apfelkuchen", "GitHub", "Tschüss", "garnicht"]
        for w in words {
            let picked = lastWord(in: "Das ist \(w) ") ?? "—"
            fputs(String(format: "%-16@ → Wort: %-16@ → %@\n", w as NSString, picked as NSString,
                         (correction(for: w) ?? "ok") as NSString), stderr)
        }
        for t in ["www.faltsch.de ", "mail@faltsch ", "faltsch", "Das ist faltsch. ", "C3PO "] {
            fputs("Ausschnitt „\(t)“ → \(lastWord(in: t) ?? "nichts")\n", stderr)
        }
        guard let path else { return }
        let styles: [(EyeStyle, NSAppearance.Name)] = [(.classic, .darkAqua), (.classic, .aqua), (.cat, .darkAqua), (.hud, .darkAqua)]
        defer { Prefs.styleOverride = nil }
        var images: [NSBitmapImageRep] = []
        for (st, look) in styles {
            Prefs.styleOverride = st
            let text = Lines.spelling(wrong: "faltsch", right: "falsch") + BubbleView.tabHint
            let v = BubbleView(frame: NSRect(origin: .zero, size: BubbleView.size(for: text, thought: true)))
            v.thought = true; v.text = text; v.tailUp = false; v.tailX = 40
            v.appearance = NSAppearance(named: look)
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            NSAppearance(named: look)?.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
            images.append(rep)
        }
        let w = images.map(\.size.width).max() ?? 0, h = images.map(\.size.height).reduce(0, +)
        let out = NSImage(size: NSSize(width: w + 20, height: h + 40))
        out.lockFocus()
        NSColor(white: 0.18, alpha: 1).setFill(); NSRect(origin: .zero, size: out.size).fill()
        var y: CGFloat = 10
        for r in images { r.draw(in: NSRect(x: 10, y: y, width: r.size.width, height: r.size.height)); y += r.size.height + 10 }
        out.unlockFocus()
        if let tiff = out.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}

enum Rules {
    struct Token { let text: String; let range: Range<String.Index>; let tag: NLTag?; let atSentenceStart: Bool }

    /// Wörter des Satzes mit Wortart; atSentenceStart für das erste Wort jedes Satzes
    static func tokens(_ s: String) -> [Token] {
        let t = NLTagger(tagSchemes: [.lexicalClass, .nameType])
        t.string = s
        t.setLanguage(.german, range: s.startIndex..<s.endIndex)
        var out: [Token] = []
        var start = true
        var last = s.startIndex
        t.enumerateTags(in: s.startIndex..<s.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, r in
            if s[last..<r.lowerBound].contains(where: { ".!?\n".contains($0) }) { start = true }
            let name = t.tag(at: r.lowerBound, unit: .word, scheme: .nameType).0
            let isName = [NLTag.personalName, .placeName, .organizationName].contains(name)
            // Manchmal hängt der Satzpunkt am Wort („Idee.“) – abtrennen, danach beginnt ein neuer Satz
            var word = String(s[r]), wr = r
            var endsSentence = false
            while let c = word.last, ".!?".contains(c) { word.removeLast(); endsSentence = true }
            if endsSentence { wr = r.lowerBound..<s.index(r.lowerBound, offsetBy: word.count) }
            out.append(Token(text: word, range: wr, tag: isName ? .personalName : tag, atSentenceStart: start))
            start = endsSentence
            last = r.upperBound
            return true
        }
        return out
    }

    /// Wortart eines Wortes, wenn es im Satz durch eine andere Schreibweise ersetzt wird
    static func tag(of replacement: String, at r: Range<String.Index>, in s: String) -> NLTag? {
        let changed = s.replacingCharacters(in: r, with: replacement)
        let pos = changed.index(changed.startIndex, offsetBy: s.distance(from: s.startIndex, to: r.lowerBound))
        let t = NLTagger(tagSchemes: [.lexicalClass])
        t.string = changed
        t.setLanguage(.german, range: changed.startIndex..<changed.endIndex)
        return t.tag(at: pos, unit: .word, scheme: .lexicalClass).0
    }

    static let pronouns: Set<String> = ["ich", "du", "er", "sie", "es", "wir", "ihr", "man", "Sie"]
    static let articleLike: Set<String> = ["beim", "zum", "zur", "vom", "im", "ins", "der", "die", "das", "dem", "den", "des",
                                           "ein", "eine", "einen", "einem", "einer", "kein", "keine", "keinen", "mein", "meine",
                                           "dein", "deine"]
    static let sinceWords: Set<String> = ["wann", "dem", "gestern", "heute", "kurzem", "langem", "einer", "einem", "vielen",
                                          "Jahren", "Monaten", "Wochen", "Tagen", "Stunden", "Minuten", "Montag", "Dienstag",
                                          "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag", "damals"]
    static func cap(_ w: String) -> String { w.prefix(1).uppercased() + w.dropFirst() }
    static func low(_ w: String) -> String { w.prefix(1).lowercased() + w.dropFirst() }

    static func check(sentence s: String) -> Speller.Finding? {
        let tk = tokens(s)
        func f(_ w: String, _ r: String) -> Speller.Finding { Speller.Finding(wrong: w, right: r, source: "Regel") }
        for (i, t) in tk.enumerated() {
            let w = t.text
            let prev = i > 0 ? tk[i - 1].text : ""
            let next = i + 1 < tk.count ? tk[i + 1].text : ""
            let lw = w.lowercased()
            // Nur normale Wörter: keine Ziffern, kein „iPhone“/„GitHub“, keine Abkürzungen
            guard w.count >= 2, w.allSatisfy(\.isLetter), !w.dropFirst().contains(where: \.isUppercase) else { continue }

            // ---- Verwechsler (feste Muster)
            if lw == "garnicht" { return f(w, t.atSentenceStart ? "Gar nicht" : "gar nicht") }
            if lw == "standart" { return f(w, "Standard") }
            if lw == "seid", sinceWords.contains(next) || sinceWords.contains(cap(next)) { return f(w, w.first!.isUppercase ? "Seit" : "seit") }
            if lw == "seit", prev.lowercased() == "ihr" || (next.lowercased() == "ihr" && !sinceWords.contains(next)) { return f(w, w.first!.isUppercase ? "Seid" : "seid") }
            if lw == "wen", t.atSentenceStart, pronouns.contains(next.lowercased()) { return f(w, "Wenn") }
            if lw == "das", i > 0, s[tk[i - 1].range.upperBound..<t.range.lowerBound].contains(","),
               pronouns.contains(next.lowercased()) || next == "man" { return f(w, "dass") }
            if lw == "dass", tk.indices.contains(i + 1), tk[i + 1].tag == .noun, !s[tk[max(0, i - 1)].range.upperBound..<t.range.lowerBound].contains(","),
               !t.atSentenceStart { return f(w, "das") }
            if lw == "wieder", tk.contains(where: { $0.text.lowercased().hasPrefix("spiegel") }), i == tk.count - 1 { return f(w, "wider") }
            if w == "hause", ["nach", "zu", "von"].contains(prev.lowercased()) { return f(w, "Hause") }

            // ---- Großschreibung
            if t.atSentenceStart {
                // Satzanfang klein
                if w.first!.isLowercase, Speller.lastWord(in: w + " ") == w || lw == "ich" { return f(w, cap(w)) }
                continue
            }
            if w.first!.isLowercase, w.count >= 3, !articleLike.contains(lw) {
                // Nomen klein geschrieben: großgeschrieben wäre es ein Nomen, und klein gibt es das Wort
                // auf Deutsch nicht („hunger“, „kino“) oder davor steht ein Artikel („beim essen“)
                let lowInvalid = !Speller.isValidDE(w)
                if tag(of: cap(w), at: t.range, in: s) == .noun, Speller.isValidDE(cap(w)),
                   lowInvalid || articleLike.contains(prev.lowercased()) {
                    return f(w, cap(w))
                }
            }
            if w.first!.isUppercase, w.count >= 3, t.tag != .noun, t.tag != .personalName, !pronouns.contains(w),
               !["Ihr", "Ihre", "Ihnen", "Ihren", "Ihrem", "Ihrer", "Dein", "Deine", "Euch", "Euer"].contains(w),
               [NLTag.verb, .adverb, .adjective, .preposition, .conjunction].contains(t.tag),
               tag(of: low(w), at: t.range, in: s) != .noun, Speller.isValid(low(w)) {
                // Mitten im Satz großgeschrieben, aber kein Nomen („Ich Gehe“)
                return f(w, low(w))
            }
        }
        return nil
    }
}
