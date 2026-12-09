# Buchstimme bedienen

## Buch importieren

Unter **Letzte Projekte** öffnest du in der Startansicht ein vorhandenes Projekt. Mit **Startansicht** in der Symbolleiste oder **Projekt schließen** speicherst und schließt du das aktuelle Projekt. Über **Einstellungen** kannst du unter **Allgemein** wählen, ob Buchstimme beim Start das zuletzt bearbeitete Buch direkt öffnet.

Öffne eine EPUB-, PDF-, Markdown- oder DOCX-Datei mit **Datei öffnen …** (⌘O) oder ziehe sie ins Fenster. Über **Aus Apple Bücher …** (⇧⌘O) kannst du die Mediathek nach Titel oder Autor durchsuchen. Lade einen iCloud-Titel zuerst in Apple Bücher herunter und bestätige bei Bedarf den Ordnerzugriff. Buchstimme zeigt die lokal lesbaren EPUBs und PDFs an.

Die Kapitelliste übernimmt EPUB-Inhaltsverzeichnisse, PDF-Lesezeichen sowie Überschriften aus Markdown und Word. Bei Scans und PDF-Seiten mit wenig Text ergänzt die lokale Texterkennung fehlende Zeilen. Prüfe den Sprechtext im Editor. In der Kapitelliste kannst du die Reihenfolge ändern und Kapitel vom Hörbuch ausschließen. Im Inspektor unter **Buch** bearbeitest du Cover und Metadaten.

## Stimme und Hörprobe

Wähle im Inspektor unter **Stimme** ein Profil und eine Sprache. Markiere eine Passage im Sprechtext und wähle **Markierung probehören** (⌘R). Ohne Markierung hörst du den Kapitelanfang. Buchstimme lädt das gewählte Qwen3-TTS-Modell beim ersten Einsatz von Hugging Face. Hörproben und Hörbuch entstehen auf dem Mac.

| Profil | Modell | Wann es passt |
| --- | --- | --- |
| Sprecherstimme | 1.7B CustomVoice, 8 Bit | Wähle aus neun Stimmen und gib Tempo, Ton oder Ausdruck vor. |
| Sprecherstimme (BF16) | 1.7B CustomVoice, BF16 | Dieselben Stimmen und Regieoptionen mit höherer Gewichtspräzision. |
| Sprecherstimme kompakt | 0.6B CustomVoice, 8 Bit | Neun vorgegebene Stimmen bei geringerem Speicherbedarf. |
| Stimme entwerfen | 1.7B VoiceDesign und 1.7B Base, je 8 Bit | Beschreibe die gewünschte Stimme. Eine erzeugte Stimmprobe dient allen Kapiteln als Referenz. |
| Referenzstimme | 1.7B Base, 8 Bit | Wähle eine 3–30 Sekunden lange Aufnahme und gib ihren Wortlaut ein. |

Für das kompakte Modell fallen rund 2 GB Download an, für die 1.7B-Modelle in 8 Bit jeweils rund 3 GB und für BF16 rund 4,5 GB. Unter **Erweiterte Einstellungen** kannst du einen vorhandenen MLX-Modellordner auswählen sowie Temperatur, Top‑P, Top‑K und Wiederholungsstrafe verändern.

Neue Bücher übernehmen die zuletzt gewählte Stimme. Bei **Automatisch** erkennt Buchstimme die Sprache für jedes Buch neu. Bereits gespeicherte Projekte behalten ihre Einstellungen. Eine Übersicht der neun Sprecherstimmen und zehn unterstützten Sprachen einschließlich Deutsch bietet die [Modellkarte zu Qwen3-TTS](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice).

## Hörfassung vorbereiten

Über der Kapitelliste öffnet das Pfeilmenü von **Aufbereiten und einsprechen …** die Optionen für den Lauf. Mit **Sprechtext bearbeiten** kann das Modell den Wortlaut fürs Hören anpassen. Unter **Regiehinweise** wählst du **Aus**, **Bei Bedarf** oder **Für jeden Abschnitt**. Die Profile **Sprecherstimme** und **Sprecherstimme (BF16)** setzen solche Hinweise um. Für den Originalwortlaut mit Regie schaltest du die Textbearbeitung aus.

| Anbieter | Ablauf und Daten |
| --- | --- |
| MLX auf diesem Mac | Buchstimme lädt beim ersten Einsatz Qwen3‑4B‑Instruct (4 Bit, rund 2,3 GB). Sie bereitet den Text lokal auf und gibt den Modellspeicher vor dem Einsprechen frei. Für Abbildungen nutzt sie die Beschriftung. [Modellkarte für MLX](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit) |
| OpenAI oder Anthropic | Pro Anfrage erhält der gewählte Anbieter den Abschnitt, Kapiteltitel, Sprachangabe und bis zu 180 Zeichen aus jedem Nachbarabschnitt. Bei aktivierter Textbearbeitung einer Abbildung gehen auch deren verfügbare Bilddaten mit. Während der Mac ein fertiges Kapitel einspricht, kann der Anbieter das nächste vorbereiten. |

Den API-Schlüssel für einen Cloud-Anbieter hinterlegst du unter **API-Einstellungen …** im macOS-Schlüsselbund. Wähle für Bildbeschreibungen ein Modell, das Bilder und strukturierte Antworten unterstützt.

### Vorschläge prüfen

Mit **Nur Buch aufbereiten** bereitest du alle eingeschlossenen Kapitel vor. Öffne anschließend **Hörfassung prüfen …** (⌥⌘R), um Original und Vorschlag zu vergleichen und probezuhören. Mit **Vorschlag übernehmen** oder **Original verwenden** bestimmst du, was gesprochen wird. Der Export berücksichtigt diese Wahl für denselben Abschnitt und dieselben Einstellungen.

Bei erkannten Überschriftswiederholungen zeigt der Vergleich die ausgelassenen Wörter durchgestrichen. Folgt auf „Kapitel IV“ die Überschrift „Kapitel IV – Am See“, kann in der Hörfassung „Am See“ genügen. Besteht ein ganzes Kapitel aus übernommenen Auslassungen, entfällt auch seine Kapitelmarke. Nach Textverschiebungen bleiben erkannte Zuordnungen erhalten. Bei identischem Wortlaut an mehreren Stellen kannst du eine frühere Hörfassung dem richtigen Abschnitt zuordnen.

Für Bildbeschreibungen verarbeitet Buchstimme eingebettete Grafiken in EPUB und Word, lokale Markdown-Bilder und erkennbare PDF-Abbildungen. Im Prüfdialog siehst du das Bild über dem Textvergleich. Bei fehlenden Bilddaten oder unklarer Antwort verwendet die App die Beschriftung oder eine kurze Bezeichnung. Öffne bei älteren Projekten ohne gespeicherte Bilder die Quelldatei als neues Projekt. Prüfe bei komplexen PDF-Layouts und Scans, ob eine manuelle Ergänzung nötig ist.

## M4B exportieren

Mit **Als M4B-Datei sichern …** (⇧⌘E) wählst du den Speicherort. **Zu Apple Bücher exportieren** (⌥⇧⌘E) speichert die Datei im Exportordner (Vorgabe `~/Music/Buchstimme`) und öffnet sie in Apple Bücher. Existiert der Name im Exportordner bereits, erhält die neue Datei einen Zusatz wie `Titel (2).m4b`. Eine fehlgeschlagene Übergabe kannst du im Abschlussdialog mit **Zu Apple Bücher hinzufügen** wiederholen.

Die Fortschrittsleiste zeigt Dauer, geschätzte Restzeit und Sprechtempo. In der Kapitelliste siehst du, welches Kapitel gerade verarbeitet wird. Einen unterbrochenen Export kannst du über **Zuletzt bearbeitet** erneut starten. Buchstimme verwendet passende gespeicherte Hörfassungen und Sprachaufnahmen wieder.

Die M4B enthält Mono-AAC mit 24 kHz (Vorgabe 48 kbit/s) und eine QuickTime-Kapitelspur. Ein hinterlegtes Cover und Metadaten wie Titel, Autor, Sprecher, Genre, Jahr, Reihe, Band, Verlag, Beschreibung und Sprache werden eingebettet. In Apple Bücher kannst du zwischen Kapiteln springen und die Wiedergabegeschwindigkeit ändern.

## Einstellungen und Tastenkürzel

Die folgenden Optionen findest du unter **Buchstimme → Einstellungen …** (⌘,).

| Bereich | Einstellungen |
| --- | --- |
| Allgemein | App-Sprache wählen, letztes Projekt beim Start öffnen und nach einem Export im Hintergrund eine Mitteilung senden. |
| Stimme | Profil, Stimme, Sprechstil und Pausen für neue Bücher. Im Inspektor übernimmt **Als Standard für neue Bücher sichern** die Einstellungen des aktuellen Buchs. |
| Export | Zielordner, automatische Übergabe an Apple Bücher und AAC-Bitrate (32, 48 oder 64 kbit/s). |
| Textaufbereitung | API-Schlüssel und Modellnamen für OpenAI und Anthropic. |
| Speicher | Speicherbedarf von Modellen und Projekten anzeigen. Modelle, gesprochene Abschnitte oder ganze Projekte löschen. |
| Tastenkürzel | Alle Kurzbefehle nach Bereich. |

| Aktion im Editor | Kürzel |
| --- | --- |
| Hörprobe starten oder stoppen | ⌘R, in der Kapitelliste auch Leertaste |
| Laufenden Vorgang unterbrechen | ⌘. |
| Vorheriges oder nächstes Kapitel wählen | ⌥⌘↑ / ⌥⌘↓ |
| Kapitel verschieben | ⌥⇧⌘↑ / ⌥⇧⌘↓ |
| Kapitel ins Hörbuch aufnehmen oder ausschließen | ⇧⌘I |
| Neues Kapitel anlegen | ⇧⌘N |
| Kapitel entfernen oder seinen Text bearbeiten | ⌫ / ↩ in der Kapitelliste |
| Seitenleiste oder Inspektor ein- und ausblenden | ⌃⌘S / ⌥⌘I |
| Im Inspektor Stimme, Buch oder Export wählen | ⌘1 / ⌘2 / ⌘3 |

## Lokaler MCP-Server

Ein MCP-Client startet Buchstimme mit `--mcp` über `stdio` und kann ohne App-Fenster Bücher prüfen oder exportieren. Der Server unterstützt MCP `2026-07-28` und den `initialize`-Handshake aus `2025-11-25`. [MCP-Spezifikation](https://modelcontextprotocol.io/specification/2026-07-28) · [stdio-Transport](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio)

Liegt die App unter `/Applications`, verwende in einem Client mit `mcpServers`-Konfiguration diesen Eintrag.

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

Liegt die App im Build-Ordner, setze `command` auf den absoluten Pfad zu `build/Build/Products/Release/Buchstimme.app/Contents/MacOS/Buchstimme`.

| Werkzeug | Eingabe | Ergebnis |
| --- | --- | --- |
| `inspect_book` | `sourcePath` | Metadaten, Kapiteltitel und Importhinweise. |
| `start_audiobook_export` | `sourcePath`, `outputPath` | Startet den Export und liefert die `jobId`. |
| `get_audiobook_export` | `jobId` | Status und Fortschritt, bei Erfolg auch Ausgabepfad, Dauer und Kapitelzahl. |
| `cancel_audiobook_export` | `jobId` | Fordert den Abbruch an. Frage den endgültigen Status anschließend ab. |

`sourcePath` ist der absolute lokale Pfad einer PDF-, EPUB-, Markdown- (`.md` oder `.markdown`) oder DOCX-Datei. Für `outputPath` gibst du einen freien absoluten Dateipfad mit der Endung `.m4b` in einem bestehenden Ordner an.

Für den Export kannst du `voiceModel` (`custom`, `customBF16`, `compact` oder `design`), `language` und `bitrate` (`32000`, `48000` oder `64000` Bit/s) setzen. `speaker` wählt eine vorgegebene Stimme, `instruction` den Sprechstil für `custom` oder `customBF16` und `voiceDesign` die Beschreibung für `design`. Ohne eigene Angaben verwendet Buchstimme die passenden gespeicherten Vorgaben.

Jeder Serverprozess verarbeitet jeweils einen Export. Halte den Client bis zum Endstatus `succeeded`, `failed` oder `cancelled` verbunden. Die letzten 20 Aufträge lassen sich während der Laufzeit des Prozesses abfragen. Fertige Dateien findest du unter `outputPath`.
