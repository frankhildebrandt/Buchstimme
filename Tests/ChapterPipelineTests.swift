import AVFoundation
import Foundation
import XCTest
@testable import Buchstimme

final class ChapterPipelineTests: XCTestCase {
    private let chapters = ["Eins", "Zwei", "Drei"].map { Chapter(title: $0, text: "Original") }

    func testRendererReusesCachedApprovedAudioAndWritesItsChapterMarks() async throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = directory.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Test"), chapters: chapters,
                                     sourceName: "Test.md", format: .markdown))
        draft.listening.mode = .adapted
        draft.voice.language = .de
        draft.voice.design = ""
        // A cache miss must fail locally instead of downloading a test model.
        draft.voice.localCheckpoint = directory.appendingPathComponent("Fehlendes Modell")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let key = (try encoder.encode(draft.voice) + Data("buchstimme-tts-v1".utf8)).sha256
        var audioDuration = 0.0
        for index in [0, 2] {
            let script = chapters[index].title + " aufbereitet"
            let digest = Data((key + "\n" + script).utf8).sha256
            let file = cache.appendingPathComponent("abschnitt-\(digest).wav")
            audioDuration += try PCM.save([Float](repeating: 0.12, count: 6_000 * (index + 1)), to: file)
        }
        let skipped = chapters[1].id
        let result = try await VoiceEngine().render(draft, workspace: directory, to: directory.appendingPathComponent("Test.m4b"),
                                                    prepareChapter: { chapter in
            chapter.id == skipped ? [] : [SpeechExcerpt(text: chapter.title + " aufbereitet")]
        }) { _ in }
        XCTAssertEqual(result.chapters, 2)
        XCTAssertEqual(result.duration, audioDuration + draft.output.chapterPause, accuracy: 0.001)
        let marks = try await AVURLAsset(url: result.url).loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["de"])
        var titles: [String] = []
        for mark in marks {
            let item = try XCTUnwrap(mark.items.first)
            titles.append(try await item.load(.stringValue) ?? "")
        }
        XCTAssertEqual(titles, ["Eins", "Drei"])
        XCTAssertEqual(try XCTUnwrap(marks.last).timeRange.start.seconds, 0.25 + draft.output.chapterPause, accuracy: 0.002)
    }

    func testOverlapsOnlyOnePreparationAndConsumesApprovedTextInOrder() async throws {
        let events = Events()
        let firstSpeaking = expectation(description: "First chapter is speaking")
        let nextPreparing = expectation(description: "Second chapter is preparing")
        let release = AsyncStream<Void>.makeStream()
        let task = Task { [chapters] in
            try await ChapterPipeline.run(chapters, startingWith: 0) { chapter in
                await events.record("prepare " + chapter.title)
                if chapter.id == chapters[1].id { nextPreparing.fulfill() }
                return [SpeechExcerpt(text: chapter.title + " aufbereitet")]
            } speak: { index, chapter, script, spoken in
                XCTAssertEqual(index, spoken)
                XCTAssertEqual(script.map(\.text), [chapter.title + " aufbereitet"])
                await events.record("speak " + chapter.title)
                if index == 0 {
                    firstSpeaking.fulfill()
                    for await _ in release.stream {}
                }
                return (spoken + 1, RenderedChapter(title: chapter.title, segments: []))
            }
        }
        await fulfillment(of: [firstSpeaking, nextPreparing], timeout: 3)
        let concurrent = await events.values
        XCTAssertEqual(concurrent.first, "prepare Eins")
        XCTAssertEqual(Set(concurrent), ["prepare Eins", "speak Eins", "prepare Zwei"])
        release.continuation.finish()
        let result = try await task.value
        XCTAssertEqual(result.map(\.title), chapters.map(\.title))
        let all = await events.values
        XCTAssertEqual(all.count, 6)
        XCTAssertEqual(all.filter { $0.hasPrefix("prepare") }, ["prepare Eins", "prepare Zwei", "prepare Drei"])
    }

    func testSpeakingFailureCancelsAndJoinsPreparation() async {
        await checkCancellation(.speakingFails)
    }

    func testPreparationFailureCancelsAndJoinsSpeech() async {
        await checkCancellation(.preparationFails)
    }

    func testParentCancellationStopsBothStages() async {
        await checkCancellation(.cancelled)
    }

    private enum Outcome: Error {
        case speakingFails, preparationFails, cancelled
    }

    private func checkCancellation(_ outcome: Outcome) async {
        let events = Events()
        let speaking = expectation(description: "Speaking")
        let preparing = expectation(description: "Preparing")
        let release = AsyncStream<Void>.makeStream()
        let task = Task { [chapters] in
            try await ChapterPipeline.run(chapters, startingWith: 0) { chapter in
                if chapter.id == chapters[0].id { return [SpeechExcerpt(text: chapter.text)] }
                guard chapter.id == chapters[1].id else {
                    XCTFail("Unexpected third preparation")
                    throw CancellationError()
                }
                preparing.fulfill()
                if outcome == .preparationFails {
                    for await _ in release.stream {}
                    throw outcome
                }
                do { try await Task.sleep(for: .seconds(5)) }
                catch {
                    await events.record("preparation stopped")
                    throw error
                }
                XCTFail("Preparation continued after cancellation")
                return []
            } speak: { index, _, _, state in
                XCTAssertEqual(index, 0)
                speaking.fulfill()
                if outcome == .speakingFails {
                    for await _ in release.stream {}
                    throw outcome
                }
                do { try await Task.sleep(for: .seconds(5)) }
                catch {
                    await events.record("speech stopped")
                    throw error
                }
                XCTFail("Speech continued after cancellation")
                return (state, nil)
            }
        }
        await fulfillment(of: [speaking, preparing], timeout: 3)
        if outcome == .cancelled { task.cancel() }
        release.continuation.finish()
        do {
            _ = try await task.value
            XCTFail("Pipeline finished successfully")
        } catch {
            if outcome == .cancelled { XCTAssertTrue(error is CancellationError) }
            else { XCTAssertEqual(error as? Outcome, outcome) }
        }
        let stopped = await events.values
        if outcome != .preparationFails { XCTAssertTrue(stopped.contains("preparation stopped")) }
        if outcome != .speakingFails { XCTAssertTrue(stopped.contains("speech stopped")) }
    }

    private actor Events {
        private(set) var values: [String] = []
        func record(_ value: String) { values.append(value) }
    }
}
