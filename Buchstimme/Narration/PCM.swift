import AVFoundation
import Foundation

enum PCM {
    static func isReadable(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path), let file = try? AVAudioFile(forReading: url) else { return false }
        return file.length > 0 && file.processingFormat.sampleRate == Double(AudiobookExport.sampleRate)
            && file.processingFormat.channelCount == 1
    }

    /// Writes the trimmed waveform and returns its duration in seconds.
    @discardableResult
    static func save(_ samples: [Float], to url: URL) throws -> Double {
        guard let first = samples.firstIndex(where: { abs($0) > 0.001 }),
              let last = samples.lastIndex(where: { abs($0) > 0.001 }), last - first > 1_200,
              samples.allSatisfy(\.isFinite) else {
            throw StudioError.message(L10n.text("Das Modell hat für diesen Textabschnitt keine hörbare Stimme erzeugt."))
        }
        let start = max(0, first - 1_080)
        let end = min(samples.count, last + 2_160)
        let frameCount = AVAudioFrameCount(end - start)
        let rate = Double(AudiobookExport.sampleRate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            throw StudioError.message(L10n.text("Der Audioabschnitt konnte nicht gespeichert werden."))
        }
        buffer.frameLength = frameCount
        samples.withUnsafeBufferPointer { input in
            if let address = input.baseAddress { channel.update(from: address + start, count: Int(frameCount)) }
        }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temp) }
        let output = try AVAudioFile(forWriting: temp, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16
        ])
        do {
            defer { output.close() }
            try output.write(from: buffer)
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
        return Double(frameCount) / rate
    }
}
