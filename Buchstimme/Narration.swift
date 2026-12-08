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
    /// Counts are per chapter when future chapters are still being prepared.
    var countsCurrentChapter = false
    var finished: Int
    var total: Int
    /// Work units for the ETA. Pipelined runs weight each chapter by its source text size.
    var pendingDone = 0
    var pendingTotal = 0
    /// Spoken audio and the time the model needed for it during this run.
    var audioSeconds = 0.0
    var synthesisSeconds = 0.0

    var fractionCompleted: Double {
        if countsCurrentChapter && pendingTotal > 0 { return Double(pendingDone) / Double(pendingTotal) }
        return total > 0 ? Double(finished) / Double(total) : 0
    }

    var realtimeFactor: Double? {
        synthesisSeconds > 5 && audioSeconds > 0 ? audioSeconds / synthesisSeconds : nil
    }
}

struct RenderSummary: Sendable {
    let url: URL
    let duration: TimeInterval
    let chapters: Int
}

enum NarrationProgress: Sendable {
    case loading(VoiceModel, Double?)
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
    typealias PrepareChapter = @Sendable (Chapter) async throws -> [SpeechExcerpt]
    typealias Update = @MainActor @Sendable (NarrationProgress) -> Void

    private struct ActiveModel {
        let key: String
        let model: Qwen3TTSModel
    }

    private struct PreparedVoice: Sendable {
        let model: Qwen3TTSModel
        let prompt: String?
        let reference: Qwen3TTSModel.Qwen3TTSReferenceConditioning?
    }

    private var active: ActiveModel?

    func preview(_ draft: Draft, chapter: Chapter, workspace: URL, update: @escaping Update) async throws -> [URL] {
        var excerpts: [SpeechExcerpt] = []
        var remaining = 170
        for source in draft.speech(in: chapter) {
            guard remaining > 20 || excerpts.isEmpty else { break }
            guard let text = Segmentation.parts(source.text, language: draft.voice.language, limit: remaining).first else { continue }
            excerpts.append(SpeechExcerpt(text: text, direction: source.direction))
            if text.count < source.text.count { break }
            remaining -= text.count + 1
        }
        return try await preview(draft, excerpts: excerpts, workspace: workspace, update: update)
    }

    func preview(_ draft: Draft, excerpt: SpeechExcerpt, workspace: URL, update: @escaping Update) async throws -> URL {
        try await preview(draft, excerpts: [excerpt], workspace: workspace, update: update)[0]
    }

    func preview(_ draft: Draft, selectedText: String, workspace: URL, update: @escaping Update) async throws -> [URL] {
        try await previewPassage(draft, excerpt: SpeechExcerpt(text: selectedText), workspace: workspace, update: update)
    }

    func previewPassage(_ draft: Draft, excerpt: SpeechExcerpt, workspace: URL, update: @escaping Update) async throws -> [URL] {
        let excerpts = Segmentation.parts(excerpt.text, language: draft.voice.language).map { SpeechExcerpt(text: $0, direction: excerpt.direction) }
        return try await preview(draft, excerpts: excerpts, workspace: workspace, update: update)
    }

    private func preview(_ draft: Draft, excerpts: [SpeechExcerpt], workspace: URL, update: @escaping Update) async throws -> [URL] {
        guard !excerpts.isEmpty, excerpts.allSatisfy({ !$0.text.trimmed.isEmpty }) else {
            throw StudioError.message(L10n.text("Dieser Abschnitt enthält keinen Text für die Hörprobe."))
        }
        let cache = try cacheDirectory(in: workspace)
        let key = try digest(for: draft.voice)
        var voice: PreparedVoice?
        var clips: [URL] = []
        for excerpt in excerpts {
            try Task.checkCancellation()
            let target = segmentURL(prefix: "abschnitt", text: excerpt.cacheInput(for: draft.voice.model), key: key, inside: cache)
            if !PCM.isReadable(at: target) {
                if voice == nil { voice = try await prepare(draft.voice, key: key, workspace: workspace, cache: cache, update: update) }
                if let voice {
                    await update(.speaking(SpeechProgress(chapter: "Hörprobe", finished: clips.count, total: excerpts.count)))
                    try await synthesize(excerpt, using: voice, settings: draft.voice, to: target)
                }
            }
            clips.append(target)
        }
        return clips
    }

    func unload() {
        guard active != nil else { return }
        active = nil
        Memory.clearCache()
    }

    private struct Section {
        let excerpt: SpeechExcerpt
        let file: URL
        let pending: Int
    }

    private struct RenderState: Sendable {
        var progress: SpeechProgress
        var voice: PreparedVoice?
        var lastReport = ContinuousClock.now
    }

    @discardableResult
    func render(_ draft: Draft, workspace: URL, to destination: URL, bitrate: Int = 48_000,
                existingFile: AudiobookExport.ExistingFilePolicy = .replace, prepareChapter: PrepareChapter? = nil,
                update: @escaping Update) async throws -> RenderSummary {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: L10n.text("Hörbuch erzeugen"))
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let cache = try cacheDirectory(in: workspace)
        let key = try digest(for: draft.voice)
        let chapters = draft.book.chapters.filter(\.included)
        var state = RenderState(progress: SpeechProgress(chapter: "", chapterCount: chapters.count, finished: 0, total: 0))
        var rendered: [RenderedChapter] = []

        if let prepareChapter {
            // Section counts can change when a caption becomes a description or a repeat is omitted.
            // Estimate the whole run with stable source sizes, then measure each ready chapter exactly.
            let weights = chapters.map { max(1, $0.text.utf8.count) }
            state.progress.pendingTotal = weights.reduce(0, +)
            state.progress.countsCurrentChapter = true
            rendered = try await ChapterPipeline.run(chapters, startingWith: state, prepare: prepareChapter) {
                index, chapter, script, previous in
                var current = previous
                let sections = self.sections(for: script, model: draft.voice.model, key: key, cache: cache)
                let result = try await self.speak(chapter, number: index + 1, sections: sections, weight: weights[index],
                                                  state: &current, settings: draft.voice, key: key, workspace: workspace,
                                                  cache: cache, update: update)
                return (current, result)
            }
        } else {
            let jobs = try chapters.compactMap { chapter -> (Chapter, [Section])? in
                try Task.checkCancellation()
                let parts = sections(for: draft.speech(in: chapter), model: draft.voice.model, key: key, cache: cache)
                return parts.isEmpty ? nil : (chapter, parts)
            }
            state.progress.chapterCount = jobs.count
            for (_, sections) in jobs {
                state.progress.total += sections.count
                state.progress.pendingTotal += sections.reduce(0) { $0 + $1.pending }
            }
            for (index, job) in jobs.enumerated() {
                if let result = try await speak(job.0, number: index + 1, sections: job.1, weight: nil, state: &state,
                                                settings: draft.voice, key: key, workspace: workspace, cache: cache, update: update) {
                    rendered.append(result)
                }
            }
        }
        try Task.checkCancellation()
        guard !rendered.isEmpty else { throw StudioError.message(L10n.text("Wähle mindestens ein Kapitel mit vorlesbarem Text aus.")) }
        await update(.exporting)
        let file = try AudiobookExport.write(rendered, for: draft, to: destination, bitrate: bitrate, existingFile: existingFile)
        return RenderSummary(url: file.url, duration: file.duration, chapters: rendered.count)
    }

    private nonisolated func sections(for script: [SpeechExcerpt], model: VoiceModel, key: String, cache: URL) -> [Section] {
        script.map { excerpt in
            let file = segmentURL(prefix: "abschnitt", text: excerpt.cacheInput(for: model), key: key, inside: cache)
            let cached = FileManager.default.fileExists(atPath: file.path)
            return Section(excerpt: excerpt, file: file, pending: cached ? 0 : max(1, excerpt.text.utf8.count))
        }
    }

    private func speak(_ chapter: Chapter, number: Int, sections: [Section], weight: Int?, state: inout RenderState,
                       settings: VoiceSettings, key: String, workspace: URL, cache: URL, update: @escaping Update) async throws -> RenderedChapter? {
        try Task.checkCancellation()
        let title = chapter.title.trimmed.isEmpty ? "Kapitel" : chapter.title.trimmed
        let initialWork = state.progress.pendingDone
        if weight != nil {
            state.progress.total = sections.count
            state.progress.finished = 0
        }
        state.progress.chapter = title
        state.progress.chapterID = chapter.id
        state.progress.chapterNumber = number
        if let weight, sections.isEmpty {
            state.progress.pendingDone += weight
            await update(.speaking(state.progress))
            return nil
        }
        await update(.speaking(state.progress))
        var segments: [URL] = []
        for (index, section) in sections.enumerated() {
            try Task.checkCancellation()
            if !PCM.isReadable(at: section.file) {
                if state.voice == nil {
                    state.voice = try await prepare(settings, key: key, workspace: workspace, cache: cache, update: update)
                    await update(.speaking(state.progress))
                }
                if let voice = state.voice {
                    let start = ContinuousClock.now
                    state.progress.audioSeconds += try await synthesize(section.excerpt, using: voice, settings: settings, to: section.file)
                    let elapsed = ContinuousClock.now - start
                    state.progress.synthesisSeconds += Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                }
            }
            segments.append(section.file)
            state.progress.finished += 1
            if let weight {
                state.progress.pendingDone = initialWork + Int(Double(weight) * (Double(index + 1) / Double(sections.count)))
            } else {
                state.progress.pendingDone = min(state.progress.pendingTotal, state.progress.pendingDone + section.pending)
            }
            // Keep already cached audio quick to traverse while still reporting chapter completion.
            if section.pending > 0 || index == sections.count - 1 || ContinuousClock.now - state.lastReport > .milliseconds(120) {
                state.lastReport = .now
                await update(.speaking(state.progress))
            }
        }
        return RenderedChapter(title: title, segments: segments)
    }

    private func prepare(_ settings: VoiceSettings, key: String, workspace: URL, cache: URL, update: @escaping Update) async throws -> PreparedVoice {
        if let message = settings.validationMessage { throw StudioError.message(message) }

        let language = settings.language.modelLanguage
        switch settings.model {
        case .custom, .customBF16, .compact:
            let model = try await load(settings.model, checkpoint: settings.localCheckpoint, key: key, update: update)
            return PreparedVoice(model: model, prompt: settings.presetPrompt(), reference: nil)
        case .clone:
            guard let reference = settings.reference else { throw StudioError.message(L10n.text("Die Stimmprobe fehlt.")) }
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
        await update(.loading(kind, nil))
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
                    update(.loading(kind, progress.totalUnitCount > 0 ? progress.fractionCompleted : nil))
                }
            }
        }

        try Task.checkCancellation()
        try Self.validateCheckpoint(directory, for: kind)
        await update(.preparing("Modell initialisieren …", nil))
        let model = try await Qwen3TTSModel.fromModelDirectory(directory)
        try Task.checkCancellation()
        guard model.sampleRate == AudiobookExport.sampleRate else {
            throw StudioError.message(L10n.text("Dieses Qwen3-TTS-Modell verwendet eine nicht unterstützte Abtastrate."))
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
            throw StudioError.message(L10n.text("Wähle einen vollständigen Qwen3-TTS-MLX-Modellordner für „%@“.", kind.label))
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

    private nonisolated func segmentURL(prefix: String, text: String, key: String, inside cache: URL) -> URL {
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
        if !settings.model.usesSectionDirection { effective.instruction = "" }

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
