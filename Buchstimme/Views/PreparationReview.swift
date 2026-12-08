import SwiftUI

struct PreparationReview: View {
    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @AppStorage(AppPreferences.Key.settingsTab) private var settingsTab = SettingsTab.general
    @Bindable var model: EditorModel
    @Binding var draft: Draft
    let chapter: Chapter

    @State private var selectedID: String?
    @State private var sections: [PreparationSection] = []

    private var selected: PreparationSection? { sections.first { $0.id == selectedID } ?? sections.first }
    private var hasOpenSections: Bool {
        let recipe = draft.listening.recipe
        return sections.contains { record(for: $0)?.suggestion(matching: recipe, for: $0) == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                List(sections, selection: $selectedID) { section in
                    sectionRow(section)
                }
                .listStyle(.sidebar)
                .frame(width: 214)
                .disabled(model.isBusy)

                Divider()
                if let selected {
                    comparison(for: selected)
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(minWidth: 800, idealWidth: 900, minHeight: 510, idealHeight: 560)
        .interactiveDismissDisabled(model.isBusy)
        .onAppear {
            guard sections.isEmpty else { return }
            sections = draft.preparationSections(in: chapter)
            selectedID = sections.first { !draft.listening.unassignedReviews(for: $0).isEmpty }?.id ?? sections.first?.id
        }
        .onChange(of: selectedID) { _, _ in model.stopPlayback() }
        .onDisappear { model.stopPlayback() }
        .alert(appLanguage.text("Textaufbereitung"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            if model.errorNeedsPreparationSettings {
                Button(appLanguage.text("Einstellungen öffnen")) {
                    model.errorMessage = nil
                    settingsTab = .preparation
                    openSettings()
                }
            }
            Button(appLanguage.text("OK"), role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(appLanguage.text("Hörfassung")).font(.title2.weight(.semibold))
                    Text(chapter.title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 16)
                Picker(appLanguage.text("Textaufbereitung"), selection: $draft.listening.provider) {
                    ForEach(PreparationProvider.allCases) { provider in
                        Text(provider.label(in: appLanguage)).tag(provider)
                    }
                }
                .fixedSize()
                .disabled(model.isBusy)
                if draft.listening.provider != .local {
                    Button {
                        settingsTab = .preparation
                        openSettings()
                    } label: {
                        Label(appLanguage.text("API-Einstellungen …"), systemImage: "gearshape")
                    }
                }
            }

            HStack(spacing: 18) {
                Toggle(appLanguage.text("Sprechtext bearbeiten"), isOn: $draft.listening.options.reviseText)
                    .toggleStyle(.checkbox)
                Picker(appLanguage.text("Regiehinweise"), selection: $draft.listening.options.directions) {
                    ForEach(DirectionPolicy.allCases) { policy in Text(policy.label(in: appLanguage)).tag(policy) }
                }
                .fixedSize()
            }
            .disabled(model.isBusy)

            if draft.listening.provider == .local {
                Text(appLanguage.text("Qwen3‑4B Instruct · MLX · ca. 2,3 GB beim ersten Laden"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if chapter.figures?.isEmpty == false && draft.listening.options.reviseText {
                    Text(appLanguage.text("MLX verwendet Bildunterschriften. Für eine Erklärung des Bildinhalts wähle OpenAI oder Anthropic."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if let details = draft.listening.cloudDisclosure(in: appLanguage) {
                Text(details)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if !draft.listening.options.isEnabled {
                Text(appLanguage.text("Aktiviere die Textbearbeitung oder wähle Regiehinweise."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if draft.listening.options.directions != .off && !draft.voice.model.usesSectionDirection {
                Text(appLanguage.text("Regiehinweise werden mit „%@“ oder „%@“ verwendet.",
                                      VoiceModel.custom.label(in: appLanguage),
                                      VoiceModel.customBF16.label(in: appLanguage)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 15)
        .padding(.horizontal, 18)
    }

    private func sectionRow(_ section: PreparationSection) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let figure = section.figure {
                Label(figure.label(in: appLanguage), systemImage: "photo").font(.caption.weight(.semibold))
            } else if let reading = section.headingReading {
                Text(appLanguage.text(reading.isEmpty ? "Wiederholte Überschrift" : "Teilweise wiederholte Überschrift")).font(.caption.weight(.semibold))
            }
            Text(section.text)
                .lineLimit(2)
            Text(appLanguage.text("Abschnitt %lld · %@", section.index + 1, status(for: section)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .tag(section.id)
    }

    private func comparison(for section: PreparationSection) -> some View {
        let review = record(for: section)
        let options = draft.listening.options
        let suggestion = review?.suggestion?.forReading(options, section: section)
        let accepted = review?.accepted?.forReading(options, section: section)
        let isCurrent = review?.suggestion(matching: draft.listening.recipe, for: section) != nil
        let keepsOriginal = review?.keepsOriginal(for: section, recipe: draft.listening.recipe) == true
        let changes = ChangeComparison(original: section.originalText, proposal: suggestion?.text)
        let unassigned = draft.listening.unassignedReviews(for: section)

        return VStack(alignment: .leading, spacing: 0) {
            if let figure = section.figure {
                if let jpeg = figure.jpeg, let image = NSImage(data: jpeg) {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 150)
                        .padding(6)
                        .accessibilityLabel(figure.caption.isEmpty ? figure.label(in: appLanguage) : figure.caption)
                } else {
                    Text(appLanguage.text("Für diese Abbildung steht nur die Textinformation zur Verfügung."))
                        .font(.callout).foregroundStyle(.secondary).padding(8)
                }
                Divider()
            }
            if !unassigned.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label(appLanguage.text("Frühere Zuordnung prüfen"), systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(appLanguage.text("Dieser Wortlaut gehörte zu einer früheren Hörfassung. Wähle, ob sie zu dieser Stelle gehört."))
                        .font(.callout)
                    Menu(appLanguage.text("Frühere Fassung zuordnen …")) {
                        ForEach(unassigned) { item in
                            let edit = item.review.accepted ?? item.review.suggestion
                            Section(appLanguage.text("Früherer Abschnitt %lld", item.previousIndex + 1)) {
                                if let edit {
                                    Text(edit.text.isEmpty ? appLanguage.text("Abschnitt auslassen") : Self.menuExcerpt(edit.text))
                                    if !edit.direction.isEmpty { Text(Self.menuExcerpt(edit.direction)) }
                                }
                                Button(appLanguage.text(review?.accepted == nil
                                                        ? "Diesem Abschnitt zuordnen" : "Übernommene Fassung ersetzen")) {
                                    draft.listening.assign(item, to: section)
                                }
                                Button(appLanguage.text("Frühere Zuordnung verwerfen")) { draft.listening.discard(item) }
                            }
                        }
                    }
                    .fixedSize()
                }
                .disabled(model.isBusy)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                Divider()
            }
            HStack(alignment: .top, spacing: 0) {
                passage(title: appLanguage.text("Original"), content: changes.original, source: .original(section.id),
                        placeholder: section.figure == nil ? nil : appLanguage.text("Ohne Bildunterschrift")) {
                    model.preview(section, proposal: false)
                }
                Divider()
                passage(
                    title: appLanguage.text("Vorschlag"), content: changes.proposal, source: .suggestion(section.id),
                    placeholder: appLanguage.text(suggestion == nil ? "Für diesen Abschnitt wurde noch kein Vorschlag erstellt."
                        : "Dieser Abschnitt entfällt in der Hörfassung.")
                ) {
                    model.preview(section, proposal: true)
                }
            }
            .frame(maxHeight: .infinity)

            if let suggestion {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if !suggestion.note.isEmpty {
                        Text(suggestion.localizedNote(in: appLanguage)).font(.callout)
                    }
                    if !suggestion.direction.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(appLanguage.text("Regiehinweis")).font(.callout.weight(.semibold))
                            Text(suggestion.direction).font(.callout)
                        }
                    }
                    if let accepted, accepted != suggestion {
                        Text(appLanguage.text("Für den Export gilt der zuvor übernommene Vorschlag."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if !isCurrent {
                        Text(appLanguage.text("Dieser Vorschlag stammt aus einer früheren Aufbereitung. Mit „Neu vorschlagen“ gelten die aktuellen Einstellungen."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
            }

            Divider()
            HStack(spacing: 10) {
                Button(appLanguage.text(suggestion == nil ? "Vorschlag erstellen" : "Neu vorschlagen")) {
                    model.prepareSections([section], regenerate: suggestion != nil)
                }
                .disabled(!options.isEnabled)
                Spacer()
                Button(appLanguage.text("Original verwenden")) { model.useOriginal(section) }
                    .disabled(keepsOriginal)
                    .accessibilityIdentifier("keepOriginal")
                Button(appLanguage.text("Vorschlag übernehmen")) { model.acceptPreparation(section) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isCurrent || suggestion?.changes(section) != true || accepted == suggestion)
                    .accessibilityIdentifier("acceptPreparation")
            }
            .disabled(model.isBusy)
            .padding(12)
        }
        .frame(maxWidth: .infinity)
    }

    private func passage(title: String, content: AttributedString, source: PreviewSource, placeholder: String? = nil,
                         play: @escaping () -> Void) -> some View {
        let playing = model.playingPreview == source
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title).font(.headline)
                Spacer(minLength: 8)
                Button(action: play) {
                    Label(appLanguage.text(playing ? "Stopp" : "Hörprobe"), systemImage: playing ? "stop.fill" : "play.fill")
                }
                .controlSize(.small)
                .disabled(model.isBusy || content.characters.isEmpty || draft.voice.validationMessage(in: appLanguage) != nil)
                .accessibilityLabel(appLanguage.text(playing ? "%@ stoppen" : "Hörprobe %@", title))
                .help(draft.voice.validationMessage(in: appLanguage) ?? appLanguage.text("Hörprobe %@", title))
            }

            ScrollView {
                if content.characters.isEmpty, let placeholder {
                    Text(placeholder)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(content)
                        .font(.system(size: 16, design: .serif))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var footer: some View {
        if let activity = model.activity {
            ActivityPanel(activity: activity, started: model.activityStarted) { model.cancel() }
        } else {
            HStack(spacing: 12) {
                Button(appLanguage.text("Vorschläge fürs Kapitel")) { model.prepareSections(sections) }
                    .disabled(!hasOpenSections || !draft.listening.options.isEnabled)
                    .help(appLanguage.text("Vorschläge für alle noch offenen Abschnitte dieses Kapitels erstellen"))
                Menu(appLanguage.text("Ganzes Buch …")) {
                    Button(appLanguage.text("Vorschläge erstellen")) { model.prepareBook(automatically: false) }
                    Button(appLanguage.text("Automatisch aufbereiten und übernehmen")) { model.prepareBook(automatically: true) }
                }
                .fixedSize()
                .disabled(!model.canPrepareBook)
                .help(appLanguage.text("Alle Kapitel bearbeiten, die im Hörbuch enthalten sind"))
                if let notice = model.notice(in: appLanguage) {
                    Text(notice).lineLimit(2).font(.callout).foregroundStyle(.secondary).help(notice)
                }
                Spacer()
                Button(appLanguage.text("Fertig")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
    }

    private func record(for section: PreparationSection) -> SectionReview? {
        draft.preparation?.edits[section.id]
    }

    /// Menu items do not wrap, so long passages are shortened to keep the menu readable.
    private static func menuExcerpt(_ text: String, limit: Int = 90) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > limit ? String(line.prefix(limit)).trimmed + " …" : line
    }

    private func status(for section: PreparationSection) -> String {
        if !draft.listening.unassignedReviews(for: section).isEmpty { return appLanguage.text("Zuordnung prüfen") }
        let review = record(for: section)
        if review?.keepsOriginal(for: section, recipe: draft.listening.recipe) == true { return appLanguage.text("Original gewählt") }
        let options = draft.listening.options
        if review?.accepted?.forReading(options, section: section).changes(section) == true { return appLanguage.text("Übernommen") }
        guard let edit = review?.suggestion?.forReading(options, section: section) else { return appLanguage.text("Offen") }
        if review?.suggestion(matching: draft.listening.recipe, for: section) == nil { return appLanguage.text("Früherer Vorschlag") }
        return appLanguage.text(edit.changes(section) ? "Vorschlag" : "Unverändert")
    }
}

private struct ChangeComparison {
    let original: AttributedString
    let proposal: AttributedString

    init(original: String, proposal: String?) {
        guard let proposal else {
            self.original = AttributedString(original)
            self.proposal = AttributedString()
            return
        }

        let before = Self.tokens(original)
        let after = Self.tokens(proposal)
        let diff = after.difference(from: before)
        let removed = Set(diff.removals.compactMap { change -> Int? in
            if case .remove(let index, _, _) = change { return index }
            return nil
        })
        let added = Set(diff.insertions.compactMap { change -> Int? in
            if case .insert(let index, _, _) = change { return index }
            return nil
        })
        self.original = Self.highlight(before, changed: removed, removed: true)
        self.proposal = Self.highlight(after, changed: added, removed: false)
    }

    private static func tokens(_ value: String) -> [String] {
        value.matches(of: /\S+\s*|\s+/).map { String($0.output) }
    }

    private static func highlight(_ tokens: [String], changed: Set<Int>, removed: Bool) -> AttributedString {
        var result = AttributedString()
        for (index, token) in tokens.enumerated() {
            var part = AttributedString(token)
            if changed.contains(index) {
                part.backgroundColor = (removed ? Color.red : Color.green).opacity(0.19)
                if removed { part.strikethroughStyle = Text.LineStyle.single }
            }
            result.append(part)
        }
        return result
    }
}
