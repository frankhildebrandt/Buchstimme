import AVFoundation
import Synchronization
import XCTest
@testable import Buchstimme

@MainActor
final class AutomaticExportTests: XCTestCase {
    private func draft(_ chapters: [Chapter]) -> Draft {
        var book = Draft(book: Book(metadata: BookMetadata(title: "Winterreise", languageCode: "de"),
                                    chapters: chapters, sourceName: "Reise.md", format: .markdown))
        book.listening.mode = .adapted
        book.listening.provider = .openAI
        book.listening.options = .init(reviseText: true, directions: .everySection)
        book.voice.model = .custom
        return book
    }

    private func host(_ directory: URL, defaults: UserDefaults,
                      key: @escaping () -> String) -> EditorModel {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManuscriptResponse.self]
        return EditorModel(projects: directory, defaults: defaults,
                           textEngine: TextPreparationEngine(session: URLSession(configuration: config))) { recipe in
            .cloud(CloudPreparation(provider: recipe.provider, model: recipe.model, key: key()))
        }
    }

    private func wait(_ model: EditorModel) async throws {
        let deadline = ContinuousClock.now + .seconds(120)
        while model.isBusy && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        if model.isBusy {
            model.cancel()
            XCTFail("Der Vorgang wurde nicht rechtzeitig abgeschlossen.")
        }
    }

    func testFailedExportSavesCompletedSectionsForRetryFromOverview() async throws {
        let directory = try TextImportFixture.makeWorkspace()
        let suite = "de.buchstimme.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let failKey = "fail-" + suite
        var denied = true
        let chapter = Chapter(title: "Bahnhof", text: "Bahnhof\nDer Zug ist da.")
        let project = draft([chapter])
        let model = host(directory, defaults: defaults) { denied ? failKey : suite }
        model.draft = project
        let destination = directory.appendingPathComponent("Versuch.m4b")
        model.export(to: destination, existingFile: .fail, addToBooks: false)
        try await wait(model)
        XCTAssertNil(model.exportResult)
        XCTAssertTrue(model.errorMessage?.contains("401") == true)
        XCTAssertTrue(model.errorMessage?.contains("Bahnhof") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        let sections = project.preparationSections(in: chapter)
        let first = try XCTUnwrap(sections.first)
        let manifest = directory.appendingPathComponent(project.id.uuidString).appendingPathComponent("Projekt.json")
        let saved = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: manifest))
        XCTAssertFalse(try XCTUnwrap(saved.listening.edits[first.id]?.accepted).direction.isEmpty)
        XCTAssertEqual(ManuscriptResponse.sent(failKey), ["Bahnhof", "Der Zug ist da."])

        denied = false
        model.closeProject()
        model.reopen(.init(id: project.id, title: project.book.metadata.title))
        model.draft?.listening.mode = .original
        model.errorMessage = nil
        XCTAssertTrue(model.canPrepareBook)
        model.prepareBook(automatically: true)
        try await wait(model)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.preparationChapter)
        XCTAssertEqual(model.draft?.listening.mode, .adapted)
        XCTAssertEqual(ManuscriptResponse.sent(suite), ["Der Zug ist da."])
        XCTAssertEqual(model.draft?.speech(in: chapter).map(\.text), ["Bahnhof", "Der Zug ist jetzt da."])
        XCTAssertTrue(model.draft?.speech(in: chapter).allSatisfy { !$0.direction.isEmpty } == true)
    }

    func testExportHonorsAnExplicitOriginalAndRechecksChangedSettings() async throws {
        let chapter = Chapter(title: "See", text: "Der Zug ist da.")
        var project = draft([chapter])
        let section = try XCTUnwrap(project.preparationSections(in: chapter).first)
        let directory = try TextImportFixture.makeWorkspace()
        let suite = "de.buchstimme.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let model = EditorModel(projects: directory, defaults: defaults)
        model.draft = project
        model.useOriginal(section)
        project = try XCTUnwrap(model.draft)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManuscriptResponse.self]
        let key = UUID().uuidString
        func run(_ project: Draft) -> BookPreparationRun {
            BookPreparationRun(listening: project.listening, engine: TextPreparationEngine(session: URLSession(configuration: config))) { recipe in
                .cloud(.init(provider: .openAI, model: recipe.model, key: key))
            } checkpoint: { _ in }
        }
        let unchanged = run(project)
        try await unchanged.process([section], purpose: .export) { _ in XCTFail("Der gewählte Originaltext muss erhalten bleiben.") }
        XCTAssertNil(unchanged.listening.edits[section.id]?.accepted)
        XCTAssertTrue(ManuscriptResponse.sent(key).isEmpty)
        project.listening.options = .init(reviseText: false, directions: .everySection)
        let changed = run(project)
        try await changed.process([section], purpose: .export) { _ in }
        let edit = try XCTUnwrap(changed.listening.edits[section.id]?.accepted)
        XCTAssertEqual(edit.text, chapter.text)
        XCTAssertFalse(edit.direction.isEmpty)
        XCTAssertEqual(ManuscriptResponse.sent(key), [chapter.text])
    }

    func testEditorExportsCloudPreparedSpeechAndReusesTheRecording() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BUCHSTIMME_TEST_PREPARATION"] == "1")
        let directory = try TextImportFixture.makeWorkspace()
        let suite = "de.buchstimme.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let first = Chapter(title: "Anreise", text: "Der Zug ist da.")
        let last = Chapter(title: "Ankunft", text: "Das Tor ist auf.")
        let hidden = Chapter(title: "Anhang", text: "Überspringen.", included: false)
        let project = draft([first, hidden, last])
        let model = host(directory, defaults: defaults) { suite }
        model.draft = project
        model.draft?.listening.mode = .original
        let destination = directory.appendingPathComponent("Winterreise.m4b")
        model.export(to: destination, existingFile: .fail, addToBooks: false, preparing: true)
        try await wait(model)
        XCTAssertNil(model.errorMessage)
        let result = try XCTUnwrap(model.exportResult)
        XCTAssertEqual(result.chapters, 2)
        XCTAssertEqual(ManuscriptResponse.sent(suite), [first.text, last.text])
        let prepared = try XCTUnwrap(model.draft)
        let script = [first, last].flatMap { prepared.speech(in: $0) }
        XCTAssertEqual(script.map(\.text), ["Der Zug ist jetzt da.", "Das Tor ist jetzt auf."])
        XCTAssertTrue(script.allSatisfy { $0.direction == "Emphasize jetzt." })
        let folder = directory.appendingPathComponent(project.id.uuidString)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Audio").path)
        let voice = VoiceEngine()
        for excerpt in script {
            let clip = try await voice.preview(prepared, excerpt: excerpt, workspace: folder) { _ in }
            XCTAssertTrue(files.contains(clip.lastPathComponent), "Der Export muss den Text mit der freigegebenen Regie gesprochen haben.")
        }
        let marks = try await AVURLAsset(url: destination).loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["de"])
        XCTAssertEqual(marks.count, 2)
        model.closeProject()
        model.reopen(.init(id: project.id, title: project.book.metadata.title))
        model.export(to: destination, existingFile: .useNumberedName, addToBooks: false)
        try await wait(model)
        XCTAssertNil(model.errorMessage)
        XCTAssertNotEqual(model.exportResult?.url, destination)
        XCTAssertEqual(ManuscriptResponse.sent(suite), [first.text, last.text])
    }

    func testExportKeepsMigratedAndExplicitlyReassignedApprovals() async throws {
        let chapter = Chapter(title: "Reise", text: "Der Zug ist da.")
        var legacy = draft([chapter])
        let section = try XCTUnwrap(legacy.preparationSections(in: chapter).first)
        let edit = ListeningEdit(text: "Der Zug ist angekommen.", direction: "Warm.", note: "")
        legacy.listening.edits[section.id] = .init(suggestion: edit, accepted: edit, preparedWith: legacy.listening.recipe)
        var opened = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(legacy))
        opened.recoverUnassignedReviews()
        var reassigned = legacy
        let old = SectionReview(suggestion: edit, accepted: edit, preparedWith: legacy.listening.recipe, preparationContext: "früher")
        let pending = UnassignedReview(chapterID: chapter.id, textHash: section.textHash, previousIndex: 3,
                                       review: old, mayRestoreWhenUnique: false)
        reassigned.listening.unassigned = [pending]
        reassigned.listening.assign(pending, to: section)
        for project in [opened, reassigned] {
            let run = BookPreparationRun(listening: project.listening, engine: TextPreparationEngine()) { _ in
                throw StudioError.message("Eine bereits gewählte Fassung benötigt keine Modellanfrage.")
            } checkpoint: { _ in }
            try await run.process([section], purpose: .export) { _ in XCTFail("Die Freigabe wurde übergangen.") }
            XCTAssertEqual(run.listening.edits[section.id]?.accepted, edit)
        }
    }
}

private final class ManuscriptResponse: URLProtocol {
    private static let sentTexts = Mutex<[String: [String]]>([:])
    static func sent(_ key: String) -> [String] { sentTexts.withLock { $0[key] ?? [] } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let json: Any
            if let bytes = request.httpBody {
                json = try JSONSerialization.jsonObject(with: bytes)
            } else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                json = try JSONSerialization.jsonObject(with: stream)
            } else { throw URLError(.zeroByteResource) }
            let body = json as? [String: Any]
            let input = (body?["input"] as? String) ?? ""
            let manuscript = try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any]
            guard let text = manuscript?["text"] as? String, let url = request.url,
                  let token = request.value(forHTTPHeaderField: "Authorization") else { throw URLError(.badServerResponse) }
            let key = String(token.dropFirst("Bearer ".count))
            Self.sentTexts.withLock { $0[key, default: []].append(text) }
            let status = key.hasPrefix("fail-") && text.contains("Zug") ? 401 : 200
            let words = text.replacingOccurrences(of: " ist ", with: " ist jetzt ")
            let edit = try JSONSerialization.data(withJSONObject: ["text": words, "direction": "Emphasize jetzt.", "note": "Regie ergänzt."])
            let data = try JSONSerialization.data(withJSONObject: ["status": "completed", "output": [
                ["type": "message", "content": [["type": "output_text", "text": String(decoding: edit, as: UTF8.self)]]]
            ]])
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
