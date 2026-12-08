import AppKit
import AVFoundation
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct RecentDraft: Identifiable, Codable {
    let id: UUID
    var title: String
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case voice = "Stimme"
    case book = "Buch"
    case export = "Export"
    var id: Self { self }

    func label(in language: AppLanguage) -> String { language.text(rawValue) }
}

/// Chapter states while an audiobook is being spoken.
struct RenderState {
    var current: UUID?
    var finished: Set<UUID> = []
    var preparing: UUID?
    var preparationDetail: ((AppLanguage) -> String)?
    var spokenFraction: Double?
}

enum PreviewSource: Equatable, Sendable {
    case chapter(UUID)
    case selection(UUID)
    case original(String)
    case suggestion(String)
}

@MainActor
@Observable
final class EditorModel {
    private enum PreviewMaterial {
        case chapter(Chapter)
        case excerpt(SpeechExcerpt)
        case selection(String)
    }

    var draft: Draft? {
        didSet {
            lastSettings.rememberChanges(from: oldValue, to: draft)
            scheduleSave()
        }
    }
    private var lastSettings: LastEditorSettings { LastEditorSettings(defaults: defaults, projects: projects) }
    var selectedID: UUID? {
        didSet { if selectedID != oldValue { editorSelection = nil } }
    }
    var editorSelection: TextSelection?
    var recents: [RecentDraft] = []
    var activity: StudioActivity? {
        didSet { DockProgress.show(activity?.fraction) }
    }
    private(set) var activityStarted: Date?
    private(set) var rendering: RenderState?
    var exportResult: ExportResult?
    var chapterToRemove: UUID?
    var inspectorTab = InspectorTab.voice
    private var noticeText: ((AppLanguage) -> String)?
    var notice: String? { notice(in: .current) }
    var errorMessage: String? {
        didSet { if errorMessage == nil { errorNeedsPreparationSettings = false } }
    }
    /// Set together with `errorMessage` when the alert should lead to the API settings.
    var errorNeedsPreparationSettings = false
    private(set) var playingPreview: PreviewSource?
    var showInspector = true
    var showsBooksLibrary = false
    var preparationChapter: Chapter?

    @ObservationIgnored private let engine = VoiceEngine()
    @ObservationIgnored private let textEngine: TextPreparationEngine
    @ObservationIgnored private let preparationBackend: (PreparationRecipe) throws -> TextPreparationEngine.Backend
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var operationID: UUID?
    @ObservationIgnored private var autosave: Task<Void, Never>?
    @ObservationIgnored private var playbackTimer: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var restoreDraft = true
    @ObservationIgnored private var estimator = ProgressEstimator()
    @ObservationIgnored private let projects: URL

    init(projects: URL = AppPreferences.projectsDirectory,
         defaults: UserDefaults = .standard, textEngine: TextPreparationEngine = TextPreparationEngine(),
         preparationBackend: @escaping (PreparationRecipe) throws -> TextPreparationEngine.Backend = TextPreparationEngine.Backend.configured(for:)) {
        self.textEngine = textEngine
        self.preparationBackend = preparationBackend
        self.projects = projects
        self.defaults = defaults
    }

    var isBusy: Bool { activity != nil }
    var isPlaying: Bool { playingPreview != nil }

    var selectedChapter: Chapter? {
        draft?.book.chapters.first { $0.id == selectedID }
    }

    var selectedPreviewText: String? {
        guard let editorSelection, !editorSelection.isInsertion, let text = selectedChapter?.text else { return nil }
        let ranges: [Range<String.Index>]
        switch editorSelection.indices {
        case .selection(let range): ranges = [range]
        case .multiSelection(let selection): ranges = Array(selection.ranges)
        @unknown default: return nil
        }
        var passages: [Substring] = []
        for range in ranges {
            guard range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex,
                  let start = range.lowerBound.samePosition(in: text),
                  let end = range.upperBound.samePosition(in: text) else { return nil }
            passages.append(text[start..<end])
        }
        let words = selectedChapter?.originalSpeechText(passages.joined(separator: "\n\n")).trimmed ?? ""
        return words.isEmpty ? nil : words
    }

    var previewTitle: String { previewTitle(in: .current) }

    func previewTitle(in language: AppLanguage) -> String {
        if isPlaying { return language.text("Hörprobe stoppen") }
        return language.text(selectedPreviewText == nil ? "Hörprobe" : "Markierung probehören")
    }

    func notice(in language: AppLanguage) -> String? { noticeText?(language) }

    func showNotice(_ key: String) { noticeText = { $0.text(key) } }

    var canExport: Bool {
        guard let draft else { return false }
        return !isBusy && draft.voice.validationMessage == nil && !draft.book.metadata.title.trimmed.isEmpty
            && draft.book.chapters.contains { $0.included && $0.text.contains { !$0.isWhitespace } }
    }

    var canPreview: Bool {
        !isBusy && draft?.voice.validationMessage == nil
            && selectedChapter?.text.contains { !$0.isWhitespace } == true
    }

    var canPrepareBook: Bool {
        guard !isBusy, let draft, draft.listening.options.isEnabled else { return false }
        return draft.book.chapters.contains { $0.included && !$0.text.trimmed.isEmpty }
    }

    var canPrepareAndExport: Bool { canExport && draft?.listening.options.isEnabled == true }

    /// Explains why preparing and exporting is unavailable, so a disabled action never stays unexplained.
    var prepareAndExportBlocker: String? { prepareAndExportBlocker(in: .current) }

    func prepareAndExportBlocker(in language: AppLanguage) -> String? {
        guard let draft, !isBusy else { return nil }
        if let message = draft.voice.validationMessage(in: language) { return message }
        if draft.book.metadata.title.trimmed.isEmpty { return language.text("Gib dem Buch im Inspektor einen Titel.") }
        if !draft.book.chapters.contains(where: { $0.included && $0.text.contains { !$0.isWhitespace } }) {
            return language.text("Kein enthaltenes Kapitel enthält Text.")
        }
        if !draft.listening.options.isEnabled {
            return language.text("Aktiviere „%@“ oder %@.", language.text("Sprechtext bearbeiten"), language.text("Regiehinweise"))
        }
        return nil
    }

    /// Checks the cloud key before a long run starts, so a missing key does not surface only after
    /// the save panel and after loading the voice model.
    private func preparationKeyIsReady(for draft: Draft, preparing: Bool) -> Bool {
        let listening = draft.listening
        guard preparing || listening.mode == .adapted, listening.options.isEnabled, listening.provider != .local else { return true }
        do {
            _ = try preparationBackend(listening.recipe)
            return true
        } catch {
            errorMessage = error.localizedDescription
            errorNeedsPreparationSettings = true
            return false
        }
    }

    var canReviewPreparation: Bool {
        !isBusy && draft?.listening.mode == .adapted && selectedChapter?.text.contains { !$0.isWhitespace } == true
    }

    var hasBooksApp: Bool { Self.booksApp != nil }

    private static var booksApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iBooksX")
    }

    func restore() {
        guard restoreDraft else { return }
        restoreDraft = false
        if let stored = defaults.data(forKey: "recentProjects"),
           let decoded = try? JSONDecoder().decode([RecentDraft].self, from: stored) {
            recents = decoded
        }
        lastSettings.migratePreviousInstallation(from: recents.map(\.id))
        guard AppPreferences.shouldRestoreLastProject(in: defaults), draft == nil, operation == nil, let recent = recents.first else { return }
        reopen(recent)
    }

    func chooseBook() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Book.Format.allCases.map(\.contentType)
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.text("Öffnen")
        panel.message = L10n.text("Wähle ein EPUB, PDF, Markdown- oder Word-Dokument (.docx).")
        if panel.runModal() == .OK, let url = panel.url { importBook(url) }
    }

    func importBook(_ url: URL, accessThrough folder: URL? = nil) {
        guard operation == nil else {
            errorMessage = L10n.text("Unterbrich den laufenden Vorgang, bevor du ein weiteres Buch öffnest.")
            return
        }
        restore()
        preparationChapter = nil
        stopPlayback()
        let id = begin("Buch lesen …", detail: url.lastPathComponent, kind: .importing)
        let progress: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.accepts(id) else { return }
                self.show(StudioActivity(titleKey: "Buch lesen …", detail: { _ in url.lastPathComponent }, fraction: fraction, kind: .importing),
                          work: (fraction, 1))
            }
        }
        let parser = Task.detached(priority: .userInitiated) {
            let access = folder?.startAccessingSecurityScopedResource() == true
            defer { if access { folder?.stopAccessingSecurityScopedResource() } }
            return try BookImport.read(url, progress: progress)
        }
        operation = Task { [weak self] in
            guard let self else { return }
            defer { self.end(id) }
            do {
                let book = try await withTaskCancellationHandler {
                    try await parser.value
                } onCancel: {
                    parser.cancel()
                }
                try Task.checkCancellation()
                guard self.saveNow() else { return }
                self.draft = self.lastSettings.newDraft(for: book)
                self.selectedID = book.chapters.first?.id
                self.inspectorTab = .voice
                self.saveNow()
            } catch {
                self.report(error, cancellation: "Import unterbrochen.")
            }
        }
    }

    func reopen(_ recent: RecentDraft) {
        guard !isBusy, draft?.id != recent.id else { return }
        do {
            let url = workspace(recent.id).appendingPathComponent("Projekt.json")
            let decoder = JSONDecoder()
            decoder.userInfo[BookFigure.directoryKey] = url.deletingLastPathComponent().appendingPathComponent("Abbildungen")
            var decoded = try decoder.decode(Draft.self, from: Data(contentsOf: url))
            decoded.recoverUnassignedReviews()
            guard saveNow() else { return }
            stopPlayback()
            preparationChapter = nil
            draft = decoded
            selectedID = decoded.book.chapters.first?.id
            noticeText = nil
            saveNow()
        } catch {
            errorMessage = L10n.text("„%@“ konnte nicht geöffnet werden. %@", recent.title, error.localizedDescription)
        }
    }

    func closeProject() {
        guard !isBusy, draft != nil, saveNow() else { return }
        stopPlayback()
        preparationChapter = nil
        draft = nil
        selectedID = nil
        noticeText = nil
    }

    func chapter(_ id: UUID) -> Chapter? { draft?.book.chapters.first { $0.id == id } }

    func deleteProject(_ id: UUID) {
        guard !isBusy, draft?.id != id else { return }
        do {
            let folder = workspace(id)
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
            recents.removeAll { $0.id == id }
            defaults.set(try JSONEncoder().encode(recents), forKey: "recentProjects")
        } catch {
            errorMessage = L10n.text("Das Projekt konnte nicht gelöscht werden. %@", error.localizedDescription)
        }
    }

    func selectAdjacentChapter(_ offset: Int) {
        guard let chapters = draft?.book.chapters, !chapters.isEmpty else { return }
        guard let index = chapters.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = offset < 0 ? chapters.last?.id : chapters.first?.id
            return
        }
        selectedID = chapters[min(chapters.count - 1, max(0, index + offset))].id
    }

    func toggleIncluded() {
        guard !isBusy, var chapter = selectedChapter else { return }
        chapter.included.toggle()
        changeChapter(chapter)
    }

    func requestRemoveChapter(_ id: UUID? = nil) {
        guard !isBusy, let id = id ?? selectedID, chapter(id) != nil else { return }
        chapterToRemove = id
    }

    func removeChapter(_ id: UUID) {
        guard !isBusy, let chapters = draft?.book.chapters, let index = chapters.firstIndex(where: { $0.id == id }) else { return }
        draft?.book.chapters.remove(at: index)
        if selectedID == id, let remaining = draft?.book.chapters, !remaining.isEmpty {
            selectedID = remaining[min(index, remaining.count - 1)].id
        } else if draft?.book.chapters.isEmpty == true {
            selectedID = nil
        }
        chapterToRemove = nil
    }

    func moveChapters(from source: IndexSet, to destination: Int) {
        guard !isBusy else { return }
        draft?.book.chapters.move(fromOffsets: source, toOffset: destination)
    }

    /// Stores the current voice and pauses as the starting point for books opened later.
    func saveVoiceAsDefault() {
        guard let draft else { return }
        lastSettings.saveVoiceAndPauses(from: draft)
        showNotice("Stimme und Pausen gelten jetzt für neu geöffnete Bücher.")
    }

    func changeChapter(_ chapter: Chapter) {
        guard !isBusy, let index = draft?.book.chapters.firstIndex(where: { $0.id == chapter.id }) else { return }
        if draft?.replaceChapter(at: index, with: chapter) == true {
            noticeText = { $0.text("Prüfe in der Hörfassung von „%@“ die Zuordnung früherer Abschnitte.", chapter.title) }
        }
    }

    func addChapter() {
        guard !isBusy, draft != nil else { return }
        let chapter = Chapter(title: L10n.text("Neues Kapitel"), text: "")
        draft?.book.chapters.append(chapter)
        selectedID = chapter.id
    }

    func moveChapter(_ id: UUID, by offset: Int) {
        guard !isBusy, let chapters = draft?.book.chapters, let index = chapters.firstIndex(where: { $0.id == id }),
              chapters.indices.contains(index + offset) else { return }
        draft?.book.chapters.swapAt(index, index + offset)
    }

    func chooseCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = L10n.text("Übernehmen")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard let cover = CoverImage.jpeg(from: data) else {
                throw StudioError.localized("Diese Datei konnte nicht als Cover gelesen werden.")
            }
            draft?.book.cover = cover
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func chooseCheckpoint() {
        guard let kind = draft?.voice.model else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L10n.text("Modell verwenden")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try VoiceEngine.validateCheckpoint(url, for: kind)
            draft?.voice.localCheckpoint = url
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func chooseReference() {
        guard let id = draft?.id else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.prompt = L10n.text("Stimmprobe verwenden")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let audio = try AVAudioFile(forReading: url)
            let duration = Double(audio.length) / audio.processingFormat.sampleRate
            guard (2.5...30).contains(duration) else {
                throw StudioError.localized("Wähle eine Stimmprobe von ungefähr 3 bis 30 Sekunden.")
            }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let filename = "Stimmprobe-\(data.sha256).\(url.pathExtension.lowercased())"
            let directory = workspace(id)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
            draft?.voice.reference = ReferenceAudio(file: filename, name: url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func preview(chapterOnly: Bool = false) {
        if isPlaying { stopPlayback(); return }
        guard canPreview, let draft, let chapter = selectedChapter else { return }
        if !chapterOnly, let text = selectedPreviewText {
            requestPreview(draft, material: .selection(text), source: .selection(chapter.id))
        } else {
            requestPreview(draft, material: .chapter(chapter), source: .chapter(chapter.id))
        }
    }

    func reviewPreparation() {
        guard canReviewPreparation, let chapter = selectedChapter else { return }
        stopPlayback()
        noticeText = nil
        preparationChapter = chapter
    }

    func prepareSections(_ sections: [PreparationSection], regenerate: Bool = false) {
        startPreparation(sections: sections, regenerate: regenerate, automatically: false)
    }

    func prepareBook(automatically: Bool) {
        guard canPrepareBook, let current = draft, preparationKeyIsReady(for: current, preparing: true) else { return }
        if automatically { draft?.listening.mode = .adapted }
        startPreparation(sections: nil, regenerate: false, automatically: automatically)
    }

    private func preparationRun(for draft: Draft) -> BookPreparationRun {
        BookPreparationRun(listening: draft.listening, engine: textEngine) { [self] recipe in
            let backend = try preparationBackend(recipe)
            if recipe.provider == .local { await engine.unload() }
            else { await textEngine.unload() }
            return backend
        } checkpoint: { [self] listening in
            guard self.draft?.id == draft.id else { throw CancellationError() }
            self.draft?.listening = listening
            guard saveNow() else { throw StudioError.message(errorMessage ?? L10n.text("Hörfassung konnte nicht gespeichert werden.")) }
        }
    }

    private func startPreparation(sections: [PreparationSection]?, regenerate: Bool, automatically: Bool) {
        guard !isBusy, let draft, draft.listening.mode == .adapted, draft.listening.options.isEnabled else { return }
        stopPlayback()
        guard saveNow() else { return }
        let run = preparationRun(for: draft)
        let id = begin("Textaufbereitung vorbereiten …", kind: .preparing)
        operation = Task { [weak self] in
            guard let self else { return }
            let activityToken = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: L10n.text("Textaufbereitung"))
            defer {
                ProcessInfo.processInfo.endActivity(activityToken)
                self.end(id)
            }
            do {
                let targets: [PreparationSection]
                if let sections { targets = sections }
                else { targets = try await self.preparationTargets(in: draft) }
                try await run.process(targets, purpose: automatically ? .automatic : .suggestions, regenerate: regenerate,
                                      skipInvalid: sections == nil || targets.count > 1) { step in
                    guard self.accepts(id) else { return }
                    let title = automatically ? "Hörfassung aufbereiten …" : "Vorschläge erstellen …"
                    self.showPreparation(step, title: title)
                }
                if run.generated == 0 && run.accepted == 0 && run.rejected == 0 {
                    self.showNotice("Die Aufbereitung ist auf dem aktuellen Stand.")
                } else {
                    let (accepted, generated, rejected) = (run.accepted, run.generated, run.rejected)
                    self.noticeText = { language in
                        let summary = automatically
                            ? language.text(accepted == 1 ? "%lld Abschnitt übernommen." : "%lld Abschnitte übernommen.", accepted)
                            : language.text(generated == 1 ? "%lld Vorschlag erstellt." : "%lld Vorschläge erstellt.", generated)
                        guard rejected > 0 else { return summary }
                        let missing = language.text(rejected == 1 ? "%lld Abschnitt ohne gültigen Vorschlag."
                                                   : "%lld Abschnitte ohne gültigen Vorschlag.", rejected)
                        return summary + " " + missing
                    }
                }
            } catch {
                self.report(error, cancellation: "Aufbereitung unterbrochen. Erneut starten, um fortzufahren.")
            }
        }
    }

    private func preparationTargets(in draft: Draft, chapter: Chapter? = nil) async throws -> [PreparationSection] {
        let scan = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            if let chapter { return draft.preparationSections(in: chapter) }
            return try draft.preparationSectionsForBook()
        }
        return try await withTaskCancellationHandler { try await scan.value } onCancel: { scan.cancel() }
    }

    private func showPreparation(_ step: BookPreparationRun.Progress, title: String) {
        let detail: (AppLanguage) -> String = {
            $0.text("Abschnitt %lld von %lld · %@", step.index + 1, step.count, step.section.chapterTitle)
        }
        if let loading = step.loading {
            show(StudioActivity(titleKey: loading, detail: detail, fraction: step.fraction, kind: .loading),
                 work: step.fraction.map { ($0, 1) }, phase: loading)
        } else {
            show(StudioActivity(titleKey: title, detail: detail, fraction: Double(step.index) / Double(step.count), kind: .preparing),
                 work: (Double(step.index), Double(step.count)), phase: "aufbereitung")
        }
    }

    func acceptPreparation(_ section: PreparationSection) {
        guard !isBusy, let listening = draft?.listening,
              let edit = listening.edits[section.id]?.suggestion(matching: listening.recipe, for: section)?.forReading(listening.options, section: section),
              edit.changes(section) else { return }
        draft?.listening.edits[section.id]?.accepted = edit
        draft?.listening.edits[section.id]?.manualChoice = .init(recipe: listening.recipe, context: section.contextKey)
        saveNow()
    }

    func useOriginal(_ section: PreparationSection) {
        guard !isBusy, let recipe = draft?.listening.recipe else { return }
        var record = draft?.listening.edits[section.id] ?? SectionReview()
        record.accepted = nil
        record.manualChoice = .init(recipe: recipe, context: section.contextKey)
        draft?.listening.edits[section.id] = record
        saveNow()
    }

    func preview(_ section: PreparationSection, proposal: Bool) {
        let source = proposal ? PreviewSource.suggestion(section.id) : .original(section.id)
        if playingPreview == source { stopPlayback(); return }
        guard !isBusy, let draft, draft.voice.validationMessage == nil else { return }
        let excerpt: SpeechExcerpt
        if proposal {
            guard let edit = draft.preparation?.edits[section.id]?.suggestion?.forReading(draft.listening.options, section: section),
                  !edit.text.isEmpty else { return }
            excerpt = SpeechExcerpt(text: edit.text, direction: edit.direction)
        } else {
            guard !section.originalText.isEmpty else { return }
            excerpt = SpeechExcerpt(text: section.originalText)
        }
        requestPreview(draft, material: .excerpt(excerpt), source: source)
    }

    private func requestPreview(_ draft: Draft, material: PreviewMaterial, source: PreviewSource) {
        stopPlayback()
        saveNow()
        let id = begin("Hörprobe vorbereiten …", kind: .speaking)
        let directory = workspace(draft.id)
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                await self.textEngine.unload()
                let update = self.progress(for: id)
                let clips: [URL]
                switch material {
                case .chapter(let chapter):
                    clips = try await self.engine.preview(draft, chapter: chapter, workspace: directory, update: update)
                case .excerpt(let excerpt):
                    clips = try await self.engine.previewPassage(draft, excerpt: excerpt, workspace: directory, update: update)
                case .selection(let text):
                    clips = try await self.engine.preview(draft, selectedText: text, workspace: directory, update: update)
                }
                try Task.checkCancellation()
                try self.play(clips, source: source)
            } catch {
                self.report(error, cancellation: "Hörprobe unterbrochen.")
            }
            self.end(id)
        }
    }

    func chooseExport(preparing: Bool = false) {
        guard preparing ? canPrepareAndExport : canExport, let draft,
              preparationKeyIsReady(for: draft, preparing: preparing) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "m4b", conformingTo: .audio) ?? .audio]
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.text(preparing ? "Aufbereiten und einsprechen" : "Exportieren")
        panel.title = L10n.text(preparing ? "Hörfassung als M4B sichern" : "Hörbuch exportieren")
        let folder = draft.lastExport?.deletingLastPathComponent() ?? AppPreferences.exportFolder
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        panel.nameFieldStringValue = Self.filename(for: draft) + ".m4b"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        export(to: url, existingFile: .replace, addToBooks: AppPreferences.addToBooks && hasBooksApp, preparing: preparing)
    }

    /// Exports into the export folder from the settings and adds the audiobook to Apple Books.
    func exportToBooks() {
        guard canExport, let draft, preparationKeyIsReady(for: draft, preparing: false) else { return }
        guard hasBooksApp else {
            errorMessage = L10n.text("Apple Bücher konnte auf diesem Mac nicht gefunden werden.")
            return
        }
        let folder = AppPreferences.exportFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            errorMessage = L10n.text("Der Exportordner „%@“ konnte nicht angelegt werden. %@", folder.lastPathComponent, error.localizedDescription)
            return
        }
        export(to: folder.appendingPathComponent(Self.filename(for: draft) + ".m4b"),
               existingFile: .useNumberedName, addToBooks: true)
    }

    private static func filename(for draft: Draft) -> String {
        let title = draft.book.metadata.title.trimmed.replacingOccurrences(of: "/", with: "–")
            .replacingOccurrences(of: ":", with: " –")
        return String(title.prefix(160))
    }

    func cancel() {
        guard let operation, activity?.cancelling != true else { return }
        activity?.cancelling = true
        activity?.finish = nil
        operation.cancel()
    }

    func finishOperationForTermination() async -> Bool {
        cancel()
        await operation?.value
        return saveNow()
    }

    func addToBooks(_ url: URL) {
        Task {
            do {
                try await handOffToBooks(url)
                noticeText = { $0.text("„%@“ an Apple Bücher übergeben.", url.deletingPathExtension().lastPathComponent) }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func handOffToBooks(_ url: URL, activate: Bool = true) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw StudioError.localized("Die exportierte Datei befindet sich nicht mehr an diesem Ort.")
        }
        guard let books = Self.booksApp else {
            throw StudioError.localized("Apple Bücher konnte auf diesem Mac nicht gefunden werden.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activate
        do {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: books, configuration: configuration)
        } catch {
            throw StudioError.message(L10n.text("Apple Bücher konnte das Hörbuch nicht übernehmen. %@", error.localizedDescription))
        }
    }

    @discardableResult
    func saveNow() -> Bool {
        autosave?.cancel()
        autosave = nil
        guard let draft else { return true }
        do {
            let directory = workspace(draft.id)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.userInfo[BookFigure.directoryKey] = directory.appendingPathComponent("Abbildungen")
            let bytes = try encoder.encode(draft)
            try bytes.write(to: directory.appendingPathComponent("Projekt.json"), options: .atomic)
            let recent = RecentDraft(id: draft.id, title: draft.book.metadata.title)
            recents.removeAll { $0.id == draft.id }
            recents.insert(recent, at: 0)
            defaults.set(try JSONEncoder().encode(recents), forKey: "recentProjects")
            return true
        } catch {
            errorMessage = L10n.text("Das Projekt konnte nicht lokal gespeichert werden. %@", error.localizedDescription)
            return false
        }
    }

    private func scheduleSave() {
        autosave?.cancel()
        autosave = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
                self?.saveNow()
            } catch {}
        }
    }

    func export(to destination: URL, existingFile: AudiobookExport.ExistingFilePolicy, addToBooks: Bool, preparing: Bool = false) {
        guard preparing ? canPrepareAndExport : canExport else { return }
        if preparing { draft?.listening.mode = .adapted }
        guard let draft else { return }
        stopPlayback()
        guard saveNow() else { return }
        requestNotificationPermission()
        let id = begin("Hörbuch vorbereiten …", kind: .loading)
        rendering = RenderState()
        exportResult = nil
        let directory = workspace(draft.id)
        let bitrate = AppPreferences.bitrate
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let summary = try await self.renderBook(draft, workspace: directory, to: destination, bitrate: bitrate,
                                                        existingFile: existingFile, id: id)
                self.draft?.lastExport = summary.url
                self.saveNow()
                let size = (try? summary.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                var result = ExportResult(url: summary.url, title: draft.book.metadata.title, author: draft.book.metadata.author,
                                          cover: draft.book.cover, duration: summary.duration, chapters: summary.chapters,
                                          bytes: size, addedToBooks: false)
                if addToBooks {
                    do {
                        try await self.handOffToBooks(summary.url, activate: false)
                        result.addedToBooks = true
                    } catch {
                        result.booksError = error.localizedDescription
                    }
                }
                self.exportResult = result
                self.showNotice(result.addedToBooks ? "Hörbuch exportiert und an Apple Bücher übergeben." : "Hörbuch exportiert.")
                self.announce(result)
            } catch {
                self.report(error, cancellation: "Export unterbrochen. Fertige Hörfassungen und Sprachabschnitte sind für den nächsten Export gespeichert.")
            }
            self.rendering = nil
            self.end(id)
        }
    }

    private func renderBook(_ draft: Draft, workspace: URL, to destination: URL, bitrate: Int,
                            existingFile: AudiobookExport.ExistingFilePolicy, id: UUID) async throws -> RenderSummary {
        var source = draft
        var prepareChapter: VoiceEngine.PrepareChapter?
        if draft.listening.mode == .adapted && draft.listening.options.isEnabled {
            let run = preparationRun(for: draft)
            if run.recipe.provider == .local {
                let sections = try await preparationTargets(in: draft)
                try await run.process(sections, purpose: .export) { step in
                    guard self.accepts(id) else { return }
                    self.rendering?.preparing = step.section.chapterID
                    self.showPreparation(step, title: "Hörfassung auf diesem Mac vorbereiten …")
                }
                rendering?.preparing = nil
                source.listening = run.listening
            } else {
                prepareChapter = { chapter in
                    try await self.prepareForSpeech(chapter, in: draft, run: run, id: id)
                }
            }
        }
        await textEngine.unload()
        try Task.checkCancellation()
        return try await engine.render(source, workspace: workspace, to: destination, bitrate: bitrate,
                                       existingFile: existingFile, prepareChapter: prepareChapter, update: progress(for: id))
    }

    private func prepareForSpeech(_ chapter: Chapter, in draft: Draft, run: BookPreparationRun, id: UUID) async throws -> [SpeechExcerpt] {
        let sections = try await preparationTargets(in: draft, chapter: chapter)
        defer {
            rendering?.preparing = nil
            rendering?.preparationDetail = nil
            activity?.concurrentPreparation = nil
        }
        try await run.process(sections, purpose: .export) { step in
            guard self.accepts(id) else { return }
            let provider = run.recipe.provider
            let detail: (AppLanguage) -> String = { language in
                language.text("%@ · %@ · Abschnitt %lld von %lld", provider.label(in: language), chapter.title, step.index + 1, step.count)
            }
            self.rendering?.preparing = chapter.id
            self.rendering?.preparationDetail = detail
            if self.rendering?.current != nil {
                self.activity?.concurrentPreparation = detail
            } else {
                self.show(StudioActivity(titleKey: "Kapitel wird aufbereitet …", detail: detail,
                                         fraction: self.rendering?.spokenFraction, kind: .preparing))
            }
        }
        var prepared = draft
        prepared.listening = run.listening
        return prepared.speech(in: chapter, sections: sections)
    }

    private func progress(for id: UUID) -> VoiceEngine.Update {
        { [weak self] progress in
            guard let self, self.accepts(id) else { return }
            switch progress {
            case .preparing(let title, let fraction):
                self.show(StudioActivity(titleKey: title, fraction: fraction), work: fraction.map { ($0, 1) }, phase: title)
            case .loading(let model, let fraction):
                self.show(StudioActivity(titleKey: "%@ laden …", loadingModel: model, fraction: fraction, kind: .loading),
                          work: fraction.map { ($0, 1) }, phase: model.rawValue)
            case .speaking(let speech) where speech.chapterID == nil:
                let detail: ((AppLanguage) -> String)? = speech.total > 1 ? {
                    $0.text("Abschnitt %lld von %lld", speech.finished + 1, speech.total)
                } : nil
                self.show(StudioActivity(titleKey: "Hörprobe sprechen …", detail: detail, kind: .speaking))
            case .speaking(let speech):
                self.rendering?.spokenFraction = speech.fractionCompleted
                if var state = self.rendering, state.current != speech.chapterID {
                    if let current = state.current { state.finished.insert(current) }
                    state.current = speech.chapterID
                    self.rendering = state
                }
                if speech.finished == speech.total, let current = speech.chapterID {
                    self.rendering?.finished.insert(current)
                    self.rendering?.current = nil
                }
                let detail: (AppLanguage) -> String = { language in
                    let section = speech.total == 0 ? language.text("ohne Sprechtext")
                        : language.text("Abschnitt %lld von %lld", min(speech.total, speech.finished + 1), speech.total)
                    return language.text("Kapitel %lld von %lld · %@", speech.chapterNumber, speech.chapterCount, section)
                }
                let activity = StudioActivity(titleKey: "Sprache erzeugen …", detail: detail,
                                              fraction: speech.fractionCompleted,
                                              kind: .speaking, speed: speech.realtimeFactor)
                self.show(activity, work: speech.pendingTotal > 0 ? (Double(speech.pendingDone), Double(speech.pendingTotal)) : nil,
                          phase: "sprache")
                if speech.countsCurrentChapter && speech.finished == speech.total,
                   let next = self.rendering?.preparationDetail {
                    self.show(StudioActivity(titleKey: "Nächstes Kapitel wird aufbereitet …", detail: next,
                                             fraction: speech.fractionCompleted, kind: .preparing))
                }
            case .exporting:
                self.show(StudioActivity(titleKey: "M4B-Datei schreiben …", kind: .writing))
            }
        }
    }

    private func show(_ next: StudioActivity, work: (done: Double, total: Double)? = nil, phase: String? = nil) {
        var next = next
        if rendering?.current != nil { next.concurrentPreparation = rendering?.preparationDetail }
        if activity?.cancelling == true {
            next.cancelling = true
        } else if let work {
            next.finish = estimator.finish(phase: phase ?? next.titleKey, done: work.done, total: work.total)
        }
        activity = next
    }

    private func requestNotificationPermission() {
        guard defaults.bool(forKey: AppPreferences.Key.notifyWhenDone) else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func announce(_ result: ExportResult) {
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
        guard defaults.bool(forKey: AppPreferences.Key.notifyWhenDone) else { return }
        let content = UNMutableNotificationContent()
        content.title = L10n.text("Hörbuch fertig")
        content.body = L10n.text(result.addedToBooks ? "„%@“ · %@ · an Apple Bücher übergeben" : "„%@“ · %@",
                                result.title, Formatting.duration(result.duration))
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: result.id.uuidString, content: content, trigger: nil))
    }

    private func workspace(_ id: UUID) -> URL { projects.appendingPathComponent(id.uuidString, isDirectory: true) }

    private func begin(_ title: String, detail: String? = nil, kind: StudioActivity.Kind = .general) -> UUID {
        let id = UUID()
        operationID = id
        estimator.reset()
        activityStarted = .now
        activity = StudioActivity(titleKey: title, detail: detail.map { detail in { _ in detail } }, kind: kind)
        noticeText = nil
        return id
    }

    private func accepts(_ id: UUID) -> Bool { operationID == id && operation?.isCancelled != true }

    private func end(_ id: UUID) {
        guard operationID == id else { return }
        operation = nil
        operationID = nil
        activity = nil
        activityStarted = nil
    }

    private func report(_ error: Error, cancellation: String) {
        if error is CancellationError || Task.isCancelled {
            showNotice(cancellation)
        } else {
            errorMessage = error.localizedDescription
        }
    }

    private func play(_ clips: [URL], source: PreviewSource) throws {
        stopPlayback()
        guard let first = clips.first else { throw StudioError.localized("Die Hörprobe enthält keinen Sprechtext.") }
        try playClip(first)
        playingPreview = source
        playbackTimer = Task { [weak self] in
            var remaining = clips.dropFirst().makeIterator()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self else { return }
                if self.player?.isPlaying != true {
                    guard let next = remaining.next() else {
                        self.stopPlayback()
                        return
                    }
                    do { try self.playClip(next) }
                    catch {
                        self.errorMessage = error.localizedDescription
                        self.stopPlayback()
                        return
                    }
                }
            }
        }
    }

    private func playClip(_ url: URL) throws {
        let audio = try AVAudioPlayer(contentsOf: url)
        guard audio.play() else { throw StudioError.localized("Die Hörprobe konnte nicht abgespielt werden.") }
        player = audio
    }

    func stopPlayback() {
        playbackTimer?.cancel()
        playbackTimer = nil
        player?.stop()
        player = nil
        playingPreview = nil
    }
}
