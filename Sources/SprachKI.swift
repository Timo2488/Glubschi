// Glubschi – Sätze verstehen mit Apples Sprachmodell oder einem lokalen Modell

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

/// Ist GLUBSCHI_LLM_URL gesetzt (z. B. http://127.0.0.1:8080), fragt Glubschi statt Apples Modell
/// einen llama.cpp-Server auf diesem Mac. Nur Adressen auf dem eigenen Rechner werden akzeptiert.
enum LocalLLM {
    static let url: URL? = {
        guard let s = ProcessInfo.processInfo.environment["GLUBSCHI_LLM_URL"], let u = URL(string: s),
              ["127.0.0.1", "localhost", "::1"].contains(u.host ?? "") else { return nil }
        return u
    }()
    static var name = ProcessInfo.processInfo.environment["GLUBSCHI_LLM_NAME"] ?? "lokales Modell"

    /// Eine Frage mit fest vorgegebenem JSON-Antwortformat
    static func ask(system: String, prompt: String, schema: [String: Any]) async throws -> [String: Any] {
        guard let base = url else { throw URLError(.badURL) }
        var req = URLRequest(url: base.appendingPathComponent("v1/chat/completions"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 60
        let body: [String: Any] = [
            "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]],
            "temperature": 0,
            "max_tokens": 200,
            "chat_template_kwargs": ["enable_thinking": false],
            "response_format": ["type": "json_schema", "json_schema": ["name": "antwort", "schema": schema]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = ((j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String,
              let out = try JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return out
    }

    static func obj(_ props: [String: [String: Any]]) -> [String: Any] {
        ["type": "object", "properties": props, "required": Array(props.keys)]
    }
}

/// Die vier Fragen, die die Rechtschreibprüfung stellt – beantwortet von Apples Modell oder dem lokalen Modell
enum AIQuestions {
    static func typo(instructions: String, sentence s: String) async throws -> (hasError: Bool, wrong: String, right: String) {
        if LocalLLM.url != nil {
            let r = try await LocalLLM.ask(system: instructions, prompt: "Satz: \(s)\nAntworte mit hasError (gibt es einen Fehler?), wrong (das falsche Wort genau wie im Satz) und right (die Korrektur).",
                                           schema: LocalLLM.obj(["hasError": ["type": "boolean"], "wrong": ["type": "string"], "right": ["type": "string"]]))
            return (r["hasError"] as? Bool ?? false, r["wrong"] as? String ?? "", r["right"] as? String ?? "")
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let r = try await LanguageModelSession(instructions: instructions).respond(to: "Satz: \(s)", generating: GlubschiTypo.self).content
            return (r.hasError, r.wrong, r.right)
        }
        #endif
        throw URLError(.unsupportedURL)
    }

    static func flawless(_ x: String) async throws -> Bool {
        let sys = "Du bist ein strenger Deutschlehrer."
        let q = "Ist dieser Satz in Rechtschreibung und Grammatik fehlerfrei?\n\(x)"
        if LocalLLM.url != nil {
            return try await LocalLLM.ask(system: sys, prompt: q + "\nAntworte mit flawless (true oder false).",
                                          schema: LocalLLM.obj(["flawless": ["type": "boolean"]]))["flawless"] as? Bool ?? false
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await LanguageModelSession(instructions: sys).respond(to: q, generating: GlubschiJudge.self).content.flawless
        }
        #endif
        throw URLError(.unsupportedURL)
    }

    static func which(gapSentence: String, _ a: String, _ b: String) async throws -> String {
        let q = "Satz: \(gapSentence)\nWelches Wort gehört in die Lücke: „\(a)“ oder „\(b)“?"
        if LocalLLM.url != nil {
            return try await LocalLLM.ask(system: "Du bist Deutschlehrer.", prompt: q + "\nAntworte mit word.",
                                          schema: LocalLLM.obj(["word": ["type": "string", "enum": [a, b]]]))["word"] as? String ?? ""
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await LanguageModelSession(instructions: "Du bist Deutschlehrer.").respond(to: q, generating: GlubschiWhich.self).content.word
        }
        #endif
        throw URLError(.unsupportedURL)
    }

    static func pick(instructions: String, word w: String, sentence s: String, options: [String]) async throws -> String {
        let q = "Satz: \(s)\nDas Wort „\(w)“ ist falsch geschrieben. Welches Wort aus dieser Liste ist gemeint? \(options.joined(separator: ", "))"
        if LocalLLM.url != nil {
            return try await LocalLLM.ask(system: instructions, prompt: q + "\nAntworte mit word.",
                                          schema: LocalLLM.obj(["word": ["type": "string", "enum": options]]))["word"] as? String ?? ""
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await LanguageModelSession(instructions: instructions).respond(to: q, generating: GlubschiPick.self).content.word
        }
        #endif
        throw URLError(.unsupportedURL)
    }
}

enum SpellAI {
    /// Apples Modell (oder im Experiment das lokale Modell) vorhanden und eingeschaltet
    static var available: Bool {
        if LocalLLM.url != nil { return true }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }
    static var enabled: Bool { Prefs.shared.spellAI && available }

    static var statusText: String {
        if LocalLLM.url != nil { return "Experiment: \(LocalLLM.name) ✓" }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Apple-KI bereit ✓"
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence ist ausgeschaltet – nur Wörterbuch"
            case .unavailable(.deviceNotEligible): return "Dieser Mac unterstützt Apple Intelligence nicht – nur Wörterbuch"
            case .unavailable(.modelNotReady): return "Apple-KI wird noch geladen …"
            default: return "Apple-KI nicht verfügbar – nur Wörterbuch"
            }
        }
        #endif
        return "Apple-KI braucht macOS 26 – nur Wörterbuch"
    }

    private static let instructions = """
        Du prüfst deutsche Sätze auf Rechtschreibung und Grammatik. Melde nur echte Fehler, keine Stilfragen, \
        keine Satzzeichen und keine Umgangssprache. Nenne höchstens den auffälligsten Fehler.
        Beispiele:
        „Wir hat das gemacht.“ → Fehler: „hat“ → „haben“
        „Ich habe den Buch gelesen.“ → Fehler: „den“ → „das“
        „Kannst du mir helfe?“ → Fehler: „helfe“ → „helfen“
        „Das Ergebnis fiel gut aus.“ → kein Fehler
        „Ich wiederhole es nochmal.“ → kein Fehler
        """

    /// Wortpaare, die oft verwechselt werden – die KI wählt im Zusammenhang
    /// (das/dass und wieder/wider regeln feste Regeln – die KI irrt dort zu oft)
    static let pairs: [(String, String)] = [("viel", "fiel"), ("wen", "wenn"), ("seid", "seit"), ("weis", "weiß")]

    /// Kommt ein Verwechsler-Wort vor, fragt die KI in beiden Reihenfolgen, welches passt.
    /// Nur wenn sie beide Male das andere Wort wählt, gibt es einen Kommentar.
    static func confusables(in s: String) async -> Speller.Finding? {
        do {
            let words = s.split(whereSeparator: { !$0.isLetter }).map(String.init)
            for w in words {
                guard let pair = pairs.first(where: { $0.0 == w.lowercased() || $0.1 == w.lowercased() }) else { continue }
                let other0 = pair.0 == w.lowercased() ? pair.1 : pair.0
                let other = w.first!.isUppercase ? Rules.cap(other0) : other0
                guard let fixed = Speller.replace(word: w, with: other, in: s) else { continue }
                var votes = 0
                for originalFirst in [true, false] {
                    let (a, b) = originalFirst ? (w, other) : (other, w)
                    guard let word = try? await AIQuestions.which(gapSentence: s.replacingOccurrences(of: w, with: "___"), a, b) else { break }
                    if word.trimmingCharacters(in: .whitespaces).lowercased() == other.lowercased() { votes += 1 } else { break }
                }
                if Speller.test { fputs("    [KI] Verwechsler \(w)/\(other): \(votes)/2\n", stderr) }
                if votes == 2, !fixed.isEmpty { return Speller.Finding(wrong: w, right: other, source: "KI") }
            }
        }
        return nil
    }

    /// Ganzer Satz: KI findet den Fehler, Wörterbuch und eine zweite KI-Frage kontrollieren gegen
    static func check(sentence s: String) async -> Speller.Finding? {
        do {
            do {
                let r = try await AIQuestions.typo(instructions: instructions, sentence: s)
                let wrong = r.wrong.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                let right = r.right.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if Speller.test { fputs("    [KI] Vorschlag: \(r.hasError) „\(wrong)“ → „\(right)“\n", stderr) }
                // Nur Groß-/Kleinschreibung geändert? Zulassen, wenn es großgeschrieben ein Nomen ist („zeit“ → „Zeit“)
                let caseOnly = wrong.lowercased() == right.lowercased() && wrong != right
                if caseOnly {
                    guard right.first?.isUppercase == true, let rg = Speller.lastRange(of: wrong, in: s),
                          Rules.tag(of: right, at: rg, in: s) == .noun, Speller.isValidDE(right) else { return nil }
                }
                guard r.hasError, !wrong.isEmpty, !right.isEmpty, caseOnly || wrong.lowercased() != right.lowercased(),
                      !wrong.contains(" "), Speller.contains(word: wrong, in: s),
                      Speller.lastWord(in: wrong + " ") == wrong else { return nil }
                // Die Korrektur muss aus echten Wörtern bestehen
                let parts = right.split(whereSeparator: { !$0.isLetter }).map(String.init)
                guard !parts.isEmpty, parts.allSatisfy(Speller.isValid) else { return nil }
                // Die Korrektur muss nah am getippten Wort sein (Tippfehler) – oder dieselbe Grundform haben
                // (Grammatik: „hat“ → „haben“, „den“ → „das“)
                let a = wrong.lowercased(), b = right.lowercased().replacingOccurrences(of: " ", with: "")
                let close = Speller.distance(a, b) <= max(1, min(3, a.count / 3))
                let sameLemma: Bool = {
                    guard !close, let fixedS = Speller.replace(word: wrong, with: right, in: s),
                          let l1 = Speller.lemma(of: wrong, in: s), let l2 = Speller.lemma(of: right, in: fixedS) else { return false }
                    return l1 == l2
                }()
                if Speller.test { fputs("    [KI] nah: \(close) · gleiche Grundform: \(sameLemma)\n", stderr) }
                guard close || sameLemma else { return nil }
                let grammarChange = sameLemma || (Speller.isValid(wrong) && Speller.isInflection(a, b))
                // Gegenprobe: korrigierte Fassung einzeln bewerten lassen – sie muss fehlerfrei sein.
                // Bei reiner Beugung zweier gültiger Wörter (wiederhole/wiederholen) zusätzlich: das Original muss als fehlerhaft gelten.
                guard let fixed = Speller.replace(word: wrong, with: right, in: s) else { return nil }
                func flawless(_ x: String) async throws -> Bool { try await AIQuestions.flawless(x) }
                let fixedOK = try await flawless(fixed)
                if Speller.test { fputs("    [KI] Gegenprobe „\(fixed)“ fehlerfrei: \(fixedOK)\n", stderr) }
                guard fixedOK else { return nil }
                if grammarChange {
                    let originalOK = try await flawless(s)
                    if Speller.test { fputs("    [KI] Original „\(s)“ fehlerfrei: \(originalOK)\n", stderr) }
                    if originalOK { return nil }
                }
                return Speller.Finding(wrong: wrong, right: right, source: "KI")
            } catch {
                if Speller.test { fputs("    [KI] Fehler: \(error)\n", stderr) }
                return nil
            }
        }
    }

    /// Wörterbuch hat mehrere Vorschläge: KI wählt das im Satz gemeinte Wort
    static func pick(word w: String, in s: String, from options: [String]) async -> String? {
        guard let word = try? await AIQuestions.pick(instructions: instructions, word: w, sentence: s, options: options) else { return nil }
        return options.first { $0.lowercased() == word.trimmingCharacters(in: .whitespaces).lowercased() }
    }
}
