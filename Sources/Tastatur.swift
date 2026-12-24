// Glubschi – Tastatur: Bedienungshilfen-Beobachter, Tastenpuffer, Tippen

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

/// Schreibt Text als Tastendrücke in die aktive App (für Apps, die Text nicht über die Bedienungshilfen annehmen)
/// Hält deine Tasten fest, während Glubschi in Mail/Claude per Tastatur korrigiert (höchstens 1 s),
/// und gibt sie danach in derselben Reihenfolge weiter – sonst landen sie mitten in der Korrektur.
/// Nur im Arbeitsspeicher, nie im Protokoll (dort steht nur die Anzahl). In Passwortfeldern wird nichts festgehalten.
/// Wartet auf die Rückmeldung einer App über die Bedienungshilfen („Text geändert“, „Auswahl geändert“)
/// und prüft bei jeder Meldung eine Bedingung. Die Zeitgrenze ist nur der Notausgang, wenn eine App nichts meldet.
final class AXWatch {
    private var observer: AXObserver?
    private let element: AXUIElement
    private let check: () -> Bool
    private var finish: ((Bool, Double) -> Void)?
    private let started = CACurrentMediaTime()
    private static var running: [ObjectIdentifier: AXWatch] = [:]

    /// `done(erfüllt, Sekunden)`: erfüllt = Bedingung wahr geworden; false = Zeitgrenze erreicht
    @discardableResult
    static func wait(on element: AXUIElement, timeout: Double, until check: @escaping () -> Bool,
                     done: @escaping (Bool, Double) -> Void) -> AXWatch {
        let w = AXWatch(element: element, check: check, done: done)
        running[ObjectIdentifier(w)] = w
        w.begin(timeout: timeout)
        return w
    }
    private init(element: AXUIElement, check: @escaping () -> Bool, done: @escaping (Bool, Double) -> Void) {
        self.element = element; self.check = check; self.finish = done
    }
    private func begin(timeout: Double) {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        var obs: AXObserver?
        if AXObserverCreate(pid, { _, _, _, refcon in
            guard let refcon else { return }
            Unmanaged<AXWatch>.fromOpaque(refcon).takeUnretainedValue().poke()
        }, &obs) == .success, let obs {
            observer = obs
            let me = Unmanaged.passUnretained(self).toOpaque()
            for n in [kAXValueChangedNotification, kAXSelectedTextChangedNotification] {
                AXObserverAddNotification(obs, element, n as CFString, me)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        }
        DispatchQueue.main.async { [weak self] in self?.poke() }                 // vielleicht schon erledigt
        // Zeitgrenze: ein letztes Mal nachsehen – manche Apps (Electron) melden Änderungen gar nicht
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in guard let self else { return }; self.end(self.check()) }
    }
    private func poke() { if finish != nil && check() { end(true) } }
    private func end(_ ok: Bool) {
        guard let f = finish else { return }
        finish = nil
        if let obs = observer {
            for n in [kAXValueChangedNotification, kAXSelectedTextChangedNotification] {
                AXObserverRemoveNotification(obs, element, n as CFString)
            }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        }
        observer = nil
        f(ok, CACurrentMediaTime() - started)
        AXWatch.running[ObjectIdentifier(self)] = nil
    }
}

final class KeyBuffer {
    static let shared = KeyBuffer()
    /// Markierung für nachgereichte Tasten: Glubschi behandelt sie wie dein normales Tippen
    static let replayMark: Int64 = 0x676C_7570
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var held: [CGEvent] = []
    private var heldDown = Set<Int64>()          // Tasten, deren Herunterdrücken festgehalten wurde
    private var safety: DispatchWorkItem?
    private(set) var active = false
    /// Wird einmal aufgerufen, sobald die Übernehmen-Taste losgelassen ist (Ereignis statt Nachfragen)
    private var onAcceptUp: (() -> Void)?
    private var acceptCode: Int64 = -1
    private var swallowAccept = false
    private var swallowCode: Int64 = -1
    private var swallowFlags: CGEventFlags = []
    /// Wie oft die Übernehmen-Taste während des Festhaltens gedrückt wurde (nur mit `swallowAccept`)
    private(set) var acceptPresses = 0
    func takeAcceptPresses() -> Int { defer { acceptPresses = 0 }; return acceptPresses }

    /// Ab jetzt festhalten. Gibt false zurück, wenn es nicht geht (dann wird nichts festgehalten).
    @discardableResult
    func start(maxSeconds: Double = 1.0, swallowAccept: Bool = false) -> Bool {
        guard !active, !IsSecureEventInputEnabled() else { return false }
        self.swallowAccept = swallowAccept
        acceptPresses = 0
        let k = AcceptKey.current
        swallowCode = Int64(k.code); swallowFlags = k.flags
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue))
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let b = Unmanaged<KeyBuffer>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async { b.release() }     // lieber sofort alles freigeben
                return Unmanaged.passUnretained(event)
            }
            let mark = event.getIntegerValueField(.eventSourceUserData)
            // Glubschis eigene Tasten (die Korrektur) und Nachgereichtes laufen durch
            if mark == Keyboard.mark || mark == KeyBuffer.replayMark || IsSecureEventInputEnabled() {
                return Unmanaged.passUnretained(event)
            }
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            // Beim sichtbaren Tippen: noch mal Tab = nächstes Wort übernehmen, nicht als Tabulator nachreichen
            if b.swallowAccept, type == .keyDown, code == b.swallowCode,
               event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]) == b.swallowFlags {
                b.acceptPresses += 1
                return nil
            }
            if type == .keyUp && code == b.acceptCode, let f = b.onAcceptUp {
                b.onAcceptUp = nil
                DispatchQueue.main.async { f() }
            }
            if type == .keyUp && !b.heldDown.contains(code) { return Unmanaged.passUnretained(event) }   // z. B. Tab loslassen
            if type == .keyDown { b.heldDown.insert(code) }
            if let copy = event.copy() { b.held.append(copy) }
            return nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        active = true
        let work = DispatchWorkItem { [weak self] in
            Debug.log("Korrektur", "Tastenpuffer: Sicherheitszeit erreicht – Tasten freigegeben")
            self?.release()
        }
        safety = work
        DispatchQueue.main.asyncAfter(deadline: .now() + maxSeconds, execute: work)
        return true
    }

    /// Festhalten beenden und alles Festgehaltene in Reihenfolge an die App weitergeben
    /// Gibt die Zahl der nachgereichten Tasten zurück
    @discardableResult
    func release(then: (() -> Void)? = nil) -> Int {
        safety?.cancel(); safety = nil
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let src = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        tap = nil; source = nil
        guard active else { then?(); return 0 }
        active = false
        let events = held
        held = []; heldDown = []
        if let f = onAcceptUp { onAcceptUp = nil; f() }      // nie hängen lassen
        if !events.isEmpty {
            let downs = events.filter { $0.type == .keyDown }.count
            Debug.log("Korrektur", "Tastenpuffer: \(downs) \(downs == 1 ? "Taste" : "Tasten") nachgereicht")
        }
        // In Reihenfolge, in einem Rutsch
        for e in events {
            e.setIntegerValueField(.eventSourceUserData, value: KeyBuffer.replayMark)
            Keyboard.send(e)          // derselbe Weg wie die Korrektur – so bleibt die Reihenfolge sicher
        }
        then?()
        return events.filter { $0.type == .keyDown }.count
    }

    /// Ruft `f` auf, sobald die Übernehmen-Taste losgelassen ist – sofort, wenn sie schon oben ist.
    /// Läuft der Puffer nicht (z. B. Passwortfeld), wird ersatzweise nachgefragt.
    func whenAcceptReleased(_ f: @escaping () -> Void) {
        let key = CGKeyCode(AcceptKey.current.code)
        guard active else { Keyboard.whenAcceptReleased(f); return }
        if !CGEventSource.keyState(.hidSystemState, key: key) { DispatchQueue.main.async { f() }; return }
        acceptCode = Int64(key)
        onAcceptUp = f
        // Falls das Loslassen nicht bei uns vorbeikommt: nach kurzer Zeit trotzdem weiter
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, let g = self.onAcceptUp else { return }
            self.onAcceptUp = nil
            Debug.log("Korrektur", "Tab-Loslassen nicht gemeldet – weiter nach 0,4 s")
            g()
        }
    }
}

enum Keyboard {
    /// Markierung an Glubschis eigenen Tastendrücken – damit er sie nicht für dein Tippen hält
    static let mark: Int64 = 0x676C_7562

    /// Wohin die Korrektur-Tasten gehen: direkt an die App (Standard). Über die Tastatur-Ebene (`hid`) oder die
    /// Sitzung (`session`) führt macOS Buch, welche Taste gedrückt ist – kommt „⌫ drücken“, bevor das vorige
    /// „⌫ loslassen“ verbucht ist, wird es verworfen. Belegt mit GLUBSCHI_KEY_POST=hid|session im Tab-Test.
    static var postModeOverride: String?      // nur für die Messung in echten Apps
    static var postMode: String { postModeOverride ?? ProcessInfo.processInfo.environment["GLUBSCHI_KEY_POST"] ?? "pid" }
    static var targetPID: pid_t = 0
    static func send(_ e: CGEvent) {
        switch postMode {
        case "hid": e.post(tap: .cghidEventTap)
        case "session": e.post(tap: .cgSessionEventTap)
        default:
            if targetPID > 0 { e.postToPid(targetPID) } else { e.post(tap: .cghidEventTap) }
        }
    }
    static func isOwn(_ e: NSEvent) -> Bool { e.cgEvent?.getIntegerValueField(.eventSourceUserData) == mark }
    /// Taste (virtueller Tastencode) n-mal drücken, optional mit Umschalt
    static func press(_ code: CGKeyCode, shift: Bool = false, flags: CGEventFlags = [], times: Int) {
        guard times > 0 else { return }
        let src = CGEventSource(stateID: .hidSystemState)
        for _ in 0..<times {
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
                e.flags = (shift ? CGEventFlags.maskShift : CGEventFlags()).union(flags)
                e.setIntegerValueField(.eventSourceUserData, value: mark)
                e.post(tap: .cghidEventTap)
            }
        }
    }

    enum Step { case key(CGKeyCode, Int), combo(CGKeyCode, CGEventFlags), text(String) }
    /// Spielt Tasten der Reihe nach direkt an die App ab – in einem Rutsch, ohne Pausen.
    /// `pace` > 0: mit dieser Pause zwischen den Tasten (für Apps, die schnelle Folgen verschlucken)
    static func play(_ steps: [Step], pace: Double = 0, then: @escaping () -> Void) {
        var queue: [() -> Void] = []
        let src = CGEventSource(stateID: .hidSystemState)
        for step in steps {
            switch step {
            case let .key(code, n):
                for _ in 0..<max(0, n) {
                    queue.append {
                        for down in [true, false] {
                            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
                            e.flags = []
                            e.setIntegerValueField(.eventSourceUserData, value: mark)
                            send(e)
                        }
                    }
                }
            case let .combo(code, flags):
                queue.append {
                    for down in [true, false] {
                        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
                        e.flags = flags
                        e.setIntegerValueField(.eventSourceUserData, value: mark)
                        send(e)
                    }
                }
            case let .text(t): queue.append { type(t, direct: true) }
            }
        }
        guard pace > 0 else { queue.forEach { $0() }; then(); return }
        var i = 0
        func next() {
            guard i < queue.count else { then(); return }
            queue[i](); i += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + pace) { next() }
        }
        next()
    }

    /// Wartet (höchstens 0,3 s), bis die Übernehmen-Taste losgelassen ist – Mail und Claude schlucken sonst die Tasten
    static func whenAcceptReleased(_ then: @escaping () -> Void) {
        let key = CGKeyCode(AcceptKey.current.code)
        var waited = 0
        func attempt() {
            if CGEventSource.keyState(.hidSystemState, key: key) && waited < 25 {
                waited += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { attempt() }
                return
            }
            then()
        }
        DispatchQueue.main.async { attempt() }
    }

    /// Die Übernehmen-Taste unverändert an die App weitergeben
    static func passAcceptKey() {
        let k = AcceptKey.current
        press(CGKeyCode(k.code), flags: k.flags, times: 1)
    }

    /// Chromium- und Electron-Apps (Claude, Slack, VS Code, Chrome …): Dort meldet das Einfügen per
    /// Bedienungshilfen „erfolgreich“, tut aber oft nichts. In diesen Apps wird darum wie getippt eingefügt.
    private static var chromiumCache: [pid_t: Bool] = [:]
    static func isChromium(_ pid: pid_t) -> Bool {
        if let c = chromiumCache[pid] { return c }
        var result = false
        if let app = NSRunningApplication(processIdentifier: pid) {
            let ids: Set<String> = ["com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser", "com.microsoft.edgemac",
                                    "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium"]
            if let id = app.bundleIdentifier, ids.contains(id) { result = true }
            else if var url = app.bundleURL {
                if let r = url.path.range(of: ".app/Contents/Frameworks/") { url = URL(fileURLWithPath: String(url.path[..<r.lowerBound]) + ".app") }
                let fw = url.appendingPathComponent("Contents/Frameworks")
                result = ["Electron Framework.framework", "Chromium Embedded Framework.framework"]
                    .contains { FileManager.default.fileExists(atPath: fw.appendingPathComponent($0).path) }
            }
        }
        chromiumCache[pid] = result
        return result
    }

    /// Erst tippen, wenn die Übernehmen-Taste losgelassen ist – sonst schlucken manche Apps (Mail) den Text
    static func typeWhenReleased(_ text: String, then: (() -> Void)? = nil) {
        let key = CGKeyCode(AcceptKey.current.code)
        var waited = 0
        func attempt() {
            if CGEventSource.keyState(.hidSystemState, key: key) && waited < 25 {
                waited += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { attempt() }
                return
            }
            type(text)
            then?()
        }
        DispatchQueue.main.async { attempt() }      // nie sofort: der Aufrufer richtet erst noch alles ein
    }

    /// `direct`: auf demselben Weg wie die übrigen Korrektur-Tasten (siehe `send`), sonst über die Tastatur-Ebene
    static func type(_ text: String, direct: Bool = false) {
        let src: CGEventSource? = nil       // ohne Quelle, wie Cotabby – unabhängig von gerade gedrückten Tasten
        let units = Array(text.utf16)
        for chunk in stride(from: 0, to: units.count, by: 16) {
            let part = Array(units[chunk..<min(chunk + 16, units.count)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
                e.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part)
                e.flags = []        // gedrückte Zusatztasten (z. B. ⌥ bei ⌥ Tab) nicht mitschicken
                e.setIntegerValueField(.eventSourceUserData, value: mark)
                if direct { send(e) } else { e.post(tap: .cghidEventTap) }
            }
        }
    }
}

@available(macOS 26.0, *)
@Generable struct GlubschiNext {
    @Guide(description: "die wahrscheinlich nächsten ein bis drei Wörter. Ist das letzte Wort des Textes noch unvollständig, beginne mit diesem Wort in voller Länge.")
    var words: String
}
