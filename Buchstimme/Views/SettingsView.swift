import AppKit
import HuggingFace
import SwiftUI

enum SettingsTab: String {
    case general, voice, export, preparation, storage, shortcuts
}

struct SettingsView: View {
    @Environment(\.appLanguage) private var appLanguage
    @Bindable var model: EditorModel
    @AppStorage(AppPreferences.Key.settingsTab) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label(appLanguage.text("Allgemein"), systemImage: "gearshape") }
                .tag(SettingsTab.general)
            VoiceDefaultsSettings()
                .tabItem { Label(appLanguage.text("Stimme"), systemImage: "waveform") }
                .tag(SettingsTab.voice)
            ExportPreferences(model: model)
                .tabItem { Label(appLanguage.text("Export"), systemImage: "square.and.arrow.up") }
                .tag(SettingsTab.export)
            PreparationSettingsView()
                .tabItem { Label(appLanguage.text("Textaufbereitung"), systemImage: "text.badge.checkmark") }
                .tag(SettingsTab.preparation)
            StorageSettings(model: model)
                .tabItem { Label(appLanguage.text("Speicher"), systemImage: "internaldrive") }
                .tag(SettingsTab.storage)
            ShortcutSettings()
                .tabItem { Label(appLanguage.text("Tastenkürzel"), systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
        }
        .frame(width: 580)
        .scenePadding(.vertical)
    }
}

private struct GeneralSettings: View {
    @Environment(\.appLanguage) private var appLanguage
    @AppStorage(AppPreferences.Key.appLanguage) private var language = AppLanguage.german
    @AppStorage(AppPreferences.Key.restoreLastProject) private var restore = AppPreferences.restoreLastProjectByDefault
    @AppStorage(AppPreferences.Key.notifyWhenDone) private var notify = true

    var body: some View {
        Form {
            Section {
                Picker(appLanguage.text("App-Sprache"), selection: $language) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.name).tag(option)
                    }
                }
            }
            Section {
                Toggle(appLanguage.text("Beim Start das zuletzt bearbeitete Buch öffnen"), isOn: $restore)
                Toggle(appLanguage.text("Mitteilung senden, wenn ein Hörbuch fertig ist"), isOn: $notify)
                Text(appLanguage.text("Die Mitteilung erscheint nur, wenn Buchstimme gerade im Hintergrund ist. Lange Exporte verhindern den Ruhezustand des Macs."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct VoiceDefaultsSettings: View {
    @Environment(\.appLanguage) private var appLanguage
    @AppStorage(AppPreferences.Key.voiceDefaults) private var voiceData: Data?
    @AppStorage(AppPreferences.Key.outputDefaults) private var outputData: Data?

    private var voice: Binding<VoiceSettings> {
        Binding(get: { voiceData.flatMap { try? JSONDecoder().decode(VoiceSettings.self, from: $0) } ?? VoiceSettings() },
                set: { AppPreferences.voiceDefaults = $0 })
    }

    private var output: Binding<ExportSettings> {
        Binding(get: { outputData.flatMap { try? JSONDecoder().decode(ExportSettings.self, from: $0) } ?? ExportSettings() },
                set: { AppPreferences.outputDefaults = $0 })
    }

    var body: some View {
        Form {
            Section {
                Picker(appLanguage.text("Profil"), selection: voice.model) {
                    ForEach(VoiceModel.allCases) { model in Text(model.label(in: appLanguage)).tag(model) }
                }
                if voice.wrappedValue.model.isPreset {
                    Picker(appLanguage.text("Stimme"), selection: voice.speaker) {
                        ForEach(VoiceSettings.speakers, id: \.self) { speaker in
                            Text(speaker.replacingOccurrences(of: "_", with: " ")).tag(speaker)
                        }
                    }
                }
                if voice.wrappedValue.model.usesSectionDirection {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(appLanguage.text("Sprechstil"))
                        TextField(appLanguage.text("Sprechstil"), text: voice.instruction, axis: .vertical)
                            .labelsHidden()
                            .lineLimit(2...5)
                    }
                }
                if voice.wrappedValue.model == .design {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(appLanguage.text("Stimmbeschreibung"))
                        TextField(appLanguage.text("Stimmbeschreibung"), text: voice.design, axis: .vertical)
                            .labelsHidden()
                            .lineLimit(2...5)
                    }
                }
                if voice.wrappedValue.model == .clone {
                    Text(appLanguage.text("Die letzte Stimmprobe und ihr Wortlaut stehen auch für neue Bücher bereit."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(appLanguage.text("Für neu geöffnete Bücher"))
            } footer: {
                Text(appLanguage.text("Neue Bücher übernehmen deine zuletzt gewählte Stimme. Mit „%@“ im Sprachmenü erkennt Buchstimme die Sprache für jedes Buch neu.",
                                      VoiceLanguage.auto.label(in: appLanguage)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(appLanguage.text("Pausen")) {
                SliderRow(label: appLanguage.text("Zwischen Kapiteln"), value: output.chapterPause, range: 0...3, step: 0.05)
                SliderRow(label: appLanguage.text("Zwischen Abschnitten"), value: output.segmentPause, range: 0...1, step: 0.01)
            }
            Section {
                HStack {
                    Spacer()
                    Button(appLanguage.text("Standard wiederherstellen")) {
                        LastEditorSettings(defaults: .standard, projects: AppPreferences.projectsDirectory).resetVoiceAndPauses()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ExportPreferences: View {
    @Environment(\.appLanguage) private var appLanguage
    @Bindable var model: EditorModel
    @AppStorage(AppPreferences.Key.addToBooks) private var addToBooks = false
    @AppStorage(AppPreferences.Key.bitrate) private var bitrate = 48_000
    @AppStorage(AppPreferences.Key.exportFolder) private var folderPath = ""

    private var folder: URL { AppPreferences.exportFolder }

    var body: some View {
        Form {
            Section {
                LabeledContent(appLanguage.text("Exportordner")) {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: FileManager.default.fileExists(atPath: folder.path)
                                                                ? folder.path : URL.musicDirectory.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(folder.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(folder.path(percentEncoded: false))
                        Button(appLanguage.text("Ändern …"), action: chooseFolder)
                    }
                }
                HStack {
                    Spacer()
                    if !folderPath.isEmpty {
                        Button(appLanguage.text("Standard verwenden")) { AppPreferences.resetExportFolder(); folderPath = "" }
                    }
                    Button(appLanguage.text("Im Finder zeigen")) {
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    }
                }
            } footer: {
                Text(appLanguage.text("Hier landen Exporte „Zu Apple Bücher“. Der Sichern-Dialog startet ebenfalls in diesem Ordner."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(appLanguage.text("Apple Bücher")) {
                Toggle(appLanguage.text("Gesicherte M4B-Dateien automatisch zu Apple Bücher hinzufügen"), isOn: $addToBooks)
                    .disabled(!model.hasBooksApp)
                Text(appLanguage.text(model.hasBooksApp
                     ? "Apple Bücher übernimmt das Hörbuch samt Cover, Kapiteln und Metadaten in die Mediathek. Ein erneuter Export desselben Buchs kann dort als zweiter Titel erscheinen."
                     : "Apple Bücher wurde auf diesem Mac nicht gefunden."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(appLanguage.text("Audio")) {
                Picker(appLanguage.text("Bitrate"), selection: $bitrate) {
                    ForEach(AppPreferences.bitrates, id: \.self) { rate in
                        Text(appLanguage.text("%lld kbit/s", rate / 1_000)).tag(rate)
                    }
                }
                LabeledContent(appLanguage.text("Dateigröße"), value: appLanguage.text("ca. %@ pro Stunde",
                    Formatting.bytes(Int64(bitrate) * 3_600 / 8, language: appLanguage)))
                Text(appLanguage.text("AAC Mono mit 24 kHz. Für Sprache genügen 48 kbit/s."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = appLanguage.text("Ordner verwenden")
        if panel.runModal() == .OK, let url = panel.url {
            AppPreferences.exportFolder = url
            folderPath = url.path
        }
    }
}

private struct StorageSettings: View {
    @Environment(\.appLanguage) private var appLanguage
    private struct ModelEntry: Identifiable {
        let repo: String
        let profile: VoiceModel?
        let size: Int64
        var id: String { repo }
        nonisolated var folder: URL { StorageSettings.modelFolder(repo) }

        func label(in language: AppLanguage) -> String {
            if let profile { return "\(profile.label(in: language)) · \(profile.variant)" }
            return "\(language.text("Textaufbereitung")) · Qwen3‑4B"
        }
    }

    private struct ProjectEntry: Identifiable {
        let id: UUID
        let title: String
        let size: Int64
        let audio: Int64
    }

    @Bindable var model: EditorModel
    @State private var models: [ModelEntry] = []
    @State private var projects: [ProjectEntry] = []
    @State private var loading = true
    @State private var removeModel: ModelEntry?
    @State private var removeProject: ProjectEntry?
    @State private var refresh = 0

    nonisolated static let projectsFolder = URL.applicationSupportDirectory.appendingPathComponent("Buchstimme/Projekte", isDirectory: true)

    nonisolated static func modelFolder(_ repo: String) -> URL {
        HubCache.default.cacheDirectory.appendingPathComponent("models--" + repo.replacingOccurrences(of: "/", with: "--"),
                                                                isDirectory: true)
    }

    var body: some View {
        Form {
            Section {
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if models.isEmpty {
                    Text(appLanguage.text("Noch keine Modelle geladen.")).foregroundStyle(.secondary)
                } else {
                    ForEach(models) { entry in
                        LabeledContent {
                            HStack {
                                Text(Formatting.bytes(entry.size, language: appLanguage)).monospacedDigit().foregroundStyle(.secondary)
                                Button(appLanguage.text("Löschen …")) { removeModel = entry }
                                    .disabled(model.isBusy)
                            }
                        } label: {
                            Text(entry.label(in: appLanguage))
                            Text(entry.repo).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(appLanguage.text("Sprachmodelle"))
            } footer: {
                Text(appLanguage.text("Gelöschte Modelle lädt Buchstimme bei der nächsten Verwendung erneut. Der Hugging-Face-Zwischenspeicher wird auch von anderen Programmen genutzt."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if !loading && projects.isEmpty {
                    Text(appLanguage.text("Keine gespeicherten Projekte.")).foregroundStyle(.secondary)
                }
                ForEach(projects) { entry in
                    LabeledContent {
                        HStack {
                            Text(Formatting.bytes(entry.size, language: appLanguage)).monospacedDigit().foregroundStyle(.secondary)
                            Menu {
                                Button(appLanguage.text("Gesprochene Abschnitte löschen")) { clearAudio(entry) }
                                    .disabled(entry.audio == 0)
                                Divider()
                                Button(appLanguage.text("Projekt löschen …"), role: .destructive) { removeProject = entry }
                                    .disabled(entry.id == model.draft?.id)
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .disabled(model.isBusy)
                        }
                    } label: {
                        Text(entry.title).lineLimit(1)
                        if entry.audio > 0 {
                            Text(appLanguage.text("davon %@ gesprochene Abschnitte", Formatting.bytes(entry.audio, language: appLanguage)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(appLanguage.text("Projekte"))
            } footer: {
                HStack {
                    Text(appLanguage.text("Gesprochene Abschnitte machen einen erneuten Export schneller."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(appLanguage.text("Im Finder zeigen")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Self.projectsFolder])
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 470)
        .task(id: refresh) { await load() }
        .confirmationDialog(appLanguage.text("Modell löschen?"), isPresented: Binding(
            get: { removeModel != nil }, set: { if !$0 { removeModel = nil } }
        ), presenting: removeModel) { entry in
            Button(appLanguage.text("%@ löschen", Formatting.bytes(entry.size, language: appLanguage)), role: .destructive) {
                try? FileManager.default.removeItem(at: entry.folder)
                refresh += 1
            }
        } message: { entry in
            Text(appLanguage.text("„%@“ wird aus dem Zwischenspeicher entfernt.", entry.label(in: appLanguage)))
        }
        .confirmationDialog(appLanguage.text("Projekt löschen?"), isPresented: Binding(
            get: { removeProject != nil }, set: { if !$0 { removeProject = nil } }
        ), presenting: removeProject) { entry in
            Button(appLanguage.text("Projekt löschen"), role: .destructive) {
                model.deleteProject(entry.id)
                refresh += 1
            }
        } message: { entry in
            Text(appLanguage.text("„%@“ mit Textänderungen, Hörfassung und gesprochenen Abschnitten wird gelöscht. Exportierte Hörbücher bleiben erhalten.", entry.title))
        }
    }

    private func load() async {
        loading = true
        let known: [(String, VoiceModel?)] = VoiceModel.allCases.map { ($0.repo, $0) }
            + [(PreparationProvider.local.defaultModel, nil)]
        let recents = model.recents
        let result = await Task.detached(priority: .utility) { () -> ([ModelEntry], [ProjectEntry]) in
            let models = known.compactMap { repo, profile -> ModelEntry? in
                let size = Self.size(of: Self.modelFolder(repo))
                return size > 0 ? ModelEntry(repo: repo, profile: profile, size: size) : nil
            }
            let projects = recents.compactMap { recent -> ProjectEntry? in
                let folder = Self.projectsFolder.appendingPathComponent(recent.id.uuidString, isDirectory: true)
                guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
                return ProjectEntry(id: recent.id, title: recent.title, size: Self.size(of: folder),
                                    audio: Self.size(of: folder.appendingPathComponent("Audio", isDirectory: true)))
            }
            return (models, projects)
        }.value
        models = result.0
        projects = result.1
        loading = false
    }

    private func clearAudio(_ entry: ProjectEntry) {
        let folder = Self.projectsFolder.appendingPathComponent(entry.id.uuidString).appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        refresh += 1
    }

    nonisolated private static func size(of folder: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}

private struct ShortcutSettings: View {
    @Environment(\.appLanguage) private var appLanguage
    private let groups: [(String, [(String, String)])] = [
        ("Ablage", [
            ("Buch öffnen …", "⌘O"),
            ("Aus Apple Bücher importieren …", "⇧⌘O"),
            ("Als M4B-Datei sichern …", "⇧⌘E"),
            ("Zu Apple Bücher exportieren", "⌥⇧⌘E"),
            ("Einstellungen …", "⌘,")
        ]),
        ("Kapitel", [
            ("Vorheriges / nächstes Kapitel", "⌥⌘↑ / ⌥⌘↓"),
            ("Kapitel nach oben / unten", "⌥⇧⌘↑ / ⌥⇧⌘↓"),
            ("Ins Hörbuch aufnehmen oder ausschließen", "⇧⌘I"),
            ("Neues Kapitel", "⇧⌘N"),
            ("Kapitel entfernen …", "⌫ in der Kapitelliste"),
            ("Text bearbeiten", "↩ in der Kapitelliste")
        ]),
        ("Hörbuch", [
            ("Hörprobe starten oder stoppen", "⌘R · Leertaste in der Liste"),
            ("Hörfassung prüfen …", "⌥⌘R"),
            ("Laufenden Vorgang unterbrechen", "⌘."),
        ]),
        ("Darstellung", [
            ("Seitenleiste ein- oder ausblenden", "⌃⌘S"),
            ("Inspektor ein- oder ausblenden", "⌥⌘I"),
            ("Stimme / Buch / Export", "⌘1 / ⌘2 / ⌘3")
        ])
    ]

    var body: some View {
        Form {
            ForEach(groups, id: \.0) { group in
                Section(appLanguage.text(group.0)) {
                    ForEach(group.1, id: \.0) { item in
                        LabeledContent(appLanguage.text(item.0)) {
                            Text(appLanguage.text(item.1))
                                .font(.body.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 470)
    }
}

private struct SliderRow: View {
    @Environment(\.appLanguage) private var appLanguage
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        LabeledContent(label) {
            HStack {
                Slider(value: $value, in: range, step: step)
                    .frame(width: 180)
                    .accessibilityLabel(label)
                Text(appLanguage.text("%@ s", Formatting.decimal(value, language: appLanguage)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }
}
