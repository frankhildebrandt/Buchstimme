import Foundation
import XCTest
@testable import Buchstimme

@MainActor
final class EditorProjectTests: XCTestCase {
    func testCloseRetainsUnsavedDraftUntilWritingSucceeds() async throws {
        try await checkSaveFailure { model, _ in
            model.closeProject()
        } afterRetry: { model in
            XCTAssertNil(model.draft)
        }
    }

    func testReopeningAnotherProjectRetainsUnsavedDraftUntilWritingSucceeds() async throws {
        let target = Draft(book: Book(metadata: BookMetadata(title: "Anderes Projekt"), chapters: [],
                                      sourceName: "Alt.md", format: .markdown))
        try await checkSaveFailure { model, directory in
            let folder = directory.appendingPathComponent(target.id.uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(target).write(to: folder.appendingPathComponent("Projekt.json"))
            model.reopen(RecentDraft(id: target.id, title: target.book.metadata.title))
        } afterRetry: { model in
            XCTAssertEqual(model.draft?.id, target.id)
        }
    }

    func testImportRetainsUnsavedDraftUntilWritingSucceeds() async throws {
        try await checkSaveFailure { model, directory in
            model.importBook(try TextImportFixture.makeMarkdown(in: directory))
        } afterRetry: { model in
            XCTAssertEqual(model.draft?.book.metadata.title, TextImportFixture.markdownTitle)
        }
    }

    func testRecentProjectsTrackOpeningAndRetainLegacyEntries() throws {
        let directory = try TextImportFixture.makeWorkspace()
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }
        let store = ProjectStore(root: directory)
        let recent = Draft(book: Book(metadata: BookMetadata(title: "Zuletzt geöffnet"), chapters: [],
                                      sourceName: "Neu.md", format: .markdown))
        let older = Draft(book: Book(metadata: BookMetadata(title: "Älteres Projekt"), chapters: [],
                                     sourceName: "Alt.pdf", format: .pdf))
        try store.save(recent)
        try store.save(older)
        try ProjectStore.storeRecents([
            RecentDraft(id: UUID(), title: "Gelöschtes Projekt"),
            RecentDraft(id: recent.id, title: recent.book.metadata.title, format: .markdown, lastOpened: .distantPast),
            RecentDraft(id: older.id, title: older.book.metadata.title)
        ], in: defaults)

        let model = EditorModel(projects: directory, defaults: defaults)
        model.restore()
        XCTAssertNil(model.draft)
        XCTAssertEqual(model.recents.map(\.id), [recent.id, older.id])
        XCTAssertNil(model.recents.last?.lastOpened)
        model.reopen(try XCTUnwrap(model.recents.last))

        let opened = try XCTUnwrap(model.recents.first?.lastOpened)
        XCTAssertEqual(model.recents.map(\.id), [older.id, recent.id])
        XCTAssertEqual(model.recents.first?.format, .pdf)
        XCTAssertEqual(model.draft?.id, older.id)

        model.draft?.book.metadata.title = "Umbenannt"
        XCTAssertTrue(model.saveNow())
        model.closeProject()

        let restarted = EditorModel(projects: directory, defaults: defaults)
        restarted.restore()
        XCTAssertEqual(restarted.recents.map(\.id), [older.id, recent.id])
        XCTAssertEqual(restarted.recents.first?.title, "Umbenannt")
        XCTAssertEqual(restarted.recents.first?.lastOpened, opened)

        defaults.set(true, forKey: AppPreferences.Key.restoreLastProject)
        let automaticallyRestored = EditorModel(projects: directory, defaults: defaults)
        automaticallyRestored.restore()
        XCTAssertEqual(automaticallyRestored.draft?.id, older.id)
    }

    private func checkSaveFailure(transition: (EditorModel, URL) throws -> Void,
                                  afterRetry: (EditorModel) -> Void) async throws {
        let directory = try TextImportFixture.makeWorkspace()
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }
        let model = EditorModel(projects: directory, defaults: defaults)
        let chapter = Chapter(title: "Anfang", text: "Bisheriger Wortlaut.")
        let original = Draft(book: Book(metadata: BookMetadata(title: "In Arbeit"), chapters: [chapter],
                                        sourceName: "Buch.md", format: .markdown))
        model.draft = original
        model.selectedID = chapter.id
        XCTAssertTrue(model.saveNow())
        let changed = "Noch ungespeicherte Korrektur."
        model.draft?.book.chapters[0].text = changed

        let project = directory.appendingPathComponent(original.id.uuidString)
        let parked = directory.appendingPathComponent("Original")
        try FileManager.default.moveItem(at: project, to: parked)
        try Data("Versperrtes Verzeichnis".utf8).write(to: project)
        try transition(model, directory)
        try await waitForIdle(model)
        XCTAssertEqual(model.draft?.id, original.id)
        XCTAssertEqual(model.selectedID, chapter.id)
        XCTAssertEqual(model.selectedChapter?.text, changed)
        XCTAssertTrue(model.errorMessage?.contains("gespeichert") == true)

        try FileManager.default.removeItem(at: project)
        try FileManager.default.moveItem(at: parked, to: project)
        model.errorMessage = nil
        try transition(model, directory)
        try await waitForIdle(model)
        XCTAssertNil(model.errorMessage)
        afterRetry(model)
        let saved = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: project.appendingPathComponent("Projekt.json")))
        XCTAssertEqual(saved.book.chapters.first?.text, changed)
    }

    func testDesktopRegistersAndImportsMarkdownAndDOCX() async throws {
        let registrations = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let registered = Set(registrations.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        XCTAssertTrue(Set(Book.Format.allCases.map { $0.contentType.identifier }).isSubset(of: registered))
        let declarations = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UTImportedTypeDeclarations") as? [[String: Any]])

        let directory = try TextImportFixture.makeWorkspace()
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }
        let model = EditorModel(projects: directory, defaults: defaults)
        let sources: [(URL, Book.Format, [String])] = [
            (try TextImportFixture.makeMarkdown(in: directory), .markdown, TextImportFixture.markdownChapters),
            (try TextImportFixture.makeMarkdown(in: directory, extension: "markdown"), .markdown, TextImportFixture.markdownChapters),
            (try TextImportFixture.makeDOCX(in: directory), .docx, TextImportFixture.docxChapters)
        ]
        for (source, format, chapters) in sources {
            let type = try XCTUnwrap(declarations.first { $0["UTTypeIdentifier"] as? String == format.contentType.identifier })
            let tags = try XCTUnwrap(type["UTTypeTagSpecification"] as? [String: Any])
            let extensions = try XCTUnwrap(tags["public.filename-extension"] as? [String])
            XCTAssertTrue(extensions.contains(source.pathExtension))
            model.importBook(source)
            try await waitForIdle(model)
            XCTAssertNil(model.errorMessage)
            XCTAssertEqual(model.draft?.book.format, format)
            XCTAssertEqual(model.draft?.book.chapters.map(\.title), chapters)
            XCTAssertEqual(model.draft?.book.sourceName, source.lastPathComponent)
        }
    }

    private func waitForIdle(_ model: EditorModel) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while model.isBusy && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        if model.isBusy {
            model.cancel()
            throw StudioError.message("Der Testimport wurde nicht rechtzeitig beendet.")
        }
    }
}
