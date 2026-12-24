# Bauen und Entwickeln

[← zurück zur Übersicht](../README.md)

## Bauen

Du brauchst die Xcode Command Line Tools (`xcode-select --install`) und für den eingebauten Modell-Server `cmake` (`brew install cmake`).

```bash
./build.sh
open build/Glubschi.app
```

`build.sh` baut eine Universal-App (Apple Silicon und Intel) und signiert sie lokal („ad hoc“), damit macOS sie startet. Beim ersten Mal lädt `build-llama.sh` den Quellcode von llama.cpp in der festgelegten Version und baut daraus den Modell-Server. Das dauert etwa eine Minute, danach liegt das Ergebnis in `.llama/` und wird wiederverwendet. Ohne Modell-Server bauen: `GLUBSCHI_NO_LLAMA=1 ./build.sh`. Mit einem eigenen Zertifikat signierst du so:

```bash
GLUBSCHI_SIGN_IDENTITY="Name des Zertifikats" ./build.sh
```

`./release.sh` packt die App zusätzlich als `dist/Glubschi-<Version>.zip` fürs GitHub-Release und gibt die SHA-256-Prüfsumme aus. Auch hier wirkt `GLUBSCHI_SIGN_IDENTITY`.

`./bilder.sh` zeichnet die Bilder in `Bilder/` neu.

## Wo was steht

Der Quellcode liegt in `Sources/`, eine Datei je Thema. Alle Dateien bauen zusammen eine App, Xcode-Projekt braucht es keins.

| Datei | Inhalt |
|---|---|
| `main.swift` | Start der App |
| `App.swift` | Menüleiste, Menü, Fenster, schwebende Augen |
| `Augen.swift` | Zeichnen aller Looks und Bewegungen |
| `Gemuet.swift` | Gemütszustand: müde, erschrocken, schwindelig, Laune |
| `Verfolgungsjagd.swift` | Augen fliegen der Maus oder dem Cursor hinterher |
| `Sprueche.swift` | alle Sprüche |
| `Sprechblase.swift` | Sprech- und Gedankenblase |
| `Umgebung.swift` | Schreibtische, Vollbild, Strom, Helligkeit, Jahreszeiten |
| `Textcursor.swift` | Textcursor, Mitteilungen, Korrekturen, Tab-Einfügen |
| `Tastatur.swift` | Bedienungshilfen-Beobachter, Tastenpuffer, Tippen |
| `Rechtschreibung.swift` | Wörterbuch-Prüfung und feste Regeln |
| `SprachKI.swift` | Sätze verstehen mit Apples oder einem lokalen Modell |
| `Vorschlaege.swift` | Wortvorschläge: Anfrage und Zusammenbau |
| `Modelle.swift` | Modell-Liste, Download, llama.cpp-Server |
| `Schreibstil.swift` | gemerkte Sätze und Stil-Training |
| `Effekte.swift` | Funkeln, Durchstreichen, Vorschlagsfenster |
| `Einstellungen.swift` | gespeicherte Einstellungen |
| `EinstellungsModell.swift`, `EinstellungsBausteine.swift`, `EinstellungsTabs.swift` | das Einstellungsfenster |
| `Fehlersuche.swift` | Protokoll, Systemcheck, Sichern/Wiederherstellen |
| `Testmodus.swift` | Testbänke und Vorschau-Bilder |
| `Vorzeigebilder.swift` | Header und Bilder für README und GitHub |

`Resources/AppIcon.png` ist das App-Icon (1024 × 1024). Gezeichnet wird es in `Vorzeigebilder.swift`; `GLUBSCHI_ICON=Resources/AppIcon.png` erzeugt es neu.

## Testmodi

| Umgebungsvariable | Was passiert |
|---|---|
| `GLUBSCHI_SNAPSHOT=Vorschau.png` | zeichnet alle Stile in ein Bild (oben normal, unten erschrocken) |
| `GLUBSCHI_SETTINGS_SNAPSHOT=Einstellungen.png` | speichert das Einstellungsfenster als Bild; `GLUBSCHI_SETTINGS_TAB=0…4` wählt den Bereich, `GLUBSCHI_SETTINGS_SCROLL=y` scrollt |
| `GLUBSCHI_ICON=Bild.png` | zeichnet das App-Icon |
| `GLUBSCHI_PRESS=ordner` | zeichnet die Bilder für README und GitHub (am einfachsten über `./bilder.sh`) |
| `GLUBSCHI_MENU_SNAPSHOT=menü.png` | speichert das Menü als Bild (ohne Symbole) |
| `GLUBSCHI_CHASE_TEST=1` | künstliche Maus, Schreibtischwechsel bei 10 s, künstliches Tippen, vorgetäuschtes Passwortfeld und ab 24 s gemütliches Tippen nach dem Heimflug; protokolliert Positionen, Aufpralle und Sprüche. Mit `GLUBSCHI_ARRIVAL=stagger\|together\|slip\|late` lässt sich die Ankunft festlegen. |
| `GLUBSCHI_CARET_TEST=1` (optional `GLUBSCHI_CARET_APP=Claude`) | fragt 12 s lang den echten Textcursor ab und protokolliert, wie er gefunden wurde |
| `GLUBSCHI_SPELL_TEST=1` (optional `GLUBSCHI_SPELL_SNAPSHOT=Gedanken.png`) | prüft eine Wort- und eine Satzliste (Wörterbuch und Apple-KI, mit Zeiten) und zeichnet Gedankenblasen in ein Bild |
| `GLUBSCHI_SPELL_BENCH=1` | Selbsttest: alle Sätze der Testbank prüfen, jedes Ergebnis und die Statistik ausgeben |
| `GLUBSCHI_COMPLETE_BENCH=1` | Vorschläge messen: Alltagssätze an 46 Stellen abschneiden, Treffer je Sicherheits-Schwelle und Tempo ausgeben |
| `GLUBSCHI_COMPLETE_TEST=1` | eigenes Textfenster: Vorschlag holen und mit Tab übernehmen (Text über `GLUBSCHI_COMPLETE_TEXT`) |
| `GLUBSCHI_LLM_URL=http://127.0.0.1:PORT` | Rechtschreibprüfung und Messbänke mit einem selbst gestarteten llama.cpp-Server statt Apples Modell |
| `GLUBSCHI_DOWNLOAD_TEST="url\|größe\|sha256"` | Download-Ablauf mit einer kleinen Datei prüfen |
| `GLUBSCHI_STYLE_TEST="Satz\|Satz"` + `GLUBSCHI_STYLE_ASK="Anfang\|Anfang"` | Sätze in eine Testdatei lernen (`GLUBSCHI_STYLE_FILE`) und Vorschläge mit und ohne Stil vergleichen |
| `GLUBSCHI_LEARN_TEST=1` (+ `GLUBSCHI_STYLE_FILE`, `GLUBSCHI_LEARN_DEBUG=1`) | Lernen in einem eigenen Textfeld durchspielen: bleibt stehen, gelöscht, abgeschickt, per Tab übernommen |
| `GLUBSCHI_CLEAN_TEST="Text\|Text"` | Zeigt, welcher Satz aus dem Text gelernt würde oder warum nicht |
| `GLUBSCHI_TRAIN_TEST=1` (+ `GLUBSCHI_STYLE_FILE`, `GLUBSCHI_ADAPTER`) | Stil-Training über die App laufen lassen und Ergebnis ausgeben |
| `GLUBSCHI_SETUP_TEST=1` (+ `GLUBSCHI_TRAINING_DIR`) | Einrichtung des Stil-Trainings über die App laufen lassen |
| `GLUBSCHI_BACKUP_TEST=datei.glubschi` | Sichern (nur lesen) und in einen Test-Einstellungsbereich wiederherstellen, Ergebnis vergleichen |
| `GLUBSCHI_AX_DUMP=Mail` | Zeigt, was eine App über ihr aktives Textfeld verrät (Rolle, Attribute, Text vor dem Cursor) |
| `GLUBSCHI_FLOW_TEST=1` | Echter Tab-Ablauf in der vordersten App: Vorschlag anbieten, dreimal Tab, Feld nachlesen |
| `GLUBSCHI_SNAPSHOT=Bild.png GLUBSCHI_SNAPSHOT_FUN=1` | Vorschaubild: oben alle Stile mit Herzaugen, unten mit Sonnenbrille |
| `GLUBSCHI_FUN_TEST=1` | spielt Tastendrücke nach („Glubschi“, „danke“, Feststelltaste, Rücktasten) und Helligkeitswechsel und zeigt die Reaktionen |
| `GLUBSCHI_STYLE=grandpa` | Stil nur für diesen Testlauf festlegen (z. B. mit `GLUBSCHI_CHASE_TEST=1`), ohne die Einstellung zu ändern |
| `GLUBSCHI_BAR_SNAPSHOT=Bild.png` (+ `GLUBSCHI_STYLE_PICK=astronaut`) | zeichnet die Menüleisten-Augen in einer gespiegelten Ansicht wie im Statusknopf |
| `GLUBSCHI_SEASON_TEST=1` + `GLUBSCHI_DATE="2026-12-31 23:59:45"` | Datum vortäuschen, immer „jemand da“, Sprüche nach stderr; Begrüßungen nur im Speicher |
| `GLUBSCHI_WORKEND_TEST=1` | Feierabend-Zähler erzwingen |
| `GLUBSCHI_HICCUP_TEST=1` / `2` | Schluckauf nach 2 s; 1 = nach 12 s anstupsen, 2 = auslaufen lassen |
| `GLUBSCHI_PREFS_SUITE=name` | eigene Einstellungs-Ablage für Tests, die echte bleibt unberührt |
| `GLUBSCHI_STYLE_SET=reindeer` (mit `GLUBSCHI_SEASON_TEST=1`) | Look nach dem Start auswählen und die auswählbaren Looks ausgeben |
| `GLUBSCHI_TAB_TEST=keys` (+ `GLUBSCHI_TAB_TYPING=1`, `GLUBSCHI_TAB_LONG=1`) | Korrektur im eigenen Fenster über die Tastatur; optional mittendrin tippen bzw. viel Text hinter dem Fehler. `GLUBSCHI_SPARKLE_NOBOUNDS=1` tut so, als liefere die App keine Lage je Buchstabe (wie Claude) |
| `GLUBSCHI_KEY_POST=hid` / `session` | Korrektur-Tasten über die Tastatur-Ebene statt direkt an die App schicken (zum Gegenprüfen: dort gehen schnelle Tasten verloren) |
| `GLUBSCHI_SAVER_TEST=Sekunden` | Energiesparmodus im Zeitraffer: Modell nach so vielen Sekunden entladen, einmal „tippen“ (wieder laden), dann beenden |
| `GLUBSCHI_SPARKLE_TEST=Pfad-Anfang` | Funkeln für alle Fehlerarten und die Schreibmaschine abspielen und Zwischenbilder als PNG speichern; `GLUBSCHI_SPARKLE_SLOW=4` spielt es in Zeitlupe, `GLUBSCHI_SPARKLE_EDIT=0` schaltet die Fehler-Animationen ab, `GLUBSCHI_SPARKLE_COLOR=bunt\|akzent\|dezent\|leise` wählt die Farbe, `GLUBSCHI_SPARKLE_DARK=1` rendert auf dunklem Hintergrund |
| `GLUBSCHI_TYPE_TEST=1` | Vorschlag „schnelle Antwort“ in einem eigenen Fenster mit Schreibmaschine übernehmen und mitschreiben, wie der Text wächst. Dazu `GLUBSCHI_TYPE_KEYS=1` (Tastatur-Weg), `GLUBSCHI_TYPE_TYPING=1` (mittendrin tippen), `GLUBSCHI_TYPE_TAB2=1` (mittendrin noch mal Tab), `GLUBSCHI_TYPE_AXDEAD=1` (Einsetzen per Bedienungshilfen meldet Erfolg, tut aber nichts – wie in WhatsApp), `GLUBSCHI_TYPE_TEXT=…` (anderer Vorschlag, z. B. mit Satzzeichen). Für Korrekturen: `GLUBSCHI_TAB_TEST=1`, dazu `GLUBSCHI_AXIGNORE_SELF=1` (Test-App verhält sich wie WhatsApp) oder `GLUBSCHI_TYPE_AXDEAD=1` (Fehlschlag wird erst beim Ersetzen bemerkt). In einer echten App messen, welche Tasten ankommen: WhatsApp (o. ä.) vorn, Cursor am Ende eines Entwurfs, dann `open -n -g -W --env GLUBSCHI_KEYPROBE=1 --stderr datei /Applications/Glubschi.app`. Die Messung tippt nur ein eigenes Testwort ans Ende, löscht es wieder und drückt nie Return. Die Messung korrigiert drei eigene Testwörter (einfach, mit Umlaut, mit Bindestrich) und gibt nur diese aus. Nur lesend: `GLUBSCHI_FIELDPROBE=1` prüft, ob die App Positionen wie macOS zählt (UTF-16) oder anders (Bytes). Nur lesend: `GLUBSCHI_MARKERPROBE=1` prüft, ob das Funkeln das Wort vor dem Cursor über die Text-Marker findet (Mail, Safari, Claude), und gibt nur Lagen und Längen aus, nie den Text. Mit Freigabe testen: `open -n -W --env GLUBSCHI_TYPE_TEST=1 --stderr datei /Applications/Glubschi.app` |
| `GLUBSCHI_CHECK_TIME=1` | misst Systemcheck und Öffnen der Einstellungen (ms) und beendet sich |
| `GLUBSCHI_FASHION_TEST=1` | Modenschau erzwingen (auch ohne Option und ohne Einschlafen) und jeden Look-Wechsel ausgeben |
| `GLUBSCHI_BRIGHTNESS=0.95` | Bildschirmhelligkeit vortäuschen (0…1) |
| `GLUBSCHI_DEBUG_LOG=1` | Fehlersuche-Protokoll erzwingen (sonst: Einstellungen → System → Fehlersuche) |
| `GLUBSCHI_BENCH_SENTENCES=datei.txt` (+ `GLUBSCHI_COMPLETE_BENCH=1`, `GLUBSCHI_LORA=zusatz.gguf` oder leer, `GLUBSCHI_STYLE_STRENGTH=0.3`, `GLUBSCHI_PUNCT=0\|1`, `GLUBSCHI_PUNCT_MIN=0.7`; zeigt auch, wie oft Satzzeichen an der richtigen Stelle stehen) | Vorschlags-Test mit eigenen Sätzen, Schnitt nach jedem Wort |
| `GLUBSCHI_RULES="Satz"` | zeigt Wortarten und das Ergebnis der festen Regeln für einen Satz |
| `GLUBSCHI_TAB_TEST=1` | öffnet ein Testfenster mit Tippfehler und probiert die Tab-Korrektur aus |
| `GLUBSCHI_FULLSCREEN_TEST=1` | prüft 10 s lang, ob die aktive App im Vollbild ist |
| `GLUBSCHI_QUIET_TEST=1` | prüft „Im Vollbild still sein“, „Ausblenden, wenn die Maus darüberfährt“ (gespielte Maus) und ob die Nase der Blase stimmt; `GLUBSCHI_QUIET_IMAGES=ordner` speichert die Blasen als Bilder (`-bubbleHoverHide '<false/>'` dahinter: mit ausgeschalteter Option) |
| `GLUBSCHI_DEBUG=1` | gibt die Ebenen-Updates pro Sekunde aus |

Aufruf jeweils mit `build/Glubschi.app/Contents/MacOS/Glubschi`.
