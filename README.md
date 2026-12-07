<img src="Buchstimme/Assets.xcassets/AppIcon.appiconset/Icon-128.png" width="72" height="72" alt="Buchstimme">

# Buchstimme

Native macOS-App für lokale Hörbücher aus EPUB und PDF. Buchstimme verwendet SwiftUI, PDFKit und Vision für Import und Bearbeitung, Qwen3-TTS mit Swift und MLX für die Stimme und Apples AAC-Encoder für den M4B-Export.

## Verwenden

1. Wähle **Aus Apple Bücher …**, suche nach Titel oder Autor und klicke auf **Importieren**. Bestätige den Ordnerzugriff, falls macOS danach fragt. In der Auswahl erscheinen lokal verfügbare EPUBs und PDFs, deren Dateien Buchstimme lesen kann. Lade einen nur in iCloud verfügbaren Titel zuerst in Apple Bücher. Einzelne Dateien kannst du auch über **Buch öffnen** oder per Drag-and-drop importieren. [Apples Hinweise zum Ordnerzugriff](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappdatausagedescription)
2. Prüfe die Kapitel links und korrigiere den Sprechtext im Editor. EPUB-Inhaltsverzeichnisse und PDF-Lesezeichen werden übernommen. Buchstimme nutzt bei gescannten PDF-Seiten lokale Texterkennung. Unter **Buch** bearbeitest du Cover, Titel, Autor, Sprecher und weitere Metadaten.
3. Wähle unter **Stimme** ein Profil, eine Sprache und die gewünschten Einstellungen. **Hörprobe** liest den Anfang des ausgewählten Kapitels vor. Beim ersten Einsatz lädt die App die Gewichte des jeweiligen Modells von Hugging Face. Hörproben und die Sprachausgabe werden auf diesem Mac erzeugt.
4. Wähle **Exportieren → Zu Apple Bücher exportieren** (⌥⇧⌘E). Buchstimme erzeugt das Hörbuch im Exportordner und übergibt es direkt an Apple Bücher. **Als M4B-Datei sichern …** (⇧⌘E) fragt nach dem Speicherort. Nach dem Export zeigt Buchstimme Dauer und Dateigröße und bietet **Zu Apple Bücher hinzufügen** an. Alternativ importierst du die Datei in Bücher über **Ablage → Importieren**. [Apple-Anleitung zum Import in Bücher](https://support.apple.com/en-me/guide/books/ibkseed72068/mac)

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

Im Bereich **Stimme → Lesefassung** bleibt **Originalgetreu** die Vorgabe. Wähle **Fürs Hören aufbereiten** und öffne **Hörfassung …**, um Vorschläge für einen Abschnitt oder für das gewählte Kapitel zu erstellen. Das lokale Textmodell ist Qwen3‑4B‑Instruct in 4 Bit. Beim ersten Einsatz lädt die App rund 2,3 GB. [MLX-Modell](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit)

Im Vergleich sind Ergänzungen hervorgehoben und entfernte Wörter durchgestrichen. Beide Fassungen haben eine Hörprobe mit deiner aktuellen Stimme. **Vorschlag übernehmen** aktiviert die Fassung für den Export im Modus **Fürs Hören aufbereiten**. Mit **Original verwenden** kannst du für den Abschnitt zurückwechseln. Die Kapitelmarken bleiben erhalten. Werden alle Abschnitte eines Kapitels ausgelassen, wird dessen Titel gesprochen. Separate Regiehinweise nutzt das Profil **Sprecherstimme** mit Qwen3‑TTS 1.7B CustomVoice.

Unter **Ganzes Buch … → Automatisch aufbereiten und übernehmen** verarbeitet Buchstimme alle fürs Hörbuch ausgewählten Kapitel und übernimmt gültige Vorschläge direkt. **Vorschläge erstellen** bereitet das ganze Buch zur Durchsicht vor. Ein unterbrochener Lauf lässt sich mit denselben Einstellungen fortsetzen.

Unter **Regiehinweise** wählst du **Aus**, **Bei Bedarf** oder **Für jeden Abschnitt**. Schalte **Sprechtext bearbeiten** aus, wenn das Modell nur Hinweise für den Vortrag liefern soll. Der Export verwendet dann den Originalwortlaut.

Für die optionale Cloud-Aufbereitung wählst du **OpenAI** oder **Anthropic** und hinterlegst unter **API-Einstellungen …** (Einstellungen → Textaufbereitung) einen Schlüssel. Die App legt ihn im macOS-Schlüsselbund ab. Beim Anfordern eines Vorschlags erhält der ausgewählte Dienst den zu bearbeitenden Abschnitt und seinen Kapiteltitel. Den Modellnamen kannst du in den Einstellungen ändern. [OpenAI Structured Outputs](https://developers.openai.com/api/docs/guides/structured-outputs) · [Anthropic Structured Outputs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)

## Stimme auf Apple Silicon

| Profil | Qwen3-TTS-Modell | Einstellungen |
| --- | --- | --- |
| Sprecherstimme | 1.7B CustomVoice, 8 Bit | Neun Stimmen und freie Vorgaben für Tempo, Ton oder Ausdruck |
| Sprecherstimme kompakt | 0.6B CustomVoice, 8 Bit | Neun Stimmen bei geringerem Speicherbedarf |
| Stimme entwerfen | 1.7B VoiceDesign und 1.7B Base, jeweils 8 Bit | Freie Stimmbeschreibung. Eine einmal erzeugte Referenz gibt den Kapiteln denselben Stimmcharakter. |
| Referenzstimme | 1.7B Base, 8 Bit | Audiodatei von ca. 3–30 Sekunden und ihr Wortlaut |

Die App unterstützt die zehn Sprachen von Qwen3-TTS einschließlich Deutsch. Temperatur, Top‑P, Top‑K und Wiederholungsstrafe stehen unter **Erweiterte Einstellungen**. Dort kannst du auch einen vorhandenen Qwen3-TTS-MLX-Modellordner für das gewählte Profil auswählen. [Qwen3-TTS-Modellkarte](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice)

Die kompakte Variante umfasst rund 2 GB. Jedes 1.7B-Modell umfasst rund 3 GB. Beim Stimmentwurf lädt die App zusätzlich das Base-Modell, falls es noch fehlt.

## M4B in Apple Bücher

Die M4B enthält Mono-AAC mit 24 kHz (Vorgabe 48 kbit/s), eine QuickTime-Kapitelspur, den Audiobook-Medientyp und das eingebettete Cover. Sie speichert Titel, Autor, Sprecher, Genre, Jahr, Reihe, Band, Verlag, Beschreibung und Sprache. Welche Metadaten sichtbar sind, entscheidet der Player. Kapitelsprung, Wiedergabegeschwindigkeit und Ruhezustandstimer werden in Bücher gesteuert. [Apple-Anleitung zur Wiedergabe](https://support.apple.com/en-ae/guide/books/ibks9a460640/mac)

## Aus dem Quellcode bauen

Voraussetzungen sind ein Mac mit Apple Silicon, macOS 15 oder neuer und Xcode mit Swift 6.3 oder neuer. Xcode benötigt zum Bauen von MLX die Metal Toolchain. Wenn sie auf dem Mac fehlt, lädt `xcodebuild -downloadComponent MetalToolchain` sie nach.

```sh
xcodebuild -project Buchstimme.xcodeproj -scheme Buchstimme \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build build
open build/Build/Products/Release/Buchstimme.app
```

Das Xcode-Schema enthält Tests für EPUB-Kapitel, PDF-Texterkennung und den M4B-Export über AVFoundation. Der zusätzliche Sprachtest läuft bei gesetzter Testumgebungsvariable `BUCHSTIMME_TEST_MODELS` mit den angegebenen Profilen, zum Beispiel `custom,design,clone`.
