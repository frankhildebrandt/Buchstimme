import SwiftUI

struct StudioInspector: View {
    @Environment(\.appLanguage) private var appLanguage
    @Bindable var model: EditorModel
    @Binding var draft: Draft
    @AppStorage(AppPreferences.Key.addToBooks) private var addToBooks = false
    @Environment(\.openSettings) private var openSettings
    @AppStorage(AppPreferences.Key.settingsTab) private var settingsTab = SettingsTab.general

    var body: some View {
        VStack(spacing: 0) {
            Picker(appLanguage.text("Inspektor"), selection: $model.inspectorTab) {
                ForEach(InspectorTab.allCases) { tab in Text(tab.label(in: appLanguage)).tag(tab) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            .help(appLanguage.text("Stimme ⌘1 · Buch ⌘2 · Export ⌘3"))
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
        Section(appLanguage.text("Lesefassung")) {
            Picker(appLanguage.text("Lesefassung"), selection: $draft.listening.mode) {
                ForEach(ListeningMode.allCases) { mode in Text(mode.label(in: appLanguage)).tag(mode) }
            }
            .labelsHidden()
            if draft.listening.mode == .adapted {
                PreparationControls(listening: $draft.listening)
                if let details = draft.listening.cloudDisclosure(in: appLanguage) {
                    Text(details).font(.caption).foregroundStyle(.secondary)
                    Button(appLanguage.text("API-Einstellungen …")) {
                        settingsTab = .preparation
                        openSettings()
                    }
                }
                if draft.listening.options.isEnabled {
                    Text(appLanguage.text("Beim Export werden die enthaltenen Kapitel automatisch aufbereitet."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(appLanguage.text("Aktiviere Sprechtext oder Regiehinweise für die automatische Aufbereitung."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button(appLanguage.text("Hörfassung prüfen …")) { model.reviewPreparation() }
                    .disabled(!model.canReviewPreparation)
            } else {
                Text(appLanguage.text("Der Text wird so gesprochen, wie er im Editor steht."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var voice: some View {
        Section(appLanguage.text("Sprachmodell")) {
            Picker(appLanguage.text("Profil"), selection: Binding(
                get: { draft.voice.model },
                set: { profile in
                    guard profile != draft.voice.model else { return }
                    draft.voice.model = profile
                    draft.voice.localCheckpoint = nil
                }
            )) {
                ForEach(VoiceModel.allCases) { model in Text(model.label(in: appLanguage)).tag(model) }
            }
            Text(appLanguage.text("Qwen3-TTS · %@ Mrd. Parameter · MLX", Formatting.decimal(
                draft.voice.model.variant.hasPrefix("0.6") ? 0.6 : 1.7, digits: 1, language: appLanguage)))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(appLanguage.text("Sprache"), selection: $draft.voice.language) {
                ForEach(VoiceLanguage.allCases) { language in Text(language.label(in: appLanguage)).tag(language) }
            }
            if draft.voice.localCheckpoint == nil {
                Group {
                    switch draft.voice.model {
                    case .design:
                        Text(appLanguage.text("Der Stimmentwurf verwendet zwei Modelle. Die App lädt sie bei der ersten Verwendung."))
                    case .customBF16:
                        Text(appLanguage.text("Beim ersten Einsatz lädt die App rund %@ GB.", Formatting.decimal(4.5, digits: 1, language: appLanguage)))
                    default:
                        Text(appLanguage.text("Die App lädt das Modell bei der ersten Verwendung."))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        if draft.voice.model.isPreset {
            Section(appLanguage.text("Sprecherstimme")) {
                Picker(appLanguage.text("Stimme"), selection: $draft.voice.speaker) {
                    ForEach(VoiceSettings.speakers, id: \.self) { speaker in
                        Text(speaker.replacingOccurrences(of: "_", with: " ")).tag(speaker)
                    }
                }
            }
            if draft.voice.model.usesSectionDirection {
                Section(appLanguage.text("Sprechstil")) {
                    TextField(appLanguage.text("Sprechstil"), text: $draft.voice.instruction,
                              prompt: Text(appLanguage.text("z. B. ruhig, warm und deutlich")), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(3...6)
                    Text(appLanguage.text("Freie Vorgabe für Tempo, Ton und Ausdruck – am besten auf Englisch."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if draft.voice.model == .design {
            Section(appLanguage.text("Stimmbeschreibung")) {
                TextField(appLanguage.text("Stimmbeschreibung"), text: $draft.voice.design,
                          prompt: Text(appLanguage.text("Stimmklang, Alter, Akzent, Ausdruck")), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(4...8)
                Text(appLanguage.text("Die App erzeugt eine Stimmprobe und verwendet dieselbe Stimme für alle Kapitel."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Section(appLanguage.text("Referenzstimme")) {
                Button {
                    model.chooseReference()
                } label: {
                    Label(draft.voice.reference?.name ?? appLanguage.text("Stimmprobe wählen …"), systemImage: "waveform")
                        .lineLimit(1)
                }
                TextField(appLanguage.text("Wortlaut der Aufnahme"), text: $draft.voice.referenceText,
                          prompt: Text(appLanguage.text("Wortlaut der Aufnahme")), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(3...7)
                Text(appLanguage.text("Eine Aufnahme von 3–30 Sekunden mit passendem Wortlaut."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if let message = draft.voice.validationMessage(in: appLanguage) {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var advanced: some View {
        Section {
            DisclosureGroup(appLanguage.text("Erweiterte Einstellungen")) {
                adjustment(appLanguage.text("Temperatur"), value: $draft.voice.temperature, in: 0.15...1.2, step: 0.05)
                adjustment(appLanguage.text("Top‑P"), value: $draft.voice.topP, in: 0.5...1, step: 0.05)
                Stepper(appLanguage.text("Top‑K %lld", draft.voice.topK), value: $draft.voice.topK, in: 0...100)
                adjustment(appLanguage.text("Wiederholungsstrafe"), value: $draft.voice.repetitionPenalty, in: 1...1.4, step: 0.05)

                if let url = draft.voice.localCheckpoint {
                    LabeledContent(appLanguage.text("Modellordner"), value: url.lastPathComponent)
                    Button(appLanguage.text("Standardmodell verwenden")) { draft.voice.localCheckpoint = nil }
                }
                Button(appLanguage.text("MLX-Modellordner wählen …")) { model.chooseCheckpoint() }
                    .help(appLanguage.text("Eigenes Qwen3-TTS-Modell für das gewählte Profil verwenden"))
            }
        }
    }

    private var book: some View {
        Group {
            Section(appLanguage.text("Cover")) {
                HStack(spacing: 12) {
                    BookCover(data: draft.book.cover, width: 57, height: 72)
                    VStack(alignment: .leading, spacing: 7) {
                        Button(appLanguage.text("Cover wählen …")) { model.chooseCover() }
                        if draft.book.cover != nil {
                            Button(appLanguage.text("Cover entfernen")) { draft.book.cover = nil }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section(appLanguage.text("Metadaten")) {
                TextField(appLanguage.text("Titel"), text: $draft.book.metadata.title)
                TextField(appLanguage.text("Autor"), text: $draft.book.metadata.author)
                TextField(appLanguage.text("Sprecher"), text: $draft.book.metadata.narrator, prompt: Text(draft.voice.narratorName))
                TextField(appLanguage.text("Genre"), text: $draft.book.metadata.genre)
                TextField(appLanguage.text("Reihe"), text: $draft.book.metadata.series)
                TextField(appLanguage.text("Band"), text: $draft.book.metadata.volume)
                TextField(appLanguage.text("Jahr"), text: $draft.book.metadata.year)
                TextField(appLanguage.text("Verlag"), text: $draft.book.metadata.publisher)
            }
            Section(appLanguage.text("Beschreibung")) {
                TextField(appLanguage.text("Beschreibung"), text: $draft.book.metadata.summary, prompt: Text(appLanguage.text("Klappentext für Apple Bücher")),
                          axis: .vertical)
                    .labelsHidden()
                    .lineLimit(3...8)
            }
            let notes = draft.book.localizedImportNotes(in: appLanguage)
            if !notes.isEmpty {
                Section(appLanguage.text("Dateiimport")) {
                    ForEach(notes, id: \.self) { note in
                        Text(note).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var defaults: some View {
        Section {
            Button(appLanguage.text("Als Standard für neue Bücher sichern")) { model.saveVoiceAsDefault() }
                .help(appLanguage.text("Profil, Stimme, Sprechstil, erweiterte Einstellungen und Pausen für künftig geöffnete Bücher übernehmen"))
        }
    }

    private var exportActions: some View {
        Section(appLanguage.text("Hörbuch")) {
            LabeledContent(appLanguage.text("Kapitel"), value: appLanguage.text("%lld von %lld",
                draft.book.chapters.filter(\.included).count, draft.book.chapters.count))
            LabeledContent(appLanguage.text("Hördauer"), value: Formatting.duration(Formatting.listeningTime(
                forBytes: draft.book.chapters.filter(\.included).reduce(0) { $0 + $1.text.utf8.count }),
                approximate: true, language: appLanguage))
            LabeledContent(appLanguage.text("Format"), value: appLanguage.text("M4B · AAC Mono · %lld kbit/s", AppPreferences.bitrate / 1_000))
            Button {
                model.exportToBooks()
            } label: {
                Label(appLanguage.text("Zu Apple Bücher exportieren"), systemImage: "books.vertical")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canExport || !model.hasBooksApp)
            .help(appLanguage.text("Erzeugt das Hörbuch im Exportordner und übergibt es an Apple Bücher (⌥⇧⌘E)"))
            Button {
                model.chooseExport()
            } label: {
                Label(appLanguage.text("Als M4B-Datei sichern …"), systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!model.canExport)
            .help(appLanguage.text("Speicherort selbst wählen (⇧⌘E)"))
            Toggle(appLanguage.text("Gesicherte Dateien zu Apple Bücher hinzufügen"), isOn: $addToBooks)
                .disabled(!model.hasBooksApp)
            if let message = draft.voice.validationMessage(in: appLanguage) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var pauses: some View {
        Section(appLanguage.text("Pausen im Hörbuch")) {
            adjustment(appLanguage.text("Zwischen Kapiteln"), value: $draft.output.chapterPause, in: 0...3, step: 0.05, seconds: true)
            adjustment(appLanguage.text("Zwischen Abschnitten"), value: $draft.output.segmentPause, in: 0...1, step: 0.01, seconds: true)
        }
    }

    private func adjustment(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>,
                            step: Double, seconds: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                Spacer()
                let number = Formatting.decimal(value.wrappedValue, language: appLanguage)
                Text(seconds ? appLanguage.text("%@ s", number) : number)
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
    @Environment(\.appLanguage) private var appLanguage
    @Binding var listening: ListeningProject

    var body: some View {
        Picker(appLanguage.text("Aufbereitung mit"), selection: $listening.provider) {
            ForEach(PreparationProvider.allCases) { provider in Text(provider.label(in: appLanguage)).tag(provider) }
        }
        Toggle(appLanguage.text("Sprechtext bearbeiten"), isOn: $listening.options.reviseText)
        Picker(appLanguage.text("Regiehinweise"), selection: $listening.options.directions) {
            ForEach(DirectionPolicy.allCases) { policy in Text(policy.label(in: appLanguage)).tag(policy) }
        }
    }
}

extension ListeningProject {
    func settingsSummary(in language: AppLanguage) -> String {
        let source = provider == .local ? language.text("Lokal") : provider.label(in: language)
        let wording = language.text(options.reviseText ? "Sprechtext" : "Originaltext")
        let direction: String
        switch options.directions {
        case .off: direction = language.text("Regie aus")
        case .whenHelpful: direction = language.text("Regie bei Bedarf")
        case .everySection: direction = language.text("Regie für jeden Abschnitt")
        }
        return "\(source) · \(wording) · \(direction)"
    }

    func cloudDisclosure(in language: AppLanguage) -> String? {
        guard provider != .local, options.isEnabled else { return nil }
        let label = provider.label(in: language)
        return options.reviseText
            ? language.text("%@ erhält Abschnittstext, Kapiteltitel und kurze Nachbarpassagen, für Bildbeschreibungen auch die jeweilige Grafik.", label)
            : language.text("%@ erhält Abschnittstext, Kapiteltitel und kurze Nachbarpassagen für die Regie.", label)
    }
}
