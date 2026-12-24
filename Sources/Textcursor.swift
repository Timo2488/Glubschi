// Glubschi – Textcursor, Mitteilungen, Korrekturen und Tab-Einfügen (Bedienungshilfen)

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

final class Watcher {
    let brain: Brain
    private var keyMonitor: Any?
    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var lastCaret: Double = 0
    private var lastNotice: Double = 0
    private var trustPoll: Timer?

    init(brain: Brain) { self.brain = brain }

    var trusted: Bool { Self.learnTest || AXIsProcessTrusted() }
    static let learnTest = ProcessInfo.processInfo.environment["GLUBSCHI_LEARN_TEST"] != nil
    var needsTrust: Bool { (Prefs.shared.notifications || Prefs.shared.followCaret) && !trusted }

    func askForTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        trustPoll?.invalidate()
        var tries = 0
        trustPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            tries += 1
            guard let self else { t.invalidate(); return }
            if self.trusted || tries > 90 { t.invalidate(); self.update() }
        }
    }

    /// Schaltet Tastatur- und Mitteilungs-Beobachtung passend zu den Einstellungen an oder aus.
    func update() {
        let p = Prefs.shared
        if (p.notifications || p.followCaret) && !trusted { return }

        if p.followCaret && keyMonitor == nil {
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
                self?.typed()
                if !Keyboard.isOwn(e) { self?.funKey(e) }
                if Prefs.shared.complete, !Keyboard.isOwn(e) { self?.completionKey(e) }   // eigene Einfügungen nicht als Tippen werten
                if Prefs.shared.learnStyle, Prefs.shared.complete, Speller.endsSentence(e) {
                    let isReturn = [36, 76].contains(e.keyCode)
                    if isReturn { self?.lastReturnAt = CACurrentMediaTime(); self?.reviewLearning() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.learnSentence(afterReturn: isReturn) }
                }
                // Nur ob ein Wort zu Ende ist (Leertaste, Return, Satzzeichen) – der Tastendruck selbst wird nicht gemerkt
                if Prefs.shared.spellCheck, Speller.endsWord(e) {
                    let sentenceEnd = Speller.endsSentence(e)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self?.checkLastWord(sentenceEnd: sentenceEnd) }
                }
            }
        } else if !p.followCaret, let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }

        let ncPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first?.processIdentifier ?? 0
        if p.notifications && ncPID != 0 && (observer == nil || observedPID != ncPID) {
            detachObserver()
            attachObserver(pid: ncPID)
        } else if !p.notifications {
            detachObserver()
        }
    }

    // Passwortschutz

    /// Sichere Eingabe aktiv (macOS sperrt dann die Tastatur für andere Apps) oder Passwortfeld im Fokus?
    static var testPrivacy = false
    func checkPrivacy() {
        var secure = IsSecureEventInputEnabled() || Watcher.testPrivacy
        if !secure && trusted && Prefs.shared.followCaret { secure = focusedIsPasswordField() }
        brain.setPrivacy(secure)
    }

    private func focusedIsPasswordField() -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return false }
        var subroleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focusedRef as! AXUIElement, kAXSubroleAttribute as CFString, &subroleRef) == .success,
              let subrole = subroleRef as? String else { return false }
        return subrole == kAXSecureTextFieldSubrole as String
    }

    // Textcursor

    // Für die Statuszeile im Menü
    private(set) var lastKeyAt: Double = -1
    private(set) var lastCaretFoundAt: Double = -1
    private(set) var lastCaretApp = ""
    private var enhancedPIDs = Set<pid_t>()

    // Kleine Spielereien beim Tippen. Gemerkt wird nur das Wort, das gerade entsteht (höchstens 14 Buchstaben,
    // nur im Arbeitsspeicher) – am Wortende wird es verglichen und sofort vergessen. Nie im Protokoll.
    private var funWord = ""
    private var erases: [Double] = []
    private var capsRun = 0
    private static let loveWords: Set<String> = ["danke", "dankeschön", "vielendank", "super", "toll", "klasse", "lieb",
                                                 "liebe", "hdl", "<3", "thx", "thanks", "genial", "perfekt", "wunderbar"]

    private func funKey(_ e: NSEvent) {
        guard !brain.privacy, !IsSecureEventInputEnabled() else { funWord = ""; return }
        let now = CACurrentMediaTime()
        // Rücktaste: viel gelöscht in kurzer Zeit?
        if e.keyCode == 51 {
            if !funWord.isEmpty { funWord.removeLast() }
            erases.append(now)
            erases.removeAll { now - $0 > 4 }
            if erases.count >= 14 { erases.removeAll(); brain.reactErasing() }
            return
        }
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { funWord = ""; return }
        let ch = e.charactersIgnoringModifiers ?? ""
        let isLetter = ch.count == 1 && ch.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) }
        // Feststelltaste: mehrere Großbuchstaben am Stück
        if isLetter {
            capsRun = e.modifierFlags.contains(.capsLock) ? capsRun + 1 : 0
            if capsRun >= 8 { capsRun = 0; brain.reactCaps() }
        }
        if Speller.endsWord(e) {
            let word = funWord
            funWord = ""
            guard !word.isEmpty, !Self.frontExcluded else { return }
            if word == "glubschi" || word == "glubschiline" { brain.reactCalled() }
            else if Self.loveWords.contains(word) { brain.reactLove() }
            return
        }
        if let c = e.characters, c.count == 1, isLetter || c == "<" || c == "3" {
            funWord = String((funWord + c.lowercased()).suffix(14))
        } else {
            funWord = ""
        }
    }

    /// Selbsttest (GLUBSCHI_FUN_TEST=1): spielt Tastendrücke nach und zeigt, welche Reaktion kommt
    func runFunTest() {
        let saved = brain.say
        var heard: [String] = []
        brain.say = { heard.append($0) }
        func key(_ c: String, code: UInt16 = 0, caps: Bool = false) {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: caps ? .capsLock : [],
                                           timestamp: 0, windowNumber: 0, context: nil, characters: c,
                                           charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) else { return }
            funKey(e)
        }
        func type(_ text: String, caps: Bool = false) {
            for ch in text { ch == " " ? key(" ", code: 49) : key(String(ch), caps: caps) }
        }
        func report(_ what: String) {
            fputs("\(what): \(heard.isEmpty ? "–" : heard.joined(separator: " / "))\(brain.hearts ? "  [Herzaugen]" : "")\n", stderr)
            heard = []
        }
        type("Hallo Glubschi "); report("„Hallo Glubschi “")
        type("Glubschiline, "); report("„Glubschiline,“ (gleich danach, Pause 20 s)")
        type("vielen Dank, danke "); report("„danke “")
        type("Dankbarkeit "); report("„Dankbarkeit “ (soll nichts tun)")
        type("ICH BIN LAUT", caps: true); report("Feststelltaste")
        for _ in 0..<15 { key("", code: 51) }; report("15 × Rücktaste")
        for _ in 0..<5 { key("", code: 51) }; report("5 × Rücktaste (soll nichts tun)")
        func run(_ seconds: Double) { for _ in 0..<Int(seconds * 10) { brain.tick(dt: 0.1, mouse: .zero) } }
        fputs("Echte Helligkeit: \(Brightness.current.map { "\(Int($0 * 100)) %" } ?? "nicht lesbar")\n", stderr)
        let wasSleepy = Prefs.shared.sleepy
        Prefs.shared.sleepy = false     // im Test nicht einschlafen, nur weil gerade niemand die Maus bewegt
        defer { Prefs.shared.sleepy = wasSleepy }
        run(10)
        Brightness.test = 0.5; run(5); report("Helligkeit 50 % (soll nichts tun)")
        Brightness.test = 0.95; run(5); report("Helligkeit 95 %")
        fputs("  Brille sitzt: \(brain.shades > 0.9 ? "ja" : "nein")\n", stderr)
        run(30); fputs("  nach 30 s: \(brain.shades < 0.01 ? "wieder ab" : "noch auf")\n", stderr)
        Brightness.test = 0.5; run(5); Brightness.test = 0.95; run(5); report("gleich wieder 95 % (Pause 2 min, soll nichts tun)")
        run(1200); report("20 min hell geblieben")
        Brightness.test = nil
        brain.say = saved
    }

    private func typed() {
        brain.noteKey()
        let now = CACurrentMediaTime()
        lastKeyAt = now
        if now - lastCaret < 0.12 { return }
        lastCaret = now
        if IsSecureEventInputEnabled() { brain.setPrivacy(true); return }
        if let r = caretRect() {
            lastCaretFoundAt = now
            lastCaretRect = r
            brain.noteCaret(r)
        }
    }

    // Autovervollständigung

    private var lastCaretRect: NSRect?
    private let suggestionPanel = SuggestionPanel()
    /// Offener Vorschlag: text = was noch nicht übernommen ist, caret/tail = wo er hingehört
    private struct PendingCompletion { var element: AXUIElement; var text: String; var caret: Int; var tail: String; var used = false }
    private var pendingCompletion: PendingCompletion? { didSet { TabGate.shared.armed = pendingCompletion != nil || pendingFix != nil } }
    private var completionWork: DispatchWorkItem?
    private var completionGeneration = 0

    func hideCompletion(_ why: String = #function, line: Int = #line) {
        completionWork?.cancel()
        completionGeneration += 1
        if pendingCompletion != nil {
            Debug.log("Tab", "Vorschlag weg – \(why) (Zeile \(line))")
            pendingCompletion = nil
            if pendingFix == nil { removeTabTap() }
        }
        suggestionPanel.hide()
    }

    /// Nach jedem Tastendruck: alten Vorschlag weg, nach einer kurzen Tipp-Pause einen neuen holen.
    /// Gelesen werden höchstens die letzten 220/600/1000 Zeichen vor dem Cursor (Einstellung), nur im Arbeitsspeicher, nur auf dem Mac.
    /// Tastendruck während der Vorschläge. Tippt man genau das, was der Vorschlag zeigt, bleibt er stehen
    /// und schrumpft mit – kein neues Warten. Das Zeichen wird nur verglichen, nicht gemerkt.
    private func completionKey(_ e: NSEvent) {
        if pendingCompletion != nil, Int64(e.keyCode) == AcceptKey.current.code {
            Debug.log("Tab", "\(AcceptKey.current.name) kam bei der App an (Beobachter) – wurde also NICHT abgefangen?")
        }
        let k = AcceptKey.current
        if Int64(e.keyCode) == k.code, pendingCompletion != nil { return }     // Übernehmen-Taste ist gerade dran
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        if var c = pendingCompletion, mods.isEmpty, let ch = e.characters, ch.count == 1, c.text.hasPrefix(ch) {
            c.text.removeFirst()
            c.caret += ch.utf16.count
            c.tail = String((c.tail + ch).suffix(12))
            if c.text.trimmingCharacters(in: .whitespaces).isEmpty {
                hideCompletion()
                scheduleCompletion(delay: 0.05)
                return
            }
            pendingCompletion = c
            refreshFixExpiry(8)
            // Die App setzt das Zeichen erst gleich – dann das Kästchen zum neuen Cursor schieben
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.moveSuggestion() }
            return
        }
        hideCompletion()
        guard e.keyCode != 53 else { return }                     // Escape: nur ausblenden
        scheduleCompletion(delay: 0.1)
    }

    private func scheduleCompletion(delay: Double) {
        let gen = completionGeneration
        let work = DispatchWorkItem { [weak self] in self?.requestCompletion(gen) }
        completionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Kästchen an die aktuelle Cursorstelle setzen und den Rest des Vorschlags zeigen
    private func moveSuggestion() {
        guard let c = pendingCompletion else { return }
        if let r = caretRect() { lastCaretRect = r }
        guard let rect = lastCaretRect else { return }
        suggestionPanel.show(c.text, at: rect)
    }

    /// So viel Text vor dem Cursor bekommt das Vorschlags-Modell – mehr Zusammenhang, bessere Vorschläge
    static var completionWindow: Int { Prefs.shared.contextSize }

    private func requestCompletion(_ gen: Int) {
        if Self.frontExcluded { return }
        if Prefs.shared.complete, trusted, !brain.privacy, lastElement != nil, CACurrentMediaTime() - lastElementAt < 3 {
            CompletionServer.shared.noteUse()          // weckt das Modell im Energiesparmodus
        }
        guard Prefs.shared.complete, gen == completionGeneration, CompletionServer.shared.url != nil, trusted,
              !brain.privacy, !IsSecureEventInputEnabled(), pendingFix == nil,
              let element = lastElement, CACurrentMediaTime() - lastElementAt < 3 else { return }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let sub = subroleRef as? String, sub == kAXSecureTextFieldSubrole as String { return }
        guard let (raw, caret) = textAndCaret(in: element, max: Self.completionWindow) else { return }
        // Volles Fenster: an einem Satzanfang beginnen, damit der Anfang beim Weitertippen gleich bleibt
        // und das Modell Bekanntes nicht neu lesen muss
        var ctx = raw
        let edge = Self.completionWindow / 4
        if raw.count >= Self.completionWindow - 20,
           let r = raw.prefix(edge).range(of: ". ", options: .backwards) ?? raw.prefix(edge).range(of: " ") {
            ctx = String(raw[r.upperBound...])
        }
        // Nur mitten im Satz: nicht nach Satzende, Zeilenumbruch oder bei sehr wenig Text
        guard let last = ctx.last, !".!?\n\t".contains(last), ctx.split(separator: " ").count >= 2 else { return }
        Task { @MainActor [weak self] in
            var shown = ""          // was vom Vorschlag schon angezeigt wurde
            _ = await Completer.suggestion(ctx, words: 4, minConfidence: Prefs.shared.completeConfidence) { sug in
                guard let self, gen == self.completionGeneration, !self.brain.privacy else { return }
                if shown.isEmpty {
                    // Erstes Wort: nur zeigen, wenn Cursor und Text noch dieselben sind
                    guard let (now, nowCaret) = self.textAndCaret(in: element, max: 40), nowCaret == caret,
                          ctx.hasSuffix(now) || now.hasSuffix(String(ctx.suffix(40))), let rect = self.lastCaretRect else { return }
                    self.pendingCompletion = PendingCompletion(element: element, text: sug.text, caret: caret, tail: String(ctx.suffix(12)))
                    guard self.installTabTap(expiry: 8) else { Debug.log("Tab", "Tastenfänger NICHT möglich"); self.pendingCompletion = nil; return }
                    Debug.log("Tab", "Vorschlag gezeigt (\(sug.text.count) Zeichen) · Feld: \(self.lastCaretInfo)")
                    shown = sug.text
                    self.suggestionPanel.show(sug.text, at: rect)
                    Prefs.shared.completeShown += 1
                } else if sug.text.hasPrefix(shown), var c = self.pendingCompletion {
                    // Weitere Wörter hinten anhängen – auch wenn schon Teile übernommen oder mitgetippt wurden
                    c.text += String(sug.text.dropFirst(shown.count))
                    shown = sug.text
                    self.pendingCompletion = c
                    self.moveSuggestion()
                }
            }
        }
    }

    /// Satzende: den eben fertig geschriebenen Satz ins Stil-Gedächtnis – nie in Passwortfeldern,
    /// nie in Passwort-Apps, Terminals oder ausgeschlossenen Apps
    // MARK: Schreibstil lernen – erst merken, wenn der Satz wirklich so bleibt

    /// Ein fertiger Satz, der noch beobachtet wird: Bleibt er stehen oder wird er abgeschickt, wird er gelernt;
    /// verschwindet er ohne Absenden (gelöscht, umgeschrieben), wird er verworfen.
    private struct LearnCandidate { let sentence: String; let element: AXUIElement; let app: String; let created: Double; var seen: Double }
    private var learnCandidates: [LearnCandidate] = []
    private var learnTimer: Timer?
    fileprivate var lastReturnAt: Double = 0
    /// Per Tab übernommene Vorschläge der letzten Minuten – die sind nicht von dir und werden nicht gelernt
    private var acceptedChunks: [(text: String, at: Double)] = []
    private(set) var learnLast = ""
    static let learnDebug = ProcessInfo.processInfo.environment["GLUBSCHI_LEARN_DEBUG"] != nil

    private func learnLog(_ s: String) {
        learnLast = s
        Debug.log("Lernen", Debug.redact(s))
        if Self.learnDebug { fputs("Lernen: \(s)\n", stderr) }
    }

    private func learnSentence(afterReturn: Bool = false) {
        guard Prefs.shared.learnStyle, trusted, !brain.privacy, !IsSecureEventInputEnabled(),
              let element = lastElement, CACurrentMediaTime() - lastElementAt < 3,
              let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              !StyleMemory.neverLearn.contains(bundle), !Prefs.shared.learnExcluded.contains(bundle) else { return }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let sub = subroleRef as? String, sub == kAXSecureTextFieldSubrole as String { return }
        guard let before = textBeforeCaret(in: element, max: 400),
              let sentence = Speller.lastSentenceForLearning(in: before) else { return }
        // Mit Satzzeichen – oder per Return beendet (Notizen, Listen)
        guard let last = sentence.last, ".!?".contains(last) || (afterReturn && before.last?.isNewline == true) else { return }
        guard StyleMemory.acceptable(sentence), !learnCandidates.contains(where: { $0.sentence == sentence }) else { return }

        // Großteils per Tab übernommen? Dann sind es Glubschis Worte, nicht deine
        let now = CACurrentMediaTime()
        acceptedChunks.removeAll { now - $0.at > 180 }
        let total = StyleMemory.words(sentence).count
        let fromTab = acceptedChunks.filter { sentence.contains($0.text) }.reduce(0) { $0 + StyleMemory.words($1.text).count }
        if fromTab * 2 >= total {
            learnLog("„\(sentence)“ nicht gelernt – größtenteils per Tab übernommen")
            return
        }
        learnCandidates.append(LearnCandidate(sentence: sentence, element: element, app: bundle, created: now, seen: now))
        learnLog("„\(sentence)“ wird beobachtet")
        if learnTimer == nil {
            learnTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.reviewLearning() }
        }
    }

    /// Ganzer Feldinhalt (für die Prüfung, ob ein Satz noch dasteht) – wird sofort wieder verworfen
    private func fieldText(_ el: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &ref) == .success, let s = ref as? String else { return nil }
        return s
    }

    /// Alle 2 Sekunden (und bei Return): Stehen die beobachteten Sätze noch da?
    fileprivate func reviewLearning() {
        let now = CACurrentMediaTime()
        var keep: [LearnCandidate] = []
        for var c in learnCandidates {
            let text = brain.privacy || IsSecureEventInputEnabled() ? nil : fieldText(c.element)
            if let text, text.contains(c.sentence) {
                c.seen = now
                // 20 Sekunden stehen geblieben → bleibt so
                if now - c.created >= 20 { commit(c, why: "stand 20 s unverändert da") } else { keep.append(c) }
            } else if lastReturnAt >= c.seen - 0.3 && lastReturnAt - c.seen < 2.5 {
                // Stand unmittelbar vor dem Return noch da und ist danach weg → abgeschickt (Chat, Nachrichten)
                commit(c, why: "abgeschickt")
            } else if now - c.seen < 2.5 {
                // eben noch da – vielleicht gerade beim Absenden; kurz abwarten, ob ein Return kommt
                keep.append(c)
            } else {
                learnLog("„\(c.sentence)“ verworfen – gelöscht oder umgeschrieben")
            }
        }
        learnCandidates = keep.filter { now - $0.created < 600 }
        if learnCandidates.isEmpty { learnTimer?.invalidate(); learnTimer = nil }
    }

    private func commit(_ c: LearnCandidate, why: String) {
        guard Prefs.shared.learnStyle else { return }
        if let typo = Speller.typoForLearning(in: c.sentence) {
            learnLog("„\(c.sentence)“ nicht gelernt – „\(typo)“ sieht nach Tippfehler aus")
            return
        }
        if StyleMemory.shared.learn(c.sentence, app: c.app) { learnLog("„\(c.sentence)“ gelernt (\(why))") }
    }

    /// Testmodus fürs Lernen: eigenes Textfeld, vier Fälle durchspielen (bleibt, gelöscht, abgeschickt, per Tab)
    func runLearnTest() {
        let w = NSWindow(contentRect: NSRect(x: 300, y: 400, width: 620, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        let tv = NSTextView(frame: NSRect(x: 10, y: 10, width: 600, height: 60))
        w.contentView?.addSubview(tv)
        testWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(tv)
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { fputs("Zeitüberschreitung\n", stderr); exit(1) }
        func el() -> AXUIElement? {
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), kAXFocusedUIElementAttribute as CFString, &ref)
            guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
            return (ref as! AXUIElement)
        }
        func type(_ t: String) {
            tv.string = t
            tv.setSelectedRange(NSRange(location: (t as NSString).length, length: 0))
            lastElement = el(); lastElementAt = CACurrentMediaTime()
        }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        Task { @MainActor in
            await wait(0.5)
            guard el() != nil else { fputs("kein Textfeld per AX\n", stderr); exit(1) }
            // 1. Satz mit Tippfehler bleibt stehen → nach 20 s gelernt, verbessert
            type("Ich hab heute leider keine Ziet mehr für das Meeting.")
            learnSentence()
            // 2. Satz wird wieder gelöscht → verworfen
            await wait(1)
            type("Ich hab heute leider keine Ziet mehr für das Meeting. Das war eine ganz blöde Idee von mir.")
            learnSentence()
            await wait(1)
            type("Ich hab heute leider keine Ziet mehr für das Meeting. ")
            // 3. Satz wird per Return abgeschickt (Feld leert sich wie im Chat) → gelernt
            await wait(3)
            type("Ich hab heute leider keine Ziet mehr für das Meeting. Kommst du morgen mit zum Training?")
            learnSentence()
            await wait(0.5)
            lastReturnAt = CACurrentMediaTime()
            type("Ich hab heute leider keine Ziet mehr für das Meeting. ")
            reviewLearning()
            // 4. Satz größtenteils per Tab übernommen → nicht gelernt
            for wd in ["vielen", "Dank", "für", "deine"] { acceptedChunks.append((wd, CACurrentMediaTime())) }
            type("Ich hab heute leider keine Ziet mehr für das Meeting. Hallo, vielen Dank für deine Nachricht.")
            learnSentence()
            await wait(22)
            fputs("Gespeichert:\n", stderr)
            for e in StyleMemory.shared.entries { fputs("  „\(e.text)“ [\(e.app ?? "überall")]\n", stderr) }
            exit(0)
        }
    }

    /// Testmodus: eigenes Textfenster, Vorschlag holen, anzeigen (Bild), mit „Tab“ übernehmen, Ergebnis ausgeben
    func runCompleteTest(snapshot: String?) {
        let w = NSWindow(contentRect: NSRect(x: 300, y: 400, width: 520, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        let tv = NSTextView(frame: NSRect(x: 10, y: 10, width: 500, height: 60))
        tv.font = .systemFont(ofSize: 15)
        tv.string = ProcessInfo.processInfo.environment["GLUBSCHI_COMPLETE_TEXT"] ?? "Vielen Dank für deine sc"
        w.contentView?.addSubview(tv)
        testWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { fputs("Zeitüberschreitung\n", stderr); exit(1) }
        Task { @MainActor in
            while CompletionServer.shared.url == nil { try? await Task.sleep(nanoseconds: 300_000_000) }
            fputs("Server: \(CompletionServer.shared.status)\n", stderr)
            let app = AXUIElementCreateApplication(getpid())
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref)
            guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { fputs("kein Textfeld per AX\n", stderr); exit(1) }
            let el = ref as! AXUIElement
            guard let (ctx, caret) = self.textAndCaret(in: el, max: 220) else { fputs("nicht lesbar\n", stderr); exit(1) }
            let t0 = CACurrentMediaTime()
            guard let text = await Completer.suggest(ctx, words: 4) else {
                fputs("kein Vorschlag für „\(ctx)“\n", stderr); CompletionServer.shared.stop(); exit(0)
            }
            fputs(String(format: "Vorschlag: „%@⟨%@⟩“ in %.2f s\n", ctx, text, CACurrentMediaTime() - t0), stderr)
            let glyph = tv.layoutManager!.boundingRect(forGlyphRange: NSRange(location: max(0, (tv.string as NSString).length - 1), length: 1), in: tv.textContainer!)
            let inWin = tv.convert(NSRect(x: glyph.maxX, y: glyph.minY, width: 1, height: glyph.height), to: nil)
            let rect = w.convertToScreen(inWin)
            self.suggestionPanel.show(text, at: rect)
            if let snapshot {
                try? await Task.sleep(nanoseconds: 400_000_000)
                let r = NSRect(x: rect.minX - 260, y: rect.minY - 30, width: 520, height: 70)
                let flipped = CGRect(x: r.minX, y: NSScreen.screens[0].frame.maxY - r.maxY, width: r.width, height: r.height)
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x", "-R\(Int(flipped.minX)),\(Int(flipped.minY)),\(Int(flipped.width)),\(Int(flipped.height))", snapshot]
                try? task.run(); task.waitUntilExit()
            }
            self.pendingCompletion = PendingCompletion(element: el, text: text, caret: caret, tail: String(ctx.suffix(12)))
            for i in 1...2 {
                guard self.pendingCompletion != nil else { break }
                self.applyCompletion()
                try? await Task.sleep(nanoseconds: 300_000_000)
                fputs("Nach Tab \(i): „\(tv.string)“ Cursor \(tv.selectedRange().location) von \((tv.string as NSString).length) · Rest: „\(self.pendingCompletion?.text ?? "–")“\n", stderr)
            }
            CompletionServer.shared.stop()
            exit(0)
        }
    }

    /// Nächstes Stück des Vorschlags: führende Leerzeichen plus ein Wort (mit angehängtem Komma o. ä.)
    static func nextChunk(_ t: String) -> String {
        let lead = t.prefix { $0 == " " }
        let word = t.dropFirst(lead.count).prefix { !$0.isWhitespace }
        return String(lead) + word
    }

    /// Tab: nur das nächste Wort des Vorschlags einfügen, der Rest bleibt stehen. Ist er aufgebraucht,
    /// kommt sofort der nächste. Eingefügt wird nur, wenn Cursor und Text noch genauso sind wie beim Vorschlag.
    /// Für die Einstellungen: was beim letzten Tab passiert ist (nie der Text selbst)
    private(set) var completionLast = ""

    /// Vergleicht nur das Ende, Leerzeichen-Arten egal (manche Apps melden geschützte Leerzeichen)
    private static func sameEnding(_ a: String, _ b: String) -> Bool {
        func norm(_ x: String) -> String { String(x.map { $0.isWhitespace ? " " : $0 }.suffix(8)) }
        let na = norm(a), nb = norm(b)
        return !nb.isEmpty && (na.hasSuffix(nb) || nb.hasSuffix(na))
    }

    private func applyCompletion() {
        guard var c = pendingCompletion else { return }
        let chunk = Self.nextChunk(c.text)
        // Glubschi soll merken, dass weitergeschrieben wird – sonst fliegt er heim
        brain.noteKey()
        guard !brain.privacy, !IsSecureEventInputEnabled(), !chunk.isEmpty else { hideCompletion(); return }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let keyName = AcceptKey.current.name
        // Ein anderes Textfeld hat den Fokus: Taste normal weitergeben
        if let le = lastElement, !CFEqual(le, c.element) {
            // Manche Apps bauen ihr Textfeld nach jeder Änderung neu auf – dann ist es dasselbe Feld mit neuem Objekt
            var p1: pid_t = 0, p2: pid_t = 0
            AXUIElementGetPid(le, &p1); AXUIElementGetPid(c.element, &p2)
            if p1 == p2, textAndCaret(in: le, max: 40).map({ Self.sameEnding($0.text, c.tail) }) ?? true { c.element = le }
        }
        if let le = lastElement, !CFEqual(le, c.element) {
            completionLast = "Letzter \(keyName) (\(app)): anderes Textfeld – Taste weitergegeben"
            hideCompletion()
            Keyboard.passAcceptKey()
            return
        }
        verifyChunk = (chunk, c.element)
        typingStarted = false; onTyped = nil; typedLive = false
        let now = textAndCaret(in: c.element, max: 40)
        if let (text, caret) = now, Self.sameEnding(text, c.tail) {
            if caret != c.caret { completionLast = "Letzter \(keyName) (\(app)): Cursor-Zählung wich ab, trotzdem eingefügt" }
            else { completionLast = "Letzter \(keyName) (\(app)): eingefügt ✓" }
            insert(chunk, into: c.element, at: caret, tail: c.tail)
            c.caret = caret
        } else if now != nil {
            // Die App meldet den Text anders (z. B. Sonderleerzeichen in Electron). Seit dem Vorschlag wurde aber nichts
            // anderes getippt und nicht geklickt – sonst wäre er weg. Also an der Cursorstelle wie getippt einfügen.
            typeChunk(chunk)
            completionLast = "Letzter \(keyName) (\(app)): App meldete Text anders – per Tastatur eingefügt"
        } else {
            // App gibt den Text gerade nicht heraus (z. B. manche Browser): wie getippt einfügen
            typeChunk(chunk)
            completionLast = "Letzter \(keyName) (\(app)): Text nicht lesbar – per Tastatur eingefügt"
        }
        Debug.log("Tab", completionLast)
        if !c.used { c.used = true; Prefs.shared.completeAccepted += 1 }
        let piece = chunk.trimmingCharacters(in: .whitespaces)
        // Wo das Eingefügte steht – nur wenn über die Bedienungshilfen eingesetzt (sonst ist die Zählung unsicher)
        let lead = chunk.prefix { $0.isWhitespace }.utf16.count
        let insStart: Int? = typingStarted ? nil : c.caret
        let insElement: AXUIElement? = typingStarted ? nil : c.element
        if !piece.isEmpty { acceptedChunks.append((piece, CACurrentMediaTime())) }
        c.text = String(c.text.dropFirst(chunk.count))
        c.caret += chunk.utf16.count
        c.tail = String((c.tail + chunk).suffix(12))
        let used = c.text.trimmingCharacters(in: .whitespaces).isEmpty
        if used { hideCompletion() } else { pendingCompletion = c; refreshFixExpiry(8) }
        // Blase versetzen und weiter vorschlagen erst, wenn das Wort wirklich dasteht – sonst sitzt die Blase
        // auf dem neuen Wort und der nächste Vorschlag käme aus dem alten Text (ohne Leerzeichen)
        let finish = { [weak self] in
            guard let self else { return }
            let r = self.caretRect()
            if let r { self.lastCaretRect = r; self.brain.noteCaret(r) }
            if !piece.isEmpty && !self.typedLive {
                // `after`: Leerzeichen hinter dem Eingefügten (stehen zwischen Wort und Cursor)
                self.sparkle(.add, element: insElement, start: insStart.map { $0 + lead }, text: piece, caret: r,
                             after: String(chunk.reversed().prefix { $0.isWhitespace }), markerField: c.element)
            }
            self.typedLive = false
            // Endet das Übernommene mit . ! ?, fehlt der Tastendruck, der sonst das Lernen anstößt.
            // Ob der Satz größtenteils per Tab kam, prüft learnSentence wie immer selbst.
            if let e = piece.last, Completer.sentenceEnd.contains(e), Prefs.shared.learnStyle {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.learnSentence() }
            }
            if used { self.scheduleCompletion(delay: 0.02) } else { self.moveSuggestion() }
            // Während der Schreibmaschine noch mal Tab gedrückt: gleich das nächste Wort
            if self.queuedAccepts > 0 {
                self.queuedAccepts -= 1
                if !used, self.pendingCompletion != nil { self.applyCompletion() } else { self.queuedAccepts = 0 }
            }
        }
        if typingStarted { onTyped = finish } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { finish() } }
    }

    /// Wird ein Vorschlag getippt? Dann läuft das Weitere erst nach dem Tippen (onTyped)
    private var typingStarted = false
    private var onTyped: (() -> Void)?
    private func typeChunk(_ chunk: String) {
        typingStarted = true
        guard liveTyping, chunk.trimmingCharacters(in: .whitespaces).count > 1 else {
            Keyboard.typeWhenReleased(chunk) { [weak self] in self?.verify() }
            return
        }
        // Schreibmaschine: Buchstabe für Buchstabe direkt an die App tippen. Was du währenddessen tippst,
        // hält der Tastenpuffer fest; ein weiteres Tab übernimmt danach das nächste Wort.
        typedLive = true
        let chars = Array(chunk)
        let step = Sparkle.liveStep(chars.count)
        Keyboard.targetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        var rects: [Int: NSRect] = [:]
        var strike: LiveStrike?
        if let c = lastCaretRect {
            let font = NSFont.systemFont(ofSize: max(10, c.height * 0.8))
            let w = ceil((chunk as NSString).size(withAttributes: [.font: font]).width)
            for l in Sparkle.spread(chunk, over: NSRect(x: c.maxX, y: c.minY, width: w, height: c.height), strong: []) { rects[l.index] = l.rect }
            strike = LiveStrike(near: c, width: w)
        }
        KeyBuffer.shared.start(maxSeconds: step * Double(chars.count) + 1.5, swallowAccept: true)
        KeyBuffer.shared.whenAcceptReleased { [weak self] in
            var i = 0
            func next() {
                guard i < chars.count else {
                    strike?.finish()
                    self?.queuedAccepts += KeyBuffer.shared.takeAcceptPresses()
                    KeyBuffer.shared.release()
                    Debug.log("Tab", "Schreibmaschine: \(chars.count) Zeichen getippt (je \(Int(step * 1000)) ms)")
                    self?.verify()
                    return
                }
                Keyboard.type(String(chars[i]), direct: true)
                if let r = rects[i], !chars[i].isWhitespace { strike?.hit(r, chars[i]) }
                i += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + step) { next() }
            }
            next()
        }
    }

    /// Vorschläge sichtbar Buchstabe für Buchstabe tippen? (Schalter „Schreibmaschine“, nicht bei „Bewegung reduzieren“)
    private var liveTyping: Bool {
        Prefs.shared.sparkle && Prefs.shared.typewriter && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !brain.privacy && !IsSecureEventInputEnabled()
    }
    /// Der letzte Vorschlag lief schon mit Schreibmaschine – danach kein zweites Funkeln
    private var typedLive = false
    /// Während des sichtbaren Tippens gedrückte Übernehmen-Tasten: danach je ein weiteres Wort übernehmen
    private var queuedAccepts = 0

    /// Über die Bedienungshilfen, aber Buchstabe für Buchstabe; jeder Buchstabe schlägt ein, sobald er dasteht
    private func insertSlowly(_ chunk: String, into el: AXUIElement, at caret: Int) {
        typingStarted = true
        typedLive = true
        let chars = Array(chunk)
        let step = Sparkle.liveStep(chars.count)
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        Keyboard.targetPID = pid
        var strike: LiveStrike?
        if let c = lastCaretRect {
            let font = NSFont.systemFont(ofSize: max(10, c.height * 0.8))
            strike = LiveStrike(near: c, width: ceil((chunk as NSString).size(withAttributes: [.font: font]).width) * 1.3)
        }
        KeyBuffer.shared.start(maxSeconds: step * Double(chars.count) + 1.5, swallowAccept: true)
        func put(_ text: String, at p: Int) -> Bool {
            if Watcher.axDeadTest { return true }      // Test: App meldet „erledigt“, tut aber nichts
            var cr = CFRange(location: p, length: 0)
            guard let v = AXValueCreate(.cfRange, &cr),
                  AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, v) == .success else { return false }
            return AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        }
        // Einschlag erst beim nächsten Takt abfragen – dann hat die App das Layout fertig
        func strikePrevious(_ i: Int, _ at: Int) {
            guard i >= 0, !chars[i].isWhitespace else { return }
            let len = String(chars[i]).utf16.count
            if let b = bounds(of: el, range: CFRange(location: at - len, length: len)), b.width < 80, b.height < 80 {
                strike?.hit(flip(b), chars[i])
            }
        }
        var pos = caret, i = 0, smooth = true
        func done() {
            strikePrevious(i - 1, pos)
            var check = CFRange(location: caret, length: chunk.utf16.count)
            var ref: CFTypeRef?
            let ok = AXValueCreate(.cfRange, &check).map {
                AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, $0, &ref) == .success
            } ?? false && (ref as? String) == chunk
            var end = CFRange(location: caret + chunk.utf16.count, length: 0)
            if let ev = AXValueCreate(.cfRange, &end) { AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, ev) }
            strike?.finish()
            queuedAccepts += KeyBuffer.shared.takeAcceptPresses()
            KeyBuffer.shared.release()
            Debug.log("Tab", "Weg: Bedienungshilfen, Schreibmaschine (\(chars.count) Zeichen, je \(Int(step * 1000)) ms\(smooth ? "" : ", Rest auf einmal"))\(ok ? ", geprüft ✓" : " – Nachprüfung NEIN")")
            let f = onTyped; onTyped = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { f?() }
        }
        // Steht der Text wirklich da? Manche Apps (z. B. WhatsApp) melden „erledigt“ und tun nichts.
        func landed(_ text: String, at p: Int) -> Bool {
            var r = CFRange(location: p, length: text.utf16.count)
            var ref: CFTypeRef?
            if !Watcher.axDeadTest, let v = AXValueCreate(.cfRange, &r),
               AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, v, &ref) == .success,
               (ref as? String) == text { return true }
            if let (t, c) = textAndCaret(in: el, max: 40), c == p + text.utf16.count, t.hasSuffix(text) { return true }
            return false
        }
        func next() {
            strikePrevious(i - 1, pos)
            guard i < chars.count else { done(); return }
            let one = String(chars[i])
            if i == 0 {
                // Erster Buchstabe als Probe: Kommt er nicht an, für diese App künftig tippen – und jetzt gleich auch
                let ok = put(one, at: pos)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self else { return }
                    if ok && landed(one, at: pos) {
                        pos += one.utf16.count; i = 1
                        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, step - 0.05)) { next() }
                        return
                    }
                    Self.axWriteIgnored.insert(Self.bundleID(pid))
                    Debug.log("Tab", "Einsetzen per Bedienungshilfen kam nicht an – diese App bekommt Vorschläge ab jetzt getippt")
                    strike?.cancel()
                    self.typedLive = false
                    self.typeChunk(chunk)
                }
                return
            }
            guard put(one, at: pos) else {
                let rest = String(chars[i...])              // klappt nicht mehr einzeln: Rest auf einmal
                if put(rest, at: pos) { pos += rest.utf16.count }
                i = chars.count; smooth = false
                done()
                return
            }
            pos += one.utf16.count; i += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + step) { next() }
        }
        next()
    }

    /// Nachprüfen (nur fürs Protokoll): Steht das eingefügte Wort jetzt wirklich vor dem Cursor?
    private var verifyChunk: (String, AXUIElement)?
    private func verify() {
        // Erst kurz warten, bis die App das Getippte verarbeitet hat, dann Blase setzen bzw. weiter vorschlagen
        let f = onTyped; onTyped = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { f?() }
        guard let (chunk, el) = verifyChunk else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            let ok = self.textAndCaret(in: self.lastElement ?? el, max: 60).map { $0.text.hasSuffix(chunk.trimmingCharacters(in: .whitespaces)) }
            Debug.log("Tab", "Nachprüfung: Wort steht im Text? \(ok.map { $0 ? "JA ✓" : "NEIN ✗" } ?? "nicht lesbar")")
        }
    }

    private func insert(_ chunk: String, into el: AXUIElement, at caret: Int, tail: String) {
        var pid: pid_t = 0
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        if (AXUIElementGetPid(el, &pid) == .success && Keyboard.isChromium(pid)) || Keyboard.isChromium(frontPID) {
            typeChunk(chunk)        // Electron/Chrome: Cursor nicht anfassen, einfach tippen
            Debug.log("Tab", "Weg: getippt (Electron/Chrome)")
            return
        }
        // Felder nur mit Text-Markern (Mail, Webseiten in Safari): Einsetzen per Bedienungshilfen meldet dort
        // „erledigt“, tut aber nichts → immer tippen
        var rr: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rr) != .success {
            typeChunk(chunk)
            Debug.log("Tab", "Weg: getippt (nur Text-Marker)")
            return
        }
        if Watcher.forceTypeKeys { typeChunk(chunk); Debug.log("Tab", "Weg: getippt (Test)"); return }
        if Self.axWriteIgnored.contains(Self.bundleID(pid)) {
            typeChunk(chunk)
            Debug.log("Tab", "Weg: getippt (App ignoriert Einsetzen per Bedienungshilfen)")
            return
        }
        if liveTyping, chunk.trimmingCharacters(in: .whitespaces).count > 1 {
            insertSlowly(chunk, into: el, at: caret)
            return
        }
        var cr = CFRange(location: caret, length: 0)
        var inserted = false
        if Watcher.axDeadTest || (AXValueCreate(.cfRange, &cr).map { AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, $0) == .success } ?? false
           && AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, chunk as CFString) == .success) {
            var check = CFRange(location: caret, length: chunk.utf16.count)
            var ref: CFTypeRef?
            if let cv = AXValueCreate(.cfRange, &check),
               AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, cv, &ref) == .success,
               (ref as? String) == chunk {
                inserted = true
                var end = CFRange(location: caret + chunk.utf16.count, length: 0)
                if let ev = AXValueCreate(.cfRange, &end) { AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, ev) }
            } else if let (after, _) = textAndCaret(in: el, max: 60),
                      after.hasSuffix(chunk.trimmingCharacters(in: .whitespaces)) {
                inserted = true      // steht wirklich vor dem Cursor – die App meldet es nur anders
            }
        }
        if !inserted { typeChunk(chunk); Self.axWriteIgnored.insert(Self.bundleID(pid)) }   // Ersatzweg: wie getippt
        Debug.log("Tab", inserted ? "Weg: Bedienungshilfen, geprüft ✓" : "Weg: getippt (Einsetzen nicht nachweisbar)")
    }

    /// Testmodus: Textcursor der aktiven App abfragen, als würde getippt.
    func simulateTyping() -> String {
        brain.noteKey()
        let r = caretRect()
        if let r { brain.noteCaret(r) }
        let where_ = r.map { String(format: "Cursor bei (%.0f, %.0f) %.0f×%.0f", $0.minX, $0.minY, $0.width, $0.height) } ?? "kein Cursor"
        return "\(where_) in \(lastCaretApp) [\(lastCaretInfo)]"
    }

    /// Electron- und Chrome-Apps geben ihre Textfelder nur heraus, wenn ein Hilfsprogramm danach fragt.
    private func enableAccessibility(of pid: pid_t) {
        guard !enhancedPIDs.contains(pid) else { return }
        enhancedPIDs.insert(pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)     // Electron
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)   // Chrome & Co.
    }

    /// Nur Testmodus: eine bestimmte App abfragen statt der aktiven (GLUBSCHI_CARET_APP=Claude)
    private let testApp = ProcessInfo.processInfo.environment["GLUBSCHI_CARET_APP"]

    private func caretRect() -> NSRect? {
        var root = AXUIElementCreateSystemWide()
        if let name = testApp,
           let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) {
            lastCaretApp = name
            enableAccessibility(of: app.processIdentifier)
            root = AXUIElementCreateApplication(app.processIdentifier)
        } else if let front = NSWorkspace.shared.frontmostApplication {
            lastCaretApp = front.localizedName ?? "?"
            enableAccessibility(of: front.processIdentifier)
        }
        AXUIElementSetMessagingTimeout(root, 0.15)
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        let element: AXUIElement
        if err == .success, let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() {
            element = focusedRef as! AXUIElement
        } else if let found = focusedTextElement() {
            // Electron/Chromium beantworten die Fokus-Frage oft nicht – dann selbst im Fenster suchen
            element = found
        } else {
            lastCaretInfo = "kein Fokus-Element (AX-Fehler \(err.rawValue))"
            if lastLoggedField != lastCaretApp + "|kein" { lastLoggedField = lastCaretApp + "|kein"; Debug.log("Feld", lastCaretInfo) }
            return nil
        }

        // Passwortfelder: gar nicht erst hinschauen
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String, subrole == kAXSecureTextFieldSubrole as String {
            brain.setPrivacy(true)
            lastElement = nil
            return nil
        }
        lastElement = element
        lastElementAt = CACurrentMediaTime()

        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        var info = ["Rolle \((role as? String) ?? "?")"]
        defer {
            lastCaretInfo = info.joined(separator: " · ")
            let key = lastCaretApp + "|" + (info.first ?? "") + "|" + (info.count > 2 ? info[2] : "")
            if key != lastLoggedField { lastLoggedField = key; Debug.log("Feld", lastCaretInfo) }
        }

        // 1. Klassisch: Bereich der Auswahl → Rahmen
        var caretIndex = -1
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() {
            var range = CFRange()
            AXValueGetValue(rangeRef as! AXValue, .cfRange, &range)
            info.append("Auswahl \(range.location)+\(range.length)")
            if range.length == 0 { caretIndex = range.location }
            if let r = bounds(of: element, range: range) {
                info.append("Rahmen direkt ✓")
                return flip(CGRect(x: r.minX, y: r.minY, width: max(1, min(r.width, 2)), height: r.height))
            }
            // Blinkender Cursor ohne Auswahl: viele Apps (Chromium/Electron) liefern dafür nichts –
            // dann das Zeichen davor (oder danach) nehmen
            if range.length == 0 {
                if range.location > 0, let r = bounds(of: element, range: CFRange(location: range.location - 1, length: 1)) {
                    info.append("Zeichen davor ✓")
                    return flip(CGRect(x: r.maxX, y: r.minY, width: 1, height: r.height))
                }
                if let r = bounds(of: element, range: CFRange(location: range.location, length: 1)) {
                    info.append("Zeichen danach ✓")
                    return flip(CGRect(x: r.minX, y: r.minY, width: 1, height: r.height))
                }
            }
            info.append("Bereich ohne Rahmen")
        } else {
            info.append("keine Auswahl")
        }

        // 2. Chrome/Safari: Text-Marker
        var markerRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &markerRef) == .success, let markerRef {
            var boundsRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(element, "AXBoundsForTextMarkerRange" as CFString, markerRef, &boundsRef) == .success,
               let boundsRef, CFGetTypeID(boundsRef) == AXValueGetTypeID() {
                var r = CGRect.zero
                if AXValueGetValue(boundsRef as! AXValue, .cgRect, &r), plausible(r) {
                    info.append("Text-Marker ✓")
                    // Leeres Feld: Chromium meldet die ganze Zeile – der Cursor steht dann am Anfang
                    let x = (caretIndex == 0 && r.width > 4) ? r.minX : r.maxX
                    return flip(CGRect(x: x, y: r.minY, width: 1, height: r.height))
                }
            }
            info.append("Text-Marker ohne Rahmen")
        }

        // 3. Nur bei kleinen Feldern auf das Feld schauen – bei großen wüsste man nicht, wo
        if let f = frame(of: element), f.height < 60, f.width < 400 {
            info.append("kleines Feld")
            return f
        }
        info.append("nichts Brauchbares")
        return nil
    }

    private(set) var lastCaretInfo = ""
    private var lastLoggedField = ""

    // Rechtschreibung

    /// Zuletzt gefundenes Textfeld (für die Rechtschreibprüfung des letzten Worts)
    private var lastElement: AXUIElement?
    private var lastElementAt: Double = -100
    private var lastSpellComment: Double = -1000

    /// Für die Statuszeile: in welcher App zuletzt geprüft wurde und ob der Text lesbar war (nie der Text selbst)
    private(set) var spellApp = ""
    private(set) var spellReadable: Bool?
    private var spellBusy = false

    /// Nach jedem Wortende: das Wort im Wörterbuch prüfen. Nach einem Satzende zusätzlich den ganzen Satz
    /// mit Apples Sprachmodell. Gelesen werden höchstens die letzten 220 Zeichen vor dem Cursor; gespeichert
    /// wird nichts, alles bleibt auf dem Mac.
    /// App steht auf der Ausnahmeliste: dort hilft Glubschi gar nicht (keine Vorschläge, Korrekturen, kein Lernen)
    static var frontExcluded: Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return Prefs.shared.learnExcluded.contains(id)
    }

    func checkLastWord(sentenceEnd: Bool) {
        guard !Self.frontExcluded else { return }
        let now = CACurrentMediaTime()
        guard Prefs.shared.spellCheck, trusted, !brain.privacy, !brain.quiet, !IsSecureEventInputEnabled(), !spellBusy,
              now - lastSpellComment > Speller.minInterval,
              let element = lastElement, now - lastElementAt < 3 else { return }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let sub = subroleRef as? String, sub == kAXSecureTextFieldSubrole as String { return }
        spellApp = lastCaretApp
        let before = textBeforeCaret(in: element, max: 220)
        if before == nil {
            // Leeres Feld (z. B. Nachricht gerade abgeschickt), Cursor ganz vorn oder etwas markiert: lesbar, nur nichts zu prüfen
            var rr: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rr) == .success,
               let rr, CFGetTypeID(rr) == AXValueGetTypeID() {
                var sel = CFRange()
                AXValueGetValue(rr as! AXValue, .cfRange, &sel)
                if sel.location == 0 || sel.length > 0 { return }
            }
        }
        if spellReadable != (before != nil) { Debug.log("Korrektur", before != nil ? "Textfeld lesbar ✓" : "Textfeld NICHT lesbar – keine Prüfung") }
        spellReadable = before != nil
        guard let before else { return }
        let sentence = Speller.lastSentence(in: before)
        guard !sentence.isEmpty else { return }
        spellBusy = true
        Task { @MainActor [weak self] in
            let found = await Speller.check(sentence: sentence, onlyLastWord: !sentenceEnd)
            guard let self else { return }
            self.spellBusy = false
            guard let found, !self.brain.privacy, CACurrentMediaTime() - self.lastSpellComment > Speller.minInterval else { return }
            self.lastSpellComment = CACurrentMediaTime()
            var line = Lines.spelling(wrong: found.wrong, right: found.right)
            if Prefs.shared.spellTab, Prefs.shared.bubbles, !self.brain.quiet,
               self.offerFix(PendingFix(element: element, wrong: found.wrong, right: found.right, byAI: found.source != "Wörterbuch" && found.source != "Regel"),
                             for: 3.2 + Double(line.count + 8) * 0.06) {
                line += BubbleView.tabHint
            }
            self.brain.think(line)
            Prefs.shared.spellShown += 1
            if found.source != "Wörterbuch" && found.source != "Regel" { Prefs.shared.spellShownAI += 1 }
        }
    }

    private func textBeforeCaret(in element: AXUIElement, max n: Int) -> String? {
        textAndCaret(in: element, max: n)?.text
    }

    /// WebKit-Felder (Mail, Safari, Notizen-Web …) kennen oft keine Zeichen-Bereiche, nur „Text-Marker“.
    /// Dann: Text vom Anfang des Feldes bis zum Cursor holen, nur das Ende behalten, Rest sofort verwerfen.
    private func markerTextAndCaret(in el: AXUIElement, max n: Int) -> (text: String, caret: Int)? {
        var selRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &selRef) == .success, let selRef else { return nil }
        var selStr: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(el, "AXStringForTextMarkerRange" as CFString, selRef, &selStr) == .success,
           let s = selStr as? String, !s.isEmpty { return nil }          // etwas markiert: nichts vorschlagen
        guard CFGetTypeID(selRef) == AXTextMarkerRangeGetTypeID() else { return nil }
        let caretRef = AXTextMarkerRangeCopyStartMarker(selRef as! AXTextMarkerRange)
        var startRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXStartTextMarker" as CFString, &startRef) == .success, let startRef else { return nil }
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, "AXTextMarkerRangeForUnorderedTextMarkers" as CFString,
                                                         [startRef, caretRef] as CFArray, &rangeRef) == .success, let rangeRef else { return nil }
        var strRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, "AXStringForTextMarkerRange" as CFString, rangeRef, &strRef) == .success,
              let all = strRef as? String, !all.isEmpty else { return nil }
        return (String(all.suffix(n)), all.utf16.count)
    }

    /// Rahmen eines Worts, das (gefolgt von `after`) direkt vor dem Cursor steht – über Text-Marker.
    /// Geht Zeichen für Zeichen vom Cursor zurück und nimmt den Rahmen nur, wenn dort nachweislich genau das Wort steht.
    private func markerWordRect(in el: AXUIElement, word: String, after: String) -> CGRect? {
        guard !word.isEmpty, word.count + after.count <= 80 else { return nil }
        var selRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &selRef) == .success, let selRef,
              CFGetTypeID(selRef) == AXTextMarkerRangeGetTypeID() else { return nil }
        var m: CFTypeRef = AXTextMarkerRangeCopyEndMarker(selRef as! AXTextMarkerRange)
        func back(_ n: Int) -> Bool {
            for _ in 0..<n {
                var prev: CFTypeRef?
                guard AXUIElementCopyParameterizedAttributeValue(el, "AXPreviousTextMarkerForTextMarker" as CFString, m, &prev) == .success,
                      let prev else { return false }
                m = prev
            }
            return true
        }
        func range(_ a: CFTypeRef, _ b: CFTypeRef) -> CFTypeRef? {
            var r: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(el, "AXTextMarkerRangeForUnorderedTextMarkers" as CFString,
                                                             [a, b] as CFArray, &r) == .success else { return nil }
            return r
        }
        func string(_ r: CFTypeRef) -> String? {
            var s: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(el, "AXStringForTextMarkerRange" as CFString, r, &s) == .success else { return nil }
            return s as? String
        }
        guard back(after.count) else { return nil }
        let end = m
        guard back(word.count), let wordRange = range(m, end), string(wordRange) == word else { return nil }
        var bRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, "AXBoundsForTextMarkerRange" as CFString, wordRange, &bRef) == .success,
              let bRef, CFGetTypeID(bRef) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(bRef as! AXValue, .cgRect, &r), r.width > 1, r.width <= CGFloat(30 * word.count + 20), r.height < 80,
              plausible(r) else { return nil }
        return r
    }

    /// Text vor dem Cursor (höchstens n Zeichen) und die Cursor-Position im Feld (UTF-16)
    private func textAndCaret(in element: AXUIElement, max n: Int) -> (text: String, caret: Int)? {
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return markerTextAndCaret(in: element, max: n) }
        var sel = CFRange()
        AXValueGetValue(rangeRef as! AXValue, .cfRange, &sel)
        guard sel.length == 0, sel.location > 0 else { return nil }
        var want = CFRange(location: Swift.max(0, sel.location - n), length: Swift.min(n, sel.location))
        // Nur diesen kleinen Ausschnitt abfragen …
        if let v = AXValueCreate(.cfRange, &want) {
            var strRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, v, &strRef) == .success,
               let str = strRef as? String, !str.isEmpty { return (str, sel.location) }
        }
        // … sonst (manche Apps) den Feldinhalt holen, das Ende ausschneiden und den Rest sofort verwerfen
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let all = valueRef as? String else { return nil }
        let u = Array(all.utf16)
        guard sel.location <= u.count else { return nil }
        return (String(utf16CodeUnits: Array(u[want.location..<sel.location]), count: sel.location - want.location), sel.location)
    }

    // Korrigieren mit Tab

    /// Testmodus: eigenes Fenster mit Tippfehler, Korrektur auslösen, Ergebnis ausgeben, beenden
    var testWindow: NSWindow?
    /// Messung in einer echten App (z. B. WhatsApp): Welche Tasten kommen auf welchem Weg an?
    /// Fasst nur den Cursor an, tippt höchstens ein „x“ und löscht es wieder, drückt nie Return.
    /// Messung, die nur liest: Wie zählt die App Positionen – in UTF-16 (wie macOS) oder anders (z. B. Bytes)?
    /// Ausgegeben werden nur Zahlen und JA/NEIN, nie der Text.
    /// Aufruf: open -n -g -W --env GLUBSCHI_FIELDPROBE=1 --stderr datei /Applications/Glubschi.app
    func runFieldProbe() {
        func out(_ s: String) { fputs(s + "\n", stderr) }
        out("Bedienungshilfen: \(trusted ? "frei ✓" : "nicht frei")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            defer { exit(0) }
            guard let front = NSWorkspace.shared.frontmostApplication else { out("keine App vorn"); return }
            out("App vorn: \(front.localizedName ?? "?")")
            let app = AXUIElementCreateApplication(front.processIdentifier)
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref)
            guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { out("kein Textfeld im Fokus"); return }
            let el = ref as! AXUIElement
            var v: CFTypeRef?, n: CFTypeRef?, sel: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v)
            AXUIElementCopyAttributeValue(el, kAXNumberOfCharactersAttribute as CFString, &n)
            AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &sel)
            guard let text = v as? String else { out("Text nicht lesbar"); return }
            let nonASCII = text.unicodeScalars.filter { $0.value > 127 }.count
            out("Zeichen: UTF-16 \(text.utf16.count) · Bytes \(text.utf8.count) · App meldet \((n as? Int).map(String.init) ?? "–") · Nicht-ASCII-Zeichen \(nonASCII)")
            guard let sel, CFGetTypeID(sel) == AXValueGetTypeID() else { out("keine Auswahl"); return }
            var r = CFRange(); AXValueGetValue(sel as! AXValue, .cfRange, &r)
            out("Cursor laut App: \(r.location)")
            let ns = text as NSString
            // Welche Zählung passt zum Cursor? Prüfen über AXStringForRange der letzten Zeichen vor dem Cursor
            for k in [3, 6] where r.location >= k {
                var rr = CFRange(location: r.location - k, length: k)
                guard let rv = AXValueCreate(.cfRange, &rr) else { continue }
                var sRef: CFTypeRef?
                let got = AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, rv, &sRef) == .success
                    ? sRef as? String : nil
                let u16 = r.location <= ns.length ? ns.substring(with: NSRange(location: r.location - k, length: k)) : nil
                let bytes = Array(text.utf8)
                let u8 = r.location <= bytes.count ? String(decoding: bytes[(r.location - k)..<r.location], as: UTF8.self) : nil
                out("  \(k) Zeichen vor dem Cursor: App liefert \(got == nil ? "nichts" : "\(got!.utf16.count) Zeichen") · passt zu UTF-16-Zählung \(got != nil && got == u16 ? "JA" : "NEIN") · passt zu Byte-Zählung \(got != nil && got == u8 ? "JA" : "NEIN")")
            }
            // Wo steht der Cursor im Text, wenn man Bytes zählt?
            let bytesBefore = String(decoding: Array(text.utf8).prefix(r.location), as: UTF8.self).utf16.count
            out("Cursor als Bytes gelesen entspräche UTF-16-Stelle \(bytesBefore)")
        }
    }

    /// Messung, die nur liest: Findet das Funkeln das letzte Wort vor dem Cursor über die Text-Marker, und wie weit
    /// läge die alte Schätzung daneben? Ausgegeben werden nur Lagen und Längen, nie der Text.
    /// Aufruf: open -n -g -W --env GLUBSCHI_MARKERPROBE=1 --stderr datei /Applications/Glubschi.app (App vorn, Cursor hinter einem Wort)
    func runMarkerProbe() {
        func out(_ s: String) { fputs(s + "\n", stderr) }
        out("Bedienungshilfen: \(trusted ? "frei ✓" : "nicht frei")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
            defer { exit(0) }
            guard let front = NSWorkspace.shared.frontmostApplication else { out("keine App vorn"); return }
            out("App vorn: \(front.localizedName ?? "?")")
            let app = AXUIElementCreateApplication(front.processIdentifier)
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref)
            guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { out("kein Textfeld im Fokus"); return }
            let el = ref as! AXUIElement
            guard let tc = textAndCaret(in: el, max: 200) else { out("Text vor dem Cursor nicht lesbar"); return }
            let after = String(tc.text.reversed().prefix { $0.isWhitespace }.reversed())
            let rest = tc.text.dropLast(after.count)
            let word = String(rest.reversed().prefix { !$0.isWhitespace && !$0.isPunctuation }.reversed())
            guard !word.isEmpty else {
                // Nur die Art der letzten Zeichen, nie die Buchstaben selbst
                let kinds = tc.text.suffix(6).unicodeScalars.map { u -> String in
                    CharacterSet.letters.contains(u) ? "Buchstabe" : CharacterSet.whitespacesAndNewlines.contains(u) || u.value < 32 || (0x2000...0x206F).contains(u.value) || u.value == 0xFFFC || u.value == 0xA0
                        ? String(format: "U+%04X", u.value) : "Zeichen"
                }
                out("kein Wort direkt vor dem Cursor · letzte Zeichen: \(kinds.joined(separator: " "))")
                return
            }
            out("Wort vor dem Cursor: \(word.count) Buchstaben, dahinter \(after.count) Leerzeichen")
            let c = caretRect()
            if let c { out("Cursor: x \(Int(c.minX)) y \(Int(c.minY))") } else { out("Cursor: keine Lage") }
            if let fr = frame(of: el) { out("Feld: links \(Int(fr.minX)), rechts \(Int(fr.maxX))") }
            if let r = markerWordRect(in: el, word: word, after: after) {
                let f = flip(r)
                out("Text-Marker: Wort gefunden ✓ x \(Int(f.minX)) y \(Int(f.minY)) b \(Int(f.width)) h \(Int(f.height))")
                if let c { out(abs(f.minY - c.minY) < 4 ? "  Wort und Cursor in derselben Zeile" : "  Wort steht in einer anderen Zeile als der Cursor (Zeilenrand)") }
            } else {
                out("Text-Marker: Wort NICHT gefunden ✗")
            }
        }
    }

    /// Aufruf: open -n -g --env GLUBSCHI_KEYPROBE=1 --stderr datei /Applications/Glubschi.app (App vorn, Cursor im Textfeld)
    func runKeyProbe() {
        func out(_ s: String) { fputs(s + "\n", stderr) }
        out("Bedienungshilfen: \(trusted ? "frei ✓" : "nicht frei")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
            guard let front = NSWorkspace.shared.frontmostApplication else { out("keine App vorn"); exit(1) }
            out("App vorn: \(front.localizedName ?? "?") (\(front.bundleIdentifier ?? "?"))")
            let app = AXUIElementCreateApplication(front.processIdentifier)
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref)
            guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { out("kein Textfeld im Fokus"); exit(1) }
            let el = ref as! AXUIElement
            func state() -> (len: Int, caret: Int)? { textAndCaret(in: el, max: 400).map { ($0.text.count, $0.caret) } }
            guard let s0 = state() else { out("Textfeld nicht lesbar"); exit(1) }
            out("Start: Cursor \(s0.caret), \(s0.len) Zeichen davor")
            Keyboard.targetPID = front.processIdentifier
            let modes: [(String, String, Double)] = [("pid", "direkt an die App, Rutsch", 0), ("pid", "direkt an die App, 40 ms", 0.04),
                                                     ("hid", "Tastatur-Ebene, 40 ms", 0.04), ("session", "Sitzung, 40 ms", 0.04)]
            var results: [String] = []
            func run(_ k: Int) {
                guard k < modes.count else {
                    // Rücktaste: ein x tippen (wie die Schreibmaschine) und auf jedem Weg wieder löschen
                    backspace(0); return
                }
                let (mode, name, pace) = modes[k]
                Keyboard.postModeOverride = mode
                let before = state()?.caret ?? -1
                Keyboard.play([.key(123, 3)], pace: pace) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        let mid = state()?.caret ?? -1
                        Keyboard.play([.key(124, 3)], pace: pace) {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                let after = state()?.caret ?? -1
                                let r = "← ×3 / → ×3 \(name): Cursor \(before) → \(mid) → \(after) \(mid == before - 3 && after == before ? "✓" : "✗")"
                                out(r); results.append(r)
                                run(k + 1)
                            }
                        }
                    }
                }
            }
            // Wie eine echte Korrektur: eigenes Testwort tippen und mit dem geprüften Weg verbessern.
            // Ausgegeben wird nur, was hinter der alten Cursor-Stelle steht (das eigene Testwort), nie der übrige Text.
            let fixCases: [(String, String, String)] = [
                ("einfaches Wort", "Glubschtst", "Glubschtest"),
                ("Wort mit Umlaut", "Glübschtst", "Glübschtest"),
                ("Wort mit Bindestrich", "Glubsch-Tst", "Glubsch-Test")]
            func typeSlow(_ t: String, _ done: @escaping () -> Void) {
                Keyboard.postModeOverride = "pid"
                Keyboard.play(t.map { .text(String($0)) }, pace: 0.04, then: done)
            }
            func own(_ caret0: Int) -> (String, Int)? {
                guard let t = self.textAndCaret(in: el, max: 400) else { return nil }
                let ns = t.text as NSString
                let from = ns.length - (t.caret - caret0)
                guard from >= 0, from <= ns.length else { return ("?", t.caret) }
                return (ns.substring(from: from), t.caret)
            }
            func fix(_ k: Int) {
                guard k < fixCases.count else { Keyboard.postModeOverride = nil; out("fertig"); exit(0) }
                let (name, wrong, right) = fixCases[k]
                guard let len0 = state()?.len, let caret0 = state()?.caret else { out("nicht lesbar"); exit(1) }
                typeSlow(" \(wrong) ") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        Keyboard.postModeOverride = "pid"
                        let c = caret0 + wrong.utf16.count + 2          // Cursor hinter „ Testwort “
                        self.replaceChecked(el, start: c - wrong.utf16.count - 1, wrong: wrong, right: right, caret: c) { ok, why, _ in
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                let o = own(caret0)
                                // Mail macht aus Leerzeichen am Ende gern geschützte Leerzeichen (U+00A0)
                                let ownText = o?.0.replacingOccurrences(of: "\u{00A0}", with: " ")
                                let good = ownText == " \(right) " && o?.1 == caret0 + right.utf16.count + 2
                                out("Korrektur \(name): \(good ? "✓" : "✗ – eigenes Testwort jetzt „\(o?.0 ?? "?")“")\(ok ? "" : " · abgebrochen: \(why)")")
                                // Aufräumen: nur das eigene Testwort löschen – und nur, wenn der Cursor nachweislich direkt
                                // dahinter steht. Nie den Cursor weiterschieben: hinter ihm kann noch Text stehen (Signatur).
                                guard let o, o.1 > caret0, let ownText, ownText == " \(right) " || ownText == " \(wrong) " else {
                                    out("  Cursor nicht hinter dem Testwort – nichts gelöscht, bitte selbst prüfen"); exit(1)
                                }
                                Keyboard.postModeOverride = "pid"
                                Keyboard.play([.key(51, o.1 - caret0)], pace: 0.03) {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                        if state()?.len != len0 || state()?.caret != caret0 { out("  aufräumen unvollständig – bitte prüfen"); exit(1) }
                                        fix(k + 1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            func backspace(_ k: Int) {
                guard k < modes.count else { fix(0); return }
                let (mode, name, pace) = modes[k]
                let len0 = state()?.len ?? -1
                Keyboard.postModeOverride = "pid"
                Keyboard.type("x", direct: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    let len1 = state()?.len ?? -1
                    Keyboard.postModeOverride = mode
                    Keyboard.play([.key(51, 1)], pace: pace) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            let len2 = state()?.len ?? -1
                            out("x tippen, ⌫ \(name): Zeichen \(len0) → \(len1) → \(len2) \(len1 == len0 + 1 && len2 == len0 ? "✓" : "✗")")
                            if len2 != len0 && len1 == len0 + 1 {
                                // x steht noch da: mit dem Weg der Schreibmaschine aufräumen, damit nichts zurückbleibt
                                Keyboard.postModeOverride = "hid"
                                Keyboard.play([.key(51, 1)], pace: 0.04) {}
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { out("  aufgeräumt: \(state()?.len == len0 ? "ja" : "NEIN – bitte das x löschen")"); backspace(k + 1) }
                            } else { backspace(k + 1) }
                        }
                    }
                }
            }
            run(0)
        }
    }

    func runTabTest() {
        fputs("Bedienungshilfen: \(trusted ? "frei ✓" : "nicht frei")\n", stderr)
        let w = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 420, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        let tv = NSTextView(frame: NSRect(x: 10, y: 10, width: 400, height: 60))
        let long = ProcessInfo.processInfo.environment["GLUBSCHI_TAB_LONG"] != nil   // Test: viel Text hinter dem Fehler
        tv.string = long ? "Das ist faltsch und danach habe ich schon ganz viel weitergeschrieben " : "Das ist faltsch und richtig "
        w.contentView?.addSubview(tv)
        testWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: long ? (tv.string as NSString).length : 16, length: 0))     // Cursor hinter „faltsch “ bzw. am Ende
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { fputs("Zeitüberschreitung\n", stderr); exit(1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            let app = AXUIElementCreateApplication(getpid())
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref)
            guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { fputs("kein Textfeld per AX\n", stderr); exit(1) }
            let el = ref as! AXUIElement
            fputs("Vorher: \(textAndCaret(in: el, max: 100).map { "„\($0.text)“ Cursor \($0.caret)" } ?? "nicht lesbar")\n", stderr)
            pendingFix = PendingFix(element: el, wrong: "faltsch", right: "falsch")
            applyFix()
            if ProcessInfo.processInfo.environment["GLUBSCHI_TAB_TYPING"] != nil {
                // Test: zwei Tasten mitten in die Korrektur tippen (wie ein Mensch, ohne Glubschi-Markierung)
                for (i, (code, ch)) in [(CGKeyCode(7), "x"), (CGKeyCode(16), "y")].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.04 + Double(i) * 0.03) {
                        let src = CGEventSource(stateID: .hidSystemState)
                        for down in [true, false] {
                            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
                            var u = Array(ch.utf16)
                            e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
                            e.post(tap: .cghidEventTap)
                        }
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (long ? 3.0 : 1.0)) {
                fputs("Nachher: „\(tv.string)“ Cursor \(tv.selectedRange().location)\n", stderr)
                let real = tv.firstRect(forCharacterRange: NSRange(location: 8, length: 6), actualRange: nil)
                let shown = Sparkle.shared.lastScreenRect
                fputs(String(format: "Lage: Wort x %.0f y %.0f b %.0f h %.0f · Funkeln x %.0f y %.0f b %.0f h %.0f\n",
                             real.minX, real.minY, real.width, real.height, shown.minX, shown.minY, shown.width, shown.height), stderr)
                exit(0)
            }
        }
    }

    /// Test: Vorschlag „schnelle Antwort“ mit Schreibmaschine übernehmen und zusehen, wie der Text wächst.
    /// GLUBSCHI_TYPE_KEYS=1 erzwingt den Tastatur-Weg, GLUBSCHI_TYPE_TYPING=1 tippt mittendrin „x“,
    /// GLUBSCHI_TYPE_TAB2=1 drückt mittendrin noch mal Tab (soll das zweite Wort übernehmen, kein Tabulator)
    func runTypeTest() {
        fputs("Bedienungshilfen: \(trusted ? "frei ✓" : "nicht frei")\n", stderr)
        let env = ProcessInfo.processInfo.environment
        let w = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 460, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        let tv = NSTextView(frame: NSRect(x: 10, y: 10, width: 440, height: 60))
        tv.font = .systemFont(ofSize: 15)
        tv.string = "Vielen Dank für deine "
        w.contentView?.addSubview(tv)
        testWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { fputs("Zeitüberschreitung\n", stderr); exit(1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            let app = AXUIElementCreateApplication(getpid())
            var ref: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref)
            guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { fputs("kein Textfeld per AX\n", stderr); exit(1) }
            let el = ref as! AXUIElement
            lastElement = el; lastElementAt = CACurrentMediaTime()
            lastCaretRect = caretRect()
            let caret = (tv.string as NSString).length
            Watcher.forceTypeKeys = env["GLUBSCHI_TYPE_KEYS"] != nil
            pendingCompletion = PendingCompletion(element: el, text: env["GLUBSCHI_TYPE_TEXT"] ?? "schnelle Antwort", caret: caret, tail: String(tv.string.suffix(12)))
            // Wachsen des Textes mitschreiben
            var seen: [String] = []
            let t0 = CACurrentMediaTime()
            Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
                let now = String(tv.string.dropFirst(22))
                if seen.last != now { seen.append(now); fputs(String(format: "%4.0f ms  „%@“\n", (CACurrentMediaTime() - t0) * 1000, now), stderr) }
            }
            applyCompletion()
            func post(_ code: CGKeyCode, _ ch: String, at: Double) {
                DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                    let src = CGEventSource(stateID: .hidSystemState)
                    for down in [true, false] {
                        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
                        var u = Array(ch.utf16)
                        e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
                        e.post(tap: .cghidEventTap)
                    }
                }
            }
            if env["GLUBSCHI_TYPE_TYPING"] != nil { post(7, "x", at: 0.12) }
            if env["GLUBSCHI_TYPE_TAB2"] != nil { post(48, "\t", at: 0.15) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                fputs("Nachher: „\(tv.string)“ Cursor \(tv.selectedRange().location)\n", stderr)
                exit(0)
            }
        }
    }
    static var forceTypeKeys = false
    /// Test: GLUBSCHI_TYPE_AXDEAD=1 – Einsetzen per Bedienungshilfen „klappt“, ändert aber nichts (wie in WhatsApp)
    static let axDeadTest = ProcessInfo.processInfo.environment["GLUBSCHI_TYPE_AXDEAD"] != nil
    /// Apps, in denen Einsetzen per Bedienungshilfen nicht ankommt – dort wird getippt. Wird von selbst gelernt
    /// und gemerkt (auch über Neustarts); WhatsApp ist von Anfang an dabei.
    static let knownAXIgnorers: Set<String> = ["net.whatsapp.WhatsApp"]
    static var axWriteIgnored: Set<String> = {
        var s = Set(Prefs.shared.axWriteIgnored).union(knownAXIgnorers)
        // Test: die eigene Test-App verhält sich wie WhatsApp (wird nicht gespeichert)
        if ProcessInfo.processInfo.environment["GLUBSCHI_AXIGNORE_SELF"] != nil, let me = Bundle.main.bundleIdentifier { s.insert(me) }
        return s
    }() {
        didSet {
            guard !axDeadTest, ProcessInfo.processInfo.environment["GLUBSCHI_AXIGNORE_SELF"] == nil else { return }
            Prefs.shared.axWriteIgnored = axWriteIgnored.subtracting(knownAXIgnorers).sorted()
        }
    }
    static func bundleID(_ pid: pid_t) -> String {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "pid \(pid)"
    }

    private struct PendingFix { let element: AXUIElement; let wrong: String; let right: String; var byAI = false }
    private var pendingFix: PendingFix? { didSet { TabGate.shared.armed = pendingCompletion != nil || pendingFix != nil } }
    private var tabTap: CFMachPort?
    private var tabSource: CFRunLoopSource?
    private var fixExpiry: DispatchWorkItem?

    /// Solange die Gedankenblase sichtbar ist, fängt Glubschi genau eine Taste ab: Tab ohne Zusatztasten.
    /// Alle anderen Tasten werden nur durchgereicht, nicht angeschaut und nicht gemerkt.
    private func offerFix(_ fix: PendingFix, for seconds: Double) -> Bool {
        hideCompletion()
        pendingFix = fix
        guard installTabTap(expiry: seconds) else { Debug.log("Korrektur", "Tastenfänger NICHT möglich"); pendingFix = nil; return false }
        Debug.log("Korrektur", "angeboten (\(fix.byAI ? "KI" : "Wörterbuch/Regel")) · Feld: \(lastCaretInfo)")
        return true
    }

    /// Angebotene Korrektur zurückziehen, weil ihre Gedankenblase nicht mehr zu sehen ist
    func dropFixOffer() {
        guard pendingFix != nil else { return }
        pendingFix = nil
        if pendingCompletion == nil { removeTabTap() }
        Debug.log("Korrektur", "Angebot zurückgezogen – Blase ausgeblendet")
    }

    @discardableResult
    private func installTabTap(expiry seconds: Double) -> Bool {
        removeTabTap()
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let w = Unmanaged<Watcher>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                Debug.log("Tab", "macOS hat den Tastenfänger abgeschaltet (\(type == .tapDisabledByTimeout ? "zu langsam" : "Eingabe")) – wieder an")
                if let t = w.tabTap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            let gate = TabGate.shared
            let key = gate.key
            let mods = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
            if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == key.code, mods == key.flags, gate.armed {
                Debug.log("Tab", "\(key.name) abgefangen")
                DispatchQueue.main.async { if w.pendingFix != nil { w.applyFix() } else { w.applyCompletion() } }
                return nil                                   // Taste verschlucken
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tabTap = tap
        tabSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        TabGate.shared.key = AcceptKey.current
        CFRunLoopAddSource(CFRunLoopGetMain(), tabSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        let work = DispatchWorkItem { [weak self] in
            if self?.pendingCompletion != nil { Debug.log("Tab", "Vorschlag weg – Zeit abgelaufen") }
            self?.pendingFix = nil; self?.pendingCompletion = nil
            self?.suggestionPanel.hide(); self?.removeTabTap()
        }
        fixExpiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        return true
    }

    /// Vorschlag bleibt sichtbar, solange er benutzt wird
    private func refreshFixExpiry(_ seconds: Double) {
        fixExpiry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingFix = nil; self?.pendingCompletion = nil
            self?.suggestionPanel.hide(); self?.removeTabTap()
        }
        fixExpiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func removeTabTap() {
        fixExpiry?.cancel()
        fixExpiry = nil
        if let t = tabTap { CGEvent.tapEnable(tap: t, enable: false) }
        if let src = tabSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        tabTap = nil
        tabSource = nil
    }

    /// Ersetzt das letzte Vorkommen des falschen Wortes vor dem Cursor und stellt den Cursor wieder hin
    private func applyFix() {
        guard let f = pendingFix else { return }
        brain.noteKey()
        pendingFix = nil
        removeTabTap()
        guard !brain.privacy, !IsSecureEventInputEnabled(),
              let (text, caret) = textAndCaret(in: f.element, max: 400),
              let r = Speller.lastRange(of: f.wrong, in: text) else {
            Debug.log("Korrektur", "fehlgeschlagen: Hm, das Wort find ich nicht mehr 🤷"); brain.thinkNow("Hm, das Wort find ich nicht mehr 🤷")
            return
        }
        let start = caret - text.utf16.count + text.utf16.distance(from: text.utf16.startIndex, to: r.lowerBound.samePosition(in: text.utf16)!)
        let len = f.wrong.utf16.count, delta = f.right.utf16.count - len
        let el = f.element
        func select(_ loc: Int, _ length: Int) -> Bool {
            var cr = CFRange(location: loc, length: length)
            guard let v = AXValueCreate(.cfRange, &cr) else { return false }
            return AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, v) == .success
        }
        func selection() -> CFRange? {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
                  let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
            var cr = CFRange()
            AXValueGetValue(ref as! AXValue, .cfRange, &cr)
            return cr
        }
        func selectedText() -> String? {
            var ref: CFTypeRef?
            return AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &ref) == .success ? ref as? String : nil
        }
        func textAt(_ loc: Int, _ length: Int) -> String? {
            var cr = CFRange(location: loc, length: length)
            guard let v = AXValueCreate(.cfRange, &cr) else { return nil }
            var ref: CFTypeRef?
            return AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, v, &ref) == .success
                ? ref as? String : nil
        }

        // In Electron/Chrome (Claude, Slack …) und Feldern nur mit Text-Markern (Mail) meldet das Ersetzen per
        // Bedienungshilfen oft „erledigt“, tut aber nichts – und Markieren per Bedienungshilfen kommt verspätet an.
        // Dort darum gleich wie ein Mensch über die Tastatur.
        var pid: pid_t = 0
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        var rangeRef: CFTypeRef?
        let chromium = (AXUIElementGetPid(el, &pid) == .success && Keyboard.isChromium(pid)) || Keyboard.isChromium(frontPID)
        let markersOnly = AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeRef) != .success
        // Apps wie WhatsApp melden Markieren/Ersetzen per Bedienungshilfen als erledigt, tun es aber nicht richtig –
        // danach stand das Wort markiert da und die Tasten landeten davor. Dort darum gar nicht per Bedienungshilfen.
        let appID = Self.bundleID(pid > 0 ? pid : frontPID)
        let ignoresAX = Self.axWriteIgnored.contains(appID)
        let keysOnly = chromium || markersOnly || ignoresAX

        // 1. Über die Bedienungshilfen: nur wenn die App das falsche Wort nachweislich markiert hat
        let forceKeys = ProcessInfo.processInfo.environment["GLUBSCHI_TAB_TEST"] == "keys"   // Test: Ersatzweg erzwingen
        if !forceKeys, !keysOnly, select(start, len), selectedText() == f.wrong {
            let wrote = Watcher.axDeadTest      // Test: App meldet „erledigt“, ändert aber nichts
                || AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, f.right as CFString) == .success
            if wrote, textAt(start, f.right.utf16.count) == f.right {
                _ = select(caret + delta, 0)
                Debug.log("Korrektur", "Weg: Bedienungshilfen")
                done()
                sparkle(.fix, element: el, start: start, text: f.right, strong: Sparkle.changed(from: f.wrong, to: f.right), wrong: f.wrong)
                return
            }
            // Hat die App doch nichts ersetzt? Dann steht das falsche Wort noch da – sonst lieber nichts mehr anfassen
            if wrote {
                Self.axWriteIgnored.insert(appID)
                Debug.log("Korrektur", "Ersetzen per Bedienungshilfen kam nicht an – diese App bekommt Korrekturen ab jetzt getippt")
            }
            guard textAt(start, len) == f.wrong || selectedText() == f.wrong else {
                Debug.log("Korrektur", "fehlgeschlagen: Hm, da ging was schief – schau lieber kurz selbst 🙈"); brain.thinkNow("Hm, da ging was schief – schau lieber kurz selbst 🙈")
                return
            }
        }
        // 2. Sonst über die Tastatur, jeden Schritt nachgelesen – in jeder App, deren Text Glubschi lesen kann
        //    (sonst hätte er das falsche Wort gar nicht gefunden): Cursor ans Wortende, Wort markieren, prüfen, dass
        //    genau das falsche Wort markiert ist, richtig drübertippen, Cursor zurück. Keine Tastenfolge wird blind
        //    abgespielt: WhatsApp z. B. verschluckt von vielen ⌫ direkt hintereinander eine (gemessen: 9 von 10).
        //    Erst wenn Tab losgelassen ist; was du währenddessen tippst, hält der Tastenpuffer fest und reicht es danach nach.
        let afterWord = String(text[r.upperBound...])
        let why = markersOnly ? "nur Text-Marker" : chromium ? "Electron/Chrome" : ignoresAX ? "App ignoriert Bedienungshilfen"
            : forceKeys ? "Test" : "Bedienungshilfen-Ersetzen ging nicht"
        let buffering = KeyBuffer.shared.start(maxSeconds: 2.0)
        Keyboard.targetPID = pid > 0 ? pid : frontPID
        KeyBuffer.shared.whenAcceptReleased { [weak self] in
            self?.replaceChecked(el, start: start, wrong: f.wrong, right: f.right, caret: caret) { ok, reason, wordRect in
                let replayed = KeyBuffer.shared.release()
                guard let self else { return }
                if ok {
                    // `after`: was zwischen Wort und Cursor steht – für Text-Marker und die Schätzung am Cursor
                    // Mail meldet über Zeichen-Bereiche keine brauchbaren Rahmen – dort nur Markierung und Text-Marker
                    self.sparkle(.fix, element: markersOnly ? nil : el, start: start, text: f.right,
                                 strong: Sparkle.changed(from: f.wrong, to: f.right),
                                 after: afterWord, wrong: f.wrong, wordRect: wordRect, markerField: el)
                } else {
                    self.brain.thinkNow("Hm, das hat hier nicht geklappt – schau lieber kurz selbst 🙈")
                }
                Debug.log("Korrektur", "Weg: Tastatur, Schritt für Schritt geprüft (\(why)) · \(ok ? "Wort ersetzt ✓, Cursor zurück ✓" : "abgebrochen: \(reason)")\(replayed > 0 ? " · Tasten nachgereicht" : "")\(buffering ? "" : " · ohne Tastenpuffer")")
            }
        }
        done()
        return

        func done() {
            Prefs.shared.spellAccepted += 1
            if f.byAI { Prefs.shared.spellAcceptedAI += 1 }
            Debug.log("Korrektur", "eingesetzt ✓")
            brain.thinkNow(["Erledigt ✓", "Schon repariert ✨", "Zack, korrigiert! ✍️"].randomElement()!)
        }
    }

    /// Ein Wort über die Tastatur ersetzen und dabei jeden Schritt über die Bedienungshilfen nachlesen.
    /// Gewartet wird auf die Meldung der App (AXWatch), nicht auf eine feste Zeit; die Zeitgrenze ist nur der Notausgang.
    /// Kommt eine Taste nicht an, wird nur der fehlende Rest nachgeschickt.
    private func replaceChecked(_ el: AXUIElement, start: Int, wrong: String, right: String, caret: Int,
                                done: @escaping (Bool, String, CGRect?) -> Void) {
        let len = wrong.utf16.count, end = start + len
        let target = caret + right.utf16.count - len
        // Lesen über Zeichen-Bereiche (die meisten Apps) oder über Text-Marker (Mail, Safari): gezählt wird beides
        // in UTF-16 vom Feldanfang – so, wie auch `start` und `caret` ermittelt wurden
        var probe: CFTypeRef?
        let markers = AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &probe) != .success
        func markerString(_ a: CFTypeRef, _ b: CFTypeRef) -> String? {
            var r: CFTypeRef?, s: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(el, "AXTextMarkerRangeForUnorderedTextMarkers" as CFString,
                                                             [a, b] as CFArray, &r) == .success, let r,
                  AXUIElementCopyParameterizedAttributeValue(el, "AXStringForTextMarkerRange" as CFString, r, &s) == .success
            else { return nil }
            return s as? String ?? ""
        }
        func selection() -> CFRange? {
            if markers {
                var sel: CFTypeRef?, first: CFTypeRef?, selStr: CFTypeRef?
                guard AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &sel) == .success, let sel,
                      CFGetTypeID(sel) == AXTextMarkerRangeGetTypeID(),
                      AXUIElementCopyAttributeValue(el, "AXStartTextMarker" as CFString, &first) == .success, let first,
                      let before = markerString(first, AXTextMarkerRangeCopyStartMarker(sel as! AXTextMarkerRange)) else { return nil }
                AXUIElementCopyParameterizedAttributeValue(el, "AXStringForTextMarkerRange" as CFString, sel, &selStr)
                return CFRange(location: before.utf16.count, length: (selStr as? String)?.utf16.count ?? 0)
            }
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
                  let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
            var cr = CFRange()
            AXValueGetValue(ref as! AXValue, .cfRange, &cr)
            return cr
        }
        func slice(_ loc: Int, _ n: Int) -> String? {
            let all: String
            if markers {
                var first: CFTypeRef?, last: CFTypeRef?
                guard AXUIElementCopyAttributeValue(el, "AXStartTextMarker" as CFString, &first) == .success, let first,
                      AXUIElementCopyAttributeValue(el, "AXEndTextMarker" as CFString, &last) == .success, let last,
                      let s = markerString(first, last) else { return nil }
                all = s
            } else {
                var ref: CFTypeRef?
                guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &ref) == .success, let s = ref as? String else { return nil }
                all = s
            }
            let ns = all as NSString
            guard loc >= 0, loc + n <= ns.length else { return nil }
            return ns.substring(with: NSRange(location: loc, length: n))
        }
        /// Cursor an `pos` bringen: Abstand messen, so viele Pfeiltasten schicken, nachsehen, Rest nachschicken
        func moveCaret(to pos: Int, tries: Int = 3, _ then: @escaping (Bool) -> Void) {
            guard let s = selection() else { then(false); return }
            if s.length == 0 && s.location == pos { then(true); return }
            guard tries > 0 else { then(false); return }
            let d = pos - s.location
            // Steht noch eine Markierung, klappt sie die erste Pfeiltaste nur zu (links → Anfang, rechts → Ende)
            let base = s.length > 0 ? (d < 0 ? s.location : s.location + s.length) : s.location
            let n = abs(pos - base) + (s.length > 0 ? 1 : 0)
            Keyboard.play([.key(pos < base || (pos == base && d < 0) ? 123 : 124, n)]) {
                AXWatch.wait(on: el, timeout: 0.5, until: { selection().map { $0.location == pos && $0.length == 0 } ?? false }) { ok, _ in
                    ok ? then(true) : moveCaret(to: pos, tries: tries - 1, then)
                }
            }
        }
        /// Wo das markierte Wort wirklich steht (Bildschirm, y von oben) – eindeutig auch am Zeilenrand,
        /// anders als der Cursor, der dort schon in der nächsten Zeile stehen kann
        func selectionRect() -> CGRect? {
            if !markers, let b = self.bounds(of: el, range: CFRange(location: start, length: len)), b.width > 1 { return b }
            var mk: CFTypeRef?, bRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &mk) == .success, let mk,
                  AXUIElementCopyParameterizedAttributeValue(el, "AXBoundsForTextMarkerRange" as CFString, mk, &bRef) == .success,
                  let bRef, CFGetTypeID(bRef) == AXValueGetTypeID() else { return nil }
            var r = CGRect.zero
            // Chromium meldet manchmal die ganze Zeile statt des Worts – dann lieber nicht
            guard AXValueGetValue(bRef as! AXValue, .cgRect, &r), r.width > 1, r.width <= CGFloat(30 * len + 20), r.height < 80,
                  self.plausible(r) else { return nil }
            return r
        }
        /// Wort markieren: ⌥⇧← springt in den meisten Apps an den Wortanfang. Manche Editoren (Nextpad++)
        /// verstehen ⌥ dort nicht und gehen nur ein Zeichen – dann eben Zeichen für Zeichen mit ⇧← weiter.
        /// Nach jedem Schritt wird nachgelesen; zu weit gesprungen (z. B. über einen Bindestrich) → ⇧→ zurück.
        var trace: [String] = []          // Markierung nach jedem Schritt, relativ zum Wort (nur Zahlen)
        func selectWord(tries: Int = len + 6, wordJumps: Bool = true, _ then: @escaping (Bool) -> Void) {
            guard let s = selection() else { trace.append("keine Auswahl"); then(false); return }
            trace.append("\(s.location - start)+\(s.length)")
            if s.location == start && s.length == len { then(true); return }
            guard tries > 0, s.location + s.length == end, s.location != start else { then(false); return }
            let before = s.location
            let left = before > start
            // ⌥⇧← nur, solange es wirklich ganze Stücke springt und mehr als ein Zeichen fehlt
            let jump = left && wordJumps && before - start > 1
            let step: Keyboard.Step = left ? .combo(123, jump ? [.maskAlternate, .maskShift] : [.maskShift]) : .combo(124, [.maskShift])
            Keyboard.play([step]) {
                AXWatch.wait(on: el, timeout: 0.5, until: { selection().map { $0.location != before } ?? false }) { _, _ in
                    let moved = selection().map { before - $0.location } ?? 0
                    selectWord(tries: tries - 1, wordJumps: wordJumps && !(jump && moved == 1), then)
                }
            }
        }
        moveCaret(to: end) { ok in
            guard ok else { done(false, "Cursor kam nicht ans Wortende", nil); return }
            selectWord { ok in
                guard ok, slice(start, len) == wrong else {
                    let marked = ok ? "Markierung stimmt, Text darin aber anders" : "Markierung \((trace.count > 6 ? trace.prefix(3) + ["…"] + trace.suffix(2) : trace[...]).joined(separator: " → ")), Wort 0+\(len)"
                    moveCaret(to: caret) { _ in done(false, "Wort ließ sich nicht genau markieren (\(marked))", nil) }
                    return
                }
                let wordRect = selectionRect()
                Keyboard.type(right, direct: true)       // ersetzt die Markierung
                AXWatch.wait(on: el, timeout: 1.0, until: {
                    slice(start, right.utf16.count) == right && selection().map { $0.location == start + right.utf16.count } == true
                }) { ok, _ in
                    guard ok else { done(false, "richtiges Wort kam nicht an", nil); return }
                    moveCaret(to: target) { ok in done(true, ok ? "" : "Cursor blieb am Wort", wordRect) }
                }
            }
        }
    }

    /// Funkeln über dem verbesserten/ergänzten Wort, Buchstabe für Buchstabe.
    /// Lage: am liebsten jeder Buchstabe einzeln von der App, sonst das ganze Wort, sonst geschätzt links vom Cursor
    /// (`after` = was zwischen Wort und Cursor steht). Kurz verzögert, damit die App ihr Layout fertig hat.
    private func sparkle(_ kind: Sparkle.Kind, element: AXUIElement?, start: Int?, text: String, strong: [Bool]? = nil,
                         caret: NSRect? = nil, after: String = "", wrong: String? = nil, wordRect: CGRect? = nil,
                         markerField: AXUIElement? = nil) {
        guard Prefs.shared.sparkle, !brain.privacy, !IsSecureEventInputEnabled(), !text.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.sparkleNow(kind, element: element, start: start, text: text, strong: strong ?? Array(repeating: true, count: text.count),
                             caret: caret, after: after, wrong: wrong, wordRect: wordRect, markerField: markerField ?? element)
        }
    }

    private func sparkleNow(_ kind: Sparkle.Kind, element: AXUIElement?, start: Int?, text: String, strong: [Bool],
                            caret: NSRect?, after: String, wrong: String?, wordRect: CGRect? = nil, markerField: AXUIElement? = nil) {
        guard !brain.privacy, !IsSecureEventInputEnabled() else { return }
        var letters: [Sparkle.Letter] = []
        var how = ""
        // Test: so tun, als liefere die App keine Lage je Buchstabe (wie Claude)
        let noBounds = ProcessInfo.processInfo.environment["GLUBSCHI_SPARKLE_NOBOUNDS"] != nil
        // 1. Jeder Buchstabe einzeln
        if !noBounds, let element, let start, text.count <= 40 {
            var off = 0, ok = true
            for (i, ch) in text.enumerated() {
                let len = String(ch).utf16.count
                defer { off += len }
                if ch.isWhitespace { continue }
                guard let b = bounds(of: element, range: CFRange(location: start + off, length: len)), b.width < 80, b.height < 80 else { ok = false; break }
                letters.append(.init(rect: flip(b), strong: strong[i], index: i))
            }
            if ok, !letters.isEmpty { how = "Buchstaben von der App" } else { letters = [] }
        }
        // 2. Das ganze Wort, gleichmäßig aufgeteilt
        if letters.isEmpty, !noBounds, let element, let start,
           let b = bounds(of: element, range: CFRange(location: start, length: text.utf16.count)), b.height < 80 {
            letters = Sparkle.spread(text, over: flip(b), strong: strong)
            how = "Wort von der App"
        }
        // 2b. Wo das falsche Wort beim Ersetzen markiert war (geprüfter Tastatur-Weg) – vom Wortanfang aus
        if letters.isEmpty, let wr = wordRect {
            let font = NSFont.systemFont(ofSize: max(10, wr.height * 0.8))
            let w = min(320, ceil((text as NSString).size(withAttributes: [.font: font]).width))
            letters = Sparkle.spread(text, over: flip(CGRect(x: wr.minX, y: wr.minY, width: w, height: wr.height)), strong: strong)
            how = "Markierung von der App"
        }
        // 2c. Text-Marker (Mail, Safari, Claude …): vom Cursor aus zurück zum Wort gehen, nachlesen, ob dort genau
        //     das Wort steht, und dessen Rahmen holen – stimmt auch, wenn das Wort am Zeilenrand steht
        if letters.isEmpty, let mf = markerField, let wr = markerWordRect(in: mf, word: text, after: after) {
            letters = Sparkle.spread(text, over: flip(wr), strong: strong)
            how = "Text-Marker von der App"
        }
        // 3. Geschätzt links vom Cursor (nur in derselben Zeile)
        if letters.isEmpty, !after.contains("\n"), after.count <= 40, let c = caret ?? caretRect() {
            let font = NSFont.systemFont(ofSize: max(10, c.height * 0.8))
            let wa = (after as NSString).size(withAttributes: [.font: font]).width
            let w = min(320, ceil((text as NSString).size(withAttributes: [.font: font]).width))
            let fieldLeft = element.flatMap { frame(of: $0) }?.minX ?? -5000
            if c.minX - wa - w >= fieldLeft - 4 {
                letters = Sparkle.spread(text, over: NSRect(x: c.minX - wa - w, y: c.minY, width: w, height: c.height), strong: strong)
                how = "geschätzt am Cursor"
            }
        }
        guard !letters.isEmpty else {
            Debug.log("Funkeln", "keine Lage gefunden – nur hinschauen")
            if let c = caretRect() { brain.reactTidy(at: NSPoint(x: c.midX, y: c.midY)) }
            return
        }
        let edit = Prefs.shared.sparkleEdits && Sparkle.showEdits ? wrong.flatMap { Sparkle.edit(from: $0, to: text) } : nil
        Sparkle.shared.show(letters, kind: kind, word: text, edit: edit)
        let u = Sparkle.shared.lastScreenRect
        let editName: String
        switch edit {
        case .swap?: editName = " · vertauscht"
        case .extra?: editName = " · zu viel"
        case .missing?: editName = " · fehlte"
        case .replace?: editName = " · falscher Buchstabe"
        case nil: editName = ""
        }
        Debug.log("Funkeln", "\(kind == .fix ? "Korrektur" : "Vorschlag")\(editName) · \(how) · \(letters.count) Buchstaben · x \(Int(u.minX)) y \(Int(u.minY)) b \(Int(u.width)) h \(Int(u.height))")
        brain.reactTidy(at: NSPoint(x: u.midX, y: u.midY))
    }

    /// Gemerktes Textfeld (pro App), damit nicht bei jedem Tastendruck der ganze Baum durchsucht wird
    private var cachedField: (pid: pid_t, element: AXUIElement, at: Double)?

    private func isFocused(_ x: AXUIElement) -> Bool {
        var foc: CFTypeRef?
        return AXUIElementCopyAttributeValue(x, kAXFocusedAttribute as CFString, &foc) == .success && (foc as? Bool) == true
    }

    private func focusedTextElement() -> AXUIElement? {
        let app: NSRunningApplication?
        if let name = testApp { app = NSWorkspace.shared.runningApplications.first { $0.localizedName == name } }
        else { app = NSWorkspace.shared.frontmostApplication }
        guard let app else { return nil }
        let pid = app.processIdentifier
        let now = CACurrentMediaTime()
        if let c = cachedField, c.pid == pid, isFocused(c.element) {
            cachedField?.at = now
            return c.element
        }
        // Nicht öfter als 2× pro Sekunde neu suchen
        if let c = cachedField, c.pid == pid, now - c.at < 0.5 { return nil }
        cachedField = nil

        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.15)
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &win) == .success,
              let win, CFGetTypeID(win) == AXUIElementGetTypeID() else { return nil }
        var visited = 0
        var result: AXUIElement?
        func walk(_ x: AXUIElement, _ depth: Int) {
            if result != nil || depth > 60 || visited > 4000 { return }
            visited += 1
            if isFocused(x) {
                var role: CFTypeRef?
                AXUIElementCopyAttributeValue(x, kAXRoleAttribute as CFString, &role)
                let r = (role as? String) ?? ""
                if r == "AXTextArea" || r == "AXTextField" || r == "AXComboBox" || r == "AXSearchField" {
                    result = x; return
                }
            }
            var kids: CFTypeRef?
            guard AXUIElementCopyAttributeValue(x, kAXChildrenAttribute as CFString, &kids) == .success,
                  let arr = kids as? [AXUIElement] else { return }
            for k in arr { walk(k, depth + 1) }
        }
        walk(win as! AXUIElement, 0)
        if let result { cachedField = (pid, result, now) } else { cachedField = (pid, appEl, now) /* Sperre für 0,5 s */ }
        return result
    }

    /// Testmodus: Struktur der App untersuchen – nur Rollen, Fokus und Rahmen, nie Text.
    /// Testmodus: echter Ablauf in der vordersten App – Vorschlag anbieten, dreimal echte Tab-Taste, Feld nachlesen
    func runFlowTest() {
        _ = caretRect()
        guard let el = lastElement else { fputs("kein Feld (\(lastCaretInfo))\n", stderr); exit(1) }
        let before = textAndCaret(in: el, max: 200)
        fputs("Feld: \(lastCaretApp) [\(lastCaretInfo)] · vorher: \(before.map { "„…\($0.text.suffix(30))“ Cursor \($0.caret)" } ?? "nicht lesbar")\n", stderr)
        pendingCompletion = PendingCompletion(element: el, text: " Welt und noch mehr", caret: before?.caret ?? 0, tail: String((before?.text ?? "").suffix(12)))
        guard installTabTap(expiry: 15) else { fputs("Tastenfänger nicht möglich\n", stderr); exit(1) }
        suggestionPanel.show(" Welt und noch mehr", at: caretRect() ?? NSRect(x: 500, y: 500, width: 1, height: 18))
        func pressTab(_ n: Int) {
            let src = CGEventSource(stateID: .hidSystemState)
            CGEvent(keyboardEventSource: src, virtualKey: 48, keyDown: true)!.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                CGEvent(keyboardEventSource: src, virtualKey: 48, keyDown: false)!.post(tap: .cghidEventTap)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                let now = (lastElement ?? el)
                fputs("Nach Tab \(n): \(textAndCaret(in: now, max: 200).map { "„…\($0.text.suffix(30))“" } ?? "nicht lesbar") · offen: \(pendingCompletion?.text ?? "–") · \(completionLast)\n", stderr)
                if n < 3 { pressTab(n + 1) } else { exit(0) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { pressTab(1) }
    }

    func axDump(appName: String) -> String {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) else { return "App läuft nicht" }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &ref)
        guard err == .success, let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return "kein Fokus-Element (\(err.rawValue))" }
        let el = ref as! AXUIElement
        var out: [String] = []
        var role: CFTypeRef?, sub: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
        AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub)
        out.append("Rolle: \(role as? String ?? "?") / \(sub as? String ?? "-")")
        var names: CFArray?
        AXUIElementCopyAttributeNames(el, &names)
        out.append("Attribute: " + ((names as? [String]) ?? []).joined(separator: ", "))
        var pnames: CFArray?
        AXUIElementCopyParameterizedAttributeNames(el, &pnames)
        out.append("Parameter-Attribute: " + ((pnames as? [String]) ?? []).joined(separator: ", "))
        var r: CFTypeRef?
        out.append("AXSelectedTextRange: \(AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &r).rawValue)")
        out.append("AXSelectedTextMarkerRange: \(AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &r).rawValue)")
        out.append("textAndCaret: " + (textAndCaret(in: el, max: 30).map { "„…\($0.text)“ Cursor \($0.caret)" } ?? "nil"))
        return out.joined(separator: "\n")
    }

    func probe(appName: String) -> String {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) else { return "App nicht gefunden" }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.5)
        var out = ["aktiv=\(app.isActive)"]
        for attr in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
            out.append("\(attr) setzen: \(AXUIElementSetAttributeValue(el, attr as CFString, kCFBooleanTrue).rawValue)")
        }
        var win: CFTypeRef?
        let e = AXUIElementCopyAttributeValue(el, kAXFocusedWindowAttribute as CFString, &win)
        out.append("Fenster: \(e.rawValue)")
        guard e == .success, let win else { return out.joined(separator: " | ") }
        var found: [String] = []
        func walk(_ x: AXUIElement, _ depth: Int) {
            if depth > 40 || found.count > 12 { return }
            var role: CFTypeRef?; AXUIElementCopyAttributeValue(x, kAXRoleAttribute as CFString, &role)
            let r = (role as? String) ?? "?"
            var foc: CFTypeRef?; AXUIElementCopyAttributeValue(x, kAXFocusedAttribute as CFString, &foc)
            var editable: CFTypeRef?; AXUIElementCopyAttributeValue(x, "AXEditableAncestor" as CFString, &editable)
            if r == "AXTextArea" || r == "AXTextField" || (foc as? Bool) == true {
                var rng: CFTypeRef?
                let hasRange = AXUIElementCopyAttributeValue(x, kAXSelectedTextRangeAttribute as CFString, &rng) == .success
                var mk: CFTypeRef?
                let hasMarker = AXUIElementCopyAttributeValue(x, "AXSelectedTextMarkerRange" as CFString, &mk) == .success
                let f = frame(of: x).map { String(format: "%.0f,%.0f %.0f×%.0f", $0.minX, $0.minY, $0.width, $0.height) } ?? "-"
                found.append("\(r) fokus=\((foc as? Bool) ?? false) range=\(hasRange) marker=\(hasMarker) [\(f)]")
            }
            var kids: CFTypeRef?
            guard AXUIElementCopyAttributeValue(x, kAXChildrenAttribute as CFString, &kids) == .success,
                  let arr = kids as? [AXUIElement] else { return }
            for k in arr { walk(k, depth + 1) }
        }
        walk(win as! AXUIElement, 0)
        out.append("Textfelder: " + (found.isEmpty ? "keine" : found.joined(separator: " ; ")))
        return out.joined(separator: " | ")
    }

    private func bounds(of element: AXUIElement, range: CFRange) -> CGRect? {
        var r = range
        guard let value = AXValueCreate(.cfRange, &r) else { return nil }
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         value, &boundsRef) == .success,
              let boundsRef, CFGetTypeID(boundsRef) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsRef as! AXValue, .cgRect, &rect), plausible(rect) else { return nil }
        return rect
    }

    /// Echte Bildschirmposition mit Zeilenhöhe – keine (0,0)-Platzhalter und keine Riesen-Rahmen.
    private func plausible(_ r: CGRect) -> Bool {
        guard r.height > 2, r.height < 200, r.width < 2000, !(r.minX == 0 && r.minY == 0) else { return false }
        let f = flip(r)
        return NSScreen.screens.contains { $0.frame.intersects(f.insetBy(dx: -1, dy: -1)) }
    }

    // Mitteilungen

    private func attachObserver(pid: pid_t) {
        var obs: AXObserver?
        let callback: AXObserverCallback = { _, element, _, refcon in
            guard let refcon else { return }
            Unmanaged<Watcher>.fromOpaque(refcon).takeUnretainedValue().notificationAppeared(element)
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(obs, app, kAXWindowCreatedNotification as CFString, me)
        AXObserverAddNotification(obs, app, kAXCreatedNotification as CFString, me)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        observedPID = pid
    }

    private func detachObserver() {
        if let obs = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        observer = nil
        observedPID = 0
    }

    private func notificationAppeared(_ element: AXUIElement) {
        let now = CACurrentMediaTime()
        if now - lastNotice < 3 { return }
        // Mitteilungen erscheinen oben rechts; das Element selbst liefert oft keinen Rahmen.
        var target: NSPoint
        if let r = frame(of: element), r.width > 100, r.width < 800, r.height < 400 {
            target = NSPoint(x: r.midX, y: r.midY)
        } else if let s = NSScreen.main {
            target = NSPoint(x: s.visibleFrame.maxX - 180, y: s.visibleFrame.maxY - 45)
        } else { return }
        // Nur Banner oben rechts zählen, nicht die geöffnete Mitteilungszentrale o. Ä.
        guard let s = NSScreen.screens.first(where: { $0.frame.contains(target) }),
              target.y > s.visibleFrame.maxY - 250, target.x > s.visibleFrame.maxX - 600 else { return }
        lastNotice = now
        brain.notice(at: target)
    }

    // Hilfen

    private func frame(of element: AXUIElement) -> NSRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        return flip(CGRect(origin: pos, size: size))
    }

    /// Bedienungshilfen zählen y von oben, AppKit von unten.
    private func flip(_ r: CGRect) -> NSRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }
}
