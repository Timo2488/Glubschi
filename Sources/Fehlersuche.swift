// Glubschi – Fehlersuche-Protokoll, Systemcheck und Sichern/Wiederherstellen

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

/// Fehlersuche: ein gemeinsames Protokoll für Vorschläge, Tab, Korrekturen, Lernen, Textfelder, Modell und Hänger.
/// Nur Zeiten, App-Namen, Ereignisse und Gründe – nie dein Text, nie deine Tasten (außer der Übernehmen-Taste).
/// Eingeschaltet in den Einstellungen (System → Fehlersuche), schaltet sich nach 24 Stunden selbst aus.
enum Debug {
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Glubschi-Fehlersuche.log")
    static let maxSize = 5_000_000
    private static let lock = NSLock()
    private static let forced = ProcessInfo.processInfo.environment["GLUBSCHI_DEBUG_LOG"] != nil
    private static var cachedUntil: Double = -1
    /// Bis wann die Fehlersuche läuft (0 = aus)
    static var until: Double {
        get { if cachedUntil < 0 { cachedUntil = UserDefaults.standard.double(forKey: "debugUntil") }; return cachedUntil }
        set { cachedUntil = newValue; UserDefaults.standard.set(newValue, forKey: "debugUntil") }
    }
    static var enabled: Bool { forced || Date().timeIntervalSince1970 < until }

    static func log(_ area: String, _ line: String) {
        guard enabled else { return }
        let f = DateFormatter(); f.dateFormat = "dd.MM. HH:mm:ss.SSS"
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let text = "\(f.string(from: Date()))  \(area.padding(toLength: 10, withPad: " ", startingAt: 0)) [\(app)]  \(line)\n"
        lock.lock(); defer { lock.unlock() }
        // Zu groß? Alte Hälfte weg (die Datei bleibt klein)
        if let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? nil, size > maxSize,
           let data = try? Data(contentsOf: file) {
            try? data.suffix(maxSize / 2).write(to: file)
        }
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
        else { try? Data(text.utf8).write(to: file); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
    }

    static func turn(_ on: Bool) {
        if on {
            until = Date().addingTimeInterval(24 * 3600).timeIntervalSince1970
            log("Start", "Fehlersuche an (Glubschi \(Glubschi.version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString))")
            startWatchdog()
        } else {
            log("Start", "Fehlersuche aus")
            until = 0
        }
    }

    /// Alles in „…“ (gemerkte Sätze, Wörter) wird durch die Wortzahl ersetzt
    static func redact(_ s: String) -> String {
        var out = "", inQuote = false, buf = ""
        for ch in s {
            if ch == "„" { inQuote = true; buf = ""; continue }
            if ch == "“", inQuote { inQuote = false; let n = buf.split(separator: " ").count; out += n == 1 ? "„(1 Wort)“" : "„(\(n) Wörter)“"; continue }
            if inQuote { buf.append(ch) } else { out.append(ch) }
        }
        return out
    }

    static func clear() { lock.lock(); try? FileManager.default.removeItem(at: file); lock.unlock() }

    // Hänger: hängt Glubschi selbst länger als 0,25 s? Läuft nur, solange die Fehlersuche an ist.
    private static var watchdog: DispatchSourceTimer?
    private static var lastBeat = CACurrentMediaTime()
    private static var beatTimer: Timer?
    static func startWatchdog() {
        guard enabled, watchdog == nil else { return }
        let beat = Timer(timeInterval: 0.1, repeats: true) { _ in
            lock.lock(); lastBeat = CACurrentMediaTime(); lock.unlock()
            if !enabled { stopWatchdog() }
        }
        RunLoop.main.add(beat, forMode: .common)
        beatTimer = beat
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "glubschi.debug", qos: .utility))
        var stallStart: Double?
        t.schedule(deadline: .now() + 1, repeating: 0.1)
        t.setEventHandler {
            lock.lock(); let gap = CACurrentMediaTime() - lastBeat; lock.unlock()
            if gap > 0.35, stallStart == nil { stallStart = CACurrentMediaTime() - gap + 0.1 }
            else if gap < 0.2, let st = stallStart {
                stallStart = nil
                DispatchQueue.main.async { log("Hänger", String(format: "Glubschi hing %.0f ms", (CACurrentMediaTime() - st) * 1000)) }
            }
        }
        t.resume()
        watchdog = t
    }
    static func stopWatchdog() {
        beatTimer?.invalidate(); beatTimer = nil
        watchdog?.cancel(); watchdog = nil
    }
}

/// Messbank: Alltagssätze an zwei Stellen abschneiden und prüfen, ob der Vorschlag das echte nächste Wort trifft
/// Systemcheck: Erfüllt dieser Mac, was Glubschis Funktionen brauchen? Alles wird nur lokal abgefragt.
enum SystemCheck {
    enum Level: Int { case ok, info, warn, bad
        var dot: String { ["🟢", "⚪️", "🟡", "🔴"][rawValue] }
    }
    enum Action: Equatable { case accessibility, appleIntelligence, loadModel, setupTraining, loginItem
        var title: String {
            switch self {
            case .accessibility: return "Freigeben …"
            case .appleIntelligence: return "Einstellungen öffnen …"
            case .loadModel: return "Modell laden"
            case .setupTraining: return "Einrichten …"
            case .loginItem: return "Einschalten"
            }
        }
    }
    struct Item: Identifiable, Equatable {
        let id: String, title: String, level: Level, detail: String
        var action: Action? = nil
    }

    static func gb(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_000_000_000).replacingOccurrences(of: ".", with: ",") }

    static func run(trusted: Bool) -> [Item] {
        let p = Prefs.shared
        var items: [Item] = []
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = "macOS \(v.majorVersion).\(v.minorVersion)"
        items.append(v.majorVersion >= 26
            ? Item(id: "os", title: "macOS", level: .ok, detail: os)
            : Item(id: "os", title: "macOS", level: .warn, detail: "\(os) – alles läuft, nur die KI-Korrektur braucht macOS 26"))

        let arm = CompletionServer.isAppleSilicon
        items.append(arm ? Item(id: "chip", title: "Prozessor", level: .ok, detail: "Apple-Chip")
                         : Item(id: "chip", title: "Prozessor", level: .bad, detail: "Intel – keine Wortvorschläge und kein Stil-Training möglich"))

        let ram = Int64(ProcessInfo.processInfo.physicalMemory)
        let ramGB = Int((Double(ram) / 1_073_741_824).rounded())
        items.append(ramGB >= 16 ? Item(id: "ram", title: "Arbeitsspeicher", level: .ok, detail: "\(ramGB) GB")
                   : ramGB >= 8 ? Item(id: "ram", title: "Arbeitsspeicher", level: .warn, detail: "\(ramGB) GB – Vorschläge gehen, das Modell belegt aber gut 4 GB davon")
                   : Item(id: "ram", title: "Arbeitsspeicher", level: .bad, detail: "\(ramGB) GB – zu wenig für Wortvorschläge (ab 8 GB)"))

        // Platz: was noch geladen werden müsste
        var need: Int64 = 0
        if let m = ModelStore.selectedInfo, !ModelStore.installed(m) { need += m.size }
        if !StyleTrainer.isSetUp { need += 6_700_000_000 }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let free = ((try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage) ?? 0
        let freeText = "\(gb(free)) frei"
        items.append(free > need + 10_000_000_000 ? Item(id: "disk", title: "Speicherplatz", level: .ok, detail: freeText)
                   : free > need ? Item(id: "disk", title: "Speicherplatz", level: .warn, detail: "\(freeText) – wird knapp (Modell 4,5 GB, Training 6,7 GB)")
                   : Item(id: "disk", title: "Speicherplatz", level: .bad, detail: "\(freeText) – zu wenig für alles, was noch geladen werden müsste (\(gb(need)))"))

        items.append(trusted ? Item(id: "ax", title: "Bedienungshilfen", level: .ok, detail: "freigegeben")
                             : Item(id: "ax", title: "Bedienungshilfen", level: .bad, detail: "nicht freigegeben – kein Textcursor, kein Tab, keine Korrekturen", action: .accessibility))

        var ai = Item(id: "ai", title: "Apple Intelligence", level: .warn, detail: "braucht macOS 26 – Korrektur nur mit Wörterbuch")
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: ai = Item(id: "ai", title: "Apple Intelligence", level: .ok, detail: "bereit für die KI-Korrektur")
            case .unavailable(.appleIntelligenceNotEnabled):
                ai = Item(id: "ai", title: "Apple Intelligence", level: .warn, detail: "ausgeschaltet – Korrektur nur mit Wörterbuch", action: .appleIntelligence)
            case .unavailable(.modelNotReady): ai = Item(id: "ai", title: "Apple Intelligence", level: .warn, detail: "wird noch geladen …")
            case .unavailable(.deviceNotEligible): ai = Item(id: "ai", title: "Apple Intelligence", level: .bad, detail: "von diesem Mac nicht unterstützt – Korrektur nur mit Wörterbuch")
            default: ai = Item(id: "ai", title: "Apple Intelligence", level: .warn, detail: "nicht verfügbar – Korrektur nur mit Wörterbuch")
            }
        }
        #endif
        if !p.spellCheck && ai.level != .ok { ai = Item(id: "ai", title: ai.title, level: .info, detail: ai.detail + " (Rechtschreibung ist aus)") }
        items.append(ai)

        if !p.complete {
            items.append(Item(id: "model", title: "Vorschlags-Modell", level: .info, detail: "Wörter vorschlagen ist aus"))
        } else if ModelStore.selectedFile == nil {
            if let m = ModelStore.selectedInfo, ModelDownloader.shared.current?.id == m.id {
                items.append(Item(id: "model", title: "Vorschlags-Modell", level: .warn, detail: "wird geladen …"))
            } else {
                items.append(Item(id: "model", title: "Vorschlags-Modell", level: .bad, detail: "fehlt – ohne Modell keine Vorschläge",
                                  action: ModelStore.selectedInfo != nil && arm ? .loadModel : nil))
            }
        } else {
            let st = CompletionServer.shared.status
            let ready = CompletionServer.shared.url != nil || CompletionServer.shared.sleeping
            items.append(Item(id: "model", title: "Vorschlags-Modell", level: ready ? .ok : .warn, detail: st))
        }

        if !p.learnStyle {
            items.append(Item(id: "train", title: "Stil-Training", level: .info, detail: "Schreibstil lernen ist aus (optional)"))
        } else if StyleTrainer.isSetUp {
            items.append(Item(id: "train", title: "Stil-Training", level: .ok, detail: StyleTrainer.lastInfo != nil ? "eingerichtet und trainiert" : "eingerichtet, noch nicht trainiert"))
        } else {
            items.append(Item(id: "train", title: "Stil-Training", level: .info, detail: "nicht eingerichtet (optional)", action: arm ? .setupTraining : nil))
        }

        let login = SMAppService.mainApp.status == .enabled
        items.append(login ? Item(id: "login", title: "Bei Anmeldung starten", level: .ok, detail: "an")
                           : Item(id: "login", title: "Bei Anmeldung starten", level: .info, detail: "aus – Glubschi startet nicht von selbst", action: .loginItem))
        return items
    }
}

/// Sichern & Wiederherstellen: Einstellungen (inkl. Name und Statistik) und gemerkte Sätze in einer Datei.
/// Modelle und Training stecken nicht drin – die lädt Glubschi nach dem Wiederherstellen selbst neu.
enum Backup {
    static let kind = "Glubschi-Sicherung"
    static var domain: String { restoreDomain ?? Bundle.main.bundleIdentifier ?? "local.glubschi" }
    /// Nur für Tests: in einen anderen Einstellungs-Bereich wiederherstellen
    static var restoreDomain: String?

    static func data() throws -> Data {
        var settings = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        for k in settings.keys where k.hasPrefix("NSWindow Frame") || k.hasPrefix("NSNavPanel") || k.hasPrefix("NSSplitView") { settings[k] = nil }
        let sentences = StyleMemory.shared.entries.map { e -> [String: String] in
            var d = ["text": e.text]; if let a = e.app { d["app"] = a }; return d
        }
        let root: [String: Any] = ["kind": kind, "format": 1, "version": Glubschi.version, "date": Date(),
                                   "settings": settings, "sentences": sentences]
        return try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
    }

    static func write(to url: URL) throws {
        try data().write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)   // enthält deine Sätze
    }

    struct Result { let settings: Int; let newSentences: Int; let modelDownload: String? }

    /// Einspielen: Einstellungen ersetzen, Sätze zusammenführen
    static func restore(from url: URL) throws -> Result {
        let d = try Data(contentsOf: url)
        guard let root = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any],
              root["kind"] as? String == kind else {
            throw NSError(domain: "Glubschi", code: 1, userInfo: [NSLocalizedDescriptionKey: "Das ist keine Glubschi-Sicherung."])
        }
        let settings = root["settings"] as? [String: Any] ?? [:]
        UserDefaults.standard.setPersistentDomain(settings, forName: domain)
        let entries = (root["sentences"] as? [[String: String]] ?? []).compactMap { d in d["text"].map { StyleMemory.Entry(text: $0, app: d["app"]) } }
        let added = StyleMemory.shared.merge(entries)
        // Fehlendes Vorschlags-Modell gleich wieder laden
        var dl: String?
        if Prefs.shared.complete, let m = ModelStore.selectedInfo, !ModelStore.installed(m), ModelDownloader.shared.current == nil {
            ModelDownloader.shared.start(m); dl = m.name
        }
        return Result(settings: settings.count, newSentences: added, modelDownload: dl)
    }
}
