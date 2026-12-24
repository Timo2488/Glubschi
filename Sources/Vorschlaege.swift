// Glubschi – Wortvorschläge: Anfrage ans Modell und Zusammenbau der Vorschläge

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

enum Completer {
    /// Text vor dem Cursor aufteilen: alles davor und das angefangene Wort (nur Buchstaben)
    static func split(_ ctx: String) -> (head: String, partial: String) {
        let partial = String(ctx.reversed().prefix { $0.isLetter || $0 == "-" }.reversed())
        return (String(ctx.dropLast(partial.count)), partial)
    }

    /// Höchstens n Wörter behalten, Satzende-Zeichen am Schluss weglassen
    static func trim(_ t: String, words n: Int) -> String {
        var out = "", count = 0, inWord = false
        for c in t {
            if c == "\n" || ".!?".contains(c) { break }
            if c.isWhitespace { if inWord { count += 1; inWord = false; if count >= n { break } } }
            else { inWord = true }
            out.append(c)
        }
        return String(out.reversed().drop(while: { $0.isWhitespace || $0 == "," }).reversed())
    }

    struct Suggestion { let text: String; let confidence: Double }
    static let sentenceEnd: Set<Character> = [".", "!", "?"]
    /// Ab dieser Sicherheit kommt ein Satzzeichen am Ende mit – nil: aus.
    /// Tests: GLUBSCHI_PUNCT=0/1 schaltet, GLUBSCHI_PUNCT_MIN=0.7 setzt die Schwelle.
    static var punctuationMin: Double? {
        let env = ProcessInfo.processInfo.environment
        let on = env["GLUBSCHI_PUNCT"].map { $0 != "0" } ?? Prefs.shared.suggestPunctuation
        return on ? (env["GLUBSCHI_PUNCT_MIN"].flatMap(Double.init) ?? 0.7) : nil
    }
    /// Nur für Tests: Stil an/aus erzwingen, ohne die Einstellung anzufassen
    static var styleOverride: Bool?
    static var useStyle: Bool { styleOverride ?? Prefs.shared.learnStyle }

    /// Fortsetzung zum Einfügen hinter dem Cursor (z. B. „ns schönes“ hinter „Ich wünsche dir ei“) – oder nil
    static func suggest(_ ctx: String, words n: Int = 2) async -> String? {
        await suggestion(ctx, words: n, minConfidence: Prefs.shared.completeConfidence)?.text
    }

    static func suggestion(_ ctx: String, words n: Int = 2, minConfidence: Double = 0,
                           onUpdate: (@MainActor (Suggestion) -> Void)? = nil) async -> Suggestion? {
        let (head, partial) = split(ctx)
        if useStyle, let mem = StyleMemory.shared.suggest(ctx, words: n) {
            // Aus deinem Wortgedächtnis: sofort, ohne Modell
            let s = Suggestion(text: mem, confidence: 1)
            if let onUpdate { await onUpdate(s) }
            return s
        }
        if let base = CompletionServer.shared.url ?? LocalLLM.url {
            let examples = useStyle ? StyleMemory.shared.examples(for: ctx) : ""
            guard let r = await local(base: base, head: head, partial: partial, words: n, minConfidence: minConfidence,
                                      examples: examples, onUpdate: onUpdate), r.confidence >= minConfidence else { return nil }
            return r
        }
        guard let t = await apple(ctx, partial: partial, words: n) else { return nil }
        return Suggestion(text: t, confidence: 1)
    }

    /// Lokales Modell: reine Textfortsetzung, Wort für Wort gestreamt. Ein angefangenes Wort wird per Grammatik
    /// vorgegeben, damit das Modell es zu Ende schreibt statt neu anzufangen. Sobald das erste Wort fertig ist,
    /// geht es per onUpdate raus – weitere Wörter folgen, solange das Modell bei jedem sicher genug ist.
    static func local(base: URL, head: String, partial: String, words n: Int, minConfidence: Double = 0, examples: String = "",
                      onUpdate: (@MainActor (Suggestion) -> Void)? = nil) async -> Suggestion? {
        // Ist das angefangene Wort schon ein ganzes Wort („freundlichen“), nur das nächste Wort vorschlagen
        let wordDone = partial.count >= 3 && Speller.isValidDE(partial)
        let trimmedHead = wordDone ? head + partial : String(head.reversed().drop(while: { $0 == " " }).reversed())
        let lead = wordDone ? " " : (head.last == " " ? " " : "") + partial
        guard !trimmedHead.isEmpty else { return nil }
        var req = URLRequest(url: base.appendingPathComponent("completion"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 10
        // Eigene Beispielsätze stehen wie vorher Geschriebenes davor – so schreibt das Modell eher wie du
        // Mit Satzzeichen: Die Grammatik erlaubt am Ende genau eins von . ! ? – danach ist Schluss.
        // Nach einem fertigen Wort darf es auch direkt kommen („Wie geht es dir“ → „?“).
        let punctMin = lead.isEmpty ? nil : punctuationMin
        var body: [String: Any] = ["prompt": examples + trimmedHead, "n_predict": 16, "temperature": 0, "stream": true,
                                   "cache_prompt": true, "n_probs": punctMin != nil ? 5 : 1,
                                   "stop": punctMin != nil ? ["\n"] : ["\n", ".", "!", "?"]]
        if punctMin != nil, wordDone {
            body["grammar"] = "root ::= [.!?] | \" \" [^\\n.!?]* [.!?]?"
        } else if !lead.isEmpty {
            body["grammar"] = "root ::= \"\(lead)\" [^\\n.!?]*" + (punctMin != nil ? " [.!?]?" : "")
        }
        if base == CompletionServer.shared.url, CompletionServer.shared.hasAdapter {
            body["lora"] = [["id": 0, "scale": StyleTraining.strength]]
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (bytes, _) = try? await URLSession.shared.bytes(for: req) else { return nil }

        var content = "", probs: [(String, Double)] = []
        var ends: [Double?] = []        // je Token: Wahrscheinlichkeit für . ! ? zusammen (aus den Alternativen)
        var endChar: [Character?] = []  // je Token: welches Satzzeichen es sein soll
        var best: Suggestion?
        func evaluate(final: Bool) -> (Suggestion?, done: Bool) {
            let r = assemble(content: content, probs: probs, lead: lead, partial: partial, head: head, wordDone: wordDone, words: n,
                             final: final, punctMin: punctMin, ends: ends, endChar: endChar)
            return r
        }
        do {
            for try await line in bytes.lines {
                guard line.hasPrefix("data: "), let j = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any] else { continue }
                if let c = j["content"] as? String { content += c }
                for p in (j["completion_probabilities"] as? [[String: Any]]) ?? [] {
                    if let t = p["token"] as? String, let lp = p["logprob"] as? Double {
                        probs.append((t, lp))
                        // Alternativen an dieser Stelle: Wie sicher endet hier der Satz, und womit?
                        var pe: [Character: Double] = [:]
                        for a in (p["top_logprobs"] as? [[String: Any]]) ?? [] {
                            guard let at = a["token"] as? String, let alp = a["logprob"] as? Double else { continue }
                            let core = at.trimmingCharacters(in: .whitespaces)
                            if core.count == 1, let c = core.first, sentenceEnd.contains(c), at.first != " " { pe[c, default: 0] += exp(alp) }
                        }
                        let total = pe.values.reduce(0, +)
                        ends.append(pe.isEmpty ? nil : total)
                        // „!“ nur, wenn das Modell sich da sehr sicher ist – sonst schreibt es gern „Danke!“ statt „Danke.“
                        let q = pe["?"] ?? 0, ex = pe["!"] ?? 0
                        endChar.append(pe.isEmpty ? nil : q >= total * 0.5 ? "?" : ex >= total * 0.85 ? "!" : ".")
                    }
                }
                let final = (j["stop"] as? Bool) == true
                let (sug, done) = evaluate(final: final)
                if let sug {
                    if sug.confidence < minConfidence { return nil }
                    if sug.text != best?.text { best = sug; if let onUpdate { await onUpdate(sug) } }
                }
                if done || final { break }
            }
        } catch { }
        return best
    }

    /// Fertige Wörter aus dem bisher Erzeugten. done = es lohnt nicht, weiter zu warten.
    static func assemble(content raw: String, probs: [(String, Double)], lead: String, partial: String, head: String,
                         wordDone: Bool, words n: Int, final: Bool, punctMin: Double? = nil,
                         ends: [Double?] = [], endChar: [Character?] = []) -> (Suggestion?, done: Bool) {
        var content = raw
        // Satzende-Sicherheit und Zeichen am Token i (aus den Alternativen, sonst das Token selbst)
        func endAt(_ i: Int, _ tok: String, _ lp: Double) -> (Double, Character) {
            let own = tok.first { sentenceEnd.contains($0) } ?? "."
            guard i < ends.count, let e = ends[i], i < endChar.count, let c = endChar[i] else { return (exp(lp), own) }
            return (e, c)
        }
        // Nur ein Satzzeichen direkt hinter dem fertigen Wort („dir“ → „?“)
        if wordDone, let punctMin, let c = content.first, sentenceEnd.contains(c) {
            let (p, ch) = probs.first.map { endAt(0, $0.0, $0.1) } ?? (0, c)
            return (p >= punctMin ? Suggestion(text: String(ch), confidence: p) : nil, true)
        }
        // Vorgegebenen Anfang abschneiden
        if !lead.isEmpty {
            guard content.count >= lead.count else { return (nil, false) }
            guard content.hasPrefix(lead) else { return (nil, true) }
            content = String(content.dropFirst(lead.count))
        } else if head.last == " " {
            content = String(content.drop(while: { $0 == " " }))
        }
        if wordDone { content = " " + content }
        let text = trim(content, words: n + 1)
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return (nil, final) }
        // Sicherheit je Wort: kleinste Wahrscheinlichkeit der Token, die zu diesem Wort gehören.
        // Der vorgegebene Anfang zählt nicht; das erste Token bei angefangenem Wort ebenfalls nicht.
        var wordConf: [Double] = [], built = ""
        var punctConf: Double?                       // Sicherheit, dass der Satz hier endet
        var punctChar: Character = "."
        let skipFirst = !partial.isEmpty && !wordDone
        for (i, (tok, lp)) in probs.enumerated() {
            built += tok
            if !wordDone && !lead.isEmpty && built.count <= lead.count { continue }   // nur Vorgegebenes
            if tok.contains(where: { sentenceEnd.contains($0) }) {
                (punctConf, punctChar) = endAt(i, tok, lp)
                // Hängt am Satzzeichen noch ein Wortrest („ken?“), zählt er wie gewohnt zum Wort
                if !tok.drop(while: { $0 == " " }).hasPrefix(".") && !tok.drop(while: { $0 == " " }).hasPrefix("!")
                    && !tok.drop(while: { $0 == " " }).hasPrefix("?"), !wordConf.isEmpty {
                    wordConf[wordConf.count - 1] = min(wordConf[wordConf.count - 1], exp(lp))
                }
                break
            }
            if i == 0 && skipFirst { wordConf.append(1); continue }               // enthält Vorgegebenes
            if tok.first == " " || wordConf.isEmpty { wordConf.append(exp(lp)) }
            else { wordConf[wordConf.count - 1] = min(wordConf[wordConf.count - 1], exp(lp)) }
        }
        // Fertig ist ein Wort erst, wenn das nächste begonnen hat (oder das Modell aufgehört hat)
        // Steht schon ein Satzzeichen da, sind alle Wörter davor fertig
        let complete = final || punctConf != nil ? wordConf.count : max(0, wordConf.count - 1)
        guard complete >= 1 else { return (nil, false) }
        let firstWord = wordDone ? String(text.dropFirst().prefix { !$0.isWhitespace && $0 != "," })
                                 : partial + text.prefix { !$0.isWhitespace && $0 != "," }
        if !firstWord.isEmpty, !Speller.isValid(firstWord) { return (nil, true) }
        // Weitere Wörter nur, solange das Modell bei jedem einigermaßen sicher ist
        var keep = 1
        while keep < complete, keep < n, wordConf[keep] >= 0.35 { keep += 1 }
        let stopped = keep < complete || keep >= n          // unsicheres Wort oder genug Wörter
        var out = trim(text, words: keep)
        while out.last == "," || out.last == " " { out.removeLast() }
        guard !out.trimmingCharacters(in: .whitespaces).isEmpty else { return (nil, true) }
        // Satzzeichen anhängen: nur wenn der Vorschlag bis dorthin reicht, es direkt am Wort klebt
        // und das Modell sehr sicher ist
        if let punctMin, let pc = punctConf, pc >= punctMin, keep == wordConf.count,
           let i = content.firstIndex(where: { sentenceEnd.contains($0) }), i > content.startIndex,
           !content[content.index(before: i)].isWhitespace,
           trim(String(content[..<i]), words: n + 1) == text {
            return (Suggestion(text: out + String(punctChar), confidence: wordConf[0]), true)
        }
        return (Suggestion(text: out, confidence: wordConf[0]), stopped || final)
    }

    static func apple(_ ctx: String, partial: String, words n: Int) async -> String? {
        var cont: String?
        do {
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *), SpellAI.available {
                let session = LanguageModelSession(instructions: """
                    Du hilfst beim Schreiben auf Deutsch. Du bekommst den Anfang eines Textes und sagst voraus, \
                    wie er am wahrscheinlichsten weitergeht. Nur die nächsten ein bis drei Wörter, nichts erklären.
                    """)
                if let r = try? await session.respond(to: "Text: \(ctx)", generating: GlubschiNext.self,
                                                      options: GenerationOptions(samplingMode: .greedy)).content {
                    var w = r.words.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !partial.isEmpty {
                        // Muss mit dem angefangenen Wort beginnen – dann nur den Rest einfügen
                        guard w.lowercased().hasPrefix(partial.lowercased()) else { return nil }
                        w = String(w.dropFirst(partial.count))
                    } else if !(ctx.last?.isWhitespace ?? true) {
                        w = " " + w
                    }
                    cont = w
                }
            }
            #endif
        }
        guard var c = cont else { return nil }
        if partial.isEmpty, ctx.last?.isWhitespace == true { c = String(c.drop(while: \.isWhitespace)) }
        c = trim(c, words: n)
        guard !c.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        // Das vervollständigte Wort muss ein echtes Wort sein
        let firstWord = partial + c.prefix { !$0.isWhitespace && $0 != "," }
        if !firstWord.isEmpty, !Speller.isValid(firstWord) { return nil }
        return c
    }
}
