// Glubschi – Einstellungsfenster: die fünf Tabs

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

// MARK: Aussehen

struct LookSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsPage(model: model) {
            Section {
                Picker("Stil", selection: $model.style) {
                    ForEach(EyeStyle.available, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Bewegung", selection: $model.mode) {
                    ForEach(MotionMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if model.notchHint {
                    Text("Die Menüleiste ist voll – die Augen dort stecken hinter der Notch.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Augen") }

            Section {
                Toggle("Schwebende Augen auf dem Schreibtisch", isOn: $model.floating)
                Toggle("Auf jedem Bildschirm", isOn: $model.allScreens)
                    .disabled(!model.floating)
                    .padding(.leading, 16)
            } header: { Text("Schreibtisch") }

            Section {
                OptionToggle(title: "Modenschau, wenn nichts passiert",
                             info: "Nach 12 s Ruhe probiert Glubschi einmal alle Looks an und kehrt dann zu deinem zurück. Sobald du die Maus bewegst oder tippst, ist er sofort wieder er selbst.",
                             isOn: $model.fashionShow)
            }
        }
    }
}

// MARK: Verhalten

struct BehaviorSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsPage(model: model) {
            Section {
                TextField("Dein Name", text: $model.name, prompt: Text("z. B. Timo"))
                HStack {
                    Text("Die Augen sprechen dich ab und zu mit Namen an.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Probier mal") { model.sayHello() }.controlSize(.small)
                }
            } header: { Text("Persönlich") }

            Section {
                Toggle("Sprechblasen", isOn: $model.bubbles)
                Toggle("Im Vollbild still sein (z. B. bei Videos)", isOn: $model.quietInFullscreen)
                    .disabled(!model.bubbles)
                    .padding(.leading, 16)
                Toggle("Ausblenden, wenn die Maus darüberfährt", isOn: $model.bubbleHoverHide)
                    .disabled(!model.bubbles)
                    .padding(.leading, 16)
                Toggle("Zu Mitteilungen schauen", isOn: $model.notifications)
                Toggle("Rufen und einschlafen, wenn niemand da ist", isOn: $model.sleepy)
                Toggle("Tageszeit-Laune (Morgenmuffel & Nachteule)", isOn: $model.timeMoods)
                Toggle("Bei Mausklick blinzeln", isOn: $model.blinkOnClick)
            } header: { Text("Verhalten") }

            Section {
                OptionToggle(title: "Augen fliegen der Maus hinterher", isOn: $model.chase)
                Group {
                    SliderRow(title: "Größe beim Verfolgen", value: $model.chaseSize,
                              range: Double(Chase.minSize)...Double(Chase.maxSize),
                              text: "\(Int((model.chaseSize * 100).rounded())) %")
                    SliderRow(title: "Kleinste Größe", caption: "beim schnellen Tippen", value: $model.chaseMinSize,
                              range: Double(Chase.minSize)...Double(Chase.maxSize),
                              text: "\(Int((model.chaseMinSize * 100).rounded())) %")
                    SliderRow(title: "Empfindlichkeit", caption: "wie schnell die Maus sein muss",
                              value: $model.chaseSensitivity, range: 0...1,
                              text: SliderRow.sensitivityText(model.chaseSensitivity))
                    SliderRow(title: "Beim Tippen rauskommen", caption: "nach so vielen Zeichen am Stück",
                              value: Binding(get: { model.typeStart }, set: { model.typeStart = $0.rounded() }),
                              range: 1...40, text: "\(Int(model.typeStart)) Zeichen")
                        .disabled(!model.followCaret)
                }
                .disabled(!model.chase)
                .padding(.leading, 16)
            } header: { Text("Verfolgungsjagd") }

            Section {
                OptionToggle(title: "Schluckauf",
                             info: "Ab und zu bekommt Glubschi Schluckauf. Anstupsen erschreckt ihn – und weg ist er.",
                             isOn: $model.hiccups)
                OptionToggle(title: "Jahreszeiten und Feiertage",
                             info: "Weihnachtsaugen vom 1. bis 26. Dezember, Silvester-Countdown, Ostern und Halloween.",
                             isOn: $model.seasons)
                OptionToggle(title: "Feierabend-Zähler",
                             info: "Montag bis Freitag meldet er sich 60, 30, 15 und 5 Minuten vorher – und pünktlich zum Feierabend.",
                             isOn: $model.workEndOn)
                DatePicker("Feierabend um", selection: $model.workEnd, displayedComponents: .hourAndMinute)
                    .disabled(!model.workEndOn)
                    .padding(.leading, 16)
            } header: { Text("Spielereien") }
        }
    }
}

// MARK: Schreiben

struct WritingSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsPage(model: model) {
            Section {
                Toggle("Beim Tippen zum Textcursor schauen", isOn: $model.followCaret)
                if !model.caretStatus.isEmpty {
                    HStack {
                        Text(model.caretStatus).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if model.caretStatus.hasPrefix("Braucht") {
                            Button("Freigabe öffnen …") { model.openAccessibility() }.controlSize(.small)
                        }
                    }
                }
            } header: { Text("Textcursor") }

            Section {
                OptionToggle(title: "Tippfehler frech kommentieren",
                             caption: "Eine Gedankenblase zeigt das richtige Wort.",
                             info: "Prüft das eben getippte Wort und am Satzende den ganzen Satz – auf deinem Mac, nichts wird gespeichert oder verschickt.",
                             isOn: $model.spellCheck)
                    .disabled(!model.followCaret)
                if !model.followCaret {
                    Text("Braucht „Beim Tippen zum Textcursor schauen“.").font(.caption).foregroundStyle(.secondary)
                }
                if model.spellCheck {
                    OptionToggle(title: "Ganze Sätze mit Apple-KI verstehen",
                                 info: "Erkennt auch „dier“ → „dir“ oder „Standart“ → „Standard“. Läuft auf dem Mac, nichts geht ins Internet.",
                                 isOn: $model.spellAI)
                        .disabled(!SpellAI.available)
                        .padding(.leading, 16)
                    OptionToggle(title: "Mit \(model.acceptKey.name) korrigieren \(model.acceptKey.symbol)",
                                 info: "Solange die Gedankenblase zu sehen ist, ersetzt \(model.acceptKey.name) das falsche Wort. Die Taste stellst du unter „Vorschläge“ ein.",
                                 isOn: $model.spellTab)
                        .padding(.leading, 16)
                    SliderRow(title: "Kommentar-Pause", value: $model.spellPause, range: 0...180,
                              text: model.spellPause < 1 ? "keine" : "\(Int(model.spellPause)) s")
                        .padding(.leading, 16)
                    if !model.spellStatus.isEmpty {
                        Text(model.spellStatus).font(.caption).foregroundStyle(.secondary).padding(.leading, 16)
                    }
                    DisclosureGroup("Statistik und Selbsttest") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top) {
                                Text(model.spellStats).font(.caption).foregroundStyle(.secondary)
                                InfoButton("Übernommen heißt: Du hast die Korrektur mit Tab angenommen – ein guter Hinweis, ob Glubschi richtig lag. Gezählt werden nur Zahlen, keine Wörter.")
                                Spacer()
                                Button("Zurücksetzen") { model.resetStats() }.controlSize(.small)
                            }
                            HStack {
                                Button(model.benchProgress.map { "Prüft … \($0.0)/\($0.1)" } ?? "Selbsttest starten") { model.runBench() }
                                    .controlSize(.small)
                                    .disabled(model.benchProgress != nil)
                                if let pr = model.benchProgress {
                                    ProgressView(value: Double(pr.0), total: Double(max(1, pr.1))).frame(width: 120)
                                }
                                Spacer()
                            }
                            Text(model.benchSummary.isEmpty
                                 ? "Prüft \(SpellBench.cases.count) Beispielsätze mit bekannten Fehlern – dauert etwa eine Minute."
                                 : model.benchSummary)
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        .padding(.top, 4)
                    }
                    .padding(.leading, 16)
                }
            } header: { Text("Tippfehler") }

            if model.spellCheck || model.complete {
                Section {
                    OptionToggle(title: "Funkeln beim Verbessern und Ergänzen",
                                 info: "Buchstabe für Buchstabe leuchtet das Wort auf. Mit „Bewegung reduzieren“ (Bedienungshilfen) leuchtet es nur sanft auf.",
                                 isOn: $model.sparkle)
                    if model.sparkle {
                        Picker("Farbe", selection: $model.sparkleColor) {
                            Text("Bunt").tag("bunt")
                            Text("Akzentfarbe").tag("akzent")
                            Text("Dezent").tag("dezent")
                            Text("Leise").tag("leise")
                        }
                        .padding(.leading, 16)
                        Text(model.sparkleColor == "akzent" ? "Alles in deiner Systemfarbe, falsche Buchstaben grau."
                             : model.sparkleColor == "dezent" ? "Grau mit schwachem Leuchten – fällt kaum auf."
                             : model.sparkleColor == "leise" ? "Kein Leuchten, nur die Bewegung der Buchstaben."
                             : "Gold bei Korrekturen, Akzentfarbe bei Vorschlägen, falsche Buchstaben rot.")
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 16)
                        if model.spellCheck {
                            OptionToggle(title: "Fehlerart zeigen",
                                         info: "Vertauschte Buchstaben tauschen sichtbar die Plätze, ein überflüssiger purzelt heraus, ein fehlender fällt in die Lücke, ein falscher dreht sich wie eine Karte um.",
                                         isOn: $model.sparkleEdits)
                                .padding(.leading, 16)
                        }
                        if model.complete {
                            OptionToggle(title: "Schreibmaschine bei Vorschlägen",
                                         info: "Übernommene Wörter schlagen Buchstabe für Buchstabe ein wie bei einer Schreibmaschine – am Ende macht es „Ding“.",
                                         isOn: $model.typewriter)
                                .padding(.leading, 16)
                        }
                    }
                } header: { Text("Animation") }
            }

            Section {
                Text(PrivacyNote.text(model))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } header: { Text("Datenschutz") }
        }
    }
}

// MARK: Vorschläge

struct SuggestionSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsPage(model: model) {
            Section {
                OptionToggle(title: "Wörter vorschlagen",
                             caption: "Zeigt beim Tippen grau die nächsten Wörter, \(model.acceptKey.name) übernimmt.",
                             info: "Läuft mit einem lokalen Modell (llama.cpp) auf deinem Mac und belegt dabei je nach Modell 2–5 GB Arbeitsspeicher. Nichts geht ins Internet.",
                             badge: "Experiment",
                             isOn: $model.complete)
                    .disabled(!model.followCaret)
                if !model.followCaret {
                    Text("Braucht „Beim Tippen zum Textcursor schauen“ (unter „Schreiben“).").font(.caption).foregroundStyle(.secondary)
                }
                if model.complete && !model.completeStatus.isEmpty {
                    Text(model.completeStatus).font(.caption).foregroundStyle(.secondary)
                }
            }

            if model.complete {
                Section {
                    ModelSection(model: model)
                } header: { Text("Modell") }

                Section {
                    SliderRow(title: "Vorschläge", caption: "links öfter, rechts nur wenn sicher",
                              value: $model.completeConfidence, range: 0.05...0.6,
                              text: model.completeConfidence < 0.15 ? "sehr oft" : model.completeConfidence < 0.25 ? "oft"
                                  : model.completeConfidence < 0.4 ? "ausgewogen" : "nur sichere")
                    Picker(selection: $model.acceptKey) {
                        ForEach(AcceptKey.allCases, id: \.self) { Text($0.title).tag($0) }
                    } label: {
                        HStack(spacing: 5) {
                            Text("Übernehmen mit")
                            InfoButton("Gilt für Vorschläge und Korrekturen. Die Taste wird nur abgefangen, solange ein Vorschlag sichtbar ist – sonst macht sie in der App, was sie immer macht.")
                        }
                    }
                    Picker(selection: $model.contextSize) {
                        Text("Wenig (220 Zeichen)").tag(220)
                        Text("Mittel (600 Zeichen)").tag(600)
                        Text("Viel (1000 Zeichen)").tag(1000)
                    } label: {
                        HStack(spacing: 5) {
                            Text("Gelesener Text")
                            InfoButton("So viel Text vor dem Cursor bekommt das Modell. Mehr Text heißt mehr Zusammenhang und bessere Vorschläge in langen Nachrichten, braucht aber etwas mehr Rechenzeit. Gelesen wird nur im Arbeitsspeicher, nichts verlässt den Mac.")
                        }
                    }
                    OptionToggle(title: "Satzzeichen am Satzende",
                                 info: "Schlägt „.“, „?“ oder „!“ mit vor, wenn das Modell sehr sicher ist, dass der Satz dort endet – z. B. „Wie geht es dir“ → „?“. Danach endet der Vorschlag; einen neuen Satz erfindet Glubschi nicht.",
                                 isOn: $model.suggestPunctuation)
                } header: { Text("Verhalten") }

                Section {
                    OptionToggle(title: "Energiesparmodus",
                                 caption: "Gibt 2–5 GB Arbeitsspeicher frei, solange du nicht tippst.",
                                 info: "Beim nächsten Tippen lädt das Modell neu – der erste Vorschlag kommt dann 1–2 Sekunden später.",
                                 isOn: $model.modelSaver)
                    if model.modelSaver {
                        Picker("Modell entladen nach", selection: $model.modelSaverMinutes) {
                            Text("5 Minuten ohne Tippen").tag(5)
                            Text("10 Minuten ohne Tippen").tag(10)
                            Text("30 Minuten ohne Tippen").tag(30)
                        }
                        .padding(.leading, 16)
                        OptionToggle(title: "Beim Sperren entladen",
                                     info: "Gilt auch, wenn ein anderer Benutzer zum Mac wechselt. Zuklappen allein entlädt nichts – mit externem Bildschirm und Tastatur arbeitest du ja weiter.",
                                     isOn: $model.modelSaverOnLock)
                            .padding(.leading, 16)
                        Toggle("Vor dem Ruhezustand entladen", isOn: $model.modelSaverOnSleep).padding(.leading, 16)
                        Toggle("Nur im Akkubetrieb", isOn: $model.modelSaverBatteryOnly).padding(.leading, 16)
                    }
                } header: { Text("Energie") }

                Section {
                    LearnSection(model: model)
                    if model.learnStyle {
                        DisclosureGroup {
                            TrainSection(model: model).padding(.top, 4)
                        } label: {
                            HStack(spacing: 5) {
                                Text("KI mit meinem Stil trainieren")
                                Badge("Experiment")
                                Spacer()
                                Text(TrainSection.summary(model)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Schreibstil") }
            }
        }
    }
}

struct SystemSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsPage(model: model, showProblems: false) {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Glubschi").font(.title3.bold())
                        Text("Augen, die dir zuschauen").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }

            Section {
                // Was nicht passt, steht oben; alles, was passt, ist eingeklappt
                let open = model.checks.filter { $0.level != .ok }
                let fine = model.checks.filter { $0.level == .ok }
                ForEach(open) { CheckRow(check: $0, model: model) }
                if !fine.isEmpty {
                    DisclosureGroup(open.isEmpty ? "Alles in Ordnung (\(fine.count) Punkte)" : "\(fine.count) weitere Punkte passen") {
                        ForEach(fine) { CheckRow(check: $0, model: model) }
                    }
                }
                HStack {
                    Text("🟢 passt · 🟡 mit Einschränkung · 🔴 fehlt · ⚪️ aus")
                        .font(.caption).foregroundStyle(.secondary)
                    InfoButton("Alles wird nur auf deinem Mac abgefragt.")
                    Spacer()
                    Button("Erneut prüfen") { model.runChecks() }.controlSize(.small)
                }
            } header: { Text("Systemcheck") }

            Section {
                Picker("Bildrate", selection: $model.frameMode) {
                    ForEach(FrameMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(model.frameStatus).font(.caption).foregroundStyle(.secondary)
                Toggle("Bei Anmeldung starten", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
            } header: { Text("Allgemein") }

            Section {
                HStack(spacing: 8) {
                    Text("Sichern & Wiederherstellen")
                    InfoButton("Eine Datei mit deinen Einstellungen, deinem Namen, der Statistik und deinen gemerkten Sätzen – z. B. bevor du den Mac neu aufsetzt. Modelle und Training lädt Glubschi danach selbst wieder. Die Datei enthält deine Sätze: gut aufbewahren.")
                    Spacer()
                    Button("Sichern …") { model.exportBackup() }.controlSize(.small)
                    Button("Wiederherstellen …") { model.importBackup() }.controlSize(.small)
                }
                if !model.backupMessage.isEmpty {
                    Text(model.backupMessage).font(.caption)
                        .foregroundStyle(model.backupMessage.contains("fehlgeschlagen") ? .red : .secondary)
                }
                OptionToggle(title: "Fehlersuche",
                             caption: "Protokolliert Abläufe – nie deinen Text. Geht nach 24 Stunden von selbst aus.",
                             info: "Schreibt mit, was Glubschi tut: Vorschläge, Tab, Korrekturen, Lernen, erkannte Textfelder, Modell und Hänger. Nur Zeiten, App-Namen und Gründe – nie dein Text.",
                             isOn: Binding(get: { model.debugOn }, set: { model.setDebug($0) }))
                HStack(spacing: 8) {
                    if model.debugOn { Text(model.debugInfo).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Protokoll öffnen") { model.openDebugLog() }.controlSize(.small)
                    Button("Leeren") { Debug.clear(); model.objectWillChange.send() }.controlSize(.small)
                }
            } header: { Text("Daten") }
        }
    }
}
