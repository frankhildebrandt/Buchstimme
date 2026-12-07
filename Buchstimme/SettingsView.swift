import AppKit
import HuggingFace
import SwiftUI

enum SettingsTab: String {
    case general, voice, export, preparation, storage, shortcuts
}

struct SettingsView: View {
    @Bindable var model: EditorModel
    @AppStorage(AppPreferences.Key.settingsTab) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("Allgemein", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            VoiceDefaultsSettings()
                .tabItem { Label("Stimme", systemImage: "waveform") }
                .tag(SettingsTab.voice)
            ExportPreferences(model: model)
                .tabItem { Label("Export", systemImage: "square.and.arrow.up") }
                .tag(SettingsTab.export)
            PreparationSettingsView()
                .tabItem { Label("Textaufbereitung", systemImage: "text.badge.checkmark") }
                .tag(SettingsTab.preparation)
            StorageSettings(model: model)
                .tabItem { Label("Speicher", systemImage: "internaldrive") }
                .tag(SettingsTab.storage)
            ShortcutSettings()
                .tabItem { Label("Tastenkürzel", systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
        }
        .frame(width: 580)
        .scenePadding(.vertical)
    }
}

private struct GeneralSettings: View {
    @AppStorage(AppPreferences.Key.restoreLastProject) private var restore = true
    @AppStorage(AppPreferences.Key.notifyWhenDone) private var notify = true

    var body: some View {
        Form {
            Section {
                Toggle("Beim Start das zuletzt bearbeitete Buch öffnen", isOn: $restore)
                Toggle("Mitteilung senden, wenn ein Hörbuch fertig ist", isOn: $notify)
                Text("Die Mitteilung erscheint nur, wenn Buchstimme gerade im Hintergrund ist. Lange Exporte verhindern den Ruhezustand des Macs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct VoiceDefaultsSettings: View {
    @State private var voice = AppPreferences.voiceDefaults
    @State private var output = AppPreferences.outputDefaults

    var body: some View {
        Form {
            Section {
                Picker("Profil", selection: $voice.model) {
                    ForEach(VoiceModel.allCases) { model in Text(model.label).tag(model) }
                }
                if voice.model.isPreset {
                    Picker("Stimme", selection: $voice.speaker) {
                        ForEach(VoiceSettings.speakers, id: \.self) { speaker in
                            Text(speaker.replacingOccurrences(of: "_", with: " ")).tag(speaker)
                        }
                    }
                }
                if voice.model == .custom {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sprechstil")
                        TextField("Sprechstil", text: $voice.instruction, axis: .vertical)
                            .labelsHidden()
                            .lineLimit(2...5)
                    }
                }
                if voice.model == .design {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Stimmbeschreibung")
                        TextField("Stimmbeschreibung", text: $voice.design, axis: .vertical)
                            .labelsHidden()
                            .lineLimit(2...5)
                    }
                }
                if voice.model == .clone {
                    Text("Die Stimmprobe wählst du für jedes Buch im Inspektor.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Für neu geöffnete Bücher")
            } footer: {
                Text("Die Sprache erkennt Buchstimme bei jedem Buch neu. Im Inspektor übernimmst du die Einstellungen eines Buchs mit „Als Standard für neue Bücher sichern“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Pausen") {
                SliderRow(label: "Zwischen Kapiteln", value: $output.chapterPause, range: 0...3, step: 0.05)
                SliderRow(label: "Zwischen Abschnitten", value: $output.segmentPause, range: 0...1, step: 0.01)
            }
            Section {
                HStack {
                    Spacer()
                    Button("Standard wiederherstellen") {
                        AppPreferences.resetVoiceDefaults()
                        voice = AppPreferences.voiceDefaults
                        output = AppPreferences.outputDefaults
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: voice.model) { _, _ in AppPreferences.voiceDefaults = voice }
        .onChange(of: voice.speaker) { _, _ in AppPreferences.voiceDefaults = voice }
        .onChange(of: voice.instruction) { _, _ in AppPreferences.voiceDefaults = voice }
        .onChange(of: voice.design) { _, _ in AppPreferences.voiceDefaults = voice }
        .onChange(of: output.chapterPause) { _, _ in AppPreferences.outputDefaults = output }
        .onChange(of: output.segmentPause) { _, _ in AppPreferences.outputDefaults = output }
    }
}

private struct ExportPreferences: View {
    @Bindable var model: EditorModel
    @AppStorage(AppPreferences.Key.addToBooks) private var addToBooks = false
    @AppStorage(AppPreferences.Key.bitrate) private var bitrate = 48_000
    @AppStorage(AppPreferences.Key.exportFolder) private var folderPath = ""

    private var folder: URL { AppPreferences.exportFolder }

    var body: some View {
        Form {
            Section {
                LabeledContent("Exportordner") {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: FileManager.default.fileExists(atPath: folder.path)
                                                                ? folder.path : URL.musicDirectory.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(folder.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(folder.path(percentEncoded: false))
                        Button("Ändern …", action: chooseFolder)
                    }
                }
                HStack {
                    Spacer()
                    if !folderPath.isEmpty {
                        Button("Standard verwenden") { AppPreferences.resetExportFolder(); folderPath = "" }
                    }
                    Button("Im Finder zeigen") {
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    }
                }
            } footer: {
                Text("Hier landen Exporte „Zu Apple Bücher“. Der Sichern-Dialog startet ebenfalls in diesem Ordner.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Apple Bücher") {
                Toggle("Gesicherte M4B-Dateien automatisch zu Apple Bücher hinzufügen", isOn: $addToBooks)
                    .disabled(!model.hasBooksApp)
                Text(model.hasBooksApp
                     ? "Apple Bücher übernimmt das Hörbuch samt Cover, Kapiteln und Metadaten in die Mediathek. Ein erneuter Export desselben Buchs kann dort als zweiter Titel erscheinen."
                     : "Apple Bücher wurde auf diesem Mac nicht gefunden.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Audio") {
                Picker("Bitrate", selection: $bitrate) {
                    ForEach(AppPreferences.bitrates, id: \.self) { rate in
                        Text("\(rate / 1_000) kbit/s").tag(rate)
                    }
                }
                LabeledContent("Dateigröße", value: "ca. \(Formatting.bytes(Int64(bitrate) * 3_600 / 8)) pro Stunde")
                Text("AAC Mono mit 24 kHz. Für Sprache genügen 48 kbit/s.")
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
        panel.prompt = "Ordner verwenden"
        if panel.runModal() == .OK, let url = panel.url {
            AppPreferences.exportFolder = url
            folderPath = url.path
        }
    }
}

private struct StorageSettings: View {
    private struct ModelEntry: Identifiable {
        let repo: String
        let label: String
        let size: Int64
        var id: String { repo }
        nonisolated var folder: URL { StorageSettings.modelFolder(repo) }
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
                    Text("Noch keine Modelle geladen.").foregroundStyle(.secondary)
                } else {
                    ForEach(models) { entry in
                        LabeledContent {
                            HStack {
                                Text(Formatting.bytes(entry.size)).monospacedDigit().foregroundStyle(.secondary)
                                Button("Löschen …") { removeModel = entry }
                                    .disabled(model.isBusy)
                            }
                        } label: {
                            Text(entry.label)
                            Text(entry.repo).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Sprachmodelle")
            } footer: {
                Text("Gelöschte Modelle lädt Buchstimme bei der nächsten Verwendung erneut. Der Hugging-Face-Zwischenspeicher wird auch von anderen Programmen genutzt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if !loading && projects.isEmpty {
                    Text("Keine gespeicherten Projekte.").foregroundStyle(.secondary)
                }
                ForEach(projects) { entry in
                    LabeledContent {
                        HStack {
                            Text(Formatting.bytes(entry.size)).monospacedDigit().foregroundStyle(.secondary)
                            Menu {
                                Button("Gesprochene Abschnitte löschen") { clearAudio(entry) }
                                    .disabled(entry.audio == 0)
                                Divider()
                                Button("Projekt löschen …", role: .destructive) { removeProject = entry }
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
                            Text("davon \(Formatting.bytes(entry.audio)) gesprochene Abschnitte")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Projekte")
            } footer: {
                HStack {
                    Text("Gesprochene Abschnitte machen einen erneuten Export schneller.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([Self.projectsFolder])
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 470)
        .task(id: refresh) { await load() }
        .confirmationDialog("Modell löschen?", isPresented: Binding(
            get: { removeModel != nil }, set: { if !$0 { removeModel = nil } }
        ), presenting: removeModel) { entry in
            Button("\(Formatting.bytes(entry.size)) löschen", role: .destructive) {
                try? FileManager.default.removeItem(at: entry.folder)
                refresh += 1
            }
        } message: { entry in
            Text("„\(entry.label)“ wird aus dem Zwischenspeicher entfernt.")
        }
        .confirmationDialog("Projekt löschen?", isPresented: Binding(
            get: { removeProject != nil }, set: { if !$0 { removeProject = nil } }
        ), presenting: removeProject) { entry in
            Button("Projekt löschen", role: .destructive) {
                model.deleteProject(entry.id)
                refresh += 1
            }
        } message: { entry in
            Text("„\(entry.title)“ mit Textänderungen, Hörfassung und gesprochenen Abschnitten wird gelöscht. Exportierte Hörbücher bleiben erhalten.")
        }
    }

    private func load() async {
        loading = true
        let known: [(String, String)] = VoiceModel.allCases.map { ($0.repo, "\($0.label) · \($0.variant)") }
            + [(PreparationProvider.local.defaultModel, "Textaufbereitung · Qwen3‑4B")]
        let recents = model.recents
        let result = await Task.detached(priority: .utility) { () -> ([ModelEntry], [ProjectEntry]) in
            let models = known.compactMap { repo, label -> ModelEntry? in
                let size = Self.size(of: Self.modelFolder(repo))
                return size > 0 ? ModelEntry(repo: repo, label: label, size: size) : nil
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
                Section(group.0) {
                    ForEach(group.1, id: \.0) { item in
                        LabeledContent(item.0) {
                            Text(item.1)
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
                Text(Formatting.decimal(value) + " s")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }
}
