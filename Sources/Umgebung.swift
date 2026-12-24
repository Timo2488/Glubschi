// Glubschi – Was um Glubschi herum passiert: Schreibtische, Vollbild, Strom, Helligkeit, Jahreszeiten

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

/// Merkt sich, welcher Schreibtisch auf welchem Bildschirm aktiv ist, um die Wischrichtung zu kennen.
/// Nutzt eine nicht offizielle macOS-Schnittstelle; fehlt sie, kommen die Augen einfach von oben.
enum Spaces {
    private typealias MainConn = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let handle = dlopen(nil, RTLD_NOW)
    private static let mainConn: MainConn? = dlsym(handle, "CGSMainConnectionID").map { unsafeBitCast($0, to: MainConn.self) }
    private static let copySpaces: CopySpaces? = dlsym(handle, "CGSCopyManagedDisplaySpaces").map { unsafeBitCast($0, to: CopySpaces.self) }

    /// Bildschirm-Kennung → Position des aktiven Schreibtischs (0, 1, 2 …)
    static func currentIndices() -> [String: Int] {
        guard let mainConn, let copySpaces, let arr = copySpaces(mainConn())?.takeRetainedValue() as? [[String: Any]] else { return [:] }
        var out: [String: Int] = [:]
        for d in arr {
            guard let id = d["Display Identifier"] as? String,
                  let current = (d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int,
                  let spaces = d["Spaces"] as? [[String: Any]],
                  let idx = spaces.firstIndex(where: { ($0["ManagedSpaceID"] as? Int) == current }) else { continue }
            out[id] = idx
        }
        return out
    }

    /// Kennung, unter der macOS die Schreibtische eines Bildschirms führt
    static func identifier(of screen: NSScreen) -> String? {
        guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

/// Erkennt, ob die aktive App gerade einen Bildschirm ganz ausfüllt (Vollbild-Video, Präsentation, Spiel).
/// Liest nur Fenstergrößen und das Vollbild-Kennzeichen des Fensters, keine Fensterinhalte oder -titel.
enum Fullscreen {
    enum Fit { case no, whole, belowMenuBar }

    /// Wie ein Fenster auf dem Bildschirm liegt (beides mit Ursprung oben links).
    /// Auf Macs mit Notch beginnt ein Vollbild-Fenster erst unter der Notch (gemessen: Safari y 33 statt 0). Genauso liegt
    /// aber ein nur groß gezogenes Fenster bei ausgeblendetem Dock – `belowMenuBar` heißt darum: noch nachfragen.
    static func fit(_ r: CGRect, on s: CGRect) -> Fit {
        guard abs(s.minX - r.minX) < 2, abs(s.width - r.width) < 2, abs(s.maxY - r.maxY) < 2 else { return .no }
        let top = r.minY - s.minY
        return abs(top) < 2 ? .whole : top > 0 && top < 60 ? .belowMenuBar : .no
    }

    /// Die App selbst fragen, ob ihr vorderes Fenster im Vollbild ist (nil = keine Freigabe oder keine Antwort)
    private static func asksFullscreen(_ pid: pid_t) -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var win: CFTypeRef?, full: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, name as CFString, &win) == .success, let win,
                  CFGetTypeID(win) == AXUIElementGetTypeID(),
                  AXUIElementCopyAttributeValue(win as! AXUIElement, "AXFullScreen" as CFString, &full) == .success,
                  let yes = full as? Bool else { continue }
            return yes
        }
        return nil
    }

    static func frontmostIsFullscreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primaryHeight = NSScreen.screens.first?.frame.height else { return false }
        // Bildschirme in Fenster-Koordinaten (Ursprung oben links)
        let screens = NSScreen.screens.map { (rect: CGRect(x: $0.frame.minX, y: primaryHeight - $0.frame.maxY,
                                                           width: $0.frame.width, height: $0.frame.height), screen: $0) }
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == front.processIdentifier,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            for (rect, screen) in screens {
                switch fit(r, on: rect) {
                case .no: continue
                case .whole: return true
                case .belowMenuBar:
                    if let answer = asksFullscreen(front.processIdentifier) { return answer }
                    // Keine Antwort: Notch-Bildschirm, und das Fenster liegt auch dort, wo sonst das Dock Platz hat
                    return screen.safeAreaInsets.top > 0 && screen.visibleFrame.minY > screen.frame.minY + 2
                }
            }
        }
        return false
    }
}

/// Meldet, ob der Mac am Netzteil hängt. macOS ruft von selbst an, wenn sich das ändert.
final class Power {
    static let shared = Power()
    private(set) var onAC = true
    var onChange: ((Bool) -> Void)?
    private var source: CFRunLoopSource?

    func start() {
        onAC = Power.readAC()
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<Power>.fromOpaque(ctx).takeUnretainedValue().refresh()
        }, me)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        source = src
    }

    private func refresh() {
        let now = Power.readAC()
        if now != onAC {
            onAC = now
            onChange?(now)
        }
    }

    static func readAC() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return (type as String) == kIOPMACPowerKey
    }
}

/// Bildschirmhelligkeit (0…1) über Apples DisplayServices – die nimmt macOS selbst für den Helligkeitsregler.
/// Klappt beim eingebauten Bildschirm und Apple-Monitoren; sonst nil. Nur lesen, nie ändern.
enum Brightness {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private static let get: Get? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: Get.self)
    }()
    static var test: Float? = ProcessInfo.processInfo.environment["GLUBSCHI_BRIGHTNESS"].flatMap { Float($0) }
    /// Hellster Bildschirm, dessen Helligkeit sich auslesen lässt
    static var current: Float? {
        if let test { return test }
        guard let get else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(8, &ids, &n) == .success else { return nil }
        var best: Float?
        for id in ids.prefix(Int(n)) {
            var b: Float = -1
            if get(id, &b) == 0, b >= 0, b <= 1 { best = max(best ?? 0, b) }
        }
        return best
    }
}

/// Kalender für die Festtags-Spielereien. Im Test lässt sich das Datum vortäuschen: GLUBSCHI_DATE="2026-12-24 08:30"
enum Seasons {
    static let fakeDate: Date? = ProcessInfo.processInfo.environment["GLUBSCHI_DATE"].flatMap {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let d = f.date(from: $0) { return d }
        f.dateFormat = "yyyy-MM-dd HH:mm"; return f.date(from: $0)
    }
    private static let started = Date()
    /// Test: GLUBSCHI_SEASON_TEST=1 – immer „jemand da“, Sprüche nach stderr, Begrüßungen nur im Speicher
    static let test = ProcessInfo.processInfo.environment["GLUBSCHI_SEASON_TEST"] != nil
    static var testGreeted = Set<String>()
    static var now: Date { fakeDate.map { $0.addingTimeInterval(Date().timeIntervalSince(started)) } ?? Date() }
    /// Weihnachtszeit vom 1. bis 26. Dezember (der Astronaut schmückt seinen Helm)
    private static var festiveCache = (at: -100.0, value: false)
    private static let forceFestive = ProcessInfo.processInfo.environment["GLUBSCHI_SNAPSHOT_FESTIVE"] != nil
    static var festive: Bool {
        if forceFestive { return true }
        let t = CACurrentMediaTime()
        if t - festiveCache.at > 5 {
            let c = Calendar.current.dateComponents([.month, .day], from: now)
            festiveCache = (t, c.month == 12 && (c.day ?? 0) <= 26)
        }
        return festiveCache.value
    }
    /// Ostersonntag nach der Gaußschen Osterformel (Gregorianischer Kalender)
    static func easter(_ y: Int) -> DateComponents {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30, i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451, month = (h + l - 7 * m + 114) / 31, day = (h + l - 7 * m + 114) % 31 + 1
        return DateComponents(year: y, month: month, day: day)
    }
    static var isEaster: Bool {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let e = easter(c.year ?? 2026)
        guard let sunday = Calendar.current.date(from: e), let today = Calendar.current.date(from: c) else { return false }
        let diff = Calendar.current.dateComponents([.day], from: sunday, to: today).day ?? 99
        return diff == 0 || diff == 1                       // Ostersonntag und -montag
    }
}
