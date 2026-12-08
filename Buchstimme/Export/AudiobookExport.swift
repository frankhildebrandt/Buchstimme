import AVFoundation
import Darwin
import Foundation

struct RenderedChapter: Sendable {
    let title: String
    let segments: [URL]
}

struct ChapterMark: Sendable {
    let title: String
    let frame: Int64
}

enum AudiobookExport {
    static let sampleRate = 24_000

    enum ExistingFilePolicy: Sendable {
        case replace, fail, useNumberedName
    }

    @discardableResult
    static func write(_ chapters: [RenderedChapter], for draft: Draft, to destination: URL, bitrate: Int = 48_000,
                      existingFile: ExistingFilePolicy = .replace) throws -> (url: URL, duration: TimeInterval) {
        let access = destination.startAccessingSecurityScopedResource()
        defer { if access { destination.stopAccessingSecurityScopedResource() } }

        let parent = destination.deletingLastPathComponent()
        let temporary = parent.appendingPathComponent(".buchstimme-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }

        let (marks, frames) = try encode(chapters, settings: draft.output, bitrate: bitrate, to: temporary)
        var metadata = draft.book.metadata
        if metadata.narrator.trimmed.isEmpty { metadata.narrator = draft.voice.narratorName }
        try QuickTimeChapters.install(marks, frames: frames, metadata: metadata,
                                      cover: draft.book.cover, language: draft.voice.language, in: temporary)
        var targetURL = destination
        var number = 1
        while true {
            try Task.checkCancellation()
            let result = temporary.withUnsafeFileSystemRepresentation { source in
                targetURL.withUnsafeFileSystemRepresentation { target in
                    guard let source, let target else { return EINVAL }
                    let status = existingFile == .replace ? Darwin.rename(source, target)
                        : Darwin.renamex_np(source, target, UInt32(RENAME_EXCL))
                    return status == 0 ? 0 : errno
                }
            }
            if result == 0 { return (targetURL, Double(frames) / Double(sampleRate)) }
            guard result == EEXIST, existingFile == .useNumberedName else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(result))
            }
            number += 1
            let stem = destination.deletingPathExtension().lastPathComponent
            targetURL = parent.appendingPathComponent("\(stem) (\(number)).\(destination.pathExtension)")
        }
    }

    private static func encode(_ chapters: [RenderedChapter], settings: ExportSettings, bitrate: Int,
                               to url: URL) throws -> ([ChapterMark], Int64) {
        let output = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Double(sampleRate),
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: bitrate
        ])
        defer { output.close() }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 65_536),
              let silence = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 65_536),
              let samples = silence.floatChannelData?[0] else {
            throw StudioError.message(L10n.text("Der Audiopuffer konnte nicht angelegt werden."))
        }
        samples.update(repeating: 0, count: Int(silence.frameCapacity))

        var marks: [ChapterMark] = []
        var frames: Int64 = 0
        for chapter in chapters {
            try Task.checkCancellation()
            guard !chapter.segments.isEmpty else { continue }
            if !marks.isEmpty { frames += try pause(settings.chapterPause, using: silence, to: output) }
            marks.append(ChapterMark(title: chapter.title, frame: frames))
            for (segmentIndex, segment) in chapter.segments.enumerated() {
                try Task.checkCancellation()
                if segmentIndex > 0 { frames += try pause(settings.segmentPause, using: silence, to: output) }
                let source = try AVAudioFile(forReading: segment)
                guard source.processingFormat == output.processingFormat, source.length > 0 else {
                    throw StudioError.message(L10n.text("Ein Audioabschnitt in „%@“ konnte nicht gelesen werden.", chapter.title))
                }
                while source.framePosition < source.length {
                    try source.read(into: buffer)
                    guard buffer.frameLength > 0 else {
                        throw StudioError.message(L10n.text("Ein Audioabschnitt in „%@“ ist unvollständig.", chapter.title))
                    }
                    try output.write(from: buffer)
                    frames += Int64(buffer.frameLength)
                }
            }
        }
        guard frames > 0 else { throw StudioError.message(L10n.text("Es gibt keine Audiodaten zum Exportieren.")) }
        return (marks, frames)
    }

    private static func pause(_ seconds: Double, using buffer: AVAudioPCMBuffer, to output: AVAudioFile) throws -> Int64 {
        let count = Int((min(5, max(0, seconds)) * Double(sampleRate)).rounded())
        var remaining = count
        while remaining > 0 {
            let frames = min(remaining, Int(buffer.frameCapacity))
            buffer.frameLength = AVAudioFrameCount(frames)
            try output.write(from: buffer)
            remaining -= frames
        }
        return Int64(count)
    }
}
