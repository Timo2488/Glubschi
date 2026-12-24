<p align="center">
  <img src="Bilder/header.gif" alt="Glubschi: Kulleraugen, die dem Mauszeiger nachschauen und dabei den Look wechseln" width="900">
</p>

[![Ko-fi](https://img.shields.io/badge/Ko--fi-Unterst%C3%BCtze%20das%20Projekt-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/timo2488)

<p align="center">
  <b>Kulleraugen für die Menüleiste deines Macs.</b><br>
  Sie schauen dir zu, jagen deine Maus und kommentieren frech deine Tippfehler.
</p>

<p align="center">
  <a href="../../releases/latest"><b>⬇️ Herunterladen</b></a> ·
  <a href="docs/Funktionen.md">Alle Funktionen</a>
</p>

<p align="center">
  <a href="https://ko-fi.com/timo2488"><img src="https://img.shields.io/badge/Ko--fi-Unterst%C3%BCtze%20das%20Projekt-FF5E5B?logo=ko-fi&amp;logoColor=white" alt="Ko-fi"></a>
</p>

<p align="center"><sub>Version 2.1 · macOS 13 oder neuer · Apple Silicon und Intel · kostenlos · <a href="LICENSE">MIT-Lizenz</a><br>
<i>The app speaks German only.</i></sub></p>

## Was Glubschi macht

- **Schaut hin:** Die Pupillen folgen dem Mauszeiger, wackeln, schießen übers Ziel hinaus und prallen vom Rand ab.
- **Jagt die Maus:** Bei schnellen Bewegungen lösen sich die Augen aus der Menüleiste und fliegen hinterher.
- **Hat Laune:** Glubschi gähnt abends, erschrickt, wird schwindelig, bekommt Schluckauf und kennt die Feiertage.
- **Kommentiert Tippfehler:** Das richtige Wort steht in der Gedankenblase, Tab setzt es ein.
- **Schlägt Wörter vor (Experiment):** Ein Sprachmodell auf deinem Mac schreibt grau vor, wie es weitergehen könnte.
- **Bleibt auf deinem Mac:** Was du tippst, verlässt ihn nie. In Passwortfeldern macht Glubschi die Augen zu.

![Drei Paar Augen mit Sprechblasen](Bilder/sprechblasen.png)

### 13 Looks, und in der Weihnachtszeit das Rentier

![Alle Looks](Bilder/looks.png)

### Tippfehler? Tab.

![Die Gedankenblase zeigt das richtige Wort, Tab setzt es ein](Bilder/korrektur.png)

Die Tippfehler-Hilfe ist anfangs aus. Du schaltest sie unter **Einstellungen → Schreiben** ein. Ganze Sätze versteht Glubschi ab macOS 26 mit Apple Intelligence, sonst arbeitet er mit Wörterbuch und festen Regeln.

### Alles einstellbar

| Verhalten | Schreiben | Vorschläge |
|---|---|---|
| ![Einstellungen: Verhalten](Bilder/einstellungen-verhalten.png) | ![Einstellungen: Schreiben](Bilder/einstellungen-schreiben.png) | ![Einstellungen: Vorschläge](Bilder/einstellungen-vorschlaege.png) |

Jede Funktion im Detail steht in [Alles, was Glubschi kann](docs/Funktionen.md).

## Installation

1. Lade **Glubschi-2.1.zip** unter [Releases](../../releases/latest) herunter und entpacke es.
2. Zieh **Glubschi.app** in den Ordner **Programme**.
3. Starte Glubschi per Doppelklick. Beim ersten Mal meldet macOS, dass es die App nicht überprüfen kann, denn Glubschi ist nicht über Apples kostenpflichtiges Entwicklerprogramm beglaubigt. So öffnest du die App trotzdem:
   - Klick in der Meldung auf **Fertig** (nicht „In den Papierkorb legen“).
   - Öffne **Systemeinstellungen → Datenschutz & Sicherheit** und scrolle nach unten.
   - Bei „Glubschi wurde blockiert …“ klickst du auf **Dennoch öffnen** und bestätigst mit deinem Passwort oder Touch ID.

   Das ist nur einmal nötig. Wer lieber sichergehen will, schaut sich den Code an und [baut die App selbst](docs/Entwickeln.md).
4. Die Augen erscheinen oben in der Menüleiste. Ein Klick darauf führt zu den **Einstellungen …**
5. Optional: Damit Glubschi zum Textcursor schaut, Tippfehler verbessert und Wörter vorschlägt, gib ihn unter **Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen** frei. Der Knopf dafür ist im Einstellungsfenster.

**Voraussetzungen:** macOS 13 (Ventura) oder neuer. Die Wortvorschläge brauchen einen Mac mit Apple-Chip und 2 bis 5 GB Speicherplatz für das Modell.

## Datenschutz

Ohne Schreibhilfen schaut Glubschi nur, *wo* der Textcursor steht, und liest deinen Text nicht. Alles, was darüber hinausgeht, ist anfangs aus:

| Funktion | Was Glubschi liest | Was er sich merkt |
|---|---|---|
| Beim Tippen zum Textcursor schauen | wo der Cursor steht, und das Wort, das du gerade tippst (für Reaktionen wie die Herzaugen bei „danke“) | nichts, das Wort ist am Wortende vergessen |
| Tippfehler kommentieren | höchstens 220 Zeichen vor dem Cursor | nichts |
| Wörter vorschlagen | höchstens 220, 600 oder 1000 Zeichen vor dem Cursor, du wählst | nichts |
| Meinen Schreibstil lernen | fertige Sätze | bis zu 300 Sätze in einer Datei, die nur dein Benutzer lesen kann; jederzeit ansehbar und löschbar |

- **Alles läuft auf deinem Mac:** mit den Wörterbüchern von macOS, Apples lokalem Sprachmodell und einem Modell-Server, der nur von diesem Mac aus erreichbar ist (`127.0.0.1`).
- **Internet nur auf Knopfdruck:** wenn du ein Vorschlags-Modell lädst, das Stil-Training einrichtest oder nach dem Wiederherstellen einer Sicherung das Modell fehlt. Dabei wird nur heruntergeladen, dein Text wird nie verschickt.
- **Passwörter:** In Passwortfeldern gehen die Augen zu, und Glubschi liest nichts: „Ich guck weg! 🙈“ Das gilt auch für die „Sichere Tastatureingabe“ im Terminal.
- **Tab-Taste:** Glubschi fängt sie nur ab, solange eine Korrektur oder ein Vorschlag zu sehen ist.
- **Fehlersuche:** Das Protokoll ist anfangs aus und enthält nur Zeiten, App-Namen und Gründe, nie deinen Text.

## Selbst bauen

```bash
xcode-select --install   # Xcode Command Line Tools
brew install cmake       # für den eingebauten Modell-Server
./build.sh
open build/Glubschi.app
```

Mehr dazu, was in welcher Datei steht und welche Testmodi es gibt: [Bauen und Entwickeln](docs/Entwickeln.md).

## Fehler gefunden?

Schreib ein [Issue](../../issues). Am meisten hilft, was du getan hast, in welcher App und mit welcher macOS-Version. Schalte dafür unter **Einstellungen → System** die **Fehlersuche 🔍** ein und probiere es noch einmal.

## ☕ Unterstütze das Projekt

Glubschi ist kostenlos und bleibt es. Wenn du mir einen Kaffee spendieren magst: ☕️

[![Ko-fi](https://img.shields.io/badge/Ko--fi-Unterst%C3%BCtze%20das%20Projekt-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/timo2488)

## Lizenz

[MIT](LICENSE) © 2026 Timo Heinsohn. Du darfst Glubschi frei benutzen, verändern und weitergeben, solange der Copyright-Hinweis erhalten bleibt.

Für die Wortvorschläge steckt [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT) in der App. Dessen Lizenzen stehen in [Lizenzen-Drittanbieter.txt](Resources/Lizenzen-Drittanbieter.txt). Die Sprachmodelle gehören nicht zur App, sie werden erst auf Knopfdruck geladen und haben [eigene Lizenzen](docs/Funktionen.md).
