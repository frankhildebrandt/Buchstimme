import AVFoundation
import Foundation
import XCTest
@testable import Buchstimme

final class PreparationTests: XCTestCase {
    func testOlderProjectsAndApprovalState() throws {
        let legacyListening = Data(#"{"mode":"adapted","provider":"local","edits":{}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ListeningProject.self, from: legacyListening).options, PreparationOptions())

        let chapter = Chapter(title: "Fahrplan", text: "Der Plan nennt z. B. 12 Minuten.")
        var draft = makeDraft([chapter])
        let originalProject = try JSONEncoder().encode(draft)
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: originalProject) as? [String: Any])["preparation"])
        draft = try JSONDecoder().decode(Draft.self, from: originalProject)
        XCTAssertEqual(draft.listening.mode, .original)

        let section = try XCTUnwrap(draft.preparationSections(in: chapter).first)
        let suggestion = ListeningEdit(text: "Der Plan nennt zum Beispiel 12 Minuten.",
                                       direction: "Leicht hervorheben.", note: "Abkürzung ausgeschrieben.")
        draft.listening.mode = .adapted
        draft.listening.edits[section.id] = SectionReview(suggestion: suggestion)
        XCTAssertEqual(draft.speech(in: chapter), [SpeechExcerpt(text: section.text)])

        draft.listening.edits[section.id]?.accepted = suggestion
        let persisted = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(persisted.speech(in: chapter), [SpeechExcerpt(text: suggestion.text, direction: suggestion.direction)])
        XCTAssertEqual(persisted.book.chapters.first?.text, chapter.text)
        XCTAssertEqual(persisted.book.chapters.first?.title, chapter.title)

        var editedChapter = chapter
        editedChapter.text = "Der neue Plan nennt 20 Minuten."
        XCTAssertEqual(persisted.speech(in: editedChapter), [SpeechExcerpt(text: editedChapter.text)])
        draft.listening.mode = .original
        XCTAssertEqual(draft.speech(in: chapter), [SpeechExcerpt(text: section.text)])
    }

    func testOnlyStructuralOmissionsAndStableChapterMarkers() throws {
        let text = "Der Messwert lag bei −12,5 %."
        let chapter = Chapter(title: "Messung", text: text)
        let section = PreparationSection(chapter: chapter, index: 0, text: text)
        XCTAssertThrowsError(try ListeningEdit(text: "", direction: "", note: "").validated(for: section))
        XCTAssertThrowsError(try ListeningEdit(text: "Der Messwert lag bei 12,5 %.", direction: "", note: "").validated(for: section))

        let toc = Chapter(title: "Inhaltsverzeichnis", text: "Einleitung ... 7. Hauptteil ... 12.")
        var draft = makeDraft([toc, chapter])
        draft.listening.mode = .adapted
        let navigation = try XCTUnwrap(draft.preparationSections(in: toc).first)
        let unchanged = ListeningEdit(text: navigation.text, direction: "", note: "")
        XCTAssertEqual(try unchanged.validated(for: navigation).text, "Einleitung. Hauptteil.")
        let voiceOnly = PreparationOptions(reviseText: false)
        XCTAssertEqual(try unchanged.validated(for: navigation, options: voiceOnly).text, navigation.text)
        for section in draft.preparationSections(in: toc) {
            let omission = try ListeningEdit(text: "", direction: "", note: "Navigation ausgelassen.").validated(for: section)
            draft.listening.edits[section.id] = SectionReview(suggestion: omission, accepted: omission)
        }
        XCTAssertEqual(draft.speech(in: toc), [SpeechExcerpt(text: toc.title)])
        XCTAssertEqual(draft.speech(in: chapter), [SpeechExcerpt(text: text)])
    }

    // A pair of these sentences is longer than a speech section, so each is its own section.
    private func passage(_ opening: String) -> String {
        opening + " " + String(repeating: "Wort ", count: 49) + "endet."
    }

    func testMovedApprovedSectionSurvivesLegacyProjectAndFurtherEdits() throws {
        let a = passage("Erstens"), b = passage("Zweitens"), c = passage("Drittens")
        var chapter = Chapter(title: "Beispiel", text: [a, b].joined(separator: " "))
        var draft = makeDraft([chapter])
        draft.listening.mode = .adapted
        let sections = draft.preparationSections(in: chapter)
        XCTAssertEqual(sections.map(\.text), [a, b])
        let edit = ListeningEdit(text: "Als Zweites.", direction: "Langsam.", note: "")
        draft.listening.edits[sections[1].id] = SectionReview(suggestion: edit, accepted: edit, preparedWith: draft.listening.recipe)
        draft = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft))
        draft.recoverUnassignedReviews()

        chapter.text = [c, a, b].joined(separator: " ")
        XCTAssertFalse(draft.replaceChapter(at: 0, with: chapter))
        XCTAssertEqual(draft.speech(in: chapter).last, SpeechExcerpt(text: edit.text, direction: edit.direction))
        XCTAssertEqual(draft.listening.edits.count, 1)
        chapter.text = [c, a, b + " Geändert."].joined(separator: " ")
        draft.replaceChapter(at: 0, with: chapter)
        XCTAssertTrue(draft.speech(in: chapter).last?.text.contains("Geändert.") == true)
        chapter.text = [b, a].joined(separator: " ")
        draft.replaceChapter(at: 0, with: chapter)
        XCTAssertEqual(draft.speech(in: chapter).first?.text, edit.text)
        XCTAssertNil(draft.listening.unassigned)
    }

    func testAmbiguousRepetitionNeedsExplicitAssignmentAndSurvivesReopening() throws {
        let a = passage("Refrain")
        var chapter = Chapter(title: "Beispiel", text: a)
        var draft = makeDraft([chapter])
        draft.listening.mode = .adapted
        let first = try XCTUnwrap(draft.preparationSections(in: chapter).first)
        let edit = ListeningEdit(text: a, direction: "Flüstern.", note: "")
        draft.listening.edits[first.id] = SectionReview(suggestion: edit, accepted: edit)
        chapter.text = [a, a].joined(separator: " ")
        XCTAssertTrue(draft.replaceChapter(at: 0, with: chapter))
        draft = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft))
        draft.recoverUnassignedReviews()

        let sections = draft.preparationSections(in: chapter)
        XCTAssertEqual(draft.speech(in: chapter).map(\.direction), ["", ""])
        XCTAssertEqual(draft.listening.unassignedReviews(for: sections[1]).count, 1)
        let pending = try XCTUnwrap(draft.listening.unassignedReviews(for: sections[1]).first)
        XCTAssertEqual(draft.listening.unassignedReviews(for: sections[0]).map(\.id), [pending.id])
        draft.listening.assign(pending, to: sections[1])
        XCTAssertEqual(draft.speech(in: chapter).map(\.direction), ["", edit.direction])
        XCTAssertTrue(draft.listening.unassignedReviews(for: sections[0]).isEmpty)
    }

    func testRepeatedPassagesFollowTheirDistinctNeighbours() throws {
        let a = passage("Anfang"), r = passage("Refrain"), b = passage("Mitte"), c = passage("Ende")
        var chapter = Chapter(title: "Beispiel", text: [a, r, b, r, c].joined(separator: " "))
        var draft = makeDraft([chapter])
        draft.listening.mode = .adapted
        let sections = draft.preparationSections(in: chapter)
        let edit = ListeningEdit(text: r, direction: "Deutlich.", note: "")
        draft.listening.edits[sections[3].id] = SectionReview(suggestion: edit, accepted: edit)
        chapter.text = [r, a, r, b, r, c].joined(separator: " ")
        XCTAssertFalse(draft.replaceChapter(at: 0, with: chapter))
        XCTAssertEqual(draft.speech(in: chapter).map(\.direction), ["", "", "", "", edit.direction, ""])
    }

    func testEarlierAlreadyShiftedProjectOffersReviewWithoutApplyingToACopy() throws {
        let a = passage("Erstens"), b = passage("Zweitens"), c = passage("Drittens")
        var chapter = Chapter(title: "Beispiel", text: [a, b].joined(separator: " "))
        var draft = makeDraft([chapter])
        draft.listening.mode = .adapted
        let old = try XCTUnwrap(draft.preparationSections(in: chapter).last)
        let edit = ListeningEdit(text: b, direction: "Langsam.", note: "")
        draft.listening.edits[old.id] = SectionReview(suggestion: edit, accepted: edit)
        // Simulate a saved pre-update draft that already contains the new chapter and the old key.
        chapter.text = [c, a, b].joined(separator: " ")
        var unique = draft
        unique.book.chapters[0] = chapter
        unique.recoverUnassignedReviews()
        XCTAssertEqual(unique.speech(in: chapter).last?.direction, edit.direction)
        XCTAssertNil(unique.listening.unassigned)

        chapter.text = [c, a, b, b].joined(separator: " ")
        draft.book.chapters[0] = chapter
        draft = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft))
        draft.recoverUnassignedReviews()
        XCTAssertEqual(draft.speech(in: chapter).map(\.direction), ["", "", "", ""])
        let section = try XCTUnwrap(draft.preparationSections(in: chapter).last)
        let record = try XCTUnwrap(draft.listening.unassignedReviews(for: section).first)
        XCTAssertEqual(record.review.accepted, edit)
        XCTAssertEqual(record.previousIndex, 1)
        draft.listening.discard(record)
        XCTAssertNil(draft.listening.unassigned)

        // Two former copies at 1 and 2 shift to 2 and 3. Index 2 still exists but now
        // describes the other copy, so even its seemingly exact record needs review.
        var overlapping = makeDraft([chapter])
        overlapping.listening.mode = .adapted
        overlapping.listening.edits[old.id] = SectionReview(accepted: edit)
        let previousCopy = PreparationSection(chapter: chapter, index: 2, text: b)
        let otherEdit = ListeningEdit(text: b, direction: "Betont.", note: "")
        overlapping.listening.edits[previousCopy.id] = SectionReview(accepted: otherEdit)
        overlapping.recoverUnassignedReviews()
        XCTAssertTrue(overlapping.listening.edits.isEmpty)
        XCTAssertEqual(overlapping.listening.unassignedReviews(for: section).compactMap { $0.review.accepted }, [edit, otherEdit])
    }

    func testDirectionStaysSeparateAndChangesOnlyCompatibleCacheKeys() {
        let original = SpeechExcerpt(text: "Ein kurzer Satz.")
        let directed = SpeechExcerpt(text: original.text, direction: "Ruhig vorlesen.")
        var voice = VoiceSettings()
        XCTAssertEqual(directed.cacheInput(for: .compact), original.cacheInput(for: .compact))
        XCTAssertEqual(directed.cacheInput(for: .design), original.cacheInput(for: .design))
        for kind in [VoiceModel.custom, .customBF16] {
            voice.model = kind
            XCTAssertNotEqual(directed.cacheInput(for: kind), original.cacheInput(for: kind))
            XCTAssertEqual(voice.presetPrompt(sectionDirection: directed.direction),
                           "\(voice.speaker), \(voice.instruction) \(directed.direction)")
        }
        voice.model = .compact
        XCTAssertEqual(voice.presetPrompt(sectionDirection: directed.direction), voice.speaker)
    }

    func testDirectionOnlyPreservesVerbatimTextAndTextOnlyDropsCues() throws {
        let chapter = Chapter(title: "Abfahrt", text: "Der Zug fährt um 18:30 Uhr.")
        let section = PreparationSection(chapter: chapter, index: 0, text: chapter.text)
        let changed = ListeningEdit(text: "Der Zug fährt um 23:15 Uhr.", direction: "Die Uhrzeit betonen.", note: "Text geändert.")
        let directions = PreparationOptions(reviseText: false, directions: .everySection)
        let result = try changed.validated(for: section, options: directions)
        XCTAssertEqual(result.text, chapter.text)
        XCTAssertEqual(result.direction, changed.direction)
        XCTAssertEqual(result.note, "Regiehinweis ergänzt.")
        XCTAssertThrowsError(try ListeningEdit(text: chapter.text, direction: "", note: "")
            .validated(for: section, options: directions))

        let textOnly = PreparationOptions(reviseText: true, directions: .off)
        XCTAssertEqual(try result.validated(for: section, options: textOnly).direction, "")
        let cloud = CloudPreparation(provider: .openAI, model: "gpt-5.4-mini", key: "test")
        let request = try payload(cloud.request(input: chapter.text, options: directions))
        let instructions = try XCTUnwrap(request["instructions"] as? String)
        XCTAssertTrue(instructions.contains("Copy the original text exactly."))
        XCTAssertTrue(instructions.contains("every nonempty spoken extract"))
    }

    func testCloudRequestAndResponseContracts() throws {
        let passage = "Ein fiktiver Testabschnitt."
        let result = #"{"text":"Ein fiktiver Testabschnitt.","direction":"","note":""}"#
        let openAI = CloudPreparation(provider: .openAI, model: "gpt-5.4-mini", key: "test-openai")
        let open = try openAI.request(input: passage)
        XCTAssertEqual(open.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(open.value(forHTTPHeaderField: "Authorization"), "Bearer test-openai")
        let openPayload = try payload(open)
        XCTAssertEqual(openPayload["input"] as? String, passage)
        XCTAssertEqual(openPayload["store"] as? Bool, false)
        let openFormat = try XCTUnwrap((openPayload["text"] as? [String: Any])?["format"] as? [String: Any])
        XCTAssertEqual(openFormat["type"] as? String, "json_schema")
        XCTAssertEqual(openFormat["strict"] as? Bool, true)
        let openResponse = try JSONSerialization.data(withJSONObject: [
            "status": "completed",
            "output": [["type": "reasoning"], ["type": "message", "content": [["type": "output_text", "text": result]]]]
        ])
        XCTAssertEqual(try openAI.output(from: openResponse, status: 200), result)
        XCTAssertThrowsError(try openAI.output(from: Data(#"{"status":"incomplete","output":[]}"#.utf8), status: 200))
        XCTAssertThrowsError(try openAI.output(from: Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal"}]}]}"#.utf8), status: 200))

        let anthropic = CloudPreparation(provider: .anthropic, model: "claude-haiku-5-5", key: "test-anthropic")
        let anthropicRequest = try anthropic.request(input: passage)
        XCTAssertEqual(anthropicRequest.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(anthropicRequest.value(forHTTPHeaderField: "x-api-key"), "test-anthropic")
        XCTAssertEqual(anthropicRequest.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let anthropicPayload = try payload(anthropicRequest)
        XCTAssertEqual((anthropicPayload["messages"] as? [[String: String]])?.first?["content"], passage)
        let claudeFormat = try XCTUnwrap((anthropicPayload["output_config"] as? [String: Any])?["format"] as? [String: Any])
        XCTAssertEqual(claudeFormat["type"] as? String, "json_schema")
        let claudeResponse = try JSONSerialization.data(withJSONObject: [
            "stop_reason": "end_turn", "content": [["type": "text", "text": result]]
        ])
        XCTAssertEqual(try anthropic.output(from: claudeResponse, status: 200), result)
        XCTAssertThrowsError(try anthropic.output(from: Data(#"{"stop_reason":"max_tokens","content":[]}"#.utf8), status: 200))
        XCTAssertThrowsError(try anthropic.output(from: Data("test-anthropic".utf8), status: 401)) { error in
            XCTAssertFalse(error.localizedDescription.contains("test-anthropic"))
        }
    }

    func testKeychainKeepsProviderKeysSeparate() throws {
        let keychain = PreparationKeychain(service: "de.buchstimme.tests.\(UUID().uuidString)")
        defer {
            try? keychain.remove(.openAI)
            try? keychain.remove(.anthropic)
        }
        XCTAssertFalse(try keychain.contains(.openAI))
        try keychain.save("test-one", for: .openAI)
        try keychain.save("test-two", for: .anthropic)
        try keychain.save("test-update", for: .openAI)
        XCTAssertTrue(try keychain.contains(.openAI))
        XCTAssertEqual(try keychain.key(for: .openAI), "test-update")
        XCTAssertEqual(try keychain.key(for: .anthropic), "test-two")
        try keychain.remove(.openAI)
        XCTAssertNil(try keychain.key(for: .openAI))
    }

    func testLiveCloudEndpointsRejectInvalidCredentials() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BUCHSTIMME_TEST_CLOUD"] == "1")
        let chapter = Chapter(title: "Fiktives Testkapitel", text: "Dies ist ein künstlicher Testtext.")
        let section = PreparationSection(chapter: chapter, index: 0, text: chapter.text)
        let engine = TextPreparationEngine()
        for provider in [PreparationProvider.openAI, .anthropic] {
            let backend = TextPreparationEngine.Backend.cloud(
                CloudPreparation(provider: provider, model: provider.defaultModel, key: "invalid-buchstimme-test-key")
            )
            do {
                _ = try await engine.prepare(section, using: backend) { _, _ in }
                XCTFail("An invalid test key should be rejected.")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("HTTP 401") || error.localizedDescription.contains("HTTP 403"),
                              error.localizedDescription)
            }
        }
    }

    func testLocalPreparationPreviewsAndApprovedM4B() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BUCHSTIMME_TEST_PREPARATION"] == "1")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = Chapter(title: "Der Fahrplan", text: "Der Plan nennt z. B. 12 Minuten.")
        let second = Chapter(title: "Die Abfahrt", text: "Der Zug fährt ab.")
        var draft = makeDraft([first, second])
        draft.listening.mode = .adapted
        let section = try XCTUnwrap(draft.preparationSections(in: first).first)
        let textModel = TextPreparationEngine()
        let edit = try await textModel.prepare(section, using: .local) { _, _ in }
        XCTAssertTrue(edit.text.contains("zum Beispiel") || edit.text.contains("beispielsweise"), edit.text)
        XCTAssertTrue(edit.text.contains("12 Minuten"))
        draft.listening.edits[section.id] = SectionReview(suggestion: edit)
        XCTAssertEqual(draft.speech(in: first).map(\.text), [section.text])

        let contents = Chapter(title: "Seiten 1–12", text: "Vorwort .... 7. Hauptteil .... 12. Nachwort .... 20.")
        let navigation = PreparationSection(chapter: contents, index: 0, text: contents.text)
        XCTAssertTrue(navigation.isContents)
        let short = try await textModel.prepare(navigation, using: .local) { _, _ in }
        XCTAssertTrue(short.text.isEmpty || short.text.count < navigation.text.count, short.text)
        await textModel.unload()

        let voice = VoiceEngine()
        let original = try await voice.preview(draft, excerpt: SpeechExcerpt(text: section.text), workspace: directory) { _ in }
        let proposal = try await voice.preview(draft, excerpt: SpeechExcerpt(text: edit.text, direction: edit.direction),
                                               workspace: directory) { _ in }
        let unchanged = try await voice.preview(draft, excerpt: SpeechExcerpt(text: second.text), workspace: directory) { _ in }
        XCTAssertTrue(PCM.isReadable(at: original))
        XCTAssertTrue(PCM.isReadable(at: proposal))
        XCTAssertNotEqual(original, proposal)

        draft.listening.edits[section.id]?.accepted = edit
        let target = directory.appendingPathComponent("Aufbereitet.m4b")
        try await voice.render(draft, workspace: directory, to: target) { _ in }
        let proposalFrames = try AVAudioFile(forReading: proposal).length
        let unchangedFrames = try AVAudioFile(forReading: unchanged).length
        let expected = Double(proposalFrames + unchangedFrames) / Double(AudiobookExport.sampleRate) + draft.output.chapterPause
        let asset = AVURLAsset(url: target)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, expected, accuracy: 0.003)

        let marks = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["de"])
        var titles: [String] = []
        for mark in marks {
            titles.append(try await mark.items.first?.load(.stringValue) ?? "")
        }
        XCTAssertEqual(titles, [first.title, second.title])
    }

    @MainActor
    func testAutomaticBookPreparationUsesIncludedChaptersAndHonorsDirectionOnly() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BUCHSTIMME_TEST_PREPARATION"] == "1")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }

        let first = Chapter(title: "Ankunft", text: "Die Tür knarrte. Lea flüsterte: «Komm näher.»")
        let second = Chapter(title: "Aufbruch", text: "Es wurde still. Um 6 Uhr brach das Licht durch die Wolken.")
        let excluded = Chapter(title: "Anhang", text: "Dieser Abschnitt gehört nicht zum Hörbuch.", included: false)
        var draft = makeDraft([first, excluded, second])
        draft.listening.mode = .adapted
        draft.listening.options = PreparationOptions(reviseText: false, directions: .everySection)
        let sections = try draft.preparationSectionsForBook()
        XCTAssertEqual(sections.map(\.chapterID), [first.id, second.id])

        let model = EditorModel(projects: directory, defaults: defaults)
        model.draft = draft
        model.prepareBook(automatically: true)
        try await waitForPreparation(model)
        let path = directory.appendingPathComponent(draft.id.uuidString).appendingPathComponent("Projekt.json")
        let finished = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: path))
        XCTAssertEqual(finished.listening.edits.count, 2)
        for section in sections {
            let result = try XCTUnwrap(finished.listening.edits[section.id]?.accepted)
            XCTAssertEqual(result, finished.listening.edits[section.id]?.suggestion)
            XCTAssertEqual(result.text, section.text)
            XCTAssertFalse(result.direction.isEmpty)
        }
        XCTAssertEqual(finished.speech(in: first).map(\.text), [first.text])
        XCTAssertEqual(finished.speech(in: second).map(\.text), [second.text])
        let firstSection = try XCTUnwrap(sections.first)
        XCTAssertEqual(finished.speech(in: first).first?.direction, finished.listening.edits[firstSection.id]?.accepted?.direction)

        model.prepareBook(automatically: true)
        try await waitForPreparation(model)
        XCTAssertEqual(model.notice, "Die Aufbereitung ist auf dem aktuellen Stand.")

        model.useOriginal(firstSection)
        model.prepareBook(automatically: false)
        try await waitForPreparation(model)
        XCTAssertNil(model.draft?.listening.edits[firstSection.id]?.accepted)
        model.prepareBook(automatically: true)
        try await waitForPreparation(model)
        XCTAssertEqual(model.draft?.listening.edits[firstSection.id]?.accepted,
                       finished.listening.edits[firstSection.id]?.suggestion)

        let directionWhenHelpful = PreparationOptions(reviseText: false, directions: .whenHelpful)
        model.draft?.listening.options = directionWhenHelpful
        let recipe = try XCTUnwrap(model.draft?.listening.recipe)
        for section in sections {
            model.draft?.listening.edits[section.id]?.suggestion = ListeningEdit(text: section.text, direction: "", note: "")
            model.draft?.listening.edits[section.id]?.preparedWith = recipe
        }
        model.prepareBook(automatically: true)
        try await waitForPreparation(model)
        XCTAssertTrue(model.draft?.listening.edits.values.allSatisfy { $0.accepted == nil } == true)
    }

    @MainActor
    private func waitForPreparation(_ model: EditorModel) async throws {
        let deadline = ContinuousClock.now + .seconds(90)
        while model.isBusy && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        if model.isBusy {
            model.cancel()
            throw StudioError.message("Test batch did not finish.")
        }
        XCTAssertNil(model.errorMessage)
    }

    private func makeDraft(_ chapters: [Chapter]) -> Draft {
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Ein fiktives Buch"), chapters: chapters,
                                    sourceName: "Test.epub", format: .epub))
        draft.voice.language = .de
        return draft
    }

    private func payload(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }
}
