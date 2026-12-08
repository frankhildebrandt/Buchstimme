<img src="Buchstimme/Assets.xcassets/AppIcon.appiconset/Icon-128.png" width="72" height="72" alt="Buchstimme">

# Buchstimme

Native macOS-App für lokale Hörbücher aus EPUB, PDF, Markdown und Word-Dokumenten (.docx). Buchstimme verwendet SwiftUI, PDFKit und Vision für Import und Bearbeitung, Qwen3-TTS mit Swift und MLX für die Stimme und Apples AAC-Encoder für den M4B-Export.

## Verwenden

1. Wähle **Aus Apple Bücher …**, suche nach Titel oder Autor und klicke auf **Importieren**. Bestätige den Ordnerzugriff, falls macOS danach fragt. In der Auswahl erscheinen lokal verfügbare EPUBs und PDFs, deren Dateien Buchstimme lesen kann. Lade einen nur in iCloud verfügbaren Titel zuerst in Apple Bücher. Einzelne Dateien kannst du auch über **Buch öffnen** oder per Drag-and-drop importieren. [Apples Hinweise zum Ordnerzugriff](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappdatausagedescription)
2. Prüfe die Kapitel links und korrigiere den Sprechtext im Editor. Buchstimme übernimmt EPUB-Inhaltsverzeichnisse, PDF-Lesezeichen sowie Überschriften aus Markdown und Word. Bei Scans und PDF-Seiten mit spärlicher Textebene ergänzt die lokale Texterkennung fehlende Zeilen. Unter **Buch** bearbeitest du Cover, Titel, Autor, Sprecher und weitere Metadaten.
3. Wähle unter **Stimme** ein Profil und eine Sprache. Neue Bücher übernehmen die zuletzt gewählte Stimme. Eine ausdrücklich gewählte Sprache gilt ebenfalls für weitere Bücher. Bei **Automatisch** erkennt Buchstimme die Sprache jedes neuen Buchs. Markiere eine Stelle im Sprechtext und wähle **Markierung probehören** (⌘R), um ihren Wortlaut mit dieser Stimme zu hören. Ohne Markierung spielt **Hörprobe** den Kapitelanfang. Beim ersten Einsatz lädt die App die Gewichte des jeweiligen Modells von Hugging Face. Hörproben und die Sprachausgabe werden auf diesem Mac erzeugt.
4. Wähle **Exportieren → Zu Apple Bücher exportieren** (⌥⇧⌘E). Buchstimme erzeugt das Hörbuch im Exportordner und übergibt es direkt an Apple Bücher. **Als M4B-Datei sichern …** (⇧⌘E) fragt nach dem Speicherort. Nach dem Export zeigt Buchstimme Dauer und Dateigröße und bietet **Zu Apple Bücher hinzufügen** an. Alternativ importierst du die Datei in Bücher über **Ablage → Importieren**. [Apple-Anleitung zum Import in Bücher](https://support.apple.com/en-me/guide/books/ibkseed72068/mac)

Existiert beim Direktexport bereits eine gleichnamige M4B-Datei, legt Buchstimme die neue Ausgabe als `Titel (2).m4b`, `Titel (3).m4b` usw. ab. Schlägt die Übergabe an Apple Bücher fehl, kannst du sie im Abschlussdialog wiederholen.

Während des Exports zeigt die Leiste unten den Fortschritt, die bisherige Dauer, die geschätzte Restzeit und das Tempo der Spracherzeugung. Die Kapitelliste markiert fertige Kapitel und das gerade gesprochene, das Dock-Symbol zeigt den Fortschritt. Läuft Buchstimme im Hintergrund, kommt nach dem Export eine Mitteilung.

Buchstimme speichert Projekte und fertige Sprachabschnitte lokal. Öffne ein Projekt über **Zuletzt bearbeitet** und starte den Export erneut, um bereits erzeugte Abschnitte mit denselben Stimmeinstellungen weiterzuverwenden.

## Einstellungen

Unter **Buchstimme → Einstellungen …** (⌘,) findest du:

- **Allgemein**: zuletzt bearbeitetes Buch beim Start öffnen, Mitteilung nach dem Export.
- **Stimme**: Profil, Stimme, Sprechstil und Pausen für neu geöffnete Bücher. Im Inspektor übernimmt **Als Standard für neue Bücher sichern** die Einstellungen des aktuellen Buchs.
- **Export**: Exportordner (Vorgabe `~/Music/Buchstimme`), gesicherte Dateien automatisch zu Apple Bücher hinzufügen, AAC-Bitrate (32, 48 oder 64 kbit/s).
- **Textaufbereitung**: API-Schlüssel und Modellnamen für OpenAI und Anthropic.
- **Speicher**: Größe der geladenen Modelle und Projekte. Hier löschst du Modelle, gesprochene Abschnitte oder ganze Projekte.
- **Tastenkürzel**: Übersicht aller Kurzbefehle.

## Tastenkürzel

| Aktion | Kürzel |
| --- | --- |
| Buch öffnen / aus Apple Bücher importieren | ⌘O / ⇧⌘O |
| Als M4B sichern / zu Apple Bücher exportieren | ⇧⌘E / ⌥⇧⌘E |
| Hörprobe starten oder stoppen | ⌘R, in der Kapitelliste auch Leertaste |
| Hörfassung prüfen | ⌥⌘R |
| Vorgang unterbrechen | ⌘. |
| Vorheriges / nächstes Kapitel | ⌥⌘↑ / ⌥⌘↓ |
| Kapitel verschieben | ⌥⇧⌘↑ / ⌥⇧⌘↓, in der Liste auch per Drag-and-drop |
| Kapitel ins Hörbuch aufnehmen oder ausschließen | ⇧⌘I |
| Neues Kapitel / Kapitel entfernen | ⇧⌘N / ⌫ in der Kapitelliste |
| Vom Kapitel in den Text wechseln | ↩ in der Kapitelliste |
| Seitenleiste / Inspektor | ⌃⌘S / ⌥⌘I |
| Inspektor: Stimme / Buch / Export | ⌘1 / ⌘2 / ⌘3 |

## Fürs Hören aufbereiten

Klicke über der Kapitelliste auf **Aufbereiten und einsprechen …** und wähle den Speicherort der M4B-Datei. Die Übersicht zeigt die Einstellungen für diesen Lauf. Im Pfeilmenü kannst du beispielsweise **OpenAI**, **Sprechtext bearbeiten** und **Regiehinweise → Für jeden Abschnitt** wählen. Neue Bücher übernehmen die zuletzt gewählten Einstellungen. Beim Wiederöffnen eines Projekts gelten dessen gespeicherte Stimme und Hörfassung.

Mit OpenAI oder Anthropic spricht Buchstimme das erste Kapitel, sobald dessen Sprechtext und Regie fertig sind. Gleichzeitig bearbeitet der Anbieter das nächste eingeschlossene Kapitel. Die Fortschrittsanzeige zeigt beide Vorgänge. Bei **MLX auf diesem Mac** bereitet die App zuerst die Texte vor und gibt anschließend den Speicher des Textmodells für die Stimme frei. Das lokale Textmodell ist Qwen3‑4B‑Instruct in 4 Bit. Beim ersten Einsatz lädt die App rund 2,3 GB. [MLX-Modell](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit)

Für ein illustriertes Buch wählst du im Pfeilmenü der Übersicht oder in **Hörfassung prüfen …** einen der Anbieter **OpenAI** oder **Anthropic** und aktivierst **Sprechtext bearbeiten**. Das Modell erhält für jede importierte Grafik deren Bild, die vorhandene Beschriftung und kurzen Text aus ihrer Umgebung. Es soll in ein bis zwei Sätzen erklären, was zum Verständnis beiträgt, etwa den Verlauf einer Kurve oder den Zusammenhang zwischen zwei Bauteilen. Du siehst die Grafik über dem Textvergleich und kannst die Erklärung probehören. Bei fehlendem Bild oder unklarer Modellantwort verwendet Buchstimme die vorhandene Beschriftung oder eine kurze Abbildungsbezeichnung.

Beim Import erfasst Buchstimme eingebettete Grafiken in EPUB und Word, lokale Bilder aus Markdown sowie erkennbare Abbildungen in PDFs. Bei älteren Projekten ohne gespeicherte Bilder öffnest du die Quelldatei als neues Projekt, um Grafiken mitzuverarbeiten. Komplexe Seitenlayouts, gescannte Buchseiten und Grafiken ohne verwertbare Bilddaten können eine manuelle Ergänzung im Kapiteltext erfordern.

Wiederholte Kapitelansagen, unmittelbar doppelte Zwischenüberschriften und erkannte laufende PDF-Kopfzeilen erhalten einen eigenen Vorschlag zum Auslassen. Das erste Vorkommen bleibt hörbar. Folgt auf „Kapitel IV“ die Überschrift „Kapitel IV – Am See“, schlägt Buchstimme für die zweite Stelle nur „Am See“ vor. Im Vergleich sind entfernte Wörter durchgestrichen. Mit **Vorschlag übernehmen** aktivierst du eine Änderung für die Hörfassung und mit **Original verwenden** nimmst du sie zurück. Kapitel mit gesprochenem Inhalt behalten ihre Kapitelmarken. Besteht ein Kapitel ausschließlich aus freigegebenen Überschriftswiederholungen, entfällt es im Export.

Mit **Nur Buch aufbereiten** im Pfeilmenü bereitest du die ausgewählten Kapitel vor und kannst sie vor dem Einsprechen im Dialog **Hörfassung prüfen …** durchsehen. Dort kannst du auch einzelne Vorschläge erstellen und gezielt **Original verwenden** wählen. Der automatische Export berücksichtigt diese Wahl für den betreffenden Abschnitt und die gewählten Einstellungen. Startest du einen unterbrochenen Export erneut, verwendet Buchstimme passende gespeicherte Hörfassungen und Sprachaufnahmen wieder.

Beim Einfügen oder Verschieben von Text bleiben Freigaben für wiedererkannte Abschnitte erhalten. Kommt derselbe Wortlaut mehrfach vor und bleibt die Zuordnung unklar, kannst du die frühere Fassung in **Hörfassung prüfen …** prüfen und der passenden Stelle zuordnen.

Unter **Regiehinweise** wählst du **Aus**, **Bei Bedarf** oder **Für jeden Abschnitt**. Mit **Sprecherstimme** und **Sprecherstimme (BF16)** erhält das lokale Qwen3-TTS-Modell die freigegebene Regie separat, etwa für eine Pause vor einem Sprecherwechsel oder die Betonung eines Vergleichs. Schalte **Sprechtext bearbeiten** aus, wenn du den Originalwortlaut mit Regie hören möchtest.

Den API-Schlüssel für deinen Anbieter hinterlegst du in **API-Einstellungen …**. Die App legt ihn im macOS-Schlüsselbund ab. Für Grafiken muss das eingestellte Modell Bilder und strukturierte Antworten unterstützen. Mit jeder Modellanfrage werden Abschnitt, Kapiteltitel, Sprachangabe und jeweils bis zu 180 Zeichen aus den Nachbarabschnitten gesendet. Bilddaten gehen nur bei der Textbearbeitung einer Abbildung mit. Die Sprachsynthese läuft auf dem Mac. [OpenAI-Bildeingaben](https://developers.openai.com/api/docs/guides/images-vision?api-mode=responses) · [Anthropic-Bildeingaben](https://platform.claude.com/docs/en/build-with-claude/vision)

## Stimme auf Apple Silicon

| Profil | Qwen3-TTS-Modell | Einstellungen |
| --- | --- | --- |
| Sprecherstimme | 1.7B CustomVoice, 8 Bit | Neun Stimmen und freie Vorgaben für Tempo, Ton oder Ausdruck |
| Sprecherstimme (BF16) | 1.7B CustomVoice, BF16 | Dieselben neun Stimmen und Regiehinweise mit höherer Gewichtspräzision |
| Sprecherstimme kompakt | 0.6B CustomVoice, 8 Bit | Neun Stimmen bei geringerem Speicherbedarf |
| Stimme entwerfen | 1.7B VoiceDesign und 1.7B Base, jeweils 8 Bit | Freie Stimmbeschreibung. Eine einmal erzeugte Referenz gibt den Kapiteln denselben Stimmcharakter. |
| Referenzstimme | 1.7B Base, 8 Bit | Audiodatei von ca. 3–30 Sekunden und ihr Wortlaut |

Die App unterstützt die zehn Sprachen von Qwen3-TTS einschließlich Deutsch. Temperatur, Top‑P, Top‑K und Wiederholungsstrafe stehen unter **Erweiterte Einstellungen**. Dort kannst du auch einen vorhandenen Qwen3-TTS-MLX-Modellordner für das gewählte Profil auswählen. [Qwen3-TTS-Modellkarte](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice)

Die kompakte Variante umfasst rund 2 GB. Die 1.7B-Modelle in 8 Bit umfassen jeweils rund 3 GB. Die App lädt die BF16-Variante beim ersten Einsatz automatisch herunter. Sie umfasst rund 4,5 GB. Beim Stimmentwurf lädt die App zusätzlich das Base-Modell, falls es noch fehlt.

## M4B in Apple Bücher

Die M4B enthält Mono-AAC mit 24 kHz (Vorgabe 48 kbit/s), eine QuickTime-Kapitelspur, den Audiobook-Medientyp und das eingebettete Cover. Sie speichert Titel, Autor, Sprecher, Genre, Jahr, Reihe, Band, Verlag, Beschreibung und Sprache. Welche Metadaten sichtbar sind, entscheidet der Player. Kapitelsprung, Wiedergabegeschwindigkeit und Ruhezustandstimer werden in Bücher gesteuert. [Apple-Anleitung zur Wiedergabe](https://support.apple.com/en-ae/guide/books/ibks9a460640/mac)

## Lokaler MCP-Server

Ein MCP-Client startet Buchstimme mit `--mcp` über `stdio`. Der Server läuft ohne App-Fenster und unterstützt MCP `2026-07-28` sowie den `initialize`-Handshake aus `2025-11-25`. [MCP-Spezifikation](https://modelcontextprotocol.io/specification/2026-07-28) · [stdio-Transport](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio)

Für Clients mit einer `mcpServers`-Konfiguration sieht der Eintrag so aus. Wenn du Buchstimme aus dem Quellcode baust, verwende den absoluten Pfad zu `build/Build/Products/Release/Buchstimme.app/Contents/MacOS/Buchstimme`.

```json
{
  "mcpServers": {
    "buchstimme": {
      "command": "/Applications/Buchstimme.app/Contents/MacOS/Buchstimme",
      "args": ["--mcp"]
    }
  }
}
```

| Werkzeug | Zweck |
| --- | --- |
| `inspect_book` | Liest Metadaten, Kapitelüberschriften und Importhinweise aus der Datei unter `sourcePath`. |
| `start_audiobook_export` | Startet einen M4B-Export von `sourcePath` nach `outputPath` und liefert eine `jobId`. |
| `get_audiobook_export` | Meldet Status und Fortschritt zur `jobId`. Nach Abschluss enthält die Antwort auch Ausgabepfad, Dauer und Kapitelzahl. |
| `cancel_audiobook_export` | Bricht den Export zur `jobId` ab. |

Beide Werkzeuge akzeptieren PDF, EPUB, Markdown (`.md`, `.markdown`) und Word (`.docx`). Markdown-Überschriften und Word-Überschriftenstile geben die Kapitelstruktur vor.

Ein- und Ausgabepfade sind absolute lokale Dateipfade. Der Ausgabeordner muss bereits existieren. Bestehende Ausgabedateien sind vor Überschreiben geschützt. Beim Export lassen sich `voiceModel` (`custom`, `customBF16`, `compact`, `design`), `speaker`, `language`, `instruction`, `voiceDesign` und `bitrate` (`32000`, `48000`, `64000` in Bit/s) angeben. Buchstimme verwendet ihre gespeicherten Standardwerte, soweit sie zum gewählten Profil passen. Das Sprachmodell wird bei Bedarf heruntergeladen und die Sprachsynthese läuft lokal.

Pro Serverprozess läuft jeweils ein Export. Halte den MCP-Client bis zum Abschluss verbunden und frage den Status über die `jobId` ab. Ein Auftrag endet mit `succeeded`, `failed` oder `cancelled`. Der Server hält die letzten 20 Aufträge für die Laufzeit des Prozesses. Fertige M4B-Dateien bleiben am angegebenen Zielpfad verfügbar.

## Aus dem Quellcode bauen

Voraussetzungen sind ein Mac mit Apple Silicon, macOS 15 oder neuer und Xcode mit Swift 6.3 oder neuer. Xcode benötigt zum Bauen von MLX die Metal Toolchain. Wenn sie auf dem Mac fehlt, lädt `xcodebuild -downloadComponent MetalToolchain` sie nach.

```sh
xcodebuild -project Buchstimme.xcodeproj -scheme Buchstimme \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build build
open build/Build/Products/Release/Buchstimme.app
```

Das Xcode-Schema enthält Tests für EPUB-Kapitel, PDF-Texterkennung und den M4B-Export über AVFoundation. Der zusätzliche Sprachtest läuft bei gesetzter Testumgebungsvariable `BUCHSTIMME_TEST_MODELS` mit den angegebenen Profilen, zum Beispiel `custom,design,clone`.
