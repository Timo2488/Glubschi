// Glubschi – Gespeicherte Einstellungen (UserDefaults) und ihre Auswahlwerte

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

enum EyeStyle: String, CaseIterable {
    case classic, cat, robot, cyclops, love, hud, lady, alien, grumpy, octopus, grandpa, pixel, astronaut, reindeer
    var title: String {
        switch self {
        case .classic: return "Klassisch"
        case .cat: return "Katze"
        case .robot: return "Roboter"
        case .cyclops: return "Zyklop"
        case .love: return "Verliebt"
        case .hud: return "HUD (Sci-Fi)"
        case .lady: return "Glubschiline"
        case .alien: return "Alien"
        case .grumpy: return "Grummel"
        case .octopus: return "Krake"
        case .grandpa: return "Opa Glubsch"
        case .pixel: return "Pixel"
        case .astronaut: return "Astronaut"
        case .reindeer: return "Rentier"
        }
    }
    var count: Int { self == .cyclops ? 1 : self == .alien ? 3 : 2 }
    /// Für Menüs: alphabetisch nach Namen
    static var sorted: [EyeStyle] { allCases.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
    /// Nur vom 1. bis 26. Dezember zu haben
    var seasonal: Bool { self == .reindeer }
    /// Was du gerade auswählen kannst (das Rentier nur in der Weihnachtszeit)
    static var available: [EyeStyle] { sorted.filter { !$0.seasonal || Seasons.festive } }
    /// Stile mit Augenbrauen oder Wimpern brauchen oben etwas Platz
    var needsHeadroom: Bool { self == .lady || self == .grumpy || self == .grandpa || self == .reindeer }
    /// Brille oder Helm: beide Augen fliegen beim Verfolgen zusammen
    var fliesAsPair: Bool { self == .grandpa || self == .astronaut || self == .reindeer }
}

/// Taste zum Übernehmen von Vorschlägen und Korrekturen
enum AcceptKey: String, CaseIterable {
    case tab, right, optionTab
    var code: Int64 { self == .right ? 124 : 48 }
    var flags: CGEventFlags { self == .optionTab ? .maskAlternate : [] }
    var symbol: String { switch self { case .tab: return "⇥"; case .right: return "→"; case .optionTab: return "⌥⇥" } }
    var title: String { switch self { case .tab: return "Tab ⇥"; case .right: return "Pfeil rechts →"; case .optionTab: return "Wahl + Tab ⌥⇥" } }
    var name: String { switch self { case .tab: return "Tab"; case .right: return "→"; case .optionTab: return "⌥ Tab" } }
    static var current: AcceptKey { Prefs.shared.acceptKey }
}

/// Was der Tastenfänger wissen muss: ob gerade ein Vorschlag offen ist und welche Taste übernimmt
final class TabGate {
    static let shared = TabGate()
    var armed = false
    var key = AcceptKey.tab
}

enum MotionMode: String, CaseIterable {
    case follow, googly
    var title: String { self == .follow ? "Ruhig folgen" : "Wackeln (Glubsch-Physik)" }
}

final class Prefs {
    static let shared = Prefs()
    /// Test: GLUBSCHI_PREFS_SUITE=name nutzt eine eigene Einstellungs-Ablage, die echte bleibt unberührt
    private let d = ProcessInfo.processInfo.environment["GLUBSCHI_PREFS_SUITE"].flatMap { UserDefaults(suiteName: $0) } ?? UserDefaults.standard
    private func flag(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }

    /// Vorübergehend anderer Look (Vorschaubilder, Modenschau) – wird nie gespeichert,
    /// damit eine laufende Glubschi-App davon nichts mitbekommt.
    static var styleOverride: EyeStyle?
    /// Der Look, den du ausgewählt hast
    /// Nach Weihnachten (ab 27. Dezember) gilt automatisch wieder der Look von davor
    /// Der Look wird viele Male pro Bild abgefragt: kurz zwischengespeichert statt jedes Mal aus den Einstellungen gelesen
    private var styleCache: (style: EyeStyle, at: Double)?
    var savedStyle: EyeStyle {
        let now = CACurrentMediaTime()
        if let c = styleCache, now - c.at < 2 { return c.style }
        var s = EyeStyle(rawValue: d.string(forKey: "style") ?? "") ?? .classic
        if s.seasonal && !Seasons.festive { s = EyeStyle(rawValue: d.string(forKey: "styleBeforeSeason") ?? "") ?? .classic }
        styleCache = (s, now)
        return s
    }
    /// Test-Schalter werden einmal beim Start gelesen – jedes Lesen baut sonst die ganze Umgebungsliste neu auf
    private static let envStyle = ProcessInfo.processInfo.environment["GLUBSCHI_STYLE"].flatMap { EyeStyle(rawValue: $0) }
    private static let envWorkEnd = ProcessInfo.processInfo.environment["GLUBSCHI_WORKEND_TEST"] == "1"
    static let fashionTest = ProcessInfo.processInfo.environment["GLUBSCHI_FASHION_TEST"] != nil
    var fashionShow: Bool { get { Prefs.fashionTest || flag("fashionShow", false) } set { d.set(newValue, forKey: "fashionShow") } }
    var style: EyeStyle {
        get {
            if let s = Prefs.envStyle { return s }   // nur für Tests
            if let o = Prefs.styleOverride { return o }
            return savedStyle
        }
        set {
            let before = savedStyle
            if newValue.seasonal && !before.seasonal { d.set(before.rawValue, forKey: "styleBeforeSeason") }   // für die Zeit danach
            d.set(newValue.rawValue, forKey: "style")
            styleCache = nil
        }
    }
    var mode: MotionMode {
        get { MotionMode(rawValue: d.string(forKey: "mode") ?? "") ?? .googly }
        set { d.set(newValue.rawValue, forKey: "mode") }
    }
    var floating: Bool { get { flag("floating", false) } set { d.set(newValue, forKey: "floating") } }
    var allScreens: Bool { get { flag("allScreens", true) } set { d.set(newValue, forKey: "allScreens") } }
    var sleepy: Bool { get { flag("sleepy", true) } set { d.set(newValue, forKey: "sleepy") } }
    var blinkOnClick: Bool { get { flag("blinkOnClick", true) } set { d.set(newValue, forKey: "blinkOnClick") } }
    var bubbles: Bool { get { flag("bubbles", true) } set { d.set(newValue, forKey: "bubbles") } }
    var timeMoods: Bool { get { flag("timeMoods", true) } set { d.set(newValue, forKey: "timeMoods") } }
    var hiccups: Bool { get { flag("hiccups", true) } set { d.set(newValue, forKey: "hiccups") } }
    var seasons: Bool { get { flag("seasons", true) } set { d.set(newValue, forKey: "seasons") } }
    var workEndOn: Bool { get { Prefs.envWorkEnd || flag("workEndOn", false) } set { d.set(newValue, forKey: "workEndOn") } }
    /// Feierabend in Minuten nach Mitternacht (anfangs 17:00)
    var workEnd: Int { get { d.object(forKey: "workEnd") as? Int ?? 17 * 60 } set { d.set(newValue, forKey: "workEnd") } }
    var notifications: Bool { get { flag("notifications", false) } set { d.set(newValue, forKey: "notifications") } }
    var followCaret: Bool { get { flag("followCaret", false) } set { d.set(newValue, forKey: "followCaret") } }
    /// Tippfehler im zuletzt getippten Wort frech kommentieren (liest nur dieses eine Wort, standardmäßig aus)
    var spellCheck: Bool { get { flag("spellCheck", false) } set { d.set(newValue, forKey: "spellCheck") } }
    /// Kleines Funkeln über verbesserten oder ergänzten Wörtern
    var sparkle: Bool { get { flag("sparkle", true) } set { d.set(newValue, forKey: "sparkle") } }
    /// Fehlerart zeigen: vertauschte Buchstaben tauschen sichtbar, überflüssige purzeln weg …
    var sparkleEdits: Bool { get { flag("sparkleEdits", true) } set { d.set(newValue, forKey: "sparkleEdits") } }
    var typewriter: Bool { get { flag("typewriter", true) } set { d.set(newValue, forKey: "typewriter") } }
    /// Farben des Funkelns: bunt, akzent, dezent, leise
    var sparkleColor: String { get { d.string(forKey: "sparkleColor") ?? "bunt" } set { d.set(newValue, forKey: "sparkleColor") } }
    /// Ganze Sätze mit Apples Sprachmodell prüfen (nur wenn verfügbar)
    var spellAI: Bool { get { flag("spellAI", true) } set { d.set(newValue, forKey: "spellAI") } }
    /// Mindestpause zwischen zwei Kommentaren in Sekunden
    /// Mit Tab das falsche Wort ersetzen, solange die Gedankenblase zu sehen ist
    var spellTab: Bool { get { flag("spellTab", true) } set { d.set(newValue, forKey: "spellTab") } }
    var complete: Bool { get { flag("complete", false) } set { d.set(newValue, forKey: "complete") } }
    /// Energiesparmodus: Vorschlags-Modell nach einer Ruhezeit ohne Tippen entladen, beim Tippen neu laden
    var modelSaver: Bool { get { flag("modelSaver", false) } set { d.set(newValue, forKey: "modelSaver") } }
    var modelSaverMinutes: Int { get { d.object(forKey: "modelSaverMinutes") as? Int ?? 10 } set { d.set(newValue, forKey: "modelSaverMinutes") } }
    var modelSaverBatteryOnly: Bool { get { flag("modelSaverBatteryOnly", false) } set { d.set(newValue, forKey: "modelSaverBatteryOnly") } }
    var modelSaverOnLock: Bool { get { flag("modelSaverOnLock", true) } set { d.set(newValue, forKey: "modelSaverOnLock") } }
    var modelSaverOnSleep: Bool { get { flag("modelSaverOnSleep", true) } set { d.set(newValue, forKey: "modelSaverOnSleep") } }
    /// So viele Zeichen vor dem Cursor liest das Vorschlags-Modell: 220 (wenig), 600 (mittel), 1000 (viel)
    var contextSize: Int {
        get { [220, 600, 1000].contains(d.integer(forKey: "contextSize")) ? d.integer(forKey: "contextSize") : 600 }
        set { d.set(newValue, forKey: "contextSize") }
    }
    /// „.“, „?“ oder „!“ am Satzende mit vorschlagen, wenn das Modell sehr sicher ist
    var suggestPunctuation: Bool { get { flag("suggestPunctuation", true) } set { d.set(newValue, forKey: "suggestPunctuation") } }
    var learnStyle: Bool { get { flag("learnStyle", false) } set { d.set(newValue, forKey: "learnStyle") } }
    var acceptKey: AcceptKey {
        get { AcceptKey(rawValue: d.string(forKey: "acceptKey") ?? "") ?? .tab }
        set { d.set(newValue.rawValue, forKey: "acceptKey"); TabGate.shared.key = newValue }
    }
    var useStyleAdapter: Bool { get { flag("useStyleAdapter", true) } set { d.set(newValue, forKey: "useStyleAdapter") } }
    /// Wie stark der trainierte Stil wirkt (0,1–1). Voll (1) zieht Vorschläge zu den Themen aus dem Training.
    var styleStrength: Double { get { d.object(forKey: "styleStrength") as? Double ?? 0.3 } set { d.set(newValue, forKey: "styleStrength") } }
    /// In Apps der Ausnahmeliste beim Tippen nicht zum Cursor rausfliegen
    var excludedStayHome: Bool { get { flag("excludedStayHome", true) } set { d.set(newValue, forKey: "excludedStayHome") } }
    /// Apps, die Einsetzen per Bedienungshilfen still ignorieren (von selbst gelernt) – dort wird getippt
    var axWriteIgnored: [String] {
        get { d.stringArray(forKey: "axWriteIgnored") ?? [] }
        set { d.set(newValue, forKey: "axWriteIgnored") }
    }
    var learnExcluded: [String] {
        get { d.stringArray(forKey: "learnExcluded") ?? [] }
        set { d.set(newValue, forKey: "learnExcluded") }
    }
    var completeModel: String { get { d.string(forKey: "completeModel") ?? "" } set { d.set(newValue, forKey: "completeModel") } }
    var completeShown: Int { get { d.integer(forKey: "completeShown") } set { d.set(newValue, forKey: "completeShown") } }
    var completeAccepted: Int { get { d.integer(forKey: "completeAccepted") } set { d.set(newValue, forKey: "completeAccepted") } }
    var completeConfidence: Double {
        get { d.object(forKey: "completeConfidence") != nil ? d.double(forKey: "completeConfidence") : 0.3 }
        set { d.set(newValue, forKey: "completeConfidence") }
    }
    /// Statistik (nur Zähler, keine Wörter): gezeigte Kommentare, davon mit Tab übernommen, je Quelle
    var spellShown: Int { get { d.integer(forKey: "spellShown") } set { d.set(newValue, forKey: "spellShown") } }
    var spellAccepted: Int { get { d.integer(forKey: "spellAccepted") } set { d.set(newValue, forKey: "spellAccepted") } }
    var spellShownAI: Int { get { d.integer(forKey: "spellShownAI") } set { d.set(newValue, forKey: "spellShownAI") } }
    var spellAcceptedAI: Int { get { d.integer(forKey: "spellAcceptedAI") } set { d.set(newValue, forKey: "spellAcceptedAI") } }
    var spellBenchSummary: String { get { d.string(forKey: "spellBenchSummary") ?? "" } set { d.set(newValue, forKey: "spellBenchSummary") } }
    var spellPause: Double { get { d.object(forKey: "spellPause") != nil ? d.double(forKey: "spellPause") : 30 } set { d.set(newValue, forKey: "spellPause") } }
    var chase: Bool { get { flag("chase", true) } set { d.set(newValue, forKey: "chase") } }
    /// Verfolgungsjagd: Größe der fliegenden Augen (1 = 72 pt), kleinste Größe beim schnellen Tippen,
    /// Empfindlichkeit (0 = nur bei sehr schnellen Bewegungen … 1 = schon bei gemütlichen)
    var chaseSize: Double { get { (d.object(forKey: "chaseSize") != nil ? d.double(forKey: "chaseSize") : 1.0) } set { d.set(newValue, forKey: "chaseSize") } }
    var chaseMinSize: Double { get { (d.object(forKey: "chaseMinSize") != nil ? d.double(forKey: "chaseMinSize") : 0.55) } set { d.set(newValue, forKey: "chaseMinSize") } }
    /// Nach wie vielen Anschlägen am Stück die Augen zum Tippen herauskommen
    var typeStart: Int { get { d.object(forKey: "typeStart") != nil ? d.integer(forKey: "typeStart") : 8 } set { d.set(newValue, forKey: "typeStart") } }
    var chaseSensitivity: Double { get { (d.object(forKey: "chaseSensitivity") != nil ? d.double(forKey: "chaseSensitivity") : 0.6) } set { d.set(newValue, forKey: "chaseSensitivity") } }
    /// Im Vollbild (Videos, Präsentationen, Spiele) keine Sprechblasen
    var quietInFullscreen: Bool { get { flag("quietInFullscreen", true) } set { d.set(newValue, forKey: "quietInFullscreen") } }
    /// Sprechblase verschwindet, sobald die Maus darüberfährt
    var bubbleHoverHide: Bool { get { flag("bubbleHoverHide", true) } set { d.set(newValue, forKey: "bubbleHoverHide") } }
    /// Wie die Augen dich nennen dürfen (leer = kein Name)
    var userName: String {
        get { d.string(forKey: "userName") ?? "" }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "userName") }
    }
    var frameMode: FrameMode {
        get { FrameMode(rawValue: d.string(forKey: "frameMode") ?? "") ?? .auto }
        set { d.set(newValue.rawValue, forKey: "frameMode") }
    }
    /// 60 statt 30 Bilder pro Sekunde: flüssiger, kostet etwas mehr Energie
    var smooth: Bool {
        switch frameMode {
        case .auto: return Power.shared.onAC && !ProcessInfo.processInfo.isLowPowerModeEnabled
        case .low: return false
        case .high: return true
        }
    }

    func origin(for screenID: String) -> NSPoint? {
        d.string(forKey: "origin.\(screenID)").map { NSPointFromString($0) }
    }
    func setOrigin(_ p: NSPoint, for screenID: String) {
        d.set(NSStringFromPoint(p), forKey: "origin.\(screenID)")
    }

    /// Merkt sich, ob ein Gruß (z. B. „Guten Morgen“) heute schon gesagt wurde.
    func takeGreeting(_ kind: String) -> Bool {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let key = "\(f.string(from: Seasons.now))-\(kind)"
        if Seasons.test { return Seasons.testGreeted.insert(key).inserted }
        if d.string(forKey: "greeted.\(kind)") == key { return false }
        d.set(key, forKey: "greeted.\(kind)")
        return true
    }
}

enum FrameMode: String, CaseIterable {
    case auto, low, high
    var title: String {
        switch self {
        case .auto: return "Automatisch (60 am Netzteil, 30 im Akku)"
        case .low: return "Immer 30 Bilder/s (sparsam)"
        case .high: return "Immer 60 Bilder/s (flüssig)"
        }
    }
}
