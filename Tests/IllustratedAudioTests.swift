import AVFoundation
import CoreGraphics
import XCTest
@testable import Buchstimme

final class IllustratedAudioTests: XCTestCase {
    func testApprovedFigureAndDirectionInLocalM4B() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BUCHSTIMME_TEST_ILLUSTRATED_AUDIO"] == "1",
                          "Set BUCHSTIMME_TEST_ILLUSTRATED_AUDIO=1 for local Qwen3-TTS 1.7B synthesis.")
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let figure = try barChart()
        let illustrated = Chapter(title: "Messung", text: "Messung\nZwei Balken im Vergleich.\nMessung\n\(figure.marker)",
                                  figures: [figure])
        let closing = Chapter(title: "Fazit", text: "Der Vergleich ist abgeschlossen.")
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Versuchsbericht"), chapters: [illustrated, closing],
                                    sourceName: "Messungen.pdf", format: .pdf))
        draft.voice.model = .custom
        draft.voice.language = .de
        draft.listening.mode = .adapted
        let sections = draft.preparationSections(in: illustrated)
        XCTAssertEqual(sections.filter(\.isRepeatedHeading).count, 1)
        let heading = try XCTUnwrap(sections.first(where: \.isRepeatedHeading))
        let omission = try XCTUnwrap(TextPreparationEngine.directEdit(for: heading, provider: .local, options: draft.listening.options))
        draft.listening.edits[heading.id] = SectionReview(suggestion: omission, accepted: omission)
        let chart = try XCTUnwrap(sections.first { $0.figure != nil })
        let words = "Der rechte Balken ist doppelt so hoch."
        let cue = "Emphasize the comparison, then pause."
        let explanation = try ListeningEdit(text: words, direction: cue, note: "Höhen verglichen.")
            .validated(for: chart, options: draft.listening.options)
        draft.listening.edits[chart.id] = SectionReview(suggestion: explanation, accepted: explanation)

        let ready = draft.speech(in: illustrated)
        let spokenText = ready.map(\.text).joined(separator: " ")
        XCTAssertEqual(spokenText.components(separatedBy: "Messung").count - 1, 1)
        XCTAssertEqual(ready.last, SpeechExcerpt(text: words, direction: cue))
        XCTAssertFalse(spokenText.contains(cue))
        XCTAssertFalse(spokenText.contains(figure.marker))
        XCTAssertFalse(spokenText.contains(figure.caption))

        let voice = VoiceEngine()
        let target = workspace.appendingPathComponent("Versuchsbericht.m4b")
        let result = try await voice.render(draft, workspace: workspace, to: target) { _ in }
        XCTAssertEqual(result.chapters, 2)
        let audioFolder = workspace.appendingPathComponent("Audio")
        let renderedClips = try FileManager.default.contentsOfDirectory(atPath: audioFolder.path)
        let preview = try await voice.preview(draft, chapter: illustrated, workspace: workspace) { _ in }
        XCTAssertEqual(preview.count, ready.count)
        XCTAssertTrue(preview.allSatisfy { renderedClips.contains($0.lastPathComponent) })
        var chapterEnds: [TimeInterval] = []
        var duration = 0.0
        for chapter in draft.book.chapters {
            for (i, excerpt) in draft.speech(in: chapter).enumerated() {
                if i > 0 { duration += draft.output.segmentPause }
                let clip = try await voice.preview(draft, excerpt: excerpt, workspace: workspace) { _ in }
                // The export already synthesized this exact wording and its separate cue.
                XCTAssertTrue(renderedClips.contains(clip.lastPathComponent))
                let pcm = try AVAudioFile(forReading: clip)
                XCTAssertGreaterThan(pcm.length, 0)
                duration += Double(pcm.length) / pcm.processingFormat.sampleRate
            }
            chapterEnds.append(duration)
            if chapter.id != closing.id { duration += draft.output.chapterPause }
        }
        await voice.unload()
        let asset = AVURLAsset(url: result.url)
        let actualDuration = try await asset.load(.duration).seconds
        XCTAssertEqual(actualDuration, duration, accuracy: 0.003)
        let marks = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["de"])
        var titles: [String] = []
        for mark in marks {
            if let title = try await mark.items.first?.load(.stringValue) { titles.append(title) }
        }
        XCTAssertEqual(titles, [illustrated.title, closing.title])
        let second = try XCTUnwrap(marks.last)
        XCTAssertEqual(second.timeRange.start.seconds, chapterEnds[0] + draft.output.chapterPause, accuracy: 0.003)
        let attachment = XCTAttachment(contentsOfFile: result.url)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func barChart() throws -> BookFigure {
        let context = try XCTUnwrap(CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 384,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 96, height: 64))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 16, y: 8, width: 20, height: 20))
        context.fill(CGRect(x: 56, y: 8, width: 20, height: 40))
        return BookFigure(number: 1, caption: "Balkenhöhen",
                          jpeg: try XCTUnwrap(CoverImage.jpeg(from: try XCTUnwrap(context.makeImage()))))
    }
}
