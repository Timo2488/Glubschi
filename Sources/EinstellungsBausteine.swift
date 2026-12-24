// Glubschi – Einstellungsfenster: wiederverwendbare Bausteine

import AppKit
import SwiftUI
import Combine            // Timer.publish für den Takt in den Einstellungen
import ServiceManagement
import NaturalLanguage   // Wortarten (Nomen, Verb …) für die Großschreibung
import IOKit.ps
import UniformTypeIdentifiers   // „Andere App …“: nur Programme auswählbar
import CryptoKit          // Prüfsumme heruntergeladener Modelle
import Carbon.HIToolbox   // IsSecureEventInputEnabled: erkennt Passwort-Eingaben
#if canImport(FoundationModels)
import FoundationModels    // Apples Sprachmodell auf dem Mac (macOS 26+, Apple Intelligence)
#endif

/// Eine Regler-Zeile: Titel (und Untertitel) links, Regler mit fester Breite, Wert rechtsbündig.
/// Alle Zeilen sind gleich aufgebaut, damit Regler und Werte genau untereinander stehen.
/// Modellauswahl für „Wörter vorschlagen“: Liste, Laden mit Fortschritt, Löschen, eigene Datei
struct ModelSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let _ = model.downloadTick
        let dl = ModelDownloader.shared
        VStack(alignment: .leading, spacing: 6) {
            Picker("Modell", selection: $model.modelChoice) {
                ForEach(ModelStore.catalog) { m in
                    Text("\(m.name) · \(m.sizeText)\(ModelStore.installed(m) ? " ✓" : "")").tag(m.id)
                }
                if ModelStore.selectedInfo == nil {
                    Text("Eigene Datei: \(URL(fileURLWithPath: model.modelChoice).lastPathComponent)").tag(model.modelChoice)
                }
            }
            if let m = ModelStore.selectedInfo {
                HStack(spacing: 0) {
                    Text("\(m.note) · Lizenz: ").font(.caption).foregroundStyle(.secondary)
                    Link(m.license, destination: URL(string: m.licenseURL)!).font(.caption)
                }
                HStack {
                    if let cur = dl.current {
                        ProgressView(value: dl.progress).frame(width: 160)
                        Button("Abbrechen") { dl.cancel() }.controlSize(.small)
                        if cur.id != m.id { Text("(\(cur.name))").font(.caption).foregroundStyle(.secondary) }
                    } else if ModelStore.installed(m) {
                        Text("Geladen ✓").font(.caption).foregroundStyle(.secondary)
                        Button("Löschen …") { model.confirmDelete = m }.controlSize(.small)
                    } else {
                        Button("Laden (\(m.sizeText))") { model.downloadSelected() }
                    }
                    Spacer()
                }
                if !dl.message.isEmpty {
                    Text(dl.message).font(.caption).foregroundStyle(.secondary)
                }
                if !ModelStore.installed(m), dl.current == nil {
                    Text("Wird einmalig von huggingface.co geladen und auf Echtheit geprüft. Danach läuft alles ohne Internet auf deinem Mac.")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 12) {
                Button("Eigene .gguf-Datei …") { model.chooseOwnModel() }.controlSize(.small)
                Button("Ordner zeigen") {
                    try? FileManager.default.createDirectory(at: ModelStore.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ModelStore.folder)
                }.controlSize(.small)
            }
        }
        .confirmationDialog("Modell löschen?", isPresented: Binding(get: { model.confirmDelete != nil }, set: { if !$0 { model.confirmDelete = nil } }),
                            presenting: model.confirmDelete) { m in
            Button("\(m.name) löschen (\(m.sizeText) frei)", role: .destructive) { model.deleteModel(m) }
        } message: { _ in Text("Du kannst es später jederzeit wieder laden.") }
    }
}

/// „Meinen Stil lernen“: an/aus, Gemerktes ansehen und löschen, Apps ausschließen
/// Experiment: eigenes Training mit MLX
struct TrainSection: View {
    @ObservedObject var model: SettingsModel

    /// Kurzstand für den zugeklappten Titel
    static func summary(_ model: SettingsModel) -> String {
        if StyleTrainer.shared.phase == .running { return "läuft …" }
        if !StyleTrainer.isSetUp { return "nicht eingerichtet" }
        guard FileManager.default.fileExists(atPath: StyleTraining.adapter.path) else { return "noch nicht trainiert" }
        return model.useStyleAdapter ? "an · \(Int((model.styleStrength * 100).rounded())) %" : "aus"
    }
    @State private var tick = 0
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = (model.trainTick, tick)
        let t = StyleTrainer.shared
        let hasAdapter = FileManager.default.fileExists(atPath: StyleTraining.adapter.path)
        VStack(alignment: .leading, spacing: 6) {
            Text("Trainiert lokal mit Apples MLX einen kleinen Zusatz (2 MB) für Gemma 3n aus deinen gemerkten Sätzen. Nichts verlässt den Mac. Sinnvoll ab etwa 200 Sätzen; im Test mit 57 Sätzen stieg der Anteil richtiger Vorschläge von 18 % auf 25 %.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.learnedCount > 0 {
                let usable = StyleTraining.trainingSentences.count
                if usable < model.learnedCount {
                    Text("Sätze aus KI-Chats (Claude, ChatGPT …) bleiben außen vor – dort geht es um ein Thema, nicht um deinen Stil. Fürs Training nutzbar: \(usable) von \(model.learnedCount).")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if t.phase == .running {
                HStack(spacing: 8) {
                    if t.progress > 0 && t.progress < 1 { ProgressView(value: t.progress).frame(width: 140) }
                    else { ProgressView().controlSize(.small) }
                    Text(t.step).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button("Abbrechen") { t.cancel() }.controlSize(.small)
                }
            } else if !StyleTrainer.isSetUp {
                HStack(spacing: 8) {
                    Button(FileManager.default.fileExists(atPath: StyleTrainer.base.appendingPathComponent("model.safetensors").path)
                           ? "Einrichten … (Python-Umgebung erneuern)" : "Einrichten … (ca. 6,7 GB laden)") { t.setUp(); tick += 1 }.controlSize(.small)
                    if !t.step.isEmpty { Text(t.step).font(.caption).foregroundStyle(t.phase == .failed ? .red : .secondary).lineLimit(2) }
                }
                Text("Lädt alles selbst: ein eigenes Python (github.com, python-build-standalone), MLX (pypi.org) und Gemma 3n in trainierbarer Form (huggingface.co, Gemma-Lizenz). Danach belegt es ca. 4,5 GB. Dein System-Python bleibt unberührt.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    Button(hasAdapter ? "Neu trainieren" : "Jetzt trainieren") { t.train(); tick += 1 }
                        .controlSize(.small).disabled(model.learnedCount < 30)
                    if hasAdapter { Button("Training löschen") { t.deleteAdapter(); tick += 1 }.controlSize(.small) }
                    Spacer()
                    Button("Alles entfernen …") { model.confirmRemoveTraining = true }.controlSize(.small)
                }
                if hasAdapter {
                    Toggle("Trainierten Stil für Vorschläge nutzen", isOn: $model.useStyleAdapter).controlSize(.small)
                    if model.useStyleAdapter {
                        HStack {
                            Text("Stärke")
                            Slider(value: $model.styleStrength, in: 0.1...1, step: 0.1)
                            Text("\(Int((model.styleStrength * 100).rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                        .controlSize(.small)
                        Text("Wenig: Vorschläge folgen vor allem deinem Text. Viel: klingt mehr nach dir, aber Themen aus dem Training drängen sich in fremde Texte. Empfohlen: 30 %.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let i = StyleTrainer.lastInfo {
                        Text("Zuletzt trainiert: \(i.date.formatted(date: .abbreviated, time: .shortened)) mit \(i.sentences) Sätzen"
                             + (i.lossBefore.flatMap { b in i.lossAfter.map { String(format: " · Prüfwert %.1f → %.1f", b, $0) } } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !ModelStore.selected.hasPrefix("gemma-3n") {
                        Text("Wirkt nur mit dem Modell Gemma 3n.").font(.caption).foregroundStyle(.orange)
                    }
                }
                if model.learnedCount < 30 { Text("Erst ab 30 gemerkten Sätzen (jetzt \(model.learnedCount)).").font(.caption).foregroundStyle(.secondary) }
                if !t.step.isEmpty { Text(t.step).font(.caption).foregroundStyle(t.phase == .failed ? .red : .secondary) }
            }
        }
        .onReceive(timer) { _ in if StyleTrainer.shared.phase == .running || tick > 0 { tick &+= 1 } }
        .confirmationDialog("Training komplett entfernen?", isPresented: $model.confirmRemoveTraining) {
            Button("Python-Umgebung, Modellkopie und Zusatz löschen", role: .destructive) { StyleTrainer.shared.removeAll(); tick += 1 }
        } message: {
            Text("Gibt ca. 4,4 GB frei. Deine gemerkten Sätze bleiben erhalten.")
        }
    }
}

struct LearnSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            OptionToggle(title: "Meinen Schreibstil lernen",
                         caption: "Vorschläge klingen nach dir: Grußformeln, Namen, „du“ oder „Sie“.",
                         info: "Merkt sich deine fertigen Sätze. Gelernt wird erst, wenn ein Satz abgeschickt ist oder stehen bleibt – ohne Sätze mit Tippfehlern oder per Tab übernommenen Wörtern, und genutzt nur in der App, in der du ihn geschrieben hast. Gespeichert nur auf diesem Mac, nie aus Passwortfeldern, Passwort-Apps oder Terminals.",
                         isOn: $model.learnStyle)
            if model.learnStyle {
                HStack(spacing: 10) {
                    Text(model.learnedCount == 0 ? "Noch nichts gemerkt" : "\(model.learnedCount) Sätze gemerkt")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Ansehen") { model.showLearned() }.controlSize(.small).disabled(model.learnedCount == 0)
                    Button("Alles vergessen …") { model.confirmForget = true }.controlSize(.small).disabled(model.learnedCount == 0)
                }
                if !model.learnLast.isEmpty {
                    Text("Zuletzt: " + model.learnLast).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Glubschi hilft nicht in").font(.caption).foregroundStyle(.secondary)
                        Text("keine Vorschläge, keine Korrekturen, nichts lernen").font(.caption2).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Menu("App hinzufügen …") {
                        if !model.excludableApps.isEmpty {
                            Section("Geöffnet") {
                                ForEach(model.excludableApps, id: \.id) { a in
                                    Button(a.name) { model.addExcluded(a.id) }
                                }
                            }
                            Divider()
                        }
                        Button("Andere App …") { model.pickExcludedApps() }
                    }
                    .controlSize(.small).fixedSize()
                }
                if model.learnExcluded.isEmpty {
                    Text("Keine Ausnahmen. Aus Passwort-Apps und Terminals lernt Glubschi ohnehin nie.")
                        .font(.caption).foregroundStyle(.tertiary)
                } else {
                    VStack(spacing: 0) {
                        let ids = model.learnExcluded.sorted { SettingsModel.appName($0).localizedCaseInsensitiveCompare(SettingsModel.appName($1)) == .orderedAscending }
                        ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                            if i > 0 { Divider() }
                            HStack(spacing: 8) {
                                Image(nsImage: SettingsModel.appIcon(id)).resizable().frame(width: 16, height: 16)
                                Text(SettingsModel.appName(id)).lineLimit(1)
                                Spacer()
                                Button { model.removeExcluded(id) } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless).help("Glubschi hier wieder helfen lassen")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.1)))
                }
                OptionToggle(title: "Dort auch beim Tippen nicht rauskommen",
                             info: "In diesen Apps bleiben die Augen beim Tippen in der Menüleiste, statt zum Textcursor zu fliegen. Gucken dürfen sie weiterhin.",
                             isOn: $model.excludedStayHome)
            }
        }
        .confirmationDialog("Alles Gelernte vergessen?", isPresented: $model.confirmForget) {
            Button("\(model.learnedCount) Sätze löschen", role: .destructive) { model.forgetAll() }
        } message: { Text("Das lässt sich nicht rückgängig machen.") }
    }
}

struct SliderRow: View {
    let title: String
    var caption: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: String

    static let sliderWidth: CGFloat = 190
    static let valueWidth: CGFloat = 82

    static func sensitivityText(_ v: Double) -> String {
        switch v {
        case ..<0.2: return "sehr träge"
        case ..<0.4: return "träge"
        case ..<0.6: return "mittel"
        case ..<0.8: return "flink"
        default: return "sehr flink"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Slider(value: $value, in: range)
                .labelsHidden()
                .frame(width: SliderRow.sliderWidth)
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: SliderRow.valueWidth, alignment: .trailing)
        }
    }
}

/// Die Bereiche des Einstellungsfensters – oben als Tabs mit Symbol, wie bei Mail oder Safari
enum SettingsTab: Int, CaseIterable {
    case look, behavior, writing, suggestions, system
    var title: String { ["Aussehen", "Verhalten", "Schreiben", "Vorschläge", "System"][rawValue] }
    var symbol: String { ["eye", "face.smiling", "pencil", "wand.and.stars", "gearshape"][rawValue] }
}

/// Kleines ⓘ: zeigt einen längeren Erklärtext erst auf Klick
struct InfoButton: View {
    let text: String
    @State private var shown = false
    init(_ text: String) { self.text = text }

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(text)
        .popover(isPresented: $shown, arrowEdge: .trailing) {
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(width: 280, alignment: .leading).padding(12)
        }
    }
}

/// Schalter mit Titel, höchstens einer kurzen Zeile darunter und einem ⓘ für alles Ausführliche
struct OptionToggle: View {
    let title: String
    var caption: String? = nil
    var info: String? = nil
    var badge: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title)
                    if let badge { Badge(badge) }
                    if let info { InfoButton(info) }
                }
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Kleines Etikett, z. B. „Experiment“
struct Badge: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.orange.opacity(0.25)))
    }
}

/// Rahmen jeder Seite: Formular, Hinweis auf fehlende Dinge, unten Version und Lizenz
struct SettingsPage<Content: View>: View {
    @ObservedObject var model: SettingsModel
    var showProblems = true
    let content: Content

    init(model: SettingsModel, showProblems: Bool = true, @ViewBuilder content: () -> Content) {
        self.model = model; self.showProblems = showProblems; self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if showProblems && model.checkProblems > 0 {
                    Section {
                        HStack {
                            Text("⚠︎ \(model.checkProblems == 1 ? "Eine Sache fehlt" : "\(model.checkProblems) Dinge fehlen") – siehe Systemcheck")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Zeigen") { model.showTab(.system) }.controlSize(.small).focusable(false)
                        }
                    }
                }
                content
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Text("Glubschi \(Glubschi.version)")
                if let url = Glubschi.kofiURL {
                    Link("Unterstützen ☕️", destination: url).padding(.leading, 8)
                }
                Spacer()
                Text("\(Glubschi.copyright) · MIT-Lizenz")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .frame(width: SettingsTabView.size.width, height: SettingsTabView.size.height)
    }
}

struct SettingsTabView: View {
    let tab: SettingsTab
    @ObservedObject var model: SettingsModel
    static let size = NSSize(width: 560, height: 620)

    var body: some View {
        switch tab {
        case .look: LookSettings(model: model)
        case .behavior: BehaviorSettings(model: model)
        case .writing: WritingSettings(model: model)
        case .suggestions: SuggestionSettings(model: model)
        case .system: SystemSettings(model: model)
        }
    }
}

enum PrivacyNote {
    static func text(_ model: SettingsModel) -> String {
        let amount = model.complete
            ? "für Tippfehler höchstens 220 Zeichen, für Vorschläge höchstens \(model.contextSize) – einstellbar unter „Vorschläge → Gelesener Text“"
            : "höchstens 220 Zeichen"
        return model.complete && model.learnStyle
            ? "Für Tippfehler und Vorschläge liest Glubschi nur den Text direkt vor dem Cursor (\(amount)). Weil „Schreibstil lernen“ an ist, merkt er sich fertige Sätze in „Mein-Stil.json“ – nur auf diesem Mac, jederzeit löschbar. In Passwortfeldern macht er die Augen zu und liest gar nichts."
            : model.spellCheck || model.complete
            ? "Für Tippfehler und Vorschläge liest Glubschi nur den Text direkt vor dem Cursor (\(amount)) und vergisst ihn sofort wieder. In Passwortfeldern macht er die Augen zu und liest gar nichts."
            : model.followCaret
            ? "Glubschi schaut nur, wo der Cursor steht, und liest deinen Text nicht. Für Reaktionen auf „danke“ oder „Glubschi“ merkt er sich kurz das Wort, das du gerade tippst, und vergisst es am Wortende. In Passwortfeldern macht er die Augen zu."
            : "Glubschi liest nie, was du tippst – nur, wo der Cursor steht. In Passwortfeldern macht er die Augen zu."
    }
}

// MARK: System

struct CheckRow: View {
    let check: SystemCheck.Item
    @ObservedObject var model: SettingsModel
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(check.level.dot).font(.caption)
            VStack(alignment: .leading, spacing: 1) {
                Text(check.title)
                Text(check.detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let a = check.action {
                Button(a.title) { model.perform(a) }.controlSize(.small)
            }
        }
    }
}
