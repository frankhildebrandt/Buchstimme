import SwiftUI
import XCTest
@testable import Buchstimme

@MainActor
final class SelectionPreviewTests: XCTestCase {
    func testPreviewUsesSelectedPassagesAndClearsThemOnChapterSwitch() throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = EditorModel(projects: directory)
        let first = Chapter(title: "Anfang", text: "Am Zürichsee hört Zoë die Vögel.")
        let next = Chapter(title: "Weiter", text: "Ein neuer Tag.")
        model.draft = Draft(book: Book(metadata: BookMetadata(title: "Test"), chapters: [first, next],
                                       sourceName: "Test.md", format: .markdown))
        model.selectedID = first.id
        let lake = try XCTUnwrap(first.text.range(of: "Zürichsee"))
        let name = try XCTUnwrap(first.text.range(of: "Zoë"))
        model.editorSelection = TextSelection(range: name)
        XCTAssertEqual(model.selectedPreviewText, "Zoë")
        XCTAssertEqual(model.previewTitle, "Markierung probehören")
        var ranges = RangeSet<String.Index>()
        ranges.insert(contentsOf: lake)
        ranges.insert(contentsOf: name)
        model.editorSelection = TextSelection(ranges: ranges)
        XCTAssertEqual(model.selectedPreviewText, "Zürichsee\n\nZoë")
        model.editorSelection = TextSelection(insertionPoint: lake.lowerBound)
        XCTAssertNil(model.selectedPreviewText)
        model.editorSelection = TextSelection(range: name)
        model.selectedID = next.id
        XCTAssertNil(model.editorSelection)
        XCTAssertNil(model.selectedPreviewText)
    }

    func testLongSelectionSynthesizesEveryPartInOrder() async throws {
        let profiles = ProcessInfo.processInfo.environment["BUCHSTIMME_TEST_MODELS"] ?? ""
        try XCTSkipUnless(profiles.split(separator: ",").contains("compact"))
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = String(repeating: "Am See beginnt ein neuer Tag. ", count: 13) + "Ein Zug fährt los."
        let chapter = Chapter(title: "Morgen", text: "Kapitelanfang. " + text)
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Test"), chapters: [chapter],
                                     sourceName: "Test.md", format: .markdown))
        draft.voice.model = .compact
        draft.voice.language = .de
        let parts = Segmentation.parts(text, language: .de)
        XCTAssertGreaterThan(parts.count, 1)
        let engine = VoiceEngine()
        let clips = try await engine.preview(draft, selectedText: text, workspace: directory) { _ in }
        XCTAssertEqual(clips.count, parts.count)
        for (part, clip) in zip(parts, clips) {
            XCTAssertTrue(PCM.isReadable(at: clip))
            let cached = try await engine.preview(draft, excerpt: SpeechExcerpt(text: part), workspace: directory) { _ in }
            XCTAssertEqual(clip, cached)
        }
    }
}
