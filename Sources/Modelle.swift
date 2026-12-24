// Glubschi – Vorschlags-Modelle: Liste, Download und der lokale llama.cpp-Server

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

/// Modelle für „Wörter vorschlagen“: feste Auswahl mit Download-Adresse, Größe und Prüfsumme
struct ModelInfo: Identifiable {
    let id: String, name: String, note: String, file: String, url: String, size: Int64, sha256: String, license: String, licenseURL: String
    var sizeText: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

enum ModelStore {
    static let catalog: [ModelInfo] = [
        ModelInfo(id: "gemma-3n", name: "Gemma 3n E4B", note: "empfohlen · beste Vorschläge, ca. 0,4 s",
                  file: "gemma-3n-E4B-it-Q4_K_M.gguf",
                  url: "https://huggingface.co/unsloth/gemma-3n-E4B-it-GGUF/resolve/main/gemma-3n-E4B-it-Q4_K_M.gguf",
                  size: 4_539_054_208, sha256: "43b489bb77a81bda85180e7c490d40ad7f1d5c2ce654c9b05e15e104bd3c777e",
                  license: "Gemma-Nutzungsbedingungen (Google)", licenseURL: "https://ai.google.dev/gemma/terms"),
        ModelInfo(id: "gemma-3", name: "Gemma 3 4B", note: "kleiner, etwas schwächer, ca. 0,3 s",
                  file: "gemma-3-4b-it-Q4_K_M.gguf",
                  url: "https://huggingface.co/ggml-org/gemma-3-4b-it-GGUF/resolve/main/gemma-3-4b-it-Q4_K_M.gguf",
                  size: 2_489_757_856, sha256: "882e8d2db44dc554fb0ea5077cb7e4bc49e7342a1f0da57901c0802ea21a0863",
                  license: "Gemma-Nutzungsbedingungen (Google)", licenseURL: "https://ai.google.dev/gemma/terms"),
        ModelInfo(id: "smollm3", name: "SmolLM3 3B", note: "am kleinsten und schnellsten, schlägt seltener vor",
                  file: "SmolLM3-Q4_K_M.gguf",
                  url: "https://huggingface.co/ggml-org/SmolLM3-3B-GGUF/resolve/main/SmolLM3-Q4_K_M.gguf",
                  size: 1_915_305_312, sha256: "8334b850b7bd46238c16b0c550df2138f0889bf433809008cc17a8b05761863e",
                  license: "Apache 2.0 (frei)", licenseURL: "https://www.apache.org/licenses/LICENSE-2.0"),
    ]

    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Glubschi/Modelle")

    static func path(_ m: ModelInfo) -> URL { folder.appendingPathComponent(m.file) }

    static func installed(_ m: ModelInfo) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: path(m).path)[.size] as? Int64) ?? nil
        return size == m.size
    }

    /// Gewählt ist entweder eine Katalog-ID oder der Pfad einer eigenen .gguf-Datei
    static var selected: String {
        get { Prefs.shared.completeModel.isEmpty ? "gemma-3n" : Prefs.shared.completeModel }
        set { Prefs.shared.completeModel = newValue }
    }
    static var selectedInfo: ModelInfo? { catalog.first { $0.id == selected } }

    /// Datei des gewählten Modells – nur wenn sie vollständig da ist
    static var selectedFile: URL? {
        if let m = selectedInfo { return installed(m) ? path(m) : nil }
        return FileManager.default.fileExists(atPath: selected) ? URL(fileURLWithPath: selected) : nil
    }

    static func delete(_ m: ModelInfo) {
        try? FileManager.default.removeItem(at: path(m))
    }
}

/// Lädt ein Modell von huggingface.co – nur auf Knopfdruck – und prüft danach die Prüfsumme
final class ModelDownloader: NSObject, URLSessionDownloadDelegate {
    static let shared = ModelDownloader()
    private(set) var current: ModelInfo?
    private(set) var progress: Double = 0
    private(set) var message = ""
    var onChange: (() -> Void)?
    private var task: URLSessionDownloadTask?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)

    func start(_ m: ModelInfo) {
        guard current == nil else { return }
        current = m; progress = 0; message = "Lädt \(m.name) …"
        let t = session.downloadTask(with: URL(string: m.url)!)
        task = t
        t.resume()
        onChange?()
    }

    func cancel() {
        task?.cancel()
        task = nil; current = nil; message = "Abgebrochen"
        onChange?()
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten done: Int64, totalBytesExpectedToWrite all: Int64) {
        guard let m = current else { return }
        progress = Double(done) / Double(all > 0 ? all : m.size)
        message = "Lädt \(m.name) … \(ByteCountFormatter.string(fromByteCount: done, countStyle: .file)) von \(m.sizeText)"
        onChange?()
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let m = current else { return }
        // Die Datei verschwindet nach dieser Methode – sofort neben das Ziel legen, dann in Ruhe prüfen
        let fm = FileManager.default
        try? fm.createDirectory(at: ModelStore.folder, withIntermediateDirectories: true)
        let partial = ModelStore.path(m).appendingPathExtension("teil")
        try? fm.removeItem(at: partial)
        do { try fm.moveItem(at: location, to: partial) } catch { finish("Speichern fehlgeschlagen"); return }
        message = "Prüfe \(m.name) …"
        onChange?()
        DispatchQueue.global(qos: .utility).async {
            let ok = Self.sha256(of: partial) == m.sha256
            DispatchQueue.main.async {
                if ok {
                    try? fm.removeItem(at: ModelStore.path(m))
                    try? fm.moveItem(at: partial, to: ModelStore.path(m))
                    self.finish("\(m.name) ist bereit ✓")
                    if ModelStore.selected == m.id { CompletionServer.shared.restart() }
                } else {
                    try? fm.removeItem(at: partial)
                    self.finish("Prüfsumme stimmt nicht – Datei verworfen, bitte nochmal laden")
                }
            }
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, current != nil, (error as NSError).code != NSURLErrorCancelled else { return }
        finish("Download fehlgeschlagen: \(error.localizedDescription)")
    }

    private func finish(_ text: String) {
        task = nil; current = nil; message = text
        onChange?()
    }

    static func sha256(of url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 8 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Startet llama.cpp mit dem gewählten Modell als kleinen Server, der nur auf diesem Mac erreichbar ist
/// (127.0.0.1). Läuft nur, solange „Wörter vorschlagen“ an ist, und wird mit Glubschi beendet.
final class CompletionServer {
    static let shared = CompletionServer()
    private var process: Process?
    private(set) var url: URL?
    private(set) var status = "aus" { didSet {
        if status != oldValue {
            Debug.log("Modell", status)
            if CompletionServer.saverTest != nil { fputs(String(format: "%6.1f s  %@\n", CACurrentMediaTime() - CompletionServer.t0, status), stderr) }
        }
    } }
    static let t0 = CACurrentMediaTime()

    private static let pidFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Glubschi/llama-server.pid")

    /// Der in die App eingebaute Server (Contents/Helpers), zum Entwickeln notfalls der von Homebrew
    static var binary: String? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/llama-server").path
        return [bundled, "/opt/homebrew/bin/llama-server"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isAppleSilicon: Bool {
        var v: Int32 = 0; var n = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &v, &n, nil, 0) == 0 && v == 1
    }

    static var model: URL? { ModelStore.selectedFile }

    var modelName: String { ModelStore.selectedInfo?.name ?? Self.model?.deletingPathExtension().lastPathComponent ?? "–" }

    /// Übrig gebliebenen Server eines abgestürzten Glubschi beenden
    static func cleanUpStale() {
        guard let s = try? String(contentsOf: pidFile, encoding: .utf8), let pid = pid_t(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        // Nur einen wirklich liegengebliebenen Server beenden. Lebt das Glubschi noch, das ihn gestartet hat
        // (z. B. weil gerade eine zweite Kopie für einen Test startet), gehört er dem und bleibt.
        if let parent = parentPID(of: pid), parent > 1, kill(parent, 0) == 0, parent != getpid() { return }
        if let app = NSRunningApplication(processIdentifier: pid), app.executableURL?.lastPathComponent == "llama-server" { app.terminate() }
        else { kill(pid, SIGTERM) }
        try? FileManager.default.removeItem(at: pidFile)
    }

    /// Elternprozess eines Prozesses (1 = launchd, also verwaist) – nil, wenn es ihn nicht mehr gibt
    static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    func update() {
        if Prefs.shared.complete { if !sleeping { start() } } else { stop() }
    }

    /// Server unerwartet weg (abgestürzt, von außen beendet): nach kurzer Pause neu starten –
    /// höchstens dreimal in 5 Minuten, damit ein kaputtes Modell nicht endlos neu startet
    private var crashRestarts: [Double] = []
    private func restartAfterCrash() {
        let now = CACurrentMediaTime()
        crashRestarts = crashRestarts.filter { now - $0 < 300 }
        guard crashRestarts.count < 3 else {
            status = "Modell mehrfach abgestürzt – „Wörter vorschlagen“ aus- und einschalten"
            Debug.log("Modell", "mehrfach abgestürzt, kein weiterer Neustart")
            return
        }
        crashRestarts.append(now)
        status = "Modell beendet – startet neu …"
        Debug.log("Modell", "unerwartet beendet – startet in 2 s neu")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.process == nil, !self.sleeping else { return }
            self.update()
        }
    }

    // MARK: Energiesparmodus
    /// Modell gerade entladen, weil eine Weile nicht getippt wurde – wacht beim nächsten Tippen auf
    private(set) var sleeping = false
    private var lastUse = CACurrentMediaTime()
    /// Test: GLUBSCHI_SAVER_TEST=Sekunden statt Minuten
    static let saverTest: Double? = ProcessInfo.processInfo.environment["GLUBSCHI_SAVER_TEST"].flatMap(Double.init)

    /// Es wird in einem Textfeld getippt
    func noteUse() {
        lastUse = CACurrentMediaTime()
        if sleeping && Prefs.shared.complete {
            sleeping = false
            Debug.log("Modell", "Energiesparmodus: wird beim Tippen wieder geladen")
            start()
        }
    }

    /// Regelmäßig aufgerufen: nach der Ruhezeit entladen
    func checkSaver() {
        let limit = Self.saverTest ?? Double(max(1, Prefs.shared.modelSaverMinutes)) * 60
        guard CACurrentMediaTime() - lastUse > limit else { return }
        sleepNow(because: "Ruhezeit ohne Tippen")
    }

    /// Sofort entladen – nach der Ruhezeit, beim Sperren des Bildschirms oder bevor der Mac schlafen geht.
    /// Bewusst nicht beim Zuklappen: mit externem Bildschirm und Tastatur wird ja weitergearbeitet.
    func sleepNow(because reason: String) {
        let p = Prefs.shared
        guard p.modelSaver || Self.saverTest != nil, process != nil, url != nil else { return }
        if p.modelSaverBatteryOnly && Power.shared.onAC && Self.saverTest == nil { return }
        Debug.log("Modell", "Energiesparmodus: entladen (\(reason))")
        stop()
        sleeping = true
        status = "schläft (Energiesparmodus) – wacht beim Tippen auf"
    }

    /// Läuft der Server mit trainiertem Stil-Zusatz? Dann bekommt jede Anfrage dessen Stärke mit.
    private(set) var hasAdapter = false

    func start() {
        guard process == nil else { return }
        sleeping = false
        lastUse = CACurrentMediaTime()
        guard Self.isAppleSilicon else { status = "Braucht einen Mac mit Apple-Chip"; return }
        guard let bin = Self.binary else { status = "Modell-Server fehlt in dieser App"; return }
        guard let model = Self.model else { status = "Noch kein Modell geladen"; return }
        Self.cleanUpStale()
        let port = Int.random(in: 41000...48999)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-m", model.path, "--host", "127.0.0.1", "--port", String(port), "-ngl", "99", "-c", "1024", "-np", "1", "--cache-reuse", "64"]
        let lora = StyleTraining.activeAdapter(for: model)
        if let lora { p.arguments! += ["--lora", lora] }
        hasAdapter = lora != nil
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.process === p else { return }      // stop() setzt process vorher auf nil
                self.process = nil; self.url = nil; self.status = "Modell beendet"
                self.restartAfterCrash()
            }
        }
        do { try p.run() } catch { status = "Start fehlgeschlagen"; return }
        process = p
        try? FileManager.default.createDirectory(at: Self.pidFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? String(p.processIdentifier).write(to: Self.pidFile, atomically: true, encoding: .utf8)
        status = "lädt \(modelName) …"
        let base = URL(string: "http://127.0.0.1:\(port)")!
        Task { @MainActor in
            for _ in 0..<120 {
                guard self.process === p else { return }
                if let (d, _) = try? await URLSession.shared.data(from: base.appendingPathComponent("health")),
                   String(decoding: d, as: UTF8.self).contains("ok") {
                    self.url = base
                    self.status = "\(self.modelName) bereit ✓"
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            self.status = "Modell antwortet nicht"
        }
    }

    func restart() {
        stop()
        update()
    }

    func stop() {
        sleeping = false
        url = nil
        if let p = process { process = nil; p.terminate() }
        try? FileManager.default.removeItem(at: Self.pidFile)
        status = "aus"
    }
}
