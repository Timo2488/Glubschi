// Glubschi – Einstellungsfenster: das Modell hinter allen Schaltern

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

final class SettingsModel: ObservableObject {
    private weak var app: AppDelegate?
    private var loading = false
    private var timer: Timer?

    @Published var name = "" { didSet { if !loading { Prefs.shared.userName = name } } }
    @Published var style: EyeStyle = .classic { didSet { if !loading { app?.applyStyle(style) } } }
    @Published var mode: MotionMode = .googly { didSet { if !loading { Prefs.shared.mode = mode } } }
    @Published var floating = false { didSet { if !loading { Prefs.shared.floating = floating; app?.applyFloating() } } }
    @Published var fashionShow = false { didSet { if !loading { Prefs.shared.fashionShow = fashionShow; if !fashionShow { app?.stopFashionShow() } } } }
    @Published var allScreens = true { didSet { if !loading { Prefs.shared.allScreens = allScreens; app?.applyFloating() } } }
    @Published var bubbles = true { didSet { if !loading { Prefs.shared.bubbles = bubbles } } }
    @Published var bubbleHoverHide = true { didSet { if !loading { Prefs.shared.bubbleHoverHide = bubbleHoverHide } } }
    @Published var quietInFullscreen = true { didSet { if !loading { Prefs.shared.quietInFullscreen = quietInFullscreen } } }
    @Published var sleepy = true { didSet { if !loading { Prefs.shared.sleepy = sleepy } } }
    @Published var timeMoods = true { didSet { if !loading { Prefs.shared.timeMoods = timeMoods } } }
    @Published var hiccups = true { didSet { if !loading { Prefs.shared.hiccups = hiccups } } }
    @Published var seasons = true { didSet { if !loading { Prefs.shared.seasons = seasons } } }
    @Published var workEndOn = false { didSet { if !loading { Prefs.shared.workEndOn = workEndOn } } }
    @Published var workEnd = Date() { didSet {
        if !loading {
            let c = Calendar.current.dateComponents([.hour, .minute], from: workEnd)
            Prefs.shared.workEnd = (c.hour ?? 17) * 60 + (c.minute ?? 0)
        }
    } }
    @Published var blinkOnClick = true { didSet { if !loading { Prefs.shared.blinkOnClick = blinkOnClick } } }
    @Published var chase = true { didSet { if !loading { Prefs.shared.chase = chase } } }
    @Published var chaseSize = 1.0 {
        didSet {
            guard !loading else { return }
            Prefs.shared.chaseSize = chaseSize
            if chaseMinSize > chaseSize { chaseMinSize = chaseSize }      // klein ≤ groß
        }
    }
    @Published var chaseMinSize = 0.55 {
        didSet {
            guard !loading else { return }
            if chaseMinSize > chaseSize { chaseMinSize = chaseSize; return }
            Prefs.shared.chaseMinSize = chaseMinSize
        }
    }
    @Published var typeStart = 8.0 { didSet { if !loading { Prefs.shared.typeStart = Int(typeStart.rounded()) } } }
    @Published var chaseSensitivity = 0.6 { didSet { if !loading { Prefs.shared.chaseSensitivity = chaseSensitivity } } }
    @Published var notifications = false { didSet { if !loading { Prefs.shared.notifications = notifications; app?.applyAccessibility() } } }
    @Published var followCaret = false { didSet { if !loading { Prefs.shared.followCaret = followCaret; app?.applyAccessibility() } } }
    @Published var spellCheck = false { didSet { if !loading { Prefs.shared.spellCheck = spellCheck } } }
    @Published var sparkle = true { didSet { if !loading { Prefs.shared.sparkle = sparkle } } }
    @Published var sparkleEdits = true { didSet { if !loading { Prefs.shared.sparkleEdits = sparkleEdits } } }
    @Published var typewriter = true { didSet { if !loading { Prefs.shared.typewriter = typewriter } } }
    @Published var suggestPunctuation = true { didSet { if !loading { Prefs.shared.suggestPunctuation = suggestPunctuation } } }
    @Published var contextSize = 600 { didSet { if !loading { Prefs.shared.contextSize = contextSize } } }
    @Published var sparkleColor = "bunt" { didSet { if !loading { Prefs.shared.sparkleColor = sparkleColor } } }
    @Published var spellAI = true { didSet { if !loading { Prefs.shared.spellAI = spellAI } } }
    @Published var spellTab = true { didSet { if !loading { Prefs.shared.spellTab = spellTab } } }
    @Published var spellPause = 30.0 { didSet { if !loading { Prefs.shared.spellPause = spellPause.rounded() } } }
    @Published var complete = false { didSet { if !loading { Prefs.shared.complete = complete; CompletionServer.shared.update(); if !complete { app?.watcher.hideCompletion() } } } }
    @Published var modelSaver = false { didSet { if !loading { Prefs.shared.modelSaver = modelSaver; if !modelSaver { CompletionServer.shared.noteUse() } } } }
    @Published var modelSaverMinutes = 10 { didSet { if !loading { Prefs.shared.modelSaverMinutes = modelSaverMinutes } } }
    @Published var modelSaverBatteryOnly = false { didSet { if !loading { Prefs.shared.modelSaverBatteryOnly = modelSaverBatteryOnly } } }
    @Published var modelSaverOnLock = true { didSet { if !loading { Prefs.shared.modelSaverOnLock = modelSaverOnLock } } }
    @Published var modelSaverOnSleep = true { didSet { if !loading { Prefs.shared.modelSaverOnSleep = modelSaverOnSleep } } }
    @Published var completeConfidence = 0.3 { didSet { if !loading { Prefs.shared.completeConfidence = completeConfidence } } }
    @Published var completeStatus = ""
    @Published var modelChoice = "gemma-3n" {
        didSet { if !loading && modelChoice != oldValue { ModelStore.selected = modelChoice; CompletionServer.shared.restart(); refreshStatus() } }
    }
    @Published var downloadTick = 0     // nur zum Neuzeichnen während eines Downloads
    @Published var learnStyle = false { didSet { if !loading { Prefs.shared.learnStyle = learnStyle } } }
    @Published var learnExcluded: [String] = [] {
        didSet { if !loading { Prefs.shared.learnExcluded = learnExcluded }; refreshExcludable() }
    }
    /// Laufende Apps für „App hinzufügen …“ – wird neu gebaut, sobald eine App startet oder endet
    @Published private(set) var excludableApps: [(id: String, name: String)] = []
    @Published var excludedStayHome = true { didSet { if !loading { Prefs.shared.excludedStayHome = excludedStayHome } } }
    @Published var learnedCount = 0
    @Published var learnLast = ""
    @Published var confirmForget = false
    @Published var useStyleAdapter = true { didSet { if !loading { Prefs.shared.useStyleAdapter = useStyleAdapter; CompletionServer.shared.restart() } } }
    @Published var styleStrength = 0.3 { didSet { if !loading { Prefs.shared.styleStrength = styleStrength } } }
    @Published var trainTick = 0
    @Published var confirmRemoveTraining = false
    @Published var backupMessage = ""
    @Published var debugOn = Debug.enabled
    @Published var checks: [SystemCheck.Item] = []
    private var lastCheckLog = ""
    var checkProblems: Int { checks.filter { $0.level == .bad }.count }

    func runChecks() {
        let t0 = CACurrentMediaTime()
        let new = SystemCheck.run(trusted: app?.watcher.trusted ?? AXIsProcessTrusted())
        if ProcessInfo.processInfo.environment["GLUBSCHI_CHECK_TIME"] != nil { fputs(String(format: "Systemcheck: %.0f ms\n", (CACurrentMediaTime() - t0) * 1000), stderr) }
        if new != checks { checks = new }
        // Fürs Fehlersuche-Protokoll nur bei Änderungen
        let summary = new.map { "\($0.level.dot) \($0.title): \($0.detail)" }.joined(separator: " | ")
        if summary != lastCheckLog { lastCheckLog = summary; Debug.log("Systemcheck", summary) }
    }

    func perform(_ a: SystemCheck.Action) {
        switch a {
        case .accessibility: openAccessibility()
        case .appleIntelligence:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") { NSWorkspace.shared.open(url) }
        case .loadModel: if let m = ModelStore.selectedInfo { ModelDownloader.shared.start(m) }
        case .setupTraining: StyleTrainer.shared.setUp()
        case .loginItem: setLaunchAtLogin(true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.runChecks() }
    }
    var debugInfo: String {
        guard Debug.enabled else { return "" }
        let left = Debug.until - Date().timeIntervalSince1970
        let size = ((try? FileManager.default.attributesOfItem(atPath: Debug.file.path)[.size] as? Int) ?? nil) ?? 0
        return String(format: "Läuft noch %.0f Std. · Protokoll %@", max(1, (left / 3600).rounded(.up)),
                      ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
    }
    func setDebug(_ on: Bool) { Debug.turn(on); debugOn = Debug.enabled }
    func openDebugLog() {
        if !FileManager.default.fileExists(atPath: Debug.file.path) { Debug.log("Start", "Protokoll geöffnet (noch leer)") }
        NSWorkspace.shared.open(Debug.file)
    }
    @Published var acceptKey: AcceptKey = .tab { didSet { if !loading { Prefs.shared.acceptKey = acceptKey } } }

    func exportBackup() {
        let panel = NSSavePanel()
        let day = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "Glubschi-Sicherung-\(day).glubschi"
        panel.allowedContentTypes = [.init(filenameExtension: "glubschi") ?? .propertyList]
        panel.message = "Enthält deine Einstellungen, deinen Namen, die Statistik und deine gemerkten Sätze."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Backup.write(to: url)
            backupMessage = "Gesichert ✓ – \(StyleMemory.shared.count) Sätze und alle Einstellungen in „\(url.lastPathComponent)“"
        } catch { backupMessage = "Sichern fehlgeschlagen: \(error.localizedDescription)" }
    }

    func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "glubschi") ?? .propertyList]
        panel.message = "Ersetzt deine Einstellungen und nimmt die gemerkten Sätze dazu."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let r = try Backup.restore(from: url)
            reload()
            app?.applyStyle(Prefs.shared.style)
            app?.applyFloating()
            app?.watcher.update()
            CompletionServer.shared.restart()
            var msg = "Wiederhergestellt ✓ – Einstellungen und \(r.newSentences) neue Sätze"
            if let m = r.modelDownload { msg += " · lädt jetzt „\(m)“" }
            if Prefs.shared.useStyleAdapter && !StyleTrainer.isSetUp && learnStyle { msg += " · Stil-Training: „Einrichten …“ drücken" }
            backupMessage = msg
        } catch { backupMessage = "Wiederherstellen fehlgeschlagen: \(error.localizedDescription)" }
    }

    func showLearned() {
        guard FileManager.default.fileExists(atPath: StyleMemory.file.path) else { return }
        NSWorkspace.shared.open([StyleMemory.file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    func forgetAll() {
        StyleMemory.shared.clear()
        learnedCount = 0
    }

    /// Hinzufügen/Entfernen immer auf der gespeicherten Liste – ein offenes Fenster mit altem Stand
    /// überschreibt so keine Einträge, die inzwischen dazugekommen sind
    func addExcluded(_ id: String) {
        var l = Prefs.shared.learnExcluded
        if !l.contains(id) { l.append(id) }
        learnExcluded = l
    }
    func removeExcluded(_ id: String) {
        learnExcluded = Prefs.shared.learnExcluded.filter { $0 != id }
    }

    func refreshExcludable() {
        excludableApps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? $0) } }
            .filter { !learnExcluded.contains($0.0) }      // auch Terminal & Co.: dort lernt er zwar nie, hilft aber sonst
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    /// „Andere App …“: Programme im Finder-Dialog auswählen – auch solche, die gerade nicht laufen
    func pickExcludedApps() {
        let panel = NSOpenPanel()
        panel.title = "Apps auswählen, in denen Glubschi nicht hilft"
        panel.prompt = "Hinzufügen"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let add = { [weak self] (urls: [URL]) in
            guard let self else { return }
            for url in urls {
                guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                      !self.learnExcluded.contains(id) else { continue }
                self.addExcluded(id)
            }
        }
        if let w = app?.settingsWindow, w.isVisible {
            panel.beginSheetModal(for: w) { if $0 == .OK { add(panel.urls) } }
        } else if panel.runModal() == .OK { add(panel.urls) }
    }

    static func appIcon(_ id: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }

    static func appName(_ id: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return id
    }
    @Published var confirmDelete: ModelInfo?

    func downloadSelected() {
        guard let m = ModelStore.selectedInfo else { return }
        ModelDownloader.shared.onChange = { [weak self] in self?.downloadTick += 1; self?.refreshStatus() }
        ModelDownloader.shared.start(m)
    }

    func chooseOwnModel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "gguf") ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = "Eine .gguf-Modelldatei für llama.cpp wählen"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { modelChoice = url.path }
    }

    func deleteModel(_ m: ModelInfo) {
        if ModelStore.selected == m.id { CompletionServer.shared.stop() }
        ModelStore.delete(m)
        CompletionServer.shared.update()
        refreshStatus()
        downloadTick += 1
    }
    @Published var spellStatus = ""
    @Published var spellStats = ""
    @Published var benchSummary = ""
    @Published var benchProgress: (Int, Int)?

    func runBench() {
        guard benchProgress == nil else { return }
        benchProgress = (0, SpellBench.cases.count)
        Task { @MainActor in
            let r = await SpellBench.run { done, all in self.benchProgress = (done, all) }
            let df = DateFormatter()
            df.dateStyle = .short; df.timeStyle = .short
            Prefs.shared.spellBenchSummary = "Selbsttest vom \(df.string(from: Date())) (\(SpellAI.enabled ? "mit Apple-KI" : "nur Wörterbuch"), \(Int(r.seconds)) s):\n" + r.summary
            benchSummary = Prefs.shared.spellBenchSummary
            benchProgress = nil
        }
    }

    func resetStats() {
        let p = Prefs.shared
        p.spellShown = 0; p.spellAccepted = 0; p.spellShownAI = 0; p.spellAcceptedAI = 0
        p.completeShown = 0; p.completeAccepted = 0
        refreshStatus()
    }
    @Published var frameMode: FrameMode = .auto { didSet { if !loading { Prefs.shared.frameMode = frameMode } } }
    @Published var launchAtLogin = false
    @Published var caretStatus = ""
    @Published var frameStatus = ""
    @Published var notchHint = false

    init(app: AppDelegate) {
        self.app = app
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.refreshExcludable() }
        }
        refreshExcludable()
    }

    func reload() {
        loading = true
        let p = Prefs.shared
        name = p.userName; style = p.style; mode = p.mode
        floating = p.floating; allScreens = p.allScreens; fashionShow = p.fashionShow; bubbles = p.bubbles; quietInFullscreen = p.quietInFullscreen; bubbleHoverHide = p.bubbleHoverHide
        sleepy = p.sleepy; timeMoods = p.timeMoods; hiccups = p.hiccups; seasons = p.seasons; workEndOn = p.workEndOn
        workEnd = Calendar.current.date(bySettingHour: p.workEnd / 60, minute: p.workEnd % 60, second: 0, of: Date()) ?? Date(); blinkOnClick = p.blinkOnClick; chase = p.chase
        useStyleAdapter = p.useStyleAdapter
        styleStrength = p.styleStrength
        acceptKey = p.acceptKey
        chaseSize = p.chaseSize; chaseMinSize = p.chaseMinSize; chaseSensitivity = p.chaseSensitivity
        typeStart = Double(p.typeStart)
        notifications = p.notifications; followCaret = p.followCaret; spellCheck = p.spellCheck; sparkle = p.sparkle; sparkleEdits = p.sparkleEdits; typewriter = p.typewriter; sparkleColor = p.sparkleColor; suggestPunctuation = p.suggestPunctuation; contextSize = p.contextSize; spellAI = p.spellAI; spellTab = p.spellTab; spellPause = p.spellPause; frameMode = p.frameMode
        complete = p.complete; completeConfidence = p.completeConfidence; modelChoice = ModelStore.selected
        modelSaver = p.modelSaver; modelSaverMinutes = p.modelSaverMinutes; modelSaverBatteryOnly = p.modelSaverBatteryOnly
        modelSaverOnLock = p.modelSaverOnLock; modelSaverOnSleep = p.modelSaverOnSleep
        learnStyle = p.learnStyle; learnExcluded = p.learnExcluded; excludedStayHome = p.excludedStayHome
        launchAtLogin = SMAppService.mainApp.status == .enabled
        loading = false
        runChecks()
        refreshStatus()
        if timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshStatus() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private var checkTick = 0
    func refreshStatus() {
        // Nur solange die Einstellungen offen sind – sonst kostet das alle 3 s einen Systemcheck für nichts
        guard app?.settingsWindow?.isVisible == true else { return }
        if debugOn != Debug.enabled { debugOn = Debug.enabled }
        checkTick += 1
        if checkTick % 3 == 0 { runChecks() }
        guard let app else { return }
        if caretStatus != app.caretStatus { caretStatus = app.caretStatus }
        if frameStatus != app.frameStatus { frameStatus = app.frameStatus }
        if spellStatus != app.spellStatus { spellStatus = app.spellStatus }
        let p = Prefs.shared
        let stats: String = {
            guard p.spellShown > 0 else { return "Noch keine Kommentare." }
            func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "–" : "\(Int((Double(a) / Double(b) * 100).rounded())) %" }
            var t = "\(p.spellShown) Kommentare · \(p.spellAccepted) mit Tab übernommen (\(pct(p.spellAccepted, p.spellShown)))"
            if p.spellShownAI > 0 { t += "\ndavon von der KI: \(p.spellShownAI), übernommen \(p.spellAcceptedAI) (\(pct(p.spellAcceptedAI, p.spellShownAI)))" }
            return t
        }()
        if spellStats != stats { spellStats = stats }
        if benchSummary != p.spellBenchSummary { benchSummary = p.spellBenchSummary }
        var cs = CompletionServer.shared.status
        let last = app.watcher.completionLast; if !last.isEmpty { cs += "\n" + last }
        if learnedCount != StyleMemory.shared.count { learnedCount = StyleMemory.shared.count }
        if learnLast != app.watcher.learnLast { learnLast = app.watcher.learnLast }
        if StyleTrainer.shared.phase == .running { trainTick &+= 1 }
        if p.completeShown > 0 {
            cs += " · \(p.completeShown) Vorschläge, \(p.completeAccepted) übernommen (\(Int((Double(p.completeAccepted) / Double(p.completeShown) * 100).rounded())) %)"
        }
        if completeStatus != cs { completeStatus = cs }
        if notchHint != app.notchHint { notchHint = app.notchHint }
    }

    func setLaunchAtLogin(_ on: Bool) {
        app?.toggleLogin()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func openAccessibility() { app?.openAccessibility() }
    func showTab(_ t: SettingsTab) { app?.selectSettingsTab(t) }
    func sayHello() { app?.sayHello() }
}
