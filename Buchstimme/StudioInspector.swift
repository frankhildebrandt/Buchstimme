import SwiftUI

struct StudioInspector: View {
    @Bindable var model: EditorModel
    @Binding var draft: Draft
    @AppStorage(AppPreferences.Key.addToBooks) private var addToBooks = false
    @Environment(\.openSettings) private var openSettings
    @AppStorage(AppPreferences.Key.settingsTab) private var settingsTab = SettingsTab.general

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspektor", selection: $model.inspectorTab) {
                ForEach(InspectorTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            .help("Stimme ⌘1 · Buch ⌘2 · Export ⌘3")
            Divider()
            Form {
                switch model.inspectorTab {
                case .voice:
                    readingMode
                    voice
                    advanced
                    defaults
                case .book:
                    book
                case .export:
                    readingMode
                    exportActions
                    pauses
                }
            }
            .formStyle(.grouped)
            .disabled(model.isBusy)
        }
    }

    private var readingMode: some View {
        Section("Lesefassung") {
            Picker("Lesefassung", selection: $draft.listening.mode) {
                ForEach(ListeningMode.allCases) { mode in Text(mode.label).tag(mode) }
            }
            .labelsHidden()
            if draft.listening.mode == .adapted {
                PreparationControls(listening: $draft.listening)
                if let details = draft.listening.cloudDisclosure {
                    Text(details).font(.caption).foregroundStyle(.secondary)
                    Button("API-Einstellungen …") {
                        settingsTab = .preparation
                        openSettings()
                    }
                }
                if draft.listening.options.isEnabled {
                    Text("Beim Export werden die enthaltenen Kapitel automatisch aufbereitet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Aktiviere Sprechtext oder Regiehinweise für die automatische Aufbereitung.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Hörfassung prüfen …") { model.reviewPreparation() }
                    .disabled(!model.canReviewPreparation)
            } else {
                Text("Der Text wird so gesprochen, wie er im Editor steht.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var voice: some View {
        Section("Sprachmodell") {
            Picker("Profil", selection: Binding(
                get: { draft.voice.model },
                set: { profile in
                    guard profile != draft.voice.model else { return }
                    draft.voice.model = profile
                    draft.voice.localCheckpoint = nil
                }
            )) {
                ForEach(VoiceModel.allCases) { model in Text(model.label).tag(model) }
            }
            Text("Qwen3-TTS · \(draft.voice.model.variant.hasPrefix("0.6") ? "0,6" : "1,7") Mrd. Parameter · MLX")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Sprache", selection: $draft.voice.language) {
                ForEach(VoiceLanguage.allCases) { language in Text(language.label).tag(language) }
            }
            if draft.voice.localCheckpoint == nil {
                Group {
                    switch draft.voice.model {
                    case .design:
                        Text("Der Stimmentwurf verwendet zwei Modelle. Die App lädt sie bei der ersten Verwendung.")
                    case .customBF16:
                        Text("Beim ersten Einsatz lädt die App rund 4,5 GB.")
                    default:
                        Text("Die App lädt das Modell bei der ersten Verwendung.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        if draft.voice.model.isPreset {
            Section("Sprecherstimme") {
                Picker("Stimme", selection: $draft.voice.speaker) {
                    ForEach(VoiceSettings.speakers, id: \.self) { speaker in
                        Text(speaker.replacingOccurrences(of: "_", with: " ")).tag(speaker)
                    }
                }
            }
            if draft.voice.model.usesSectionDirection {
                Section("Sprechstil") {
                    TextField("Sprechstil", text: $draft.voice.instruction,
                              prompt: Text("z. B. ruhig, warm und deutlich"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(3...6)
                    Text("Freie Vorgabe für Tempo, Ton und Ausdruck – am besten auf Englisch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if draft.voice.model == .design {
            Section("Stimmbeschreibung") {
                TextField("Stimmbeschreibung", text: $draft.voice.design,
                          prompt: Text("Stimmklang, Alter, Akzent, Ausdruck"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(4...8)
                Text("Die App erzeugt eine Stimmprobe und verwendet dieselbe Stimme für alle Kapitel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Section("Referenzstimme") {
                Button {
                    model.chooseReference()
                } label: {
                    Label(draft.voice.reference?.name ?? "Stimmprobe wählen …", systemImage: "waveform")
                        .lineLimit(1)
                }
                TextField("Wortlaut der Aufnahme", text: $draft.voice.referenceText,
                          prompt: Text("Wortlaut der Aufnahme"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(3...7)
                Text("Eine Aufnahme von 3–30 Sekunden mit passendem Wortlaut.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if let message = draft.voice.validationMessage {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var advanced: some View {
        Section {
            DisclosureGroup("Erweiterte Einstellungen") {
                adjustment("Temperatur", value: $draft.voice.temperature, in: 0.15...1.2, step: 0.05)
                adjustment("Top‑P", value: $draft.voice.topP, in: 0.5...1, step: 0.05)
                Stepper("Top‑K \(draft.voice.topK)", value: $draft.voice.topK, in: 0...100)
                adjustment("Wiederholungsstrafe", value: $draft.voice.repetitionPenalty, in: 1...1.4, step: 0.05)

                if let url = draft.voice.localCheckpoint {
                    LabeledContent("Modellordner", value: url.lastPathComponent)
                    Button("Standardmodell verwenden") { draft.voice.localCheckpoint = nil }
                }
                Button("MLX-Modellordner wählen …") { model.chooseCheckpoint() }
                    .help("Eigenes Qwen3-TTS-Modell für das gewählte Profil verwenden")
            }
        }
    }

    private var book: some View {
        Group {
            Section("Cover") {
                HStack(spacing: 12) {
                    BookCover(data: draft.book.cover, width: 57, height: 72)
                    VStack(alignment: .leading, spacing: 7) {
                        Button("Cover wählen …") { model.chooseCover() }
                        if draft.book.cover != nil {
                            Button("Cover entfernen") { draft.book.cover = nil }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section("Metadaten") {
                TextField("Titel", text: $draft.book.metadata.title)
                TextField("Autor", text: $draft.book.metadata.author)
                TextField("Sprecher", text: $draft.book.metadata.narrator, prompt: Text(draft.voice.narratorName))
                TextField("Genre", text: $draft.book.metadata.genre)
                TextField("Reihe", text: $draft.book.metadata.series)
                TextField("Band", text: $draft.book.metadata.volume)
                TextField("Jahr", text: $draft.book.metadata.year)
                TextField("Verlag", text: $draft.book.metadata.publisher)
            }
            Section("Beschreibung") {
                TextField("Beschreibung", text: $draft.book.metadata.summary, prompt: Text("Klappentext für Apple Bücher"),
                          axis: .vertical)
                    .labelsHidden()
                    .lineLimit(3...8)
            }
            if !draft.book.importNotes.isEmpty {
                Section("Dateiimport") {
                    ForEach(draft.book.importNotes, id: \.self) { note in
                        Text(note).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var defaults: some View {
        Section {
            Button("Als Standard für neue Bücher sichern") { model.saveVoiceAsDefault() }
                .help("Profil, Stimme, Sprechstil, erweiterte Einstellungen und Pausen für künftig geöffnete Bücher übernehmen")
        }
    }

    private var exportActions: some View {
        Section("Hörbuch") {
            LabeledContent("Kapitel", value: "\(draft.book.chapters.filter(\.included).count) von \(draft.book.chapters.count)")
            LabeledContent("Hördauer", value: Formatting.duration(Formatting.listeningTime(
                forBytes: draft.book.chapters.filter(\.included).reduce(0) { $0 + $1.text.utf8.count }), approximate: true))
            LabeledContent("Format", value: "M4B · AAC Mono · \(AppPreferences.bitrate / 1_000) kbit/s")
            Button {
                model.exportToBooks()
            } label: {
                Label("Zu Apple Bücher exportieren", systemImage: "books.vertical")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canExport || !model.hasBooksApp)
            .help("Erzeugt das Hörbuch im Exportordner und übergibt es an Apple Bücher (⌥⇧⌘E)")
            Button {
                model.chooseExport()
            } label: {
                Label("Als M4B-Datei sichern …", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!model.canExport)
            .help("Speicherort selbst wählen (⇧⌘E)")
            Toggle("Gesicherte Dateien zu Apple Bücher hinzufügen", isOn: $addToBooks)
                .disabled(!model.hasBooksApp)
            if let message = draft.voice.validationMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var pauses: some View {
        Section("Pausen im Hörbuch") {
            adjustment("Zwischen Kapiteln", value: $draft.output.chapterPause, in: 0...3, step: 0.05, seconds: true)
            adjustment("Zwischen Abschnitten", value: $draft.output.segmentPause, in: 0...1, step: 0.01, seconds: true)
        }
    }

    private func adjustment(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>,
                            step: Double, seconds: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                Spacer()
                Text(Formatting.decimal(value.wrappedValue) + (seconds ? " s" : ""))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(label)
        }
        .padding(.vertical, 2)
    }
}

struct PreparationControls: View {
    @Binding var listening: ListeningProject

    var body: some View {
        Picker("Aufbereitung mit", selection: $listening.provider) {
            ForEach(PreparationProvider.allCases) { provider in Text(provider.label).tag(provider) }
        }
        Toggle("Sprechtext bearbeiten", isOn: $listening.options.reviseText)
        Picker("Regiehinweise", selection: $listening.options.directions) {
            ForEach(DirectionPolicy.allCases) { policy in Text(policy.label).tag(policy) }
        }
    }
}

extension ListeningProject {
    var settingsSummary: String {
        let source = provider == .local ? "Lokal" : provider.label
        let wording = options.reviseText ? "Sprechtext" : "Originaltext"
        let direction: String
        switch options.directions {
        case .off: direction = "Regie aus"
        case .whenHelpful: direction = "Regie bei Bedarf"
        case .everySection: direction = "Regie für jeden Abschnitt"
        }
        return "\(source) · \(wording) · \(direction)"
    }

    var cloudDisclosure: String? {
        guard provider != .local, options.isEnabled else { return nil }
        return options.reviseText
            ? "\(provider.label) erhält Abschnittstext, Kapiteltitel und kurze Nachbarpassagen, für Bildbeschreibungen auch die jeweilige Grafik."
            : "\(provider.label) erhält Abschnittstext, Kapiteltitel und kurze Nachbarpassagen für die Regie."
    }
}
