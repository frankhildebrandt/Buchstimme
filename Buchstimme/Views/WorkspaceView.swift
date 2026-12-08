import AppKit
import SwiftUI

struct WorkspaceView: View {
    @Environment(\.appLanguage) private var appLanguage
    @Bindable var model: EditorModel
    @State private var dropTargeted = false
    @Environment(\.openSettings) private var openSettings
    @AppStorage(AppPreferences.Key.settingsTab) private var settingsTab = SettingsTab.general

    var body: some View {
        VStack(spacing: 0) {
            if let draft = Binding($model.draft) {
                BookWorkspace(model: model, draft: draft)
                    .id(draft.wrappedValue.id)
            } else {
                welcome
            }
            footer
        }
        .dropDestination(for: URL.self) { files, _ in
            guard !model.isBusy, let url = files.first(where: {
                $0.isFileURL && Book.Format(pathExtension: $0.pathExtension) != nil
            }) else { return false }
            model.importBook(url)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted && model.draft != nil && !model.isBusy {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.tint, lineWidth: 2)
                    .padding(5)
                    .allowsHitTesting(false)
            }
        }
        .toolbar { toolbar }
        .sheet(isPresented: $model.showsBooksLibrary) {
            AppleBooksPicker { title in
                model.importBook(title.url, accessThrough: title.folder)
            }
        }
        .sheet(item: $model.preparationChapter) { chapter in
            if let draft = Binding($model.draft) {
                PreparationReview(model: model, draft: draft, chapter: chapter)
            }
        }
        .sheet(item: $model.exportResult) { result in
            ExportCompletionView(model: model, result: result)
        }
        .alert("Buchstimme", isPresented: Binding(
            get: { model.errorMessage != nil && model.preparationChapter == nil },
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

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.chooseBook() } label: {
                Label(appLanguage.text("Buch öffnen"), systemImage: "folder")
            }
            .disabled(model.isBusy)
            .help(appLanguage.text("EPUB, PDF, Markdown oder Word-Dokument öffnen (⌘O)"))

            Button { model.showsBooksLibrary = true } label: {
                Label(appLanguage.text("Aus Apple Bücher"), systemImage: "books.vertical")
            }
            .disabled(model.isBusy)
            .help(appLanguage.text("Buch aus der Apple-Bücher-Bibliothek importieren (⇧⌘O)"))

            Menu {
                ForEach(model.recents) { recent in
                    Button(recent.title) { model.reopen(recent) }
                        .disabled(recent.id == model.draft?.id)
                }
            } label: {
                Label(appLanguage.text("Zuletzt bearbeitet"), systemImage: "clock.arrow.circlepath")
            }
            .disabled(model.recents.isEmpty || model.isBusy)
            .help(appLanguage.text("Zuletzt bearbeitete Bücher"))
        }

        if let draft = model.draft {
            ToolbarItem(placement: .primaryAction) {
                Button { model.preview() } label: {
                    Label(model.previewTitle(in: appLanguage),
                          systemImage: model.isPlaying ? "stop.fill" : "play.fill")
                }
                .disabled(!model.canPreview && !model.isPlaying)
                .help("\(model.previewTitle(in: appLanguage)) (⌘R)")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { model.chooseExport() } label: {
                        Label(appLanguage.text("Als M4B-Datei sichern …"), systemImage: "square.and.arrow.down")
                    }
                    if draft.listening.mode == .original {
                        Button(appLanguage.text("Aufbereiten und einsprechen …")) { model.chooseExport(preparing: true) }
                            .disabled(!model.canPrepareAndExport)
                    }
                    Button { model.exportToBooks() } label: {
                        Label(appLanguage.text("Zu Apple Bücher exportieren"), systemImage: "books.vertical")
                    }
                    .disabled(!model.hasBooksApp)
                } label: {
                    Label(appLanguage.text(draft.listening.mode == .adapted && draft.listening.options.isEnabled
                                           ? "Hörfassung exportieren" : "Exportieren"),
                          systemImage: "square.and.arrow.up")
                } primaryAction: {
                    model.chooseExport()
                }
                .labelStyle(.titleAndIcon)
                .disabled(!model.canExport)
                .help(draft.listening.mode == .adapted && draft.listening.options.isEnabled
                      ? appLanguage.text("Mit %@ aufbereiten und als M4B sichern (⇧⌘E) – über den Pfeil direkt zu Apple Bücher (⌥⇧⌘E)",
                                         draft.listening.provider.label(in: appLanguage))
                      : appLanguage.text("Hörbuch als M4B sichern (⇧⌘E) – über den Pfeil direkt zu Apple Bücher (⌥⇧⌘E)"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showInspector.toggle() } label: {
                    Label(appLanguage.text("Inspektor"), systemImage: "sidebar.right")
                }
                .help(appLanguage.text(model.showInspector ? "Inspektor ausblenden (⌥⌘I)" : "Inspektor einblenden (⌥⌘I)"))
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            VStack(spacing: 22) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 25)
                        .fill(Color.accentColor.opacity(0.13).gradient)
                        .frame(width: 90, height: 90)
                    Image(systemName: "book.closed.fill")
                        .font(.system(size: 41, weight: .medium))
                        .foregroundStyle(.tint)
                        .frame(width: 90, height: 90)
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 33, height: 33)
                        .background(.tint, in: RoundedRectangle(cornerRadius: 10))
                        .offset(x: 6, y: 5)
                }
                .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text(appLanguage.text("Hörbuch erstellen"))
                        .font(.system(size: 38, weight: .semibold, design: .serif))
                    Text(appLanguage.text("EPUB, PDF, Markdown oder DOCX hier ablegen"))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button { model.showsBooksLibrary = true } label: {
                        Label(appLanguage.text("Aus Apple Bücher …"), systemImage: "books.vertical")
                    }
                    .buttonStyle(.borderedProminent)
                    .help("⇧⌘O")
                    Button { model.chooseBook() } label: {
                        Label(appLanguage.text("Datei öffnen …"), systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .help("⌘O")
                }
                .controlSize(.large)
                .disabled(model.isBusy)
            }
            .padding(.horizontal, 52)
            .padding(.vertical, 34)
            .frame(width: 470)
            .background {
                RoundedRectangle(cornerRadius: 23)
                    .fill(.tint.opacity(dropTargeted ? 0.09 : 0.027))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 23)
                    .strokeBorder(.tint.opacity(dropTargeted ? 0.85 : 0.23),
                                  style: StrokeStyle(lineWidth: 1.2, dash: [5, 5]))
            }

            if !model.recents.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(appLanguage.text("Zuletzt bearbeitet"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    ForEach(model.recents.prefix(5)) { recent in
                        Button { model.reopen(recent) } label: {
                            HStack {
                                Image(systemName: "book.closed").foregroundStyle(.tint)
                                Text(recent.title).lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RecentButtonStyle())
                        .disabled(model.isBusy)
                    }
                }
                .frame(width: 470)
                .padding(.top, 22)
            } else {
                Text(appLanguage.text("Lokale Spracherzeugung mit MLX"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder
    private var footer: some View {
        if let activity = model.activity {
            Divider()
            ActivityPanel(activity: activity, started: model.activityStarted) { model.cancel() }
                .background(.bar)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if model.notice(in: appLanguage) != nil || model.draft?.lastExport != nil {
            Divider()
            HStack(spacing: 12) {
                if let notice = model.notice(in: appLanguage) {
                    Label(notice, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(notice)
                } else if let url = model.draft?.lastExport {
                    Label(url.lastPathComponent, systemImage: "waveform")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .help(url.path(percentEncoded: false))
                }
                Spacer()
                if let url = model.draft?.lastExport {
                    Button { model.addToBooks(url) } label: {
                        Label(appLanguage.text("Zu Apple Bücher hinzufügen"), systemImage: "books.vertical")
                    }
                    .disabled(!model.hasBooksApp)
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                        Image(systemName: "folder")
                    }
                    .help(appLanguage.text("Export im Finder zeigen"))
                    .accessibilityLabel(appLanguage.text("Export im Finder zeigen"))
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 16)
            .background(.bar)
        }
    }
}

private struct RecentButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.1 : hovering ? 0.05 : 0)))
            .onHover { hovering = $0 }
    }
}

private struct BookWorkspace: View {
    @Environment(\.appLanguage) private var appLanguage
    private enum Field: Hashable { case chapters, title, text }

    @Bindable var model: EditorModel
    @Binding var draft: Draft
    @FocusState private var focus: Field?

    private var listeningTime: TimeInterval {
        Formatting.listeningTime(forBytes: draft.book.chapters.filter(\.included).reduce(0) { $0 + $1.text.utf8.count })
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                sourceCard
                VStack(alignment: .leading, spacing: 5) {
                    preparationMenu
                        .disabled(model.isBusy)
                        .accessibilityIdentifier("prepareAndExport")
                        .help(appLanguage.text("Ziel für die M4B-Datei wählen. Buchstimme bereitet die enthaltenen Kapitel auf und spricht sie ein."))
                    Text(draft.listening.settingsSummary(in: appLanguage))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(draft.listening.cloudDisclosure(in: appLanguage) ?? appLanguage.text(draft.listening.options.isEnabled
                              ? "Die Aufbereitung läuft auf diesem Mac." : "Die automatische Aufbereitung ist ausgeschaltet."))
                    if let blocker = model.prepareAndExportBlocker(in: appLanguage) {
                        Label(blocker, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 13)
                .padding(.bottom, 12)
                chapterList
                Divider()
                HStack {
                    Button { model.addChapter() } label: {
                        Label(appLanguage.text("Kapitel hinzufügen"), systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.isBusy)
                    .help(appLanguage.text("Neues Kapitel am Ende anlegen (⇧⌘N)"))
                    Spacer()
                    Text(appLanguage.text("%lld von %lld", draft.book.chapters.filter(\.included).count, draft.book.chapters.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .help(appLanguage.text("Kapitel im Hörbuch"))
                }
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 340)
        } detail: {
            chapterEditor
        }
        .navigationTitle(draft.book.metadata.title.trimmed.isEmpty ? "Buchstimme" : draft.book.metadata.title)
        .navigationSubtitle(draft.book.metadata.author)
        .inspector(isPresented: $model.showInspector) {
            StudioInspector(model: model, draft: $draft)
                .inspectorColumnWidth(min: 285, ideal: 325, max: 420)
        }
        .defaultFocus($focus, .chapters)
        .task {
            // AppKit otherwise makes the title field the first responder and selects its text.
            try? await Task.sleep(for: .milliseconds(60))
            focus = .chapters
        }
        .confirmationDialog(appLanguage.text("Kapitel entfernen?"), isPresented: Binding(
            get: { model.chapterToRemove != nil },
            set: { if !$0 { model.chapterToRemove = nil } }
        ), titleVisibility: .visible) {
            Button(appLanguage.text("Kapitel entfernen"), role: .destructive) {
                if let id = model.chapterToRemove { model.removeChapter(id) }
            }
            Button(appLanguage.text("Abbrechen"), role: .cancel) { model.chapterToRemove = nil }
        } message: {
            if let id = model.chapterToRemove, let chapter = model.chapter(id) {
                Text(appLanguage.text("„%@“ und sein Text werden aus dem Projekt entfernt.",
                                      chapter.title.trimmed.isEmpty ? appLanguage.text("Ohne Titel") : chapter.title))
            }
        }
    }

    private var sourceCard: some View {
        HStack(alignment: .top, spacing: 12) {
            BookCover(data: draft.book.cover, width: 48, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(draft.book.metadata.title)
                    .font(.headline)
                    .lineLimit(2)
                if !draft.book.metadata.author.isEmpty {
                    Text(draft.book.metadata.author)
                        .font(.callout)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                Text("\(draft.book.format.rawValue) · \(Formatting.duration(listeningTime, approximate: true, language: appLanguage))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(appLanguage.text("Geschätzte Hördauer der ausgewählten Kapitel"))
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .help(draft.book.sourceName)
    }

    @ViewBuilder
    private var preparationMenu: some View {
        if model.canPrepareAndExport {
            Menu(appLanguage.text("Aufbereiten und einsprechen …")) {
                preparationActions
            } primaryAction: {
                model.chooseExport(preparing: true)
            }
        } else {
            // Preparing text and changing its options are still available when a voice
            // requires a reference recording or when the book title is empty.
            Menu(appLanguage.text("Aufbereiten und einsprechen …")) { preparationActions }
        }
    }

    @ViewBuilder
    private var preparationActions: some View {
        Button(appLanguage.text("Aufbereiten und einsprechen …")) { model.chooseExport(preparing: true) }
            .disabled(!model.canPrepareAndExport)
        Button(appLanguage.text("Nur Buch aufbereiten")) { model.prepareBook(automatically: true) }
            .disabled(!model.canPrepareBook)
        Divider()
        PreparationControls(listening: $draft.listening)
    }

    /// Imported titles often carry their own numbering, so the list only adds numbers when they are missing.
    private var showsNumbers: Bool {
        let numbered = draft.book.chapters.filter { $0.title.trimmed.first?.isNumber == true }.count
        return numbered * 2 < draft.book.chapters.count
    }

    private var chapterList: some View {
        List(selection: $model.selectedID) {
            Section(appLanguage.text("Kapitel")) {
                ForEach(Array(draft.book.chapters.enumerated()), id: \.element.id) { index, chapter in
                    chapterRow(chapter, number: index + 1)
                }
                .onMove { model.moveChapters(from: $0, to: $1) }
                .moveDisabled(model.isBusy)
            }
        }
        .listStyle(.sidebar)
        .focused($focus, equals: .chapters)
        .onDeleteCommand { model.requestRemoveChapter() }
        .onKeyPress(.space) {
            model.preview(chapterOnly: true)
            return .handled
        }
        .onKeyPress(.return) {
            guard !model.isBusy, model.selectedChapter != nil else { return .ignored }
            focus = .text
            return .handled
        }
    }

    private func chapterRow(_ chapter: Chapter, number: Int) -> some View {
        HStack(spacing: 8) {
            if showsNumbers {
                Text("\(number)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .trailing)
            }
            Text(chapter.title.trimmed.isEmpty ? appLanguage.text("Ohne Titel") : chapter.title)
                .lineLimit(1)
                .strikethrough(!chapter.included, color: .secondary)
                .foregroundStyle(chapter.included ? Color.primary : Color.secondary)
            Spacer(minLength: 4)
            status(for: chapter)
        }
        .tag(chapter.id)
        .help(chapter.included ? chapter.title : appLanguage.text("Nicht im Hörbuch: %@", chapter.title))
        .contextMenu {
            Button(appLanguage.text(chapter.included ? "Vom Hörbuch ausschließen" : "Ins Hörbuch aufnehmen")) {
                var updated = chapter
                updated.included.toggle()
                model.changeChapter(updated)
            }
            Divider()
            Button(appLanguage.text("Nach oben")) { model.moveChapter(chapter.id, by: -1) }
                .disabled(draft.book.chapters.first?.id == chapter.id)
            Button(appLanguage.text("Nach unten")) { model.moveChapter(chapter.id, by: 1) }
                .disabled(draft.book.chapters.last?.id == chapter.id)
            Divider()
            Button(appLanguage.text("Kapitel entfernen …"), role: .destructive) { model.requestRemoveChapter(chapter.id) }
        }
    }

    @ViewBuilder
    private func status(for chapter: Chapter) -> some View {
        if let rendering = model.rendering, chapter.included {
            if rendering.finished.contains(chapter.id) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.white, .green)
                    .accessibilityLabel(appLanguage.text("Fertig"))
            } else if rendering.current == chapter.id {
                Image(systemName: "waveform")
                    .foregroundStyle(model.selectedID == chapter.id ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .symbolEffect(.variableColor.iterative.dimInactiveLayers.nonReversing, options: .repeating)
                    .accessibilityLabel(appLanguage.text("Wird gesprochen"))
            } else if rendering.preparing == chapter.id {
                Image(systemName: "text.badge.checkmark")
                    .foregroundStyle(.tint)
                    .accessibilityLabel(appLanguage.text("Wird aufbereitet"))
            } else {
                Image(systemName: "circle.dotted")
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel(appLanguage.text("Ausstehend"))
            }
        } else if !chapter.included {
            Image(systemName: "speaker.slash")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(appLanguage.text("Nicht im Hörbuch"))
        }
    }

    @ViewBuilder
    private var chapterEditor: some View {
        if let chapter = model.selectedChapter {
            let selected = Binding(
                get: { model.chapter(chapter.id) ?? chapter },
                set: { model.changeChapter($0) }
            )
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    TextField(appLanguage.text("Kapiteltitel"), text: selected.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 30, weight: .semibold, design: .serif))
                        .focused($focus, equals: .title)
                        .onSubmit { focus = .text }
                        .accessibilityLabel(appLanguage.text("Kapiteltitel"))
                    Toggle(appLanguage.text("Im Hörbuch"), isOn: selected.included)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .fixedSize()
                        .help(appLanguage.text("Kapitel ins Hörbuch aufnehmen (⇧⌘I)"))
                }
                .disabled(model.isBusy)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 18)
                Divider().padding(.horizontal, 28)
                TextEditor(text: selected.text, selection: Binding(
                    get: { model.selectedID == chapter.id ? model.editorSelection : nil },
                    set: { if model.selectedID == chapter.id { model.editorSelection = $0 } }
                ))
                    .font(.system(size: 17, design: .serif))
                    .lineSpacing(5)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 23)
                    .padding(.vertical, 13)
                    .focused($focus, equals: .text)
                    .disabled(model.isBusy)
                    .opacity(chapter.included ? 1 : 0.6)
                    .accessibilityLabel(appLanguage.text("Sprechtext"))
                Divider()
                HStack(spacing: 12) {
                    let bytes = selected.wrappedValue.text.utf8.count
                    let count = selected.wrappedValue.text.count
                    let duration = Formatting.duration(Formatting.listeningTime(forBytes: bytes),
                                                       approximate: true, language: appLanguage)
                    Text(count == 1 ? appLanguage.text("1 Zeichen · %@", duration)
                         : appLanguage.text("%@ Zeichen · %@", Formatting.number(count, language: appLanguage), duration))
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .monospacedDigit()
                        .help(appLanguage.text("Geschätzte Hördauer dieses Kapitels"))
                    Spacer()
                    if draft.listening.mode == .adapted {
                        Button { model.reviewPreparation() } label: {
                            Label(appLanguage.text("Hörfassung …"), systemImage: "text.badge.checkmark")
                        }
                        .disabled(!model.canReviewPreparation)
                        .help(appLanguage.text("Vorschläge der Hörfassung prüfen (⌥⌘R)"))
                    }
                    Button { model.preview() } label: {
                        Label(model.previewTitle(in: appLanguage),
                              systemImage: model.isPlaying ? "stop.fill" : "play.fill")
                    }
                    .disabled(!model.canPreview && !model.isPlaying)
                    .help(appLanguage.text("Markierten Text oder Kapitelanfang anhören (⌘R, in der Kapitelliste Leertaste für den Kapitelanfang)"))
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .id(chapter.id)
        } else {
            ContentUnavailableView(appLanguage.text("Kein Kapitel ausgewählt"), systemImage: "text.alignleft",
                                   description: Text(appLanguage.text("Wähle ein Kapitel in der Seitenleiste.")))
        }
    }
}

struct BookCover: View {
    var data: Data?
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "book.closed")
                    .font(.system(size: width * 0.39, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.accentColor.opacity(0.12).gradient)
            }
        }
        .frame(width: width, height: height)
        .clipShape(.rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }
}
