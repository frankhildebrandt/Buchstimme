import AppKit
import AVFoundation
import Foundation
import Observation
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
}

/// Chapter states while an audiobook is being spoken.
struct RenderState {
    var current: UUID?
    var finished: Set<UUID> = []
}

enum PreviewSource: Equatable, Sendable {
    case chapter(UUID)
    case original(String)
    case suggestion(String)
}

@MainActor
@Observable
final class EditorModel {
    private enum PreviewMaterial {
        case chapter(Chapter)
        case excerpt(SpeechExcerpt)
    }

    var draft: Draft? {
        didSet { scheduleSave() }
    }
    var selectedID: UUID?
    var recents: [RecentDraft] = []
    var activity: StudioActivity? {
        didSet { DockProgress.show(activity?.fraction) }
    }
    private(set) var activityStarted: Date?
    private(set) var rendering: RenderState?
    var exportResult: ExportResult?
    var chapterToRemove: UUID?
    var inspectorTab = InspectorTab.voice
    var notice: String?
    var errorMessage: String?
    private(set) var playingPreview: PreviewSource?
    var showInspector = true
    var showsBooksLibrary = false
    var preparationChapter: Chapter?

    @ObservationIgnored private let engine = VoiceEngine()
    @ObservationIgnored private let textEngine = TextPreparationEngine()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var operationID: UUID?
    @ObservationIgnored private var autosave: Task<Void, Never>?
    @ObservationIgnored private var playbackTimer: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var restoreDraft = true
    @ObservationIgnored private var estimator = ProgressEstimator()
    @ObservationIgnored private let projects: URL

    init(projects: URL = URL.applicationSupportDirectory.appendingPathComponent("Buchstimme/Projekte", isDirectory: true),
         defaults: UserDefaults = .standard) {
        self.projects = projects
        self.defaults = defaults
    }

    var isBusy: Bool { activity != nil }
    var isPlaying: Bool { playingPreview != nil }

    var selectedChapter: Chapter? {
        draft?.book.chapters.first { $0.id == selectedID }
    }

    var canExport: Bool {
        guard let draft else { return false }
        return !isBusy && draft.voice.validationMessage == nil && !draft.book.metadata.title.trimmed.isEmpty
            && draft.book.chapters.contains { $0.included && $0.text.contains { !$0.isWhitespace } }
    }

    var canPreview: Bool {
        !isBusy && draft?.voice.validationMessage == nil
            && selectedChapter?.text.contains { !$0.isWhitespace } == true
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
        guard AppPreferences.restoreLastProject, draft == nil, operation == nil, let recent = recents.first else { return }
        reopen(recent)
    }

    func chooseBook() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.epub, .pdf]
        panel.allowsMultipleSelection = false
        panel.prompt = "Öffnen"
        panel.message = "Wähle eine EPUB- oder PDF-Datei."
        if panel.runModal() == .OK, let url = panel.url { importBook(url) }
    }

    func importBook(_ url: URL, accessThrough folder: URL? = nil) {
        guard operation == nil else {
            errorMessage = "Unterbrich den laufenden Vorgang, bevor du ein weiteres Buch öffnest."
            return
        }
        restore()
        preparationChapter = nil
        stopPlayback()
        let id = begin("Buch lesen …", detail: url.lastPathComponent, kind: .importing)
        let progress: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.accepts(id) else { return }
                self.show(StudioActivity(title: "Buch lesen …", detail: url.lastPathComponent, fraction: fraction, kind: .importing),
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
            do {
                let book = try await withTaskCancellationHandler {
                    try await parser.value
                } onCancel: {
                    parser.cancel()
                }
                try Task.checkCancellation()
                self.saveNow()
                self.draft = Draft.new(for: book)
                self.selectedID = book.chapters.first?.id
                self.inspectorTab = .voice
                self.saveNow()
            } catch {
                self.report(error, cancellation: "Import unterbrochen.")
            }
            self.end(id)
        }
    }

    func reopen(_ recent: RecentDraft) {
        guard !isBusy, draft?.id != recent.id else { return }
        do {
            let url = workspace(recent.id).appendingPathComponent("Projekt.json")
            let decoded = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: url))
            saveNow()
            stopPlayback()
            preparationChapter = nil
            draft = decoded
            selectedID = decoded.book.chapters.first?.id
            notice = nil
            saveNow()
        } catch {
            errorMessage = "„\(recent.title)“ konnte nicht geöffnet werden. \(error.localizedDescription)"
        }
    }

    func closeProject() {
        guard !isBusy, draft != nil else { return }
        saveNow()
        stopPlayback()
        preparationChapter = nil
        draft = nil
        selectedID = nil
        notice = nil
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
            errorMessage = "Das Projekt konnte nicht gelöscht werden. \(error.localizedDescription)"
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
        AppPreferences.voiceDefaults = draft.voice
        AppPreferences.outputDefaults = draft.output
        notice = "Stimme und Pausen gelten jetzt für neu geöffnete Bücher."
    }

    func changeChapter(_ chapter: Chapter) {
        guard let index = draft?.book.chapters.firstIndex(where: { $0.id == chapter.id }) else { return }
        draft?.book.chapters[index] = chapter
    }

    func addChapter() {
        guard !isBusy, draft != nil else { return }
        let chapter = Chapter(title: "Neues Kapitel", text: "")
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
        panel.prompt = "Übernehmen"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard let cover = CoverImage.jpeg(from: data) else {
                throw StudioError.message("Diese Datei konnte nicht als Cover gelesen werden.")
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
        panel.prompt = "Modell verwenden"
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
        panel.prompt = "Stimmprobe verwenden"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let audio = try AVAudioFile(forReading: url)
            let duration = Double(audio.length) / audio.processingFormat.sampleRate
            guard (2.5...30).contains(duration) else {
                throw StudioError.message("Wähle eine Stimmprobe von ungefähr 3 bis 30 Sekunden.")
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

    func preview() {
        if isPlaying { stopPlayback(); return }
        guard canPreview, let draft, let chapter = selectedChapter else { return }
        requestPreview(draft, material: .chapter(chapter), source: .chapter(chapter.id))
    }

    func reviewPreparation() {
        guard canReviewPreparation, let chapter = selectedChapter else { return }
        stopPlayback()
        notice = nil
        preparationChapter = chapter
    }

    func prepareSections(_ sections: [PreparationSection], regenerate: Bool = false) {
        startPreparation(sections: sections, regenerate: regenerate, automatically: false)
    }

    func prepareBook(automatically: Bool) {
        startPreparation(sections: nil, regenerate: false, automatically: automatically)
    }

    private func startPreparation(sections: [PreparationSection]?, regenerate: Bool, automatically: Bool) {
        guard !isBusy, let draft, draft.listening.mode == .adapted, draft.listening.options.isEnabled else { return }
        stopPlayback()
        saveNow()
        let recipe = draft.listening.recipe
        let id = begin("Textaufbereitung vorbereiten …", kind: .preparing)
        operation = Task { [weak self] in
            guard let self else { return }
            let activityToken = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Textaufbereitung")
            var listening = draft.listening
            var unsaved = 0
            var nextSave = ContinuousClock.now + .seconds(15)
            defer {
                if unsaved > 0 {
                    self.draft?.listening = listening
                    self.saveNow()
                }
                ProcessInfo.processInfo.endActivity(activityToken)
                self.end(id)
            }

            do {
                let targets = try await self.preparationTargets(sections, in: draft)
                let requested = targets.filter { section in
                    if regenerate { return true }
                    let record = listening.edits[section.id]
                    guard let known = record?.suggestion(matching: recipe) else { return true }
                    let proposed = known.changes(section) ? known : nil
                    return automatically && record?.accepted != proposed
                }
                guard !requested.isEmpty else {
                    self.notice = "Die Aufbereitung ist auf dem aktuellen Stand."
                    return
                }

                var backend: TextPreparationEngine.Backend?
                var generated = 0
                var accepted = 0
                var rejected = 0
                for (index, section) in requested.enumerated() {
                    try Task.checkCancellation()
                    let step = "Abschnitt \(index + 1) von \(requested.count) · \(section.chapterTitle)"
                    let progress = Double(index) / Double(requested.count)
                    let title = automatically ? "Hörfassung aufbereiten …" : "Vorschläge erstellen …"
                    self.show(StudioActivity(title: title, detail: step, fraction: progress, kind: .preparing),
                              work: (Double(index), Double(requested.count)), phase: "aufbereitung")
                    var record = listening.edits[section.id] ?? SectionReview()
                    let edit: ListeningEdit

                    if !regenerate, let known = record.suggestion(matching: recipe) {
                        edit = known
                    } else {
                        let configured: TextPreparationEngine.Backend
                        if let backend {
                            configured = backend
                        } else {
                            configured = try TextPreparationEngine.Backend.configured(for: recipe)
                            if recipe.provider == .local { await self.engine.unload() }
                            else { await self.textEngine.unload() }
                            backend = configured
                        }
                        do {
                            edit = try await self.textEngine.prepare(section, using: configured, options: recipe.options) {
                                [weak self] title, fraction in
                                guard let self, self.accepts(id) else { return }
                                self.show(StudioActivity(title: title, detail: step, fraction: fraction, kind: .loading),
                                          work: fraction.map { ($0, 1) }, phase: title)
                            }
                        } catch is InvalidPreparation where sections == nil || requested.count > 1 {
                            rejected += 1
                            continue
                        }
                        try Task.checkCancellation()
                        record.suggestion = edit
                        record.preparedWith = recipe
                        generated += 1
                    }

                    let proposed = edit.changes(section) ? edit : nil
                    if automatically && record.accepted != proposed {
                        record.accepted = proposed
                        accepted += 1
                    }
                    listening.edits[section.id] = record
                    unsaved += 1

                    if unsaved >= 8 || ContinuousClock.now >= nextSave {
                        self.draft?.listening = listening
                        self.saveNow()
                        unsaved = 0
                        nextSave = .now + .seconds(15)
                    }
                }
                try Task.checkCancellation()
                let summary = automatically ? "\(accepted) Abschnitte übernommen." : "\(generated) Vorschläge erstellt."
                self.notice = rejected == 0 ? summary : "\(summary) \(rejected) Abschnitte ohne gültigen Vorschlag."
            } catch {
                self.report(error, cancellation: "Aufbereitung unterbrochen. Erneut starten, um fortzufahren.")
            }
        }
    }

    private func preparationTargets(_ sections: [PreparationSection]?, in draft: Draft) async throws -> [PreparationSection] {
        if let sections { return sections }
        let scan = Task.detached(priority: .userInitiated) { try draft.preparationSectionsForBook() }
        return try await withTaskCancellationHandler {
            try await scan.value
        } onCancel: {
            scan.cancel()
        }
    }

    func acceptPreparation(_ section: PreparationSection) {
        guard !isBusy, let listening = draft?.listening,
              let edit = listening.edits[section.id]?.suggestion?.forReading(listening.options, section: section),
              edit.changes(section) else { return }
        draft?.listening.edits[section.id]?.accepted = edit
        saveNow()
    }

    func useOriginal(_ section: PreparationSection) {
        guard !isBusy else { return }
        draft?.listening.edits[section.id]?.accepted = nil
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
            excerpt = SpeechExcerpt(text: section.text)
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
                let url: URL
                switch material {
                case .chapter(let chapter):
                    url = try await self.engine.preview(draft, chapter: chapter, workspace: directory, update: update)
                case .excerpt(let excerpt):
                    url = try await self.engine.preview(draft, excerpt: excerpt, workspace: directory, update: update)
                }
                try Task.checkCancellation()
                try self.play(url, source: source)
            } catch {
                self.report(error, cancellation: "Hörprobe unterbrochen.")
            }
            self.end(id)
        }
    }

    func chooseExport() {
        guard canExport, let draft else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "m4b", conformingTo: .audio) ?? .audio]
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.prompt = "Exportieren"
        panel.title = "Hörbuch exportieren"
        let folder = draft.lastExport?.deletingLastPathComponent() ?? AppPreferences.exportFolder
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        panel.nameFieldStringValue = Self.filename(for: draft) + ".m4b"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        export(draft, to: url, addToBooks: AppPreferences.addToBooks && hasBooksApp)
    }

    /// Exports into the export folder from the settings and adds the audiobook to Apple Books.
    func exportToBooks() {
        guard canExport, let draft else { return }
        guard hasBooksApp else {
            errorMessage = "Apple Bücher konnte auf diesem Mac nicht gefunden werden."
            return
        }
        let folder = AppPreferences.exportFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            errorMessage = "Der Exportordner „\(folder.lastPathComponent)“ konnte nicht angelegt werden. \(error.localizedDescription)"
            return
        }
        export(draft, to: folder.appendingPathComponent(Self.filename(for: draft) + ".m4b"), addToBooks: true)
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

    /// Hands the audiobook to Apple Books, which adds it to the library.
    func addToBooks(_ url: URL, activate: Bool = true) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "Die exportierte Datei befindet sich nicht mehr an diesem Ort."
            return
        }
        guard let books = Self.booksApp else {
            errorMessage = "Apple Bücher konnte auf diesem Mac nicht gefunden werden."
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activate
        NSWorkspace.shared.open([url], withApplicationAt: books, configuration: configuration) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    self.errorMessage = "Apple Bücher konnte das Hörbuch nicht übernehmen. \(error.localizedDescription)"
                } else if self.exportResult == nil {
                    self.notice = "„\(url.deletingPathExtension().lastPathComponent)“ an Apple Bücher übergeben."
                }
            }
        }
    }

    func saveNow() {
        autosave?.cancel()
        autosave = nil
        guard let draft else { return }
        do {
            let directory = workspace(draft.id)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bytes = try JSONEncoder().encode(draft)
            try bytes.write(to: directory.appendingPathComponent("Projekt.json"), options: .atomic)
            let recent = RecentDraft(id: draft.id, title: draft.book.metadata.title)
            recents.removeAll { $0.id == draft.id }
            recents.insert(recent, at: 0)
            defaults.set(try JSONEncoder().encode(recents), forKey: "recentProjects")
        } catch {
            errorMessage = "Das Projekt konnte nicht lokal gespeichert werden. \(error.localizedDescription)"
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

    private func export(_ draft: Draft, to destination: URL, addToBooks: Bool) {
        stopPlayback()
        saveNow()
        requestNotificationPermission()
        let id = begin("Hörbuch vorbereiten …", kind: .loading)
        rendering = RenderState()
        exportResult = nil
        let directory = workspace(draft.id)
        let bitrate = AppPreferences.bitrate
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                await self.textEngine.unload()
                let summary = try await self.engine.render(draft, workspace: directory, to: destination, bitrate: bitrate,
                                                           update: self.progress(for: id))
                self.draft?.lastExport = destination
                self.saveNow()
                let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                if addToBooks { self.addToBooks(destination, activate: false) }
                let result = ExportResult(url: destination, title: draft.book.metadata.title, author: draft.book.metadata.author,
                                          cover: draft.book.cover, duration: summary.duration, chapters: summary.chapters,
                                          bytes: size, addedToBooks: addToBooks)
                self.exportResult = result
                self.notice = addToBooks ? "Hörbuch exportiert und an Apple Bücher übergeben." : "Hörbuch exportiert."
                self.announce(result)
            } catch {
                self.report(error, cancellation: "Export unterbrochen. Fertige Sprachabschnitte bleiben gespeichert.")
            }
            self.rendering = nil
            self.end(id)
        }
    }

    private func progress(for id: UUID) -> VoiceEngine.Update {
        { [weak self] progress in
            guard let self, self.accepts(id) else { return }
            switch progress {
            case .preparing(let title, let fraction):
                let kind: StudioActivity.Kind = title.hasSuffix("laden …") ? .loading : .general
                self.show(StudioActivity(title: title, fraction: fraction, kind: kind), work: fraction.map { ($0, 1) }, phase: title)
            case .speaking(let speech) where speech.chapterID == nil:
                self.show(StudioActivity(title: "Hörprobe sprechen …", kind: .speaking))
            case .speaking(let speech):
                if var state = self.rendering, state.current != speech.chapterID {
                    if let current = state.current { state.finished.insert(current) }
                    state.current = speech.chapterID
                    self.rendering = state
                }
                if speech.finished == speech.total, let current = speech.chapterID {
                    self.rendering?.finished.insert(current)
                    self.rendering?.current = nil
                }
                let detail = "Kapitel \(speech.chapterNumber) von \(speech.chapterCount) · Abschnitt "
                    + "\(Formatting.number(min(speech.total, speech.finished + 1))) von \(Formatting.number(speech.total))"
                let activity = StudioActivity(title: "Sprache erzeugen …", detail: detail,
                                              fraction: Double(speech.finished) / Double(speech.total),
                                              kind: .speaking, speed: speech.realtimeFactor)
                self.show(activity, work: speech.pendingTotal > 0 ? (Double(speech.pendingDone), Double(speech.pendingTotal)) : nil,
                          phase: "sprache")
            case .exporting:
                self.show(StudioActivity(title: "M4B-Datei schreiben …", kind: .writing))
            }
        }
    }

    private func show(_ next: StudioActivity, work: (done: Double, total: Double)? = nil, phase: String? = nil) {
        var next = next
        if activity?.cancelling == true {
            next.cancelling = true
        } else if let work {
            next.finish = estimator.finish(phase: phase ?? next.title, done: work.done, total: work.total)
        }
        activity = next
    }

    private func requestNotificationPermission() {
        guard AppPreferences.notifyWhenDone else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func announce(_ result: ExportResult) {
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
        guard AppPreferences.notifyWhenDone else { return }
        let content = UNMutableNotificationContent()
        content.title = "Hörbuch fertig"
        content.body = "„\(result.title)“ · \(Formatting.duration(result.duration))"
            + (result.addedToBooks ? " · in Apple Bücher" : "")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: result.id.uuidString, content: content, trigger: nil))
    }

    private func workspace(_ id: UUID) -> URL { projects.appendingPathComponent(id.uuidString, isDirectory: true) }

    private func begin(_ title: String, detail: String? = nil, kind: StudioActivity.Kind = .general) -> UUID {
        let id = UUID()
        operationID = id
        estimator.reset()
        activityStarted = .now
        activity = StudioActivity(title: title, detail: detail, kind: kind)
        notice = nil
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
            notice = cancellation
        } else {
            errorMessage = error.localizedDescription
        }
    }

    private func play(_ url: URL, source: PreviewSource) throws {
        stopPlayback()
        let audio = try AVAudioPlayer(contentsOf: url)
        guard audio.play() else { throw StudioError.message("Die Hörprobe konnte nicht abgespielt werden.") }
        player = audio
        playingPreview = source
        playbackTimer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self else { return }
                if self.player?.isPlaying != true {
                    self.stopPlayback()
                    return
                }
            }
        }
    }

    func stopPlayback() {
        playbackTimer?.cancel()
        playbackTimer = nil
        player?.stop()
        player = nil
        playingPreview = nil
    }
}
