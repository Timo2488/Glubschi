// Glubschi – Schreibstil: gemerkte Sätze und Stil-Training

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

/// „Meinen Stil lernen“: merkt sich fertige Sätze – nur auf diesem Mac, nur wenn eingeschaltet.
/// Daraus entstehen (1) ein Wortgedächtnis für sofortige Vorschläge und (2) Beispielsätze fürs Modell.
final class StyleMemory {
    static let shared = StyleMemory()
    static let maxSentences = 300
    static let file: URL = ProcessInfo.processInfo.environment["GLUBSCHI_STYLE_FILE"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Glubschi/Mein-Stil.json")
    /// Hier lernt Glubschi nie: Passwort-Apps und Terminals
    static let neverLearn: Set<String> = ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                                          "com.apple.Passwords", "com.apple.keychainaccess", "com.apple.Terminal",
                                          "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty"]

    /// Ein gemerkter Satz und die App, in der du ihn geschrieben hast (nil = überall nutzbar, z. B. Startsätze)
    struct Entry: Codable, Equatable { var text: String; var app: String? }
    private struct Stored: Codable { var entries: [Entry] }
    private struct OldStored: Codable { var sentences: [String] }
    private(set) var entries: [Entry] = []
    var sentences: [String] { entries.map(\.text) }
    /// Wortgedächtnis je App: „wort1 wort2“ → nächstes Wort → wie oft
    private struct Tables { var next1: [String: [String: Int]] = [:]; var next2: [String: [String: Int]] = [:] }
    private var tables: [String: Tables] = [:]

    init() { load() }

    var count: Int { entries.count }

    func load() {
        guard let d = try? Data(contentsOf: Self.file) else { return }
        if let st = try? JSONDecoder().decode(Stored.self, from: d) { entries = st.entries }
        else if let old = try? JSONDecoder().decode(OldStored.self, from: d) { entries = old.sentences.map { Entry(text: $0, app: nil) } }
        tables = [:]
    }

    private func save() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let d = try? enc.encode(Stored(entries: entries)) else { return }
        try? d.write(to: Self.file, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)   // nur du darfst sie lesen
    }

    func clear() {
        entries = []; tables = [:]
        try? FileManager.default.removeItem(at: Self.file)
    }

    /// Sätze, die in dieser App genutzt werden dürfen: aus derselben App oder ohne App-Zuordnung.
    /// So taucht ein Satz aus einer privaten Nachricht nicht als Vorschlag in einer Arbeits-Mail auf.
    private func usable(in app: String?) -> [Entry] {
        entries.filter { $0.app == nil || $0.app == app }
    }

    private func table(for app: String?) -> Tables {
        let k = app ?? ""
        if let t = tables[k] { return t }
        var t = Tables()
        for e in usable(in: app) {
            let w = Self.words(e.text)
            for i in 0..<w.count where i + 1 < w.count {
                t.next1[Self.key(w[i]), default: [:]][w[i + 1], default: 0] += 1
                if i + 2 < w.count { t.next2[Self.key(w[i]) + " " + Self.key(w[i + 1]), default: [:]][w[i + 2], default: 0] += 1 }
            }
        }
        tables[k] = t
        return t
    }

    /// App, in der gerade geschrieben wird
    static var frontApp: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { $0.isWhitespace }).map { String($0) }
    }
    private static func key(_ w: String) -> String { w.lowercased().trimmingCharacters(in: .punctuationCharacters) }

    /// Einen fertigen Satz merken (mindestens 4 Wörter, keine Links, Mails oder Zahlenkolonnen)
    static func acceptable(_ s: String) -> Bool {
        Self.words(s).count >= 4 && s.count <= 220 && !s.contains("@") && !s.contains("://")
            && s.filter(\.isNumber).count * 4 < s.count
    }

    /// Sätze aus einer Sicherung dazunehmen (doppelte nur einmal, höchstens maxSentences, neueste bleiben)
    func merge(_ new: [Entry]) -> Int {
        let before = entries.count
        var seen = Set(entries.map(\.text))
        let add = new.filter { seen.insert($0.text).inserted }
        entries = add + entries
        if entries.count > Self.maxSentences { entries.removeFirst(entries.count - Self.maxSentences) }
        tables = [:]
        save()
        return entries.count - before
    }

    @discardableResult
    func learn(_ sentence: String, app: String? = nil) -> Bool {
        let s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.acceptable(s) else { return false }
        entries.removeAll { $0.text == s }
        entries.append(Entry(text: s, app: app))
        if entries.count > Self.maxSentences { entries.removeFirst(entries.count - Self.maxSentences) }
        tables = [:]
        save()
        return true
    }

    /// Sofort-Vorschlag aus dem Wortgedächtnis: nur wenn du nach diesen zwei Wörtern schon mindestens
    /// zweimal dasselbe geschrieben hast. Gibt wie Completer den Text hinter dem Cursor zurück.
    func suggest(_ ctx: String, words n: Int = 4, app: String? = StyleMemory.frontApp) -> String? {
        guard !entries.isEmpty else { return nil }
        let t = table(for: app)
        let (head, partial) = Completer.split(ctx)
        var prev = Self.words(head).map(Self.key)
        guard prev.count >= 2 || (prev.count >= 1 && !partial.isEmpty) else { return nil }
        // Angefangenes Wort, das schon ganz ist („freundlichen“): als vorheriges Wort behandeln
        var part = partial
        if partial.count >= 3, Speller.isValidDE(partial), ctx.last?.isLetter == true {
            prev.append(Self.key(partial)); part = ""
        }
        func best(_ a: String, _ b: String?, prefix: String) -> String? {
            let table = b.flatMap { t.next2[$0 + " " + a] } ?? t.next1[a]
            guard let table else { return nil }
            let cands = table.filter { prefix.isEmpty || ($0.key.hasPrefix(prefix) && $0.key.count > prefix.count) }
            let total = cands.values.reduce(0, +)
            guard let top = cands.max(by: { $0.value < $1.value }), top.value >= 2, Double(top.value) >= Double(total) * 0.6 else { return nil }
            return top.key
        }
        guard prev.count >= 2, let first = best(prev[prev.count - 1], prev[prev.count - 2], prefix: part) else { return nil }
        var out = part.isEmpty ? (ctx.last == " " ? "" : " ") + first : String(first.dropFirst(part.count))
        var chain = prev + [Self.key(first)]
        var lastWord = first
        for _ in 1..<n {
            guard !".!?".contains(lastWord.last ?? " "), let w = best(chain[chain.count - 1], chain[chain.count - 2], prefix: "") else { break }
            out += " " + w
            chain.append(Self.key(w)); lastWord = w
        }
        while let c = out.last, ".!?,".contains(c) { out.removeLast() }
        return out.trimmingCharacters(in: .whitespaces).isEmpty ? nil : out
    }

    /// Beispielsätze fürs Modell: die passendsten (gemeinsame Wörter), höchstens 400 Zeichen.
    /// Die Auswahl bleibt beim Weitertippen im selben Satz meist gleich, damit das Modell nichts neu lesen muss.
    func examples(for ctx: String, app: String? = StyleMemory.frontApp) -> String {
        let sentences = usable(in: app).map(\.text)
        guard !sentences.isEmpty else { return "" }
        let (head, _) = Completer.split(ctx)
        let have = Set(Self.words(Completer.split(head).head).map(Self.key).filter { $0.count >= 3 })
        let scored = sentences.enumerated().map { (i, s) -> (Int, Int, String) in
            (Set(Self.words(s).map(Self.key)).intersection(have).count, i, s)
        }
        // Nur Sätze, die mit dem aktuellen Text Wörter teilen – fremde Beispiele lenken das Modell eher ab
        let pick = scored.filter { $0.0 > 0 }.sorted { ($0.0, $0.1) > ($1.0, $1.1) }.prefix(3).map(\.2)
        var out = "", total = 0
        // Der passendste Satz steht zuletzt, direkt vor deinem Text – dort wirkt er am stärksten
        var chosen: [String] = []
        for s in pick where total + s.count < 400 { chosen.append(s); total += s.count }
        for s in chosen.reversed() { out += s + "\n" }
        return out
    }
}

/// Eigenes Stil-Training (Experiment): ein kleiner LoRA-Zusatz, mit MLX lokal aus deinen Sätzen trainiert
enum StyleTraining {
    static let folder = ProcessInfo.processInfo.environment["GLUBSCHI_TRAINING_DIR"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Glubschi/Training")
    static var adapter: URL {
        ProcessInfo.processInfo.environment["GLUBSCHI_ADAPTER"].map { URL(fileURLWithPath: $0) }
            ?? folder.appendingPathComponent("mein-stil-gemma-3n.gguf")
    }

    /// Zusatz, den der Server laden soll – nur für Gemma 3n (dafür wurde trainiert).
    /// GLUBSCHI_LORA überschreibt das für Tests (leer = ohne Zusatz).
    /// Stärke des Stil-Zusatzes; GLUBSCHI_STYLE_STRENGTH überschreibt das für Tests
    static var strength: Double {
        if let e = ProcessInfo.processInfo.environment["GLUBSCHI_STYLE_STRENGTH"], let v = Double(e) { return v }
        return min(1, max(0, Prefs.shared.styleStrength))
    }

    /// Chats mit einer KI: Dort geht es um ein Thema (z. B. Glubschi), nicht um deinen Alltags-Stil –
    /// solche Sätze würden dem Modell vor allem dieses Thema antrainieren.
    static func isAIChat(_ app: String?) -> Bool {
        guard let a = app?.lowercased() else { return false }
        return ["anthropic", "openai", "perplexity", "lmstudio", "ollama", "copilot", "gemini", "mistral", "jan.ai", "msty"]
            .contains { a.contains($0) }
    }
    /// Sätze, mit denen trainiert wird: alles Gemerkte außer Sätzen aus KI-Chats
    static var trainingSentences: [StyleMemory.Entry] { StyleMemory.shared.entries.filter { !isAIChat($0.app) } }
    static let trainingFile = folder.appendingPathComponent("trainings-saetze.json")

    static func activeAdapter(for model: URL) -> String? {
        if let env = ProcessInfo.processInfo.environment["GLUBSCHI_LORA"] { return env.isEmpty ? nil : env }
        guard Prefs.shared.useStyleAdapter, model.lastPathComponent.hasPrefix("gemma-3n"),
              FileManager.default.fileExists(atPath: adapter.path) else { return nil }
        return adapter.path
    }
}

/// Führt Einrichtung und Training im Hintergrund aus (Python + MLX in einem eigenen Ordner) und meldet den Stand
final class StyleTrainer {
    static let shared = StyleTrainer()
    enum Phase: Equatable { case idle, running, failed }
    private(set) var phase = Phase.idle
    private(set) var step = ""
    private(set) var progress = 0.0
    private var process: Process?
    private var cancelled = false

    static var venvPython: URL { StyleTraining.folder.appendingPathComponent("venv/bin/python") }
    static var base: URL { StyleTraining.folder.appendingPathComponent("gemma-3n-text") }
    static var script: URL {
        Bundle.main.url(forResource: "train-style", withExtension: "py")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("train-style.py")
    }
    static var infoFile: URL { StyleTraining.adapter.deletingPathExtension().appendingPathExtension("json") }

    /// Einrichtung vorhanden? (Python-Umgebung mit MLX und vorbereitetes Modell)
    static var isSetUp: Bool {
        // isExecutableFile folgt dem Link der Umgebung – zeigt er ins Leere (Python entfernt), gilt sie als nicht eingerichtet
        FileManager.default.isExecutableFile(atPath: venvPython.path)
            && FileManager.default.isExecutableFile(atPath: StyleTraining.folder.appendingPathComponent("python/bin/python3").path)
            && FileManager.default.fileExists(atPath: base.appendingPathComponent("model.safetensors").path)
    }

    /// Eigenes Python für das Training (python-build-standalone, fest gewählte Version mit Prüfsumme).
    /// Glubschi nutzt nie das System- oder Homebrew-Python: Ein Homebrew-Update würde die Umgebung sonst zerbrechen.
    static let pythonURL = "https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18+20261215-aarch64-apple-darwin-install_only.tar.gz"
    static let pythonSHA256 = "181427362c2020b901e316118aecf7f1c8960a5cba34981c597e2dde35b01793"

    struct Info: Codable { var date: Date; var sentences: Int; var lossBefore: Double?; var lossAfter: Double? }
    static var lastInfo: Info? {
        (try? Data(contentsOf: infoFile)).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }

    /// Einrichten: eigenes Python (~23 MB), MLX (~750 MB) und Gemma 3n in trainierbarer Form (~5,9 GB Download, danach 3,6 GB).
    /// Schritte, die schon erledigt sind, werden übersprungen – nach einem Abbruch geht es dort weiter.
    func setUp() {
        guard phase != .running else { return }
        let dir = StyleTraining.folder.path
        let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        set -e
        mkdir -p \(q(dir)) && cd \(q(dir))
        if [ ! -x python/bin/python3 ]; then
          echo "SCHRITT Python laden (ca. 23 MB) …"
          curl -fsSL -o python.tar.gz \(q(Self.pythonURL))
          if ! echo "\(Self.pythonSHA256)  python.tar.gz" | shasum -a 256 -c - >/dev/null 2>&1; then
            rm -f python.tar.gz; echo "FEHLER Python-Download beschädigt (Prüfsumme falsch)"; exit 1
          fi
          rm -rf python && tar -xzf python.tar.gz && rm python.tar.gz
        fi
        if ! venv/bin/python -c "import mlx_lm, gguf" >/dev/null 2>&1 || [ "$(readlink -f venv/bin/python)" != "$(readlink -f python/bin/python3)" ]; then
          echo "SCHRITT Python-Umgebung anlegen …"
          python/bin/python3 -m venv --clear venv
          echo "SCHRITT MLX installieren (ca. 750 MB) …"
          venv/bin/pip install -q --disable-pip-version-check "mlx-lm[train]" gguf
        fi
        if [ ! -f gemma-3n-text/model.safetensors ]; then
          echo "SCHRITT Gemma 3n laden (ca. 5,9 GB) …"
          HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_PROGRESS_BARS=1 venv/bin/python -c "from huggingface_hub import snapshot_download; snapshot_download('mlx-community/gemma-3n-E4B-it-4bit', local_dir='base-gemma-3n')"
          echo "SCHRITT Modell vorbereiten …"
          venv/bin/python \(q(Self.script.path)) --prepare base-gemma-3n gemma-3n-text
          rm -rf base-gemma-3n
        fi
        echo "FERTIG"
        """
        run(["/bin/zsh", "-c", script], estimate: nil) { ok in ok ? "Eingerichtet ✓" : nil }
    }

    /// Training starten: dauert je nach Satzanzahl etwa 15–60 Sekunden
    func train() {
        guard phase != .running, Self.isSetUp else { return }
        let picked = StyleTraining.trainingSentences
        let n = picked.count
        guard n >= 30 else { phase = .failed; step = "Erst ab 30 Sätzen außerhalb von KI-Chats (jetzt \(n))"; return }
        // Nur die ausgewählten Sätze, nur für dieses Training – danach wieder gelöscht
        let file = StyleTraining.trainingFile
        guard let data = try? JSONSerialization.data(withJSONObject: ["entries": picked.map { ["text": $0.text] }]),
              (try? data.write(to: file, options: .atomic)) != nil else { phase = .failed; step = "Sätze konnten nicht vorbereitet werden"; return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        var before: Double?, after: Double?
        run([Self.venvPython.path, Self.script.path, "--base", Self.base.path, "--style", file.path,
             "--out", StyleTraining.adapter.path], estimate: nil, onLine: { line in
            if line.hasPrefix("VERLUST ") {
                let v = line.dropFirst(8).split(separator: "|").compactMap { Double($0) }
                if v.count == 2 { before = v[0]; after = v[1] }
            }
        }) { ok in
            try? FileManager.default.removeItem(at: file)
            guard ok else { return nil }
            let info = Info(date: Date(), sentences: n, lossBefore: before, lossAfter: after)
            if let d = try? JSONEncoder().encode(info) { try? d.write(to: Self.infoFile) }
            CompletionServer.shared.restart()      // Zusatz laden
            return "Trainiert ✓"
        }
    }

    func cancel() { cancelled = true; process?.terminate() }

    /// Zusatz löschen (Modell bleibt eingerichtet)
    func deleteAdapter() {
        try? FileManager.default.removeItem(at: StyleTraining.adapter)
        try? FileManager.default.removeItem(at: Self.infoFile)
        CompletionServer.shared.restart()
        phase = .idle; step = ""
    }

    /// Alles rund ums Training entfernen (Python-Umgebung, Modellkopie, Zusatz) – gibt ~4,5 GB frei
    func removeAll() {
        guard phase != .running else { return }
        try? FileManager.default.removeItem(at: StyleTraining.folder)
        CompletionServer.shared.restart()
        phase = .idle; step = ""
    }

    private func run(_ args: [String], estimate: Double?, onLine: ((String) -> Void)? = nil,
                     finish: @escaping (Bool) -> String?) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        phase = .running; step = "Startet …"; progress = 0; cancelled = false
        var buffer = ""
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                buffer += chunk
                while let nl = buffer.firstIndex(of: "\n") {
                    let line = String(buffer[..<nl]); buffer = String(buffer[buffer.index(after: nl)...])
                    onLine?(line)
                    if line.hasPrefix("SCHRITT ") { self.step = String(line.dropFirst(8)) }
                    else if line.hasPrefix("FORTSCHRITT "), let v = Double(line.dropFirst(12)) { self.progress = v / 100 }
                    else if line.hasPrefix("FEHLER ") { self.step = String(line.dropFirst(7)) }
                }
            }
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                pipe.fileHandleForReading.readabilityHandler = nil
                self.process = nil
                let ok = proc.terminationStatus == 0 && !self.cancelled
                if ok, let msg = finish(true) { self.phase = .idle; self.step = msg; self.progress = 1 }
                else {
                    self.phase = .failed
                    if self.cancelled { self.step = "Abgebrochen" }
                    else if !self.step.hasPrefix("Erst") && !self.step.contains("fehl") { self.step = "Fehlgeschlagen: " + self.step }
                }
            }
        }
        do { try p.run(); process = p } catch { phase = .failed; step = "Start fehlgeschlagen" }
    }
}
