import AVFoundation
import Foundation
import XCTest
@testable import Buchstimme

final class NumberedExportTests: XCTestCase {
    func testConcurrentExportsKeepExistingBookAndUseDistinctNames() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let audio = directory.appendingPathComponent("Sprache.wav")
        try PCM.save([Float](repeating: 0.125, count: 24_000), to: audio)
        let destination = directory.appendingPathComponent("Ausgabe.m4b")
        let earlierEdition = Data("Vorherige Ausgabe".utf8)
        try earlierEdition.write(to: destination)

        let chapters = [RenderedChapter(title: "Anfang", segments: [audio])]
        let draft = Draft(book: Book(metadata: BookMetadata(title: "Ausgabe"), chapters: [],
                                     sourceName: "Ausgabe.pdf", format: .pdf))
        let files = try await withThrowingTaskGroup(of: URL.self, returning: [URL].self) { group in
            for _ in 0..<2 {
                group.addTask {
                    try AudiobookExport.write(chapters, for: draft, to: destination, existingFile: .useNumberedName).url
                }
            }
            var result: [URL] = []
            for try await file in group { result.append(file) }
            return result
        }

        XCTAssertEqual(try Data(contentsOf: destination), earlierEdition)
        XCTAssertEqual(Set(files.map(\.lastPathComponent)), ["Ausgabe (2).m4b", "Ausgabe (3).m4b"])
        for file in files {
            let audio = AVURLAsset(url: file)
            let playable = try await audio.load(.isPlayable)
            XCTAssertTrue(playable)
        }
    }
}
