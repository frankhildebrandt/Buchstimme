# Zu Buchstimme beitragen

## Fehler melden

Beschreibe im Issue die Schritte, mit denen sich der Fehler wiederholen lässt, das erwartete Ergebnis und was tatsächlich passiert ist. Nenne die macOS-Version und bei einem Fehler beim Import auch das Dateiformat. Für Probleme mit der Sprachausgabe helfen das gewählte Stimmprofil und die Sprache. Ein kurzer selbst geschriebener Beispieltext reicht oft aus, um den Fehler nachzustellen. [Issue öffnen](https://github.com/frankhildebrandt/Buchstimme/issues/new)

## Lokal bauen

Du brauchst einen Mac mit Apple Silicon und Xcode mit Swift 6.3 oder neuer. Das Deployment-Ziel der App ist macOS 15. Öffne `Buchstimme.xcodeproj`, wähle das Schema **Buchstimme** und starte die App mit **⌘R**. Xcode lädt die Swift-Pakete beim ersten Build. Fehlt die Metal-Toolchain für MLX, kannst du sie mit `xcodebuild -downloadComponent MetalToolchain` installieren.

Der App-Code steht in `Buchstimme/`, die zugehörigen XCTest-Fälle in `Tests/`. Xcode übernimmt neue Swift-Dateien in diesen beiden Ordnern und ihren Unterordnern automatisch in das jeweilige Target. Der App-Code ist nach Aufgaben gegliedert.

| Ordner | Inhalt |
| --- | --- |
| `App/` | Einstieg, Menübefehle, Sprache der Oberfläche und Einstellungen |
| `Models/` | Buch, Kapitel, Stimme und Hörfassung als speicherbare Daten |
| `Import/` | Lesen von EPUB, PDF, Markdown und DOCX samt Abbildungen sowie der Apple-Bücher-Bibliothek |
| `Preparation/` | Textaufbereitung mit lokalem Modell oder über OpenAI und Anthropic |
| `Narration/` | Abschnittsbildung und Sprachausgabe mit Qwen3-TTS |
| `Export/` | M4B-Datei mit Kapitelmarken schreiben und an Apple Bücher übergeben |
| `MCP/` | Lokaler MCP-Server |
| `Editor/` | Zustand des Studiofensters, Projektablage und Hörprobe |
| `Views/` | SwiftUI-Ansichten |
| `Support/` | Kleine gemeinsame Hilfen wie Fehler, Formatierung und Prüfsummen |
| `Resources/` | Asset-Katalog und Übersetzungen | Den Terminalbefehl für einen Release-Build findest du in der README. [Bauen und starten](README.md#bauen-und-starten)

## Tests ausführen

Mit **⌘U** in Xcode oder mit dem folgenden Befehl im Stammverzeichnis startest du die Tests.

```sh
xcodebuild -project Buchstimme.xcodeproj -scheme Buchstimme \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build test
```

Der Standardlauf prüft unter anderem Import, Kapitelverarbeitung, M4B-Export und MCP. Für einen Test mit echten Modellen oder Cloud-Endpunkten aktiviere im Xcode-Schema die passende Umgebungsvariable für den Testlauf. Lokale Modelle werden beim ersten Einsatz heruntergeladen.

| Variable | Was sie aktiviert |
| --- | --- |
| `BUCHSTIMME_TEST_MODELS=compact` | Synthese mit einem Stimmprofil. Mehrere Profile lassen sich mit Kommas kombinieren. Bei `compact,clone` verwendet der Test die erste Hörprobe als Referenz. |
| `BUCHSTIMME_TEST_PREPARATION=1` | Aufbereitung mit lokalem Textmodell, Hörprobe und Export. |
| `BUCHSTIMME_TEST_ILLUSTRATED_AUDIO=1` | Export einer freigegebenen Bildbeschreibung mit Regiehinweis als M4B. |
| `BUCHSTIMME_TEST_CLOUD=1` | Anfragen an OpenAI und Anthropic, um die Ablehnung eines absichtlich ungültigen Schlüssels zu prüfen. |

## Pull Request einreichen

Erstelle für die Änderung einen Branch und öffne einen Pull Request gegen `main`. Beschreibe, welches Problem du löst und wie du die Änderung geprüft hast. Bei einer Fehlerkorrektur hilft ein Test in `Tests/`, der den Fehler reproduziert. Bei einer Änderung an der Oberfläche hilft ein Screenshot. [Pull Requests](https://github.com/frankhildebrandt/Buchstimme/pulls)

Eigene Beiträge zum Projekt stehen unter der GNU Affero General Public License Version 3 (`AGPL-3.0-only`). Gib bei übernommenem Material die Quelle und die zugehörige Lizenz an. [Lizenztext](LICENSE)
