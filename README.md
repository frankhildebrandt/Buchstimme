<img src="Buchstimme/Resources/Assets.xcassets/AppIcon.appiconset/Icon-128.png" width="72" height="72" alt="">

# Buchstimme

Buchstimme macht aus EPUBs, PDFs, Markdown- und Word-Dateien (.docx) Hörbücher mit Kapitelmarken und Cover. Du kannst den Text bearbeiten, eine Stimme probehören und das fertige Hörbuch als M4B sichern oder zu Apple Bücher hinzufügen. Die Sprachausgabe läuft mit Qwen3-TTS auf deinem Mac.

## Bauen und starten

Du brauchst einen Mac mit Apple Silicon und macOS 15 oder neuer. Zum Bauen benötigst du Xcode mit Swift 6.3 oder neuer und die Metal Toolchain. Fehlt die Toolchain, installiere sie mit `xcodebuild -downloadComponent MetalToolchain`.

So baust und startest du die App im Projektverzeichnis.

```sh
xcodebuild -project Buchstimme.xcodeproj -scheme Buchstimme \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build build
open build/Build/Products/Release/Buchstimme.app
```

## Das erste Hörbuch

1. Lege in der Startansicht mit **Datei öffnen …** (⌘O) oder per Drag-and-drop ein neues Projekt an. Über **Aus Apple Bücher …** (⇧⌘O) kannst du ein lokal lesbares EPUB oder PDF aus deiner Mediathek wählen. Unter **Letzte Projekte** öffnest du ein vorhandenes Projekt.
2. Prüfe die Kapitelliste und korrigiere bei Bedarf den Text. Bei gescannten PDF-Seiten hilft die lokale Texterkennung. Im Inspektor unter **Buch** kannst du Titel, Autor und Cover ändern.
3. Wähle unter **Stimme** ein Profil und eine Sprache. Markiere einen Absatz und drücke **⌘R** für eine Hörprobe. Beim ersten Einsatz lädt Buchstimme das gewählte Sprachmodell von Hugging Face.
4. Wähle **Als M4B-Datei sichern …** (⇧⌘E) oder **Zu Apple Bücher exportieren** (⌥⇧⌘E). Wenn du einen Export unterbrichst, kann Buchstimme bereits gesprochene Abschnitte mit denselben Einstellungen wiederverwenden.

Für eine angepasste Hörfassung kann Buchstimme den Text vor dem Einsprechen aufbereiten. Das geht lokal mit MLX oder über OpenAI bzw. Anthropic. Bei der Cloud-Aufbereitung erhält der gewählte Anbieter Textabschnitte mit Kontext und bei der Bearbeitung von Abbildungen auch Bilddaten. [Hörfassung vorbereiten](docs/bedienung.md#hörfassung-vorbereiten)

## Dokumentation und Mitarbeit

- Das [Handbuch](docs/bedienung.md) beschreibt Stimmprofile, Exporteinstellungen und Tastenkürzel.
- Mit dem [lokalen MCP-Server](docs/bedienung.md#lokaler-mcp-server) kannst du Dokumente aus einem MCP-Client prüfen und Hörbücher exportieren.
- Wenn du einen Fehler melden oder eine Änderung beitragen möchtest, findest du den Testaufruf und Hinweise für Pull Requests in [CONTRIBUTING.md](CONTRIBUTING.md).

## Lizenz

Die projekteigenen Bestandteile von Buchstimme stehen unter der GNU Affero General Public License, Version 3 (`AGPL-3.0-only`). Für eingebundene Swift-Pakete und separat geladene Modelle gelten die jeweiligen Lizenzen der Anbieter. [Vollständiger Lizenztext](LICENSE)
