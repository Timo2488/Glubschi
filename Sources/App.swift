// Glubschi – App: Menüleiste, Menü, Fenster, schwebende Augen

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

final class Floater {
    let screenID: String
    let panel: NSPanel
    let eyes: EyesView
    var dodgeFrom: NSPoint?     // Platz vor dem Ausweichen
    var dodgeTo: NSPoint?
    var flight: (from: NSPoint, to: NSPoint, t0: Double)?    // Anflug nach Schreibtischwechsel
    init(screenID: String, panel: NSPanel, eyes: EyesView) {
        self.screenID = screenID
        self.panel = panel
        self.eyes = eyes
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let brain = Brain()
    lazy var watcher = Watcher(brain: brain)
    let bubble = Bubble()
    lazy var chase = Chase(brain: brain)
    private var testStart: Double = -1
    private var testSwitched = false
    var statusItem: NSStatusItem!
    var statusEyes: EyesView!
    var floaters: [Floater] = []
    var timer: Timer?
    var lastTick = CACurrentMediaTime()
    var monitors: [Any] = []

    func applicationWillTerminate(_ note: Notification) {
        CompletionServer.shared.stop()
    }

    /// Wird Glubschi von außen beendet (kill, Abmelden), den Modell-Server mitnehmen
    private var signalSources: [DispatchSourceSignal] = []
    private func stopServerOnSignals() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { CompletionServer.shared.stop(); exit(0) }
            src.resume()
            signalSources.append(src)
        }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // Wie auch immer Glubschi endet (auch exit() in Testmodi): den Modell-Server nie verwaist zurücklassen
        atexit { CompletionServer.shared.stop() }
        if Debug.enabled { Debug.log("Start", "Glubschi gestartet (Fehlersuche läuft)"); Debug.startWatchdog() }
        // Vorschau-Modus für Entwickler: GLUBSCHI_SNAPSHOT=/pfad/bild.png
        if let spec = ProcessInfo.processInfo.environment["GLUBSCHI_DOWNLOAD_TEST"] {
            // Download-Ablauf mit kleiner Datei prüfen: "url|größe|sha256"
            let p = spec.split(separator: "|").map(String.init)
            let m = ModelInfo(id: "test", name: "Testdatei", note: "", file: "download-test.txt", url: p[0], size: Int64(p[1])!,
                              sha256: p[2], license: "", licenseURL: "")
            ModelDownloader.shared.onChange = {
                let d = ModelDownloader.shared
                fputs("\(d.message) \(String(format: "%.0f %%", d.progress * 100))\n", stderr)
                if d.current == nil {
                    fputs("Installiert: \(ModelStore.installed(m))\n", stderr)
                    ModelStore.delete(m)
                    exit(0)
                }
            }
            ModelDownloader.shared.start(m)
            return
        }
        if let file = ProcessInfo.processInfo.environment["GLUBSCHI_BACKUP_TEST"] {
            // Sichern (echte Einstellungen, nur lesen), dann in einen Test-Bereich + Test-Satzdatei wiederherstellen und vergleichen
            do {
                let real = UserDefaults.standard.persistentDomain(forName: Backup.domain) ?? [:]
                let n = StyleMemory.shared.count
                try Backup.write(to: URL(fileURLWithPath: file))
                let size = (try? FileManager.default.attributesOfItem(atPath: file)[.size] as? Int) ?? 0
                fputs("Gesichert: \(real.count) Einstellungen, \(n) Sätze, \(size) Bytes\n", stderr)
                StyleMemory.shared.clear()
                Backup.restoreDomain = "local.glubschi.sicherungstest"
                let r = try Backup.restore(from: URL(fileURLWithPath: file))
                let back = UserDefaults.standard.persistentDomain(forName: Backup.domain) ?? [:]
                let same = NSDictionary(dictionary: back).isEqual(to: real.filter { !$0.key.hasPrefix("NSWindow Frame") })
                fputs("Wiederhergestellt: \(r.settings) Einstellungen (gleich: \(same)), \(r.newSentences) Sätze, Modell-Download: \(r.modelDownload ?? "nicht nötig")\n", stderr)
                let again = try Backup.restore(from: URL(fileURLWithPath: file))
                fputs("Zweites Mal: \(again.newSentences) neue Sätze (doppelte übersprungen) · jetzt \(StyleMemory.shared.count)\n", stderr)
                UserDefaults.standard.removePersistentDomain(forName: Backup.domain)
                do { _ = try Backup.restore(from: URL(fileURLWithPath: "/etc/hosts")) } catch { fputs("Falsche Datei: \(error.localizedDescription)\n", stderr) }
                UserDefaults.standard.removePersistentDomain(forName: Backup.domain)
            } catch { fputs("Fehler: \(error)\n", stderr) }
            exit(0)
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_SETUP_TEST"] != nil {
            let t = StyleTrainer.shared
            fputs("vorher eingerichtet: \(StyleTrainer.isSetUp)\n", stderr)
            t.setUp()
            var last = ""
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { timer in
                let line = "\(t.phase) · \(t.step)"
                if line != last { fputs(line + "\n", stderr); last = line }
                if t.phase != .running { timer.invalidate(); fputs("eingerichtet: \(StyleTrainer.isSetUp)\n", stderr); exit(t.phase == .failed ? 1 : 0) }
            }
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_TRAIN_TEST"] != nil {
            // Training über die App auslösen (mit GLUBSCHI_STYLE_FILE / GLUBSCHI_ADAPTER auf Testdateien)
            let t = StyleTrainer.shared
            fputs("eingerichtet: \(StyleTrainer.isSetUp) · Skript: \(StyleTrainer.script.path)\n", stderr)
            t.train()
            var last = ""
            Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
                let line = "\(t.phase) · \(t.step) · \(Int(t.progress * 100)) %"
                if line != last { fputs(line + "\n", stderr); last = line }
                if t.phase != .running {
                    if let i = StyleTrainer.lastInfo { fputs("Info: \(i.sentences) Sätze, Prüfwert \(i.lossBefore ?? -1) → \(i.lossAfter ?? -1)\n", stderr) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        fputs("Server: \(CompletionServer.shared.status)\n", stderr)
                        exit(t.phase == .failed ? 1 : 0)
                    }
                }
            }
            return
        }
        if Watcher.learnTest {
            watcher.runLearnTest()
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_COMPLETE_TEST"] != nil {
            CompletionServer.shared.start()
            watcher.runCompleteTest(snapshot: ProcessInfo.processInfo.environment["GLUBSCHI_COMPLETE_SNAPSHOT"])
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_FUN_TEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                Prefs.shared.bubbles = true
                self.brain.tick(dt: 1, mouse: .zero)
                self.watcher.runFunTest()
                exit(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_QUIET_TEST"] != nil { QuietTest.run(); return }
        if ProcessInfo.processInfo.environment["GLUBSCHI_FLOW_TEST"] != nil {
            watcher.update()            // echte Tastatur-Beobachtung wie im Alltag
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.watcher.runFlowTest() }
            return
        }
        if let name = ProcessInfo.processInfo.environment["GLUBSCHI_AX_DUMP"] {
            // Testmodus: was eine App über ihr aktives Textfeld verrät (nur Namen und Länge, kein Inhalt außer den letzten 30 Zeichen)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { fputs(self.watcher.axDump(appName: name) + "\n", stderr); exit(0) }
            return
        }
        if let out = ProcessInfo.processInfo.environment["GLUBSCHI_SPARKLE_TEST"] {
            // Funkeln anschauen: Fenster mit Text, beide Arten nacheinander, Bildschirmfotos in Zeitlupe
            let w = NSWindow(contentRect: NSRect(x: 400, y: 500, width: 420, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
            let label = NSTextField(labelWithString: "Das ist richtig und schön")
            label.font = .systemFont(ofSize: 20)
            label.frame = NSRect(x: 30, y: 45, width: 360, height: 30)
            w.contentView?.addSubview(label)
            w.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let full = (label.stringValue as NSString)
                let font = label.font!
                let x0 = full.substring(to: 8).size(withAttributes: [.font: font]).width
                let wd = (("richtig") as NSString).size(withAttributes: [.font: font]).width
                let inWin = label.convert(NSRect(x: x0 + 2, y: 3, width: wd, height: 24), to: nil)
                let word = w.convertToScreen(inWin)
                let shot = NSRect(x: 380, y: 480, width: 460, height: 140)
                let h = NSScreen.screens[0].frame.height
                _ = (shot, h)
                func capture(_ name: String) { Sparkle.shared.snapshot(to: out + name + ".png", label: "richtig") }
                let k = Sparkle.slow
                let cases: [(String, String)] = [("normal", "rcihtgi"), ("vertauscht", "rihctig"), ("zuviel", "richtiig"),
                                                 ("fehlt", "richig"), ("falsch", "rochtig")]
                func play(_ n: Int) {
                    guard n < cases.count else {
                        Sparkle.shared.show(Sparkle.spread("richtig", over: word, strong: Array(repeating: true, count: 7)), kind: .add, word: "richtig")
                        for (i, at) in [0.1, 0.22, 0.35, 0.5].enumerated() {
                            DispatchQueue.main.asyncAfter(deadline: .now() + at * k) { capture("-add\(i + 1)") }
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 * k) { exit(0) }
                        return
                    }
                    let (name, wrong) = cases[n]
                    let letters = Sparkle.spread("richtig", over: word, strong: Sparkle.changed(from: wrong, to: "richtig"))
                    Sparkle.shared.show(letters, kind: .fix, word: "richtig", edit: Sparkle.edit(from: wrong, to: "richtig"))
                    for (i, at) in [0.1, 0.22, 0.35, 0.5].enumerated() {
                        DispatchQueue.main.asyncAfter(deadline: .now() + at * k) { capture("-\(name)\(i + 1)") }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.3 * k) { play(n + 1) }
                }
                play(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_FIELDPROBE"] != nil {
            watcher.runFieldProbe()
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_MARKERPROBE"] != nil {
            watcher.runMarkerProbe()
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_KEYPROBE"] != nil {
            watcher.runKeyProbe()
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_TAB_TEST"] != nil {
            watcher.runTabTest()
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_TYPE_TEST"] != nil {
            watcher.runTypeTest()
            return
        }
        if let s = ProcessInfo.processInfo.environment["GLUBSCHI_CLEAN_TEST"] {
            for t in s.split(separator: "|").map(String.init) {
                guard let sent = Speller.lastSentenceForLearning(in: t) else { fputs("(kein Satzende) „\(t)“\n", stderr); continue }
                fputs("„\(sent)“ → \(Speller.typoForLearning(in: sent).map { "weglassen („\($0)“)" } ?? "lernen")\n", stderr)
            }
            exit(0)
        }
        if let s = ProcessInfo.processInfo.environment["GLUBSCHI_RULES"] {
            for t in Rules.tokens(s) { fputs("\(t.text) [\(t.tag?.rawValue ?? "?")] Satzanfang: \(t.atSentenceStart)\n", stderr) }
            fputs("Regel: \(Rules.check(sentence: s).map { "\($0.wrong) → \($0.right)" } ?? "nichts")\n", stderr)
            exit(0)
        }
        if let lines = ProcessInfo.processInfo.environment["GLUBSCHI_STYLE_TEST"] {
            // Testmodus: Sätze lernen (durch | getrennt), dann Vorschläge mit und ohne Stil vergleichen
            StyleMemory.shared.clear()
            lines.split(separator: "|").forEach { StyleMemory.shared.learn(String($0)) }
            fputs("Gemerkt: \(StyleMemory.shared.count) Sätze\n", stderr)
            CompletionServer.shared.start()
            Task { @MainActor in
                while CompletionServer.shared.url == nil { try? await Task.sleep(nanoseconds: 300_000_000) }
                for ctx in (ProcessInfo.processInfo.environment["GLUBSCHI_STYLE_ASK"] ?? "").split(separator: "|").map(String.init) {
                    Completer.styleOverride = false
                    let plain = await Completer.suggestion(ctx, words: 4)?.text ?? "–"
                    Completer.styleOverride = true
                    let t0 = CACurrentMediaTime()
                    let styled = await Completer.suggestion(ctx, words: 4)?.text ?? "–"
                    fputs(String(format: "„%@“  ohne Stil: ⟨%@⟩  mit Stil: ⟨%@⟩ (%.2f s)\n", ctx, plain, styled, CACurrentMediaTime() - t0), stderr)
                }
                StyleMemory.shared.clear()
                CompletionServer.shared.stop()
                exit(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_COMPLETE_BENCH"] != nil {
            Completer.styleOverride = ProcessInfo.processInfo.environment["GLUBSCHI_STYLE_FILE"] != nil
            if LocalLLM.url == nil, ProcessInfo.processInfo.environment["GLUBSCHI_COMPLETE_APPLE"] == nil { CompletionServer.shared.start() }
            Task { @MainActor in
                if LocalLLM.url == nil, ProcessInfo.processInfo.environment["GLUBSCHI_COMPLETE_APPLE"] == nil {
                    while CompletionServer.shared.url == nil { try? await Task.sleep(nanoseconds: 300_000_000) }
                }
                fputs("Modell: \(CompletionServer.shared.url != nil ? CompletionServer.shared.modelName : SpellAI.statusText)\n", stderr)
                await CompleteBench.run()
                CompletionServer.shared.stop()
                exit(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["GLUBSCHI_SPELL_BENCH"] != nil {
            fputs("Apple-KI: \(SpellAI.statusText)\n", stderr)
            Task { @MainActor in
                let r = await SpellBench.run()
                r.details.forEach { fputs($0 + "\n", stderr) }
                fputs(String(format: "\n%@\n(%.0f s)\n", r.summary, r.seconds), stderr)
                exit(0)
            }
            return
        }
        if Speller.test {
            Speller.runTest(snapshot: ProcessInfo.processInfo.environment["GLUBSCHI_SPELL_SNAPSHOT"])
            Speller.runSentenceTest()
            return
        }
        stopServerOnSignals()
        CompletionServer.shared.update()
        if let text = ProcessInfo.processInfo.environment["GLUBSCHI_BUBBLE_TEST"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [self] in
                if let w = statusItem.button?.window { fputs("Augen in der Menüleiste: \(NSStringFromRect(w.frame)) · verdeckt: \(statusItemHidden())\n", stderr) }
                fputs("Schwebende Augen sichtbar: \(floaters.filter { $0.panel.isVisible && $0.panel.alphaValue > 0 }.map { NSStringFromRect($0.panel.frame) })\n", stderr)
                fputs("Jagd: \(chase.anchorRect.map(NSStringFromRect) ?? "zu Hause")\n", stderr)
                showBubble(text)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    let t = Process()
                    t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    t.arguments = ["-x", "-R0,0,1512,140", ProcessInfo.processInfo.environment["GLUBSCHI_BUBBLE_SNAPSHOT"] ?? "/tmp/blase.png"]
                    try? t.run(); t.waitUntilExit()
                    exit(0)
                }
            }
        }
        if let path = ProcessInfo.processInfo.environment["GLUBSCHI_ICON"] {
            PressImages.icon(path)
            exit(0)
        }
        if let dir = ProcessInfo.processInfo.environment["GLUBSCHI_PRESS"] {
            PressImages.render(to: dir)
            exit(0)
        }
        if let path = ProcessInfo.processInfo.environment["GLUBSCHI_SNAPSHOT"] {
            Snapshot.render(to: path)
            exit(0)
        }
        statusItem = NSStatusBar.system.statusItem(withLength: itemLength)
        let button = statusItem.button!
        statusEyes = EyesView(brain: brain, large: false)
        statusEyes.frame = button.bounds
        statusEyes.autoresizingMask = [.width, .height]
        button.addSubview(statusEyes)
        if Seasons.test, let t = ProcessInfo.processInfo.environment["GLUBSCHI_STYLE_SET"], let st = EyeStyle(rawValue: t) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                fputs("Auswählbar: \(EyeStyle.available.map(\.title).joined(separator: ", "))\n", stderr)
                self?.applyStyle(st)
            }
        }
        if let mode = ProcessInfo.processInfo.environment["GLUBSCHI_HICCUP_TEST"] {   // 1 = anstupsen, 2 = auslaufen lassen
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.brain.startHiccups() }
            if mode == "1" { DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.brain.poke() } }
        }
        if let path = ProcessInfo.processInfo.environment["GLUBSCHI_BAR_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                BarSnapshot.render(to: path, style: EyeStyle(rawValue: ProcessInfo.processInfo.environment["GLUBSCHI_STYLE_PICK"] ?? "") ?? .astronaut)
                exit(0)
            }
        }
        button.setAccessibilityLabel("Glubschi")

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Testmodus: Einstellungsfenster als Bild speichern (GLUBSCHI_SETTINGS_SNAPSHOT=pfad.png)
        // Einstellungsfenster gleich beim Start unsichtbar vorbereiten (dann öffnet es ohne Ruckeln)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.prepareSettingsWindow(prewarm: true) }
        if ProcessInfo.processInfo.environment["GLUBSCHI_CHECK_TIME"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.openSettings() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.settingsWindow?.close(); self?.openSettings() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(0) }
        }
        // Testmodus: Menü öffnen und als Bild speichern (GLUBSCHI_MENU_SNAPSHOT=pfad.png)
        if let path = ProcessInfo.processInfo.environment["GLUBSCHI_MENU_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                let m = self.buildMenu()
                let shot = Timer(timeInterval: 0.6, repeats: false) { _ in
                    // Das Menü ist ein Fenster dieses Programms – es zu fotografieren braucht keine Bildschirm-Freigabe
                    let wins = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Menu") }
                    if let v = wins.last?.contentView?.superview ?? wins.last?.contentView,
                       let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)   // ohne Symbole – die zeichnet macOS in eigenen Ebenen
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    } else { fputs("kein Menüfenster: \(NSApp.windows.map { String(describing: type(of: $0)) })\n", stderr) }
                    m.cancelTracking()
                    exit(0)
                }
                RunLoop.main.add(shot, forMode: .common)
                m.popUp(positioning: nil, at: NSPoint(x: 200, y: 600), in: nil)
            }
        }
        if let path = ProcessInfo.processInfo.environment["GLUBSCHI_SETTINGS_SNAPSHOT"] {
            openSettings()
            if let t = ProcessInfo.processInfo.environment["GLUBSCHI_SETTINGS_TAB"].flatMap(Int.init).flatMap(SettingsTab.init) {
                selectSettingsTab(t)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                if ProcessInfo.processInfo.environment["GLUBSCHI_SETTINGS_SCROLL"] != nil,
                   let scroll = self?.settingsWindow?.contentView.flatMap(Self.findScrollView) {
                    let y = Double(ProcessInfo.processInfo.environment["GLUBSCHI_SETTINGS_SCROLL"] ?? "") ?? 380
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let c = self?.settingsWindow?.contentView, let v = c.superview ?? Optional(c),
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                exit(0)
            }
        }
        // Blase mit der Maus weggewischt: Dann gilt auch die Korrektur darin nicht mehr (Tab ist wieder ein normales Tab)
        bubble.onMouseDismiss = { [weak self] in self?.watcher.dropFixOffer() }
        brain.thinkBubble = { [weak self] text in
            self?.showBubble(text, thought: true)
            if Chase.test || Speller.test { fputs("  Gedanke: „\(BubbleView.plain(text))“\n", stderr) }
        }
        brain.say = { [weak self] text in
            self?.showBubble(text)
            if Chase.test, let self {
                let a = self.bubbleAnchor().map { String(format: "(%.0f,%.0f)", $0.0.midX, $0.0.midY) } ?? "KEIN ANKER"
                fputs("  Spruch: „\(text)“  Anker \(a)\n", stderr)
            }
        }

        syncFloaters()
        lastSpaces = Spaces.currentIndices()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.spaceChanged(); self?.checkFullscreen() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.syncFloaters() }

        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        // Klicks irgendwo auf dem Bildschirm (braucht keine Bedienungshilfen-Rechte)
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            self?.brain.click()
            self?.watcher.hideCompletion()      // Klick versetzt evtl. den Cursor: Vorschlag passt nicht mehr
        }) { monitors.append(m) }

        watcher.update()
        // Netzteil rein/raus: Bildrate passt sich an (Automatik), die Augen kommentieren das
        Power.shared.onChange = { [weak self] onAC in
            guard let self, Prefs.shared.frameMode == .auto else { return }
            if onAC {
                self.brain.surprise(1.2)
                self.brain.speak(Lines.pluggedIn, force: true)
            } else {
                self.brain.speak(Lines.unplugged, force: true)
            }
        }
        Power.shared.start()
        // Energiesparmodus des Vorschlags-Modells: alle 30 s nachsehen (im Test jede Sekunde)
        let saverTimer = Timer(timeInterval: CompletionServer.saverTest != nil ? 1 : 30, repeats: true) { _ in CompletionServer.shared.checkSaver() }
        RunLoop.main.add(saverTimer, forMode: .common)
        // Gesperrt, anderer Benutzer oder Mac schläft ein: sofort entladen. Zuklappen allein zählt nicht –
        // dann geht der Mac nur schlafen, wenn kein externer Bildschirm dranhängt.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            if Prefs.shared.modelSaverOnLock { CompletionServer.shared.sleepNow(because: "Bildschirm gesperrt") }
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in
            if Prefs.shared.modelSaverOnLock { CompletionServer.shared.sleepNow(because: "anderer Benutzer angemeldet") }
        }
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            if Prefs.shared.modelSaverOnSleep { CompletionServer.shared.sleepNow(because: "Mac geht in den Ruhezustand") }
        }
        if let secs = CompletionServer.saverTest {
            // Test: nach dem Einschlafen einmal „tippen“, dann beenden
            DispatchQueue.main.asyncAfter(deadline: .now() + secs + 25) { CompletionServer.shared.noteUse() }
            DispatchQueue.main.asyncAfter(deadline: .now() + secs + 45) {
                fputs("Ende: \(CompletionServer.shared.status)\n", stderr); CompletionServer.shared.stop(); exit(0)
            }
        }

        chase.pickHome = { [weak self] in self?.chaseHome() }

        // Testmodus: echten Textcursor abfragen, als würde getippt (GLUBSCHI_CARET_TEST=1)
        if ProcessInfo.processInfo.environment["GLUBSCHI_CARET_TEST"] != nil {
            fputs("Bedienungshilfen-Freigabe: \(watcher.trusted ? "ja" : "nein")\n", stderr)
            if let name = ProcessInfo.processInfo.environment["GLUBSCHI_CARET_APP"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { fputs("Probe: " + self.watcher.probe(appName: name) + "\n", stderr) }
            }
            var n = 0
            Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self else { return }
                n += 1
                let r = self.watcher.simulateTyping()
                if n % 4 == 0 {
                    fputs(String(format: "t=%4.1f  %@  Jagd=%@  %@\n", Double(n) / 4, r, "\(self.chase.state)", self.chase.debugPositions), stderr)
                }
                if n > 48 { exit(0) }
            }
        }

        // Passwort-Schutz: Bei sicherer Eingabe (Passwortfelder) Augen zu
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.watcher.checkPrivacy() }
        // Vollbild: still sein (einmal pro Sekunde prüfen)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkFullscreen() }
        if ProcessInfo.processInfo.environment["GLUBSCHI_FULLSCREEN_TEST"] != nil {
            var n = 0
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                n += 1
                let t0 = CACurrentMediaTime()
                let fs = Fullscreen.frontmostIsFullscreen()
                fputs(String(format: "t=%2d  %@  Vollbild=%@  (%.1f ms)\n", n,
                             NSWorkspace.shared.frontmostApplication?.localizedName ?? "?", fs ? "ja" : "nein",
                             (CACurrentMediaTime() - t0) * 1000), stderr)
                if n >= 10 { exit(0) }
            }
        }

        // Mitteilungszentrale kann neu starten → gelegentlich neu verbinden
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.watcher.update() }

        // Versteckt hinter der Notch / Menüleiste zu voll? Dann schweben die Augen von selbst.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            if self.statusItemHidden() && UserDefaults.standard.object(forKey: "floating") == nil {
                Prefs.shared.floating = true
                self.syncFloaters()
            }
        }
    }

    var itemLength: CGFloat { [1: 26, 2: 40, 3: 50][Prefs.shared.style.count] ?? 40 }

    func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.001, now - lastTick))
        lastTick = now

        let mouse = Chase.test ? testMouse(now) : NSEvent.mouseLocation
        let visible = floaters.filter { $0.panel.isVisible }
        if let nearest = visible.min(by: { distance($0.panel.frame, mouse) < distance($1.panel.frame, mouse) }) {
            brain.anchor = CGPoint(x: nearest.panel.frame.midX, y: nearest.panel.frame.midY)
        } else if let w = statusItem.button?.window {
            brain.anchor = CGPoint(x: w.frame.midX, y: w.frame.midY)
        }
        brain.tick(dt: dt, mouse: mouse)
        statusEyes.step(dt: dt)
        updateFlights()
        for f in floaters { f.eyes.step(dt: dt) }
        chase.step(dt: dt)
        updateFashionShow(now)
        dodgeText()
        bubble.follow()
        brain.endFrame()
        if EyesView.debug && Int(now) != Int(now - dt) {
            fputs("Ebenen-Updates/s: \(EyesView.applyCount)\n", stderr); EyesView.applyCount = 0
        }
    }

    private func distance(_ r: NSRect, _ p: NSPoint) -> CGFloat { hypot(r.midX - p.x, r.midY - p.y) }

    /// Startplatz für die Jagd: schwebende Augen auf dem Bildschirm mit der Maus, sonst die Menüleiste.
    func chaseHome() -> ChaseHome? {
        let mouse = NSEvent.mouseLocation
        let visible = floaters.filter { $0.panel.isVisible && $0.panel.alphaValue > 0 }
        if let f = visible.first(where: { $0.panel.screen?.frame.contains(mouse) == true }) ?? visible.first {
            return ChaseHome(centers: { [weak f] in
                guard let f else { return [] }
                return f.eyes.eyeRects().map { CGPoint(x: f.panel.frame.minX + $0.midX, y: f.panel.frame.minY + $0.midY) }
            }, setHidden: { [weak f] hidden in
                f?.panel.alphaValue = hidden ? 0 : 1
                f?.panel.ignoresMouseEvents = hidden
            }, eyeDiameter: { [weak f] in f?.eyes.eyeRects().first?.width ?? 72 })
        }
        guard let eyes = statusEyes, eyes.window != nil else { return nil }
        return ChaseHome(centers: { [weak eyes] in
            guard let eyes, let w = eyes.window else { return [] }
            return eyes.eyeRects().map { r in
                let inWindow = eyes.convert(r, to: nil)
                return CGPoint(x: w.frame.minX + inWindow.midX, y: w.frame.minY + inWindow.midY)
            }
        }, setHidden: { [weak eyes] hidden in eyes?.isHidden = hidden },
           eyeDiameter: { [weak eyes] in eyes?.eyeRects().first?.width ?? 17 })
    }

    /// Testmodus: künstliche Maus – erst Ruhe, dann wilde Kreise, dann Stillstand.
    private func testMouse(_ now: Double) -> NSPoint {
        if testStart < 0 { testStart = now }
        let t = now - testStart
        let c = NSScreen.main.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero
        let pos: NSPoint
        if t < 1 {
            pos = c
        } else if t < 4.5 {
            let a = (t - 1) * 2 * .pi / 1.2
            pos = NSPoint(x: c.x + 380 * cos(a), y: c.y + 260 * sin(a))
        } else {
            pos = NSPoint(x: c.x + 380 * cos(3.5 * 2 * .pi / 1.2), y: c.y + 260 * sin(3.5 * 2 * .pi / 1.2))
        }
        // Ab 14 s: künstliches Tippen – die Schreibstelle wandert 4 s lang nach rechts
        if t > 14 && t < 18 && Int(t * 4) != Int((t - 1.0 / 60) * 4) {
            brain.noteKey(); brain.noteKey()   // 8 Zeichen/s = schnelles Tippen
            brain.noteCaret(NSRect(x: c.x - 300 + (t - 14) * 60, y: c.y - 200, width: 2, height: 16))
        }
        if Int(t * 2) != Int((t - 1.0 / 60) * 2) {
            fputs(String(format: "t=%4.1f  Zustand=%@  Maus=(%.0f,%.0f)  Augen=%@\n", t, "\(chase.state)", pos.x, pos.y,
                         chase.debugPositions), stderr)
        }
        Watcher.testPrivacy = t > 16 && t < 21   // mitten im Tippen: Passwortfeld
        if t > 10 && !testSwitched, let scr = NSScreen.main {   // Wischen nach rechts simulieren (einmal)
            testSwitched = true
            chase.spaceChanged(from: -1, on: scr)
            fputs("  >>> Schreibtischwechsel nach rechts – Ankunft: \(chase.lastArrival.rawValue)\n", stderr)
        }
        if t > 24 && t < 30 && Int(t * 4) != Int((t - 1.0 / 60) * 4) {
            brain.noteKey()
            if Int(t * 4) == 26 * 4 { brain.thinkNow(Lines.spelling(wrong: "faltsch", right: "falsch") + BubbleView.tabHint) }
            // weit oben schreiben (wie in einer Notiz direkt unter der Symbolleiste): über den Augen ist kein Platz
            let top = (NSScreen.main?.visibleFrame.maxY ?? c.y * 2) - 95
            brain.noteCaret(NSRect(x: c.x - 300 + (t - 24) * 30, y: top, width: 2, height: 16))
        }
        if t > 33 { exit(0) }
        return pos
    }

    // MARK: Sprechblase

    func checkFullscreen() {
        let quiet = Prefs.shared.quietInFullscreen && Fullscreen.frontmostIsFullscreen()
        guard quiet != brain.quiet else { return }
        Debug.log("Vollbild", quiet ? "App im Vollbild: keine Sprechblasen" : "Vollbild verlassen: Sprechblasen wieder an")
        brain.quiet = quiet
        if quiet { bubble.hideNow(); watcher.dropFixOffer() }
    }

    func showBubble(_ text: String, thought: Bool = false) {
        // Frisch nachsehen: Seit der letzten Prüfung kann eine App ins Vollbild gegangen sein
        checkFullscreen()
        guard !brain.quiet else { return }
        // Nie über die Zeile legen, in der gerade geschrieben wird
        let keepFree: () -> NSRect? = { [weak self] in
            guard let b = self?.brain, b.typingRecently, let c = b.caret else { return nil }
            return NSRect(x: c.minX - 260, y: c.minY - 8, width: 520, height: c.height + 16)
        }
        bubble.show(text, thought: thought, avoid: keepFree, anchor: { [weak self] in self?.bubbleAnchor() })
    }

    /// Wo die Sprechblase gerade hingehört – wird jeden Frame neu gefragt.
    func bubbleAnchor() -> (NSRect, NSScreen)? {
        if let r = chase.anchorRect,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: r.midX, y: r.midY)) }) ?? NSScreen.main {
            return (r, screen)
        }
        let mouse = NSEvent.mouseLocation
        let visible = floaters.filter { $0.panel.isVisible && $0.panel.alphaValue > 0 }
        // Bevorzugt die Augen auf dem Bildschirm mit der Maus
        let pick = visible.first(where: { $0.panel.screen?.frame.contains(mouse) == true }) ?? visible.first
        if let f = pick, let screen = f.panel.screen {
            return (f.panel.frame.insetBy(dx: 14, dy: 12), screen)
        } else if !statusItemHidden(), let w = statusItem.button?.window, let screen = w.screen {
            return (w.frame, screen)
        } else if let h = chaseHome(), let c = h.centers().first,
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(c) }) ?? NSScreen.main {
            // Augen sitzen hinter der Notch: Blase direkt darunter
            let xs = h.centers().map(\.x)
            let minX = xs.min() ?? c.x, maxX = xs.max() ?? c.x
            return (NSRect(x: minX - 10, y: screen.visibleFrame.maxY - 2, width: maxX - minX + 20, height: 2), screen)
        } else if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            // Letzter Ausweg: oben in der Mitte, unter der Menüleiste
            return (NSRect(x: screen.frame.midX - 20, y: screen.visibleFrame.maxY - 2, width: 40, height: 2), screen)
        }
        return nil
    }

    /// Ruhende schwebende Augen machen der Schreibstelle Platz und kehren danach zurück.
    func dodgeText() {
        for f in floaters where f.panel.alphaValue > 0 {
            if chase.state == .home, brain.typingRecently, let c = brain.caret {
                let zone = c.insetBy(dx: -40, dy: -30)
                let eyesNow = f.panel.frame.insetBy(dx: 14, dy: 14)
                guard eyesNow.intersects(zone), let vis = f.panel.screen?.visibleFrame else { continue }
                if f.dodgeFrom == nil { f.dodgeFrom = f.panel.frame.origin }
                let h = f.panel.frame.height
                var o = f.panel.frame.origin
                let up = zone.maxY - 4               // Augen knapp über der Zeile
                o.y = up + h <= vis.maxY ? up : zone.minY - h + 4
                guard f.dodgeTo != o else { continue }
                f.dodgeTo = o
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.35
                    ctx.allowsImplicitAnimation = true
                    f.panel.animator().setFrameOrigin(o)
                }
            } else if let from = f.dodgeFrom, !brain.typingRecently {
                f.dodgeFrom = nil
                f.dodgeTo = nil
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.6
                    f.panel.animator().setFrameOrigin(from)
                }
            }
        }
    }

    // MARK: Schwebende Augen (eine pro Bildschirm)

    // MARK: Schreibtisch-Wechsel

    private var lastSpaces: [String: Int] = [:]

    /// Wischen mit drei Fingern: Augen, die auf dem alten Schreibtisch geblieben sind,
    /// fliegen von der Seite, von der man kommt, an ihren Platz auf dem neuen.
    func spaceChanged() {
        let now = Spaces.currentIndices()
        defer { lastSpaces = now }
        func direction(for screen: NSScreen) -> Int {
            guard let id = Spaces.identifier(of: screen) else { return 0 }
            guard let new = now[id] ?? now["Main"], let old = lastSpaces[id] ?? lastSpaces["Main"], new != old else { return 0 }
            return new > old ? -1 : 1          // nach rechts gewischt → von links hinterher
        }
        let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let ms = mouseScreen { chase.spaceChanged(from: direction(for: ms), on: ms) }

        for f in floaters where !f.panel.isOnActiveSpace {
            guard let screen = NSScreen.screens.first(where: { screenID($0) == f.screenID }) else {
                f.panel.orderOut(nil); f.panel.orderFrontRegardless(); continue
            }
            flyIn(f, on: screen, from: direction(for: screen))
        }
    }

    /// `from`: −1 von links, +1 von rechts, 0 von oben
    private func flyIn(_ f: Floater, on screen: NSScreen, from dir: Int) {
        let home = f.flight?.to ?? f.panel.frame.origin
        let size = f.panel.frame.size
        let s = screen.frame
        var start = home
        switch dir {
        case -1: start.x = s.minX - size.width - 10
        case 1: start.x = s.maxX + 10
        default: start.y = s.maxY + 10
        }
        f.panel.setFrameOrigin(start)
        f.panel.orderOut(nil)
        f.panel.orderFrontRegardless()                 // neu einblenden = auf dem aktiven Schreibtisch
        f.flight = (start, home, CACurrentMediaTime())
    }

    /// Pro Frame: laufende Anflüge fortschreiben (leicht überschießend), danach blinzeln.
    private func updateFlights() {
        let now = CACurrentMediaTime()
        for f in floaters {
            guard let fl = f.flight else { continue }
            let p = min(1, (now - fl.t0) / 0.6)
            let c1 = 1.70158, c3 = c1 + 1                                  // „back out“
            let e = CGFloat(1 + c3 * pow(p - 1, 3) + c1 * pow(p - 1, 2))
            f.panel.setFrameOrigin(NSPoint(x: (fl.from.x + (fl.to.x - fl.from.x) * e).rounded(),
                                           y: (fl.from.y + (fl.to.y - fl.from.y) * e).rounded()))
            if p >= 1 {
                f.flight = nil
                brain.click()
            }
        }
    }

    func screenID(_ s: NSScreen) -> String {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? s.localizedName
    }

    func syncFloaters() {
        let p = Prefs.shared
        let wanted: [NSScreen] = !p.floating ? [] : (p.allScreens ? NSScreen.screens : Array(NSScreen.screens.prefix(1)))
        let ids = Set(wanted.map(screenID))

        for f in floaters where !ids.contains(f.screenID) { f.panel.orderOut(nil) }
        floaters.removeAll { !ids.contains($0.screenID) }

        for s in wanted {
            let id = screenID(s)
            let f = floaters.first(where: { $0.screenID == id }) ?? makeFloater(for: s, id: id)
            if !floaters.contains(where: { $0 === f }) { floaters.append(f) }
            resize(f)
            if !s.frame.intersects(f.panel.frame) { place(f, on: s) }
            f.panel.orderFrontRegardless()
        }
    }

    private func makeFloater(for screen: NSScreen, id: String) -> Floater {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 180, height: 110),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        // Nicht auf allen Schreibtischen gleichzeitig: Beim Wischen rutschen die Augen mit dem alten
        // Schreibtisch weg und fliegen dann auf dem neuen hinterher (siehe spaceChanged).
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        let eyes = EyesView(brain: brain, large: true)
        eyes.menuProvider = { [weak self] in self?.buildMenu() }
        panel.contentView = eyes
        let f = Floater(screenID: id, panel: panel, eyes: eyes)
        eyes.onMoved = { [weak f] in
            if let f { Prefs.shared.setOrigin(f.panel.frame.origin, for: f.screenID) }
        }
        place(f, on: screen)
        return f
    }

    private func place(_ f: Floater, on screen: NSScreen) {
        if let o = Prefs.shared.origin(for: f.screenID), screen.frame.contains(o) {
            f.panel.setFrameOrigin(o)
        } else {
            let v = screen.visibleFrame
            f.panel.setFrameOrigin(NSPoint(x: v.maxX - 220, y: v.maxY - 150))
        }
    }

    private func resize(_ f: Floater) {
        let width: CGFloat = [1: 110, 2: 180, 3: 230][Prefs.shared.style.count] ?? 180
        var r = f.panel.frame
        r.size = NSSize(width: width, height: 110)
        f.panel.setFrame(r, display: true)
    }

    func statusItemHidden() -> Bool {
        guard let w = statusItem.button?.window else { return true }
        let f = w.frame
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(f) }) else { return true }
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            let notch = CGRect(x: l.maxX, y: l.minY, width: r.minX - l.maxX, height: l.height)
            if f.midX > notch.minX && f.midX < notch.maxX { return true }
        }
        return !w.occlusionState.contains(.visible)
    }

    // MARK: Menü

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in buildMenu().items {
            item.menu?.removeItem(item)
            menu.addItem(item)
        }
    }

    func menuWillOpen(_ menu: NSMenu) { brain.poke() }

    func buildMenu() -> NSMenu {
        let p = Prefs.shared
        let menu = NSMenu()
        // Wie die Menüs von macOS selbst: jede Zeile mit Symbol, oben eine schlichte Überschrift
        func item(_ title: String, _ symbol: String, _ sel: Selector?, key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.target = sel == #selector(NSApplication.terminate(_:)) ? nil : self
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            return i
        }

        let name = p.userName
        let greeting = name.isEmpty ? "Glubschi" : "Hallo, \(name)!"
        if #available(macOS 14, *) { menu.addItem(.sectionHeader(title: greeting)) } else { menu.addItem(info(greeting)) }

        // Aussehen & Co. stehen in den Einstellungen – hier nur, was man schnell braucht
        if watcher.needsTrust && (p.followCaret || p.notifications) {
            menu.addItem(item("Freigabe für Bedienungshilfen fehlt …", "exclamationmark.triangle", #selector(openAccessibility)))
            menu.addItem(.separator())
        }

        menu.addItem(item("Einstellungen …", "gearshape", #selector(openSettings), key: ","))
        if Glubschi.kofiURL != nil {
            menu.addItem(item("Glubschi unterstützen", "cup.and.saucer", #selector(openKofi)))
        }
        menu.addItem(item("Über Glubschi", "info.circle", #selector(openAbout)))
        menu.addItem(.separator())
        menu.addItem(item("Glubschi beenden", "power", #selector(NSApplication.terminate(_:)), key: "q"))
        return menu
    }

    /// Das übliche „Über“-Fenster von macOS: Symbol, Version, Copyright und Lizenz
    @objc func openAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(string: "Augen in der Menüleiste, die dir beim Tippen zuschauen. Alles läuft nur auf diesem Mac.\nMIT-Lizenz",
                                         attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                      .foregroundColor: NSColor.secondaryLabelColor,
                                                      .paragraphStyle: { let ps = NSMutableParagraphStyle(); ps.alignment = .center; return ps }()])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .init(rawValue: "Copyright"): Glubschi.copyright])
    }

    static func findScrollView(_ v: NSView) -> NSScrollView? {
        if let s = v as? NSScrollView { return s }
        for sub in v.subviews { if let s = findScrollView(sub) { return s } }
        return nil
    }

    @objc func openKofi() {
        if let url = Glubschi.kofiURL { NSWorkspace.shared.open(url) }
    }

    // MARK: Einstellungsfenster

    private(set) var settingsWindow: NSWindow?
    private var settingsTabs: NSTabViewController?

    func selectSettingsTab(_ t: SettingsTab) {
        prepareSettingsWindow()
        settingsTabs?.selectedTabViewItemIndex = t.rawValue
    }
    private lazy var settingsModel = SettingsModel(app: self)

    @objc func openSettings() {
        let t0 = CACurrentMediaTime()
        if ProcessInfo.processInfo.environment["GLUBSCHI_CHECK_TIME"] != nil {
            DispatchQueue.main.async { fputs(String(format: "Einstellungen offen nach %.0f ms\n", (CACurrentMediaTime() - t0) * 1000), stderr) }
        }
        prepareSettingsWindow()
        settingsModel.reload()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Das Einstellungsfenster einmal unsichtbar aufbauen. Das erste Aufbauen dauert gut eine halbe Sekunde –
    /// beim Start fällt das nicht auf, beim Öffnen würden die Augen kurz stehen bleiben.
    func prepareSettingsWindow(prewarm: Bool = false) {
        if settingsWindow == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            tabs.transitionOptions = [.allowUserInteraction]
            for t in SettingsTab.allCases {
                let host = NSHostingController(rootView: SettingsTabView(tab: t, model: settingsModel))
                host.sizingOptions = []
                host.view.frame = NSRect(origin: .zero, size: SettingsTabView.size)
                host.title = t.title
                let item = NSTabViewItem(viewController: host)
                item.label = t.title
                item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)
                tabs.addTabViewItem(item)
            }
            settingsTabs = tabs
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            w.setContentSize(SettingsTabView.size)
            w.center()
            settingsWindow = w
            if prewarm {
                settingsModel.reload()
                w.contentView?.layoutSubtreeIfNeeded()
                w.displayIfNeeded()
            }
        }
    }

    // MARK: Modenschau – wenn nichts passiert, probiert Glubschi einmal alle Looks an

    private var showList: [EyeStyle] = []
    private var showIndex = -1
    private var showNext: Double = 0
    private var showDone = false            // pro Ruhepause nur eine Runde
    private var showCheck: Double = 0
    private var fashionShowing: Bool { showIndex >= 0 }

    private func setTemporaryStyle(_ s: EyeStyle?) {
        Prefs.styleOverride = s
        if Prefs.fashionTest { fputs(String(format: "%6.1f s Ruhe · Look: %@\n", brain.idleSeconds, (s ?? Prefs.shared.savedStyle).title), stderr) }
        statusItem.length = itemLength
        floaters.forEach(resize)
    }

    func stopFashionShow(talk: Bool = false) {
        guard fashionShowing else { return }
        showIndex = -1
        setTemporaryStyle(nil)
        if talk { brain.speak(Lines.fashionEnd, force: true) }
    }

    private var lastSavedStyle: EyeStyle?
    /// Endet die Weihnachtszeit, schaltet Glubschi vom Rentier zurück auf deinen Look von davor
    private func checkSeasonEnd() {
        let now = Prefs.shared.savedStyle
        defer { lastSavedStyle = now }
        guard let last = lastSavedStyle, last != now else { return }
        if Seasons.test { fputs("Look: \(last.title) → \(now.title)\n", stderr) }
        statusItem.length = itemLength
        floaters.forEach(resize)
        if last.seasonal && !Seasons.festive {
            brain.speak(["Weihnachten ist vorbei – das Geweih kommt in den Keller. Bis nächstes Jahr! 🦌",
                         "Tschüss, Rentier! Ich bin wieder ich selbst. 🎄"], force: true)
        }
    }

    private func updateFashionShow(_ now: Double) {
        guard now - showCheck > 0.25 else { return }
        showCheck = now
        if Int(now * 4) % 20 == 0 { checkSeasonEnd() }
        let idle = brain.idleSeconds
        guard Prefs.shared.fashionShow, chase.state == .home, !brain.privacy, brain.sleep < 0.3 || Prefs.fashionTest else {
            stopFashionShow(); return
        }
        if idle < 1 {                      // jemand ist wieder da: sofort zurück zum eigenen Look
            stopFashionShow()
            showDone = false
            return
        }
        if !fashionShowing && !showDone && idle > 12 {
            showList = EyeStyle.available.filter { $0 != Prefs.shared.savedStyle }
            showIndex = 0
            showNext = now + 2.2
            setTemporaryStyle(showList.first)
            brain.speak(Lines.fashion, force: true)
            return
        }
        if fashionShowing && now >= showNext {
            showIndex += 1
            if showIndex >= showList.count {
                showDone = true
                stopFashionShow(talk: true)
            } else {
                setTemporaryStyle(showList[showIndex])
                showNext = now + 2.2
                if showIndex % 4 == 0 { brain.triggerBlink() }
            }
        }
    }

    func applyStyle(_ s: EyeStyle) {
        stopFashionShow()
        guard s != Prefs.shared.style else { return }
        Prefs.shared.style = s
        chase.stopNow()
        statusItem.length = itemLength
        floaters.forEach(resize)
        if let intro = Lines.intro(for: s) { brain.speak(intro, force: true) }
    }

    func applyFloating() { syncFloaters() }
    func applyAccessibility() { afterAccessibilityChange() }

    /// Statuszeile für „Beim Tippen zum Textcursor schauen“
    var caretStatus: String {
        let p = Prefs.shared
        if !(p.followCaret || p.notifications) { return "" }
        if watcher.needsTrust { return "Braucht die Freigabe unter „Bedienungshilfen“." }
        guard p.followCaret else { return "Freigabe aktiv ✓" }
        let now = CACurrentMediaTime()
        if watcher.lastKeyAt < 0 { return "Freigabe aktiv ✓ – noch nichts getippt" }
        if watcher.lastCaretFoundAt >= watcher.lastKeyAt - 1 {
            return "Freigabe aktiv ✓ – Textcursor gefunden vor \(Int(now - watcher.lastCaretFoundAt)) s"
        }
        return "Freigabe aktiv ✓ – in „\(watcher.lastCaretApp)“ kein Textcursor greifbar"
    }

    var spellStatus: String {
        guard Prefs.shared.spellCheck else { return "" }
        var parts = [Prefs.shared.spellAI ? SpellAI.statusText : "Nur Wörterbuch"]
        switch watcher.spellReadable {
        case true?: parts.append("„\(watcher.spellApp)“: Text lesbar ✓")
        case false?: parts.append("„\(watcher.spellApp)“ gibt keinen Text heraus ✗")
        case nil: parts.append("noch nichts geprüft")
        }
        return parts.joined(separator: " · ")
    }

    var frameStatus: String {
        let p = Prefs.shared
        var now = "Gerade: \(p.smooth ? 60 : 30) Bilder/s"
        if p.frameMode == .auto {
            now += ProcessInfo.processInfo.isLowPowerModeEnabled ? " (Stromsparmodus)" : (Power.shared.onAC ? " (Netzteil)" : " (Akku)")
        }
        return now
    }

    var notchHint: Bool { statusItemHidden() }

    /// Spricht einen Probespruch mit dem Namen.
    func sayHello() {
        let name = Prefs.shared.userName
        let line = name.isEmpty ? "Hallo! 👋" : (Prefs.shared.style == .hud ? "Benutzer \(name) registriert." : "Hallo, \(name)! 👋")
        showBubble(line)
    }

    private func info(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func toggle(_ title: String, _ on: Bool, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    @objc func pickMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = MotionMode(rawValue: raw) else { return }
        Prefs.shared.mode = m
    }

    @objc func toggleAllScreens() { Prefs.shared.allScreens.toggle(); syncFloaters() }
    @objc func toggleSleepy() { Prefs.shared.sleepy.toggle() }
    @objc func toggleMoods() { Prefs.shared.timeMoods.toggle() }
    @objc func toggleBlink() { Prefs.shared.blinkOnClick.toggle() }
    @objc func toggleChase() { Prefs.shared.chase.toggle() }   // läuft eine Jagd, fliegen die Augen dann heim
    @objc func pickFrameMode(_ sender: NSMenuItem) {   // Ringe werden beim nächsten Frame neu aufgebaut
        guard let raw = sender.representedObject as? String, let m = FrameMode(rawValue: raw) else { return }
        Prefs.shared.frameMode = m
    }

    @objc func toggleNotifications() {
        Prefs.shared.notifications.toggle()
        afterAccessibilityChange()
    }

    @objc func toggleCaret() {
        Prefs.shared.followCaret.toggle()
        afterAccessibilityChange()
    }

    func afterAccessibilityChange() {
        if watcher.needsTrust { watcher.askForTrust() } else { watcher.update() }
    }

    @objc func openAccessibility() {
        watcher.askForTrust()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Autostart ließ sich nicht ändern"
            alert.informativeText = "Lege Glubschi.app am besten in den Programme-Ordner und versuche es erneut.\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}

enum Glubschi {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    static let copyright = "© 2026 Timo Heinsohn"
    /// Spendenlink – solange hier der Platzhalter steht, wird er nirgends angezeigt.
    static let kofi = "https://ko-fi.com/timo2488"
    static var kofiURL: URL? { kofi.contains("DEINNAME") ? nil : URL(string: kofi) }
}
