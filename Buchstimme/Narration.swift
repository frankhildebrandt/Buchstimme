import AVFoundation
import CryptoKit
import Foundation
import HuggingFace
import MLX
import MLXAudioCore
import MLXAudioTTS
import NaturalLanguage

struct SpeechProgress: Sendable {
    var chapter: String
    var chapterID: UUID?
    var chapterNumber = 1
    var chapterCount = 1
    /// Sections of the whole book, including sections that were already spoken earlier.
    var finished: Int
    var total: Int
    /// UTF-8 bytes that still had to be synthesized when this run started, used for the time estimate.
    var pendingDone = 0
    var pendingTotal = 0
    /// Spoken audio and the time the model needed for it during this run.
    var audioSeconds = 0.0
    var synthesisSeconds = 0.0

    var realtimeFactor: Double? {
        synthesisSeconds > 5 && audioSeconds > 0 ? audioSeconds / synthesisSeconds : nil
    }
}

struct RenderSummary: Sendable {
    let duration: TimeInterval
    let chapters: Int
}

enum NarrationProgress: Sendable {
    case preparing(String, Double?)
    case speaking(SpeechProgress)
    case exporting
}

enum Segmentation {
    static func parts(_ text: String, language: VoiceLanguage, limit: Int = 390) -> [String] {
        let clean = text.narrationText
        guard !clean.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = clean
        if language != .auto { tokenizer.setLanguage(NLLanguage(rawValue: language.rawValue)) }

        var combined: [String] = []
        var current = ""
        var cursor = clean.startIndex
        func incorporate(_ sentence: String) {
            for fragment in fragments(sentence, limit: limit) {
                if current.isEmpty {
                    current = fragment
                } else if current.count + fragment.count + 1 <= limit {
                    current += " " + fragment
                } else {
                    combined.append(current)
                    current = fragment
                }
            }
        }
        tokenizer.enumerateTokens(in: clean.startIndex..<clean.endIndex) { range, _ in
            incorporate(String(clean[cursor..<range.upperBound]))
            cursor = range.upperBound
            return true
        }
        if cursor < clean.endIndex { incorporate(String(clean[cursor...])) }
        if !current.isEmpty { combined.append(current) }
        return combined
    }

    private static func fragments(_ text: String, limit: Int) -> [String] {
        var remaining = text.trimmed[...]
        var parts: [String] = []
        while !remaining.isEmpty {
            let end = remaining.index(remaining.startIndex, offsetBy: limit, limitedBy: remaining.endIndex) ?? remaining.endIndex
            let prefix = remaining[..<end]
            if end == remaining.endIndex {
                parts.append(String(prefix).trimmed)
                break
            }
            let split = prefix.lastIndex(where: \.isWhitespace).flatMap { index in
                prefix.distance(from: prefix.startIndex, to: index) > limit / 2 ? index : nil
            } ?? end
            let part = String(remaining[..<split]).trimmed
            if !part.isEmpty { parts.append(part) }
            remaining = remaining[split...].drop(while: \.isWhitespace)
        }
        return parts
    }
}

actor VoiceEngine {
    typealias Update = @MainActor @Sendable (NarrationProgress) -> Void

    private struct ActiveModel {
        let key: String
        let model: Qwen3TTSModel
    }

    private struct PreparedVoice {
        let model: Qwen3TTSModel
        let prompt: String?
        let reference: Qwen3TTSModel.Qwen3TTSReferenceConditioning?
    }

    private var active: ActiveModel?

    func preview(_ draft: Draft, chapter: Chapter, workspace: URL, update: @escaping Update) async throws -> URL {
        let source = draft.listening.mode == .adapted
            ? draft.speech(in: chapter).first ?? SpeechExcerpt(text: "")
            : SpeechExcerpt(text: chapter.text)
        let text = Segmentation.parts(source.text, language: draft.voice.language, limit: 170).first ?? ""
        let excerpt = SpeechExcerpt(text: text, direction: source.direction)
        return try await preview(draft, excerpt: excerpt, workspace: workspace, update: update)
    }

    func preview(_ draft: Draft, excerpt: SpeechExcerpt, workspace: URL, update: @escaping Update) async throws -> URL {
        guard !excerpt.text.trimmed.isEmpty else { throw StudioError.message("Dieser Abschnitt enthält keinen Text für die Hörprobe.") }
        let cache = try cacheDirectory(in: workspace)
        let key = try digest(for: draft.voice)
        let target = segmentURL(prefix: "abschnitt", text: excerpt.cacheInput(for: draft.voice.model), key: key, inside: cache)
        if PCM.isReadable(at: target) { return target }
        let voice = try await prepare(draft.voice, key: key, workspace: workspace, cache: cache, update: update)
        await update(.speaking(SpeechProgress(chapter: "Hörprobe", finished: 0, total: 1)))
        try await synthesize(excerpt, using: voice, settings: draft.voice, to: target)
        return target
    }

    func unload() {
        guard active != nil else { return }
        active = nil
        Memory.clearCache()
    }

    @discardableResult
    func render(_ draft: Draft, workspace: URL, to destination: URL, bitrate: Int = 48_000,
                update: @escaping Update) async throws -> RenderSummary {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Hörbuch erzeugen")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        struct Section {
            let excerpt: SpeechExcerpt
            let file: URL
            let pending: Int
        }
        struct Job {
            let id: UUID
            let title: String
            let sections: [Section]
        }

        let cache = try cacheDirectory(in: workspace)
        let key = try digest(for: draft.voice)
        let jobs = try draft.book.chapters.filter(\.included).compactMap { chapter -> Job? in
            try Task.checkCancellation()
            let parts = draft.speech(in: chapter)
            guard !parts.isEmpty else { return nil }
            let sections = parts.map { excerpt in
                let file = segmentURL(prefix: "abschnitt", text: excerpt.cacheInput(for: draft.voice.model), key: key, inside: cache)
                let cached = FileManager.default.fileExists(atPath: file.path)
                return Section(excerpt: excerpt, file: file, pending: cached ? 0 : max(1, excerpt.text.utf8.count))
            }
            return Job(id: chapter.id, title: chapter.title.trimmed.isEmpty ? "Kapitel" : chapter.title.trimmed, sections: sections)
        }
        let total = jobs.reduce(0) { $0 + $1.sections.count }
        guard total > 0 else { throw StudioError.message("Wähle mindestens ein Kapitel mit vorlesbarem Text aus.") }

        var progress = SpeechProgress(chapter: jobs[0].title, chapterID: jobs[0].id, chapterCount: jobs.count, finished: 0, total: total)
        progress.pendingTotal = jobs.reduce(0) { $0 + $1.sections.reduce(0) { $0 + $1.pending } }
        var voice: PreparedVoice?
        var rendered: [RenderedChapter] = []
        var lastReport = ContinuousClock.now
        for (number, job) in jobs.enumerated() {
            progress.chapter = job.title
            progress.chapterID = job.id
            progress.chapterNumber = number + 1
            await update(.speaking(progress))
            var segments: [URL] = []
            for section in job.sections {
                try Task.checkCancellation()
                if !PCM.isReadable(at: section.file) {
                    if voice == nil {
                        voice = try await prepare(draft.voice, key: key, workspace: workspace, cache: cache, update: update)
                        await update(.speaking(progress))
                    }
                    if let voice {
                        let start = ContinuousClock.now
                        progress.audioSeconds += try await synthesize(section.excerpt, using: voice, settings: draft.voice, to: section.file)
                        let elapsed = ContinuousClock.now - start
                        progress.synthesisSeconds += Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                    }
                }
                segments.append(section.file)
                progress.finished += 1
                progress.pendingDone = min(progress.pendingTotal, progress.pendingDone + section.pending)
                // Already spoken sections pass instantly, so their updates are throttled.
                if section.pending > 0 || ContinuousClock.now - lastReport > .milliseconds(120) {
                    lastReport = .now
                    await update(.speaking(progress))
                }
            }
            rendered.append(RenderedChapter(title: job.title, segments: segments))
        }
        await update(.speaking(progress))
        try Task.checkCancellation()
        await update(.exporting)
        let duration = try AudiobookExport.write(rendered, for: draft, to: destination, bitrate: bitrate)
        return RenderSummary(duration: duration, chapters: rendered.count)
    }

    private func prepare(_ settings: VoiceSettings, key: String, workspace: URL, cache: URL, update: @escaping Update) async throws -> PreparedVoice {
        if let message = settings.validationMessage { throw StudioError.message(message) }

        let language = settings.language.modelLanguage
        switch settings.model {
        case .custom, .compact:
            let model = try await load(settings.model, checkpoint: settings.localCheckpoint, key: key, update: update)
            return PreparedVoice(model: model, prompt: settings.presetPrompt(), reference: nil)
        case .clone:
            guard let reference = settings.reference else { throw StudioError.message("Die Stimmprobe fehlt.") }
            let model = try await load(.clone, checkpoint: settings.localCheckpoint, key: key, update: update)
            let clip = workspace.appendingPathComponent(reference.file)
            let (_, samples) = try loadAudioArray(from: clip, sampleRate: model.sampleRate)
            let condition = try model.prepareReferenceConditioning(refAudio: samples, refText: settings.referenceText.trimmed, language: language)
            return PreparedVoice(model: model, prompt: nil, reference: condition)
        case .design:
            let line = settings.language.referenceLine
            let clip = segmentURL(prefix: "stimme", text: line, key: key, inside: cache)
            if !PCM.isReadable(at: clip) {
                try await designReference(line, settings: settings, key: key, to: clip, update: update)
            }
            let base = try await load(.clone, checkpoint: nil, key: key, update: update)
            let (_, samples) = try loadAudioArray(from: clip, sampleRate: base.sampleRate)
            let condition = try base.prepareReferenceConditioning(refAudio: samples, refText: line, language: language)
            return PreparedVoice(model: base, prompt: nil, reference: condition)
        }
    }

    private func designReference(_ text: String, settings: VoiceSettings, key: String, to url: URL, update: @escaping Update) async throws {
        let model = try await load(.design, checkpoint: settings.localCheckpoint, key: key, update: update)
        await update(.preparing("Stimme entwerfen …", nil))
        let voice = PreparedVoice(model: model, prompt: settings.design.trimmed, reference: nil)
        try await synthesize(SpeechExcerpt(text: text), using: voice, settings: settings, to: url)
    }

    private func load(_ kind: VoiceModel, checkpoint: URL?, key: String, update: @escaping Update) async throws -> Qwen3TTSModel {
        let identity = checkpoint == nil ? kind.repo : "\(kind.repo)/lokal/\(key)"
        if let active, active.key == identity { return active.model }

        active = nil
        Memory.clearCache()
        Memory.cacheLimit = 256 * 1_024 * 1_024
        await update(.preparing("\(kind.label) laden …", nil))
        let directory: URL
        if let checkpoint {
            directory = checkpoint
        } else {
            let client = HubClient(host: HubClient.defaultHost, bearerToken: nil, cache: .default)
            let repo = Repo.ID(rawValue: kind.repo)!
            let files = ["*.json", "*.txt", "*.safetensors"]
            if let cached = try? await client.downloadSnapshot(of: repo, matching: files, localFilesOnly: true),
               (try? Self.validateCheckpoint(cached, for: kind)) != nil {
                directory = cached
            } else {
                try Task.checkCancellation()
                directory = try await client.downloadSnapshot(of: repo, matching: files) { progress in
                    update(.preparing("\(kind.label) laden …", progress.totalUnitCount > 0 ? progress.fractionCompleted : nil))
                }
            }
        }

        try Task.checkCancellation()
        try Self.validateCheckpoint(directory, for: kind)
        await update(.preparing("Modell initialisieren …", nil))
        let model = try await Qwen3TTSModel.fromModelDirectory(directory)
        try Task.checkCancellation()
        guard model.sampleRate == AudiobookExport.sampleRate else {
            throw StudioError.message("Dieses Qwen3-TTS-Modell verwendet eine nicht unterstützte Abtastrate.")
        }
        active = ActiveModel(key: identity, model: model)
        return model
    }

    static func validateCheckpoint(_ url: URL, for kind: VoiceModel) throws {
        struct Configuration: Decodable {
            let model_type: String?
            let tts_model_type: String?
        }
        let config = url.appendingPathComponent("config.json")
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        let existing = FileManager.default
        let tokenizer = existing.fileExists(atPath: url.appendingPathComponent("tokenizer.json").path)
            || ["vocab.json", "merges.txt"].allSatisfy { existing.fileExists(atPath: url.appendingPathComponent($0).path) }
        guard let data = try? Data(contentsOf: config),
              let configuration = try? JSONDecoder().decode(Configuration.self, from: data),
              configuration.model_type == "qwen3_tts", configuration.tts_model_type == kind.checkpointType,
              files.contains(where: { $0.pathExtension == "safetensors" }),
              tokenizer, ["config.json", "model.safetensors"].allSatisfy({
                  existing.fileExists(atPath: url.appendingPathComponent("speech_tokenizer/\($0)").path)
              }) else {
            throw StudioError.message("Wähle einen vollständigen Qwen3-TTS-MLX-Modellordner für „\(kind.label)“.")
        }
    }

    @discardableResult
    private func synthesize(_ excerpt: SpeechExcerpt, using voice: PreparedVoice, settings: VoiceSettings, to url: URL) async throws -> Double {
        let text = excerpt.text
        var parameters = voice.model.defaultGenerationParameters
        parameters.maxTokens = min(1_600, max(350, text.count * 4))
        parameters.temperature = Float(settings.temperature)
        parameters.topP = Float(settings.topP)
        parameters.topK = settings.topK
        parameters.repetitionPenalty = Float(settings.repetitionPenalty)
        let waveform: MaterializedArray
        if let reference = voice.reference {
            waveform = try await voice.model.generate(text: text, conditioning: reference, generationParameters: parameters)
        } else {
            let prompt = settings.model.usesSectionDirection && !excerpt.direction.isEmpty
                ? settings.presetPrompt(sectionDirection: excerpt.direction) : voice.prompt
            waveform = try await voice.model.generate(text: text, voice: prompt, refAudio: nil, refText: nil,
                                                      language: settings.language.modelLanguage, generationParameters: parameters)
        }
        try Task.checkCancellation()
        return try PCM.save(waveform.asArray(Float.self), to: url)
    }

    private func cacheDirectory(in workspace: URL) throws -> URL {
        let url = workspace.appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func segmentURL(prefix: String, text: String, key: String, inside cache: URL) -> URL {
        let digest = Data((key + "\n" + text).utf8).sha256
        return cache.appendingPathComponent("\(prefix)-\(digest).wav")
    }

    private func digest(for settings: VoiceSettings) throws -> String {
        // Only settings that affect the waveform are used in the reuse key.
        var effective = settings
        if settings.model != .design { effective.design = "" }
        if settings.model != .clone {
            effective.reference = nil
            effective.referenceText = ""
        } else {
            effective.reference?.name = ""
        }
        if !settings.model.isPreset { effective.speaker = "" }
        if settings.model != .custom { effective.instruction = "" }

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var bytes = try encoder.encode(effective)
        bytes.append(Data("buchstimme-tts-v1".utf8))
        if let url = effective.localCheckpoint {
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
            if let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) {
                let list = files.compactMap { $0 as? URL }.sorted { $0.path < $1.path }
                for file in list {
                    let values = try? file.resourceValues(forKeys: Set(keys))
                    bytes.append(Data("\(file.path)@\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0):\(values?.fileSize ?? 0)\n".utf8))
                }
            }
        }
        return bytes.sha256
    }
}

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
            throw StudioError.message("Das Modell hat für diesen Textabschnitt keine hörbare Stimme erzeugt.")
        }
        let start = max(0, first - 1_080)
        let end = min(samples.count, last + 2_160)
        let frameCount = AVAudioFrameCount(end - start)
        let rate = Double(AudiobookExport.sampleRate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            throw StudioError.message("Der Audioabschnitt konnte nicht gespeichert werden.")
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

extension Data {
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

private extension VoiceLanguage {
    var referenceLine: String {
        switch self {
        case .de: "Am nächsten Morgen fiel warmes Licht durch das Fenster. Draußen erwachte die Stadt, ganz langsam und leise."
        case .fr: "Le lendemain matin, une lumière douce traversait la fenêtre. Dehors, la ville s'éveillait lentement."
        case .it: "La mattina seguente una luce calda entrò dalla finestra. Fuori, la città si svegliava lentamente."
        case .es: "A la mañana siguiente, una luz cálida entraba por la ventana. Afuera, la ciudad despertaba lentamente."
        case .pt: "Na manhã seguinte, uma luz quente entrava pela janela. Lá fora, a cidade acordava devagar."
        case .zh: "第二天早晨，温暖的阳光照进窗户。窗外的城市安安静静，正从睡梦中慢慢醒来。"
        case .ja: "翌朝、暖かな光が窓から差し込みました。外では静かな街がゆっくりと目を覚ましていました。"
        case .ko: "다음 날 아침, 따뜻한 햇살이 창문을 비추었습니다. 창밖의 도시는 조용히 잠에서 깨어났습니다."
        case .ru: "На следующее утро тёплый свет падал из окна. На улице город медленно и тихо просыпался."
        case .auto, .en: "The next morning, warm light fell through the window. Outside, the city was waking slowly and quietly."
        }
    }
}
