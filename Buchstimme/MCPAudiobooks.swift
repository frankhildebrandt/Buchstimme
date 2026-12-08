import Foundation

@MainActor
final class MCPAudiobooks {
    static let tools = AudiobookTool.allCases.map(\.definition)

    private let engine = VoiceEngine()
    private var jobs: [UUID: ExportJob] = [:]
    private var recentJobs: [UUID] = []
    private var activeExport: (id: UUID, task: Task<Void, Never>)?
    private var isShuttingDown = false

    var isIdle: Bool { activeExport == nil }

    func call(_ name: String, arguments: [String: MCPValue]) async throws -> [String: MCPValue] {
        guard let tool = AudiobookTool(rawValue: name) else {
            throw StudioError.message("Unknown tool: \(name).")
        }
        if let unexpected = arguments.keys.sorted().first(where: { tool.properties[$0] == nil }) {
            throw StudioError.message("Unknown argument: \(unexpected).")
        }
        switch tool {
        case .inspect:
            let book = try await Self.readBook(from: Self.source(in: arguments)) { _ in }
            let metadata = book.metadata
            return [
                "metadata": .object([
                    "title": .string(metadata.title), "author": .string(metadata.author),
                    "narrator": .string(metadata.narrator), "genre": .string(metadata.genre),
                    "series": .string(metadata.series), "volume": .string(metadata.volume),
                    "year": .string(metadata.year), "publisher": .string(metadata.publisher),
                    "summary": .string(metadata.summary), "languageCode": .string(metadata.languageCode)
                ]),
                "format": .string(book.format.rawValue),
                "sourceName": .string(book.sourceName),
                "chapterCount": .integer(Int64(book.chapters.count)),
                "chapterTitles": .array(book.chapters.map { .string($0.title) }),
                "importNotes": .array(book.importNotes.map { .string($0) })
            ]
        case .start:
            guard !isShuttingDown else { throw CancellationError() }
            try Task.checkCancellation()
            guard isIdle else { throw StudioError.message("An audiobook export is already running.") }
            let source = try Self.source(in: arguments)
            let output = try Self.destination(in: arguments)
            let options = try ExportOptions(arguments)
            return startExport(from: source, to: output, options: options)
        case .get:
            return try job(for: arguments).result
        case .cancel:
            let job = try job(for: arguments)
            return cancelExport(job).result
        }
    }

    func shutdown() {
        isShuttingDown = true
        if let id = activeExport?.id, let job = jobs[id] { _ = cancelExport(job) }
    }

    private func startExport(from source: URL, to output: URL, options: ExportOptions) -> [String: MCPValue] {
        let job = ExportJob(output: output)
        if recentJobs.count == 20 { jobs.removeValue(forKey: recentJobs.removeFirst()) }
        recentJobs.append(job.id)
        jobs[job.id] = job
        activeExport = (job.id, Task { await runExport(job.id, from: source, to: output, options: options) })
        return job.result
    }

    private func runExport(_ id: UUID, from source: URL, to output: URL, options: ExportOptions) async {
        defer { activeExport = nil }
        do {
            let book = try await Self.readBook(from: source) { [weak self] progress in
                Task { @MainActor [weak self] in self?.updateImport(id, progress: progress) }
            }
            var draft = Draft.new(for: book)
            let language = options.language ?? draft.voice.language
            draft.voice = options.voice
            draft.voice.language = language
            jobs[id]?.title = book.metadata.title
            jobs[id]?.phase = .preparing
            jobs[id]?.progress = nil

            let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("Buchstimme-MCP-\(id)", isDirectory: true)
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: workspace) }
            let summary = try await engine.render(draft, workspace: workspace, to: output, bitrate: options.bitrate,
                                                  existingFile: .fail) { [weak self] progress in
                self?.updateNarration(id, progress: progress)
            }
            jobs[id]?.summary = summary
            jobs[id]?.bytes = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            jobs[id]?.status = .succeeded
            jobs[id]?.progress = 1
            jobs[id]?.message = nil
        } catch is CancellationError {
            jobs[id]?.status = .cancelled
            jobs[id]?.message = nil
        } catch {
            jobs[id]?.status = Task.isCancelled ? .cancelled : .failed
            jobs[id]?.message = Task.isCancelled ? nil : error.localizedDescription
        }
    }

    private func updateImport(_ id: UUID, progress: Double) {
        guard jobs[id]?.status == .running, jobs[id]?.phase == .importing, progress.isFinite else { return }
        let fraction = max(jobs[id]?.progress ?? 0, min(progress, 1))
        jobs[id]?.progress = fraction
    }

    private func updateNarration(_ id: UUID, progress: NarrationProgress) {
        guard jobs[id]?.status == .running else { return }
        func updatePreparation(_ message: String, fraction: Double?) {
            jobs[id]?.phase = .preparing
            jobs[id]?.progress = fraction.flatMap { $0.isFinite ? max(0, min($0, 1)) : nil }
            jobs[id]?.message = message
        }
        switch progress {
        case .loading(let model, let fraction):
            updatePreparation("\(model.label(in: .german)) laden …", fraction: fraction)
        case .preparing(let message, let fraction):
            updatePreparation(message, fraction: fraction)
        case .speaking(let speech):
            jobs[id]?.phase = .synthesizing
            jobs[id]?.progress = Double(speech.finished) / Double(speech.total)
            jobs[id]?.completedSections = speech.finished
            jobs[id]?.totalSections = speech.total
            jobs[id]?.message = speech.chapter
        case .exporting:
            jobs[id]?.phase = .writing
            jobs[id]?.progress = nil
            jobs[id]?.message = nil
        }
    }

    private func cancelExport(_ job: ExportJob) -> ExportJob {
        guard job.status == .running, let activeExport, activeExport.id == job.id else { return job }
        var cancelling = job
        cancelling.status = .cancelling
        cancelling.message = nil
        jobs[job.id] = cancelling
        activeExport.task.cancel()
        return cancelling
    }

    private func job(for arguments: [String: MCPValue]) throws -> ExportJob {
        guard let value = arguments["jobId"]?.stringValue, let id = UUID(uuidString: value) else {
            throw StudioError.message("jobId must be a UUID.")
        }
        guard let job = jobs[id] else { throw StudioError.message("This export job is unknown or has expired.") }
        return job
    }

    private static func readBook(from source: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Book {
        try Task.checkCancellation()
        let parser = Task.detached(priority: .userInitiated) { try BookImport.read(source, progress: progress) }
        let book = try await withTaskCancellationHandler { try await parser.value } onCancel: { parser.cancel() }
        try Task.checkCancellation()
        return book
    }

    private static func source(in arguments: [String: MCPValue]) throws -> URL {
        let url = try absoluteURL(for: "sourcePath", in: arguments)
        guard let format = Book.Format(pathExtension: url.pathExtension) else {
            throw StudioError.message("sourcePath must point to a PDF, EPUB, Markdown (.md or .markdown), or DOCX document.")
        }
        guard let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]),
              values.isRegularFile == true || (format == .epub && values.isDirectory == true) else {
            throw StudioError.message("The source document could not be found or read.")
        }
        return url
    }

    private static func destination(in arguments: [String: MCPValue]) throws -> URL {
        let url = try absoluteURL(for: "outputPath", in: arguments)
        guard url.pathExtension.lowercased() == "m4b", arguments["outputPath"]?.stringValue?.hasSuffix("/") == false else {
            throw StudioError.message("outputPath must end in .m4b.")
        }
        let files = FileManager.default
        let exists = files.fileExists(atPath: url.path) || (try? files.destinationOfSymbolicLink(atPath: url.path)) != nil
        guard !exists else { throw StudioError.message("The output path already exists. Choose a new .m4b path.") }
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard (try? parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw StudioError.message("The parent directory of outputPath must exist.")
        }
        return url
    }

    private static func absoluteURL(for key: String, in arguments: [String: MCPValue]) throws -> URL {
        guard let path = arguments[key]?.stringValue, path.hasPrefix("/"), !path.utf8.contains(0) else {
            throw StudioError.message("\(key) must be an absolute local file path.")
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }
}

private struct ExportOptions {
    let voice: VoiceSettings
    let language: VoiceLanguage?
    let bitrate: Int

    init(_ arguments: [String: MCPValue]) throws {
        var voice = AppPreferences.voiceDefaults
        if voice.model == .clone { voice.model = .custom }
        if let value = try Self.string("voiceModel", in: arguments) {
            guard let model = VoiceModel(rawValue: value), VoiceModel.mcpModels.contains(model) else {
                throw StudioError.message("voiceModel must be custom, customBF16, compact or design.")
            }
            voice.model = model
        }
        if let value = try Self.string("speaker", in: arguments) {
            guard voice.model.isPreset, VoiceSettings.speakers.contains(value) else {
                throw StudioError.message("speaker must be a supported preset voice for the selected voiceModel.")
            }
            voice.speaker = value
        }
        if let value = try Self.string("instruction", in: arguments) {
            guard voice.model.usesSectionDirection else { throw StudioError.message("instruction requires custom or customBF16.") }
            voice.instruction = value
        }
        if let value = try Self.string("voiceDesign", in: arguments) {
            guard voice.model == .design else { throw StudioError.message("voiceDesign requires the design voiceModel.") }
            voice.design = value
        }
        if let message = voice.validationMessage { throw StudioError.message(message) }
        self.voice = voice

        if let value = try Self.string("language", in: arguments) {
            guard let language = VoiceLanguage(rawValue: value) else { throw StudioError.message("Unsupported language.") }
            self.language = language
        } else {
            language = nil
        }
        if let value = arguments["bitrate"] {
            guard let bitrate = value.integerValue, AppPreferences.bitrates.contains(Int(bitrate)) else {
                throw StudioError.message("bitrate must be 32000, 48000 or 64000 bits per second.")
            }
            self.bitrate = Int(bitrate)
        } else {
            bitrate = AppPreferences.bitrate
        }
    }

    private static func string(_ key: String, in arguments: [String: MCPValue]) throws -> String? {
        guard let value = arguments[key] else { return nil }
        guard let string = value.stringValue else { throw StudioError.message("\(key) must be a string.") }
        return string
    }
}

private struct ExportJob {
    enum Status: String, CaseIterable {
        case running, cancelling, succeeded, failed, cancelled
    }

    enum Phase: String, CaseIterable {
        case importing, preparing, synthesizing, writing
    }

    let id = UUID()
    let output: URL
    var status = Status.running
    var phase = Phase.importing
    var progress: Double? = 0
    var message: String?
    var title: String?
    var completedSections: Int?
    var totalSections: Int?
    var summary: RenderSummary?
    var bytes: Int64?

    var result: [String: MCPValue] {
        var result: [String: MCPValue] = [
            "jobId": .string(id.uuidString), "status": .string(status.rawValue),
            "outputPath": .string(output.path), "phase": .string(phase.rawValue)
        ]
        result["progress"] = progress.map(MCPValue.number)
        result["message"] = message.map(MCPValue.string)
        result["title"] = title.map(MCPValue.string)
        result["completedSections"] = completedSections.map { .integer(Int64($0)) }
        result["totalSections"] = totalSections.map { .integer(Int64($0)) }
        result["chapterCount"] = summary.map { .integer(Int64($0.chapters)) }
        result["durationSeconds"] = summary.map { .number($0.duration) }
        result["bytes"] = bytes.map(MCPValue.integer)
        return result
    }
}

private enum AudiobookTool: String, CaseIterable {
    case inspect = "inspect_book"
    case start = "start_audiobook_export"
    case get = "get_audiobook_export"
    case cancel = "cancel_audiobook_export"

    var properties: [String: MCPValue] {
        let source = Self.schema("string", "Absolute local path to a PDF, EPUB, Markdown (.md or .markdown), or DOCX document.")
        switch self {
        case .inspect:
            return ["sourcePath": source]
        case .start:
            return [
                "sourcePath": source,
                "outputPath": Self.schema("string", "Absolute path to a new .m4b file in an existing directory."),
                "voiceModel": Self.schema("string", "Qwen3-TTS voice profile.", values: VoiceModel.mcpModels.map { .string($0.rawValue) }),
                "speaker": Self.schema("string", "Preset voice for custom, customBF16 or compact.",
                                      values: VoiceSettings.speakers.map(MCPValue.string)),
                "language": Self.schema("string", "By default, infer the language from the book.",
                                        values: VoiceLanguage.allCases.map { .string($0.rawValue) }),
                "instruction": Self.schema("string", "Narration directions for custom or customBF16."),
                "voiceDesign": Self.schema("string", "Voice description for the design model."),
                "bitrate": Self.schema("integer", "AAC bitrate in bits per second.",
                                       values: AppPreferences.bitrates.map { .integer(Int64($0)) })
            ]
        case .get, .cancel:
            return ["jobId": Self.schema("string", "ID returned when the export started.")]
        }
    }

    var definition: MCPValue {
        let title: String
        let description: String
        let required: [String]
        switch self {
        case .inspect:
            title = "Inspect a book"
            description = "Read a local PDF, EPUB, Markdown, or DOCX document and return its metadata, chapter titles and import notes. PDF pages may require local OCR."
            required = ["sourcePath"]
        case .start:
            title = "Start an audiobook export"
            description = "Start one local PDF, EPUB, Markdown, or DOCX to M4B export and return its job ID for polling. "
                + "Keep the MCP process running until the export completes. It runs one export at a time and retains the 20 most recent jobs. "
                + "Qwen3-TTS model files download on first use. An existing output file is preserved."
            required = ["sourcePath", "outputPath"]
        case .get:
            title = "Get audiobook export status"
            description = "Read progress and the final result of a job from this server process."
            required = ["jobId"]
        case .cancel:
            title = "Cancel an audiobook export"
            description = "Request cancellation of a running job. Poll its status to see the outcome."
            required = ["jobId"]
        }
        return .object([
            "name": .string(rawValue), "title": .string(title), "description": .string(description),
            "inputSchema": Self.objectSchema(properties, required: required),
            "outputSchema": self == .inspect ? Self.inspectOutput : Self.jobOutput,
            "annotations": .object([
                "readOnlyHint": .bool(self == .inspect || self == .get), "destructiveHint": .bool(false),
                "idempotentHint": .bool(self != .start), "openWorldHint": .bool(self == .start)
            ])
        ])
    }

    private static let inspectOutput: MCPValue = {
        let metadataKeys = ["title", "author", "narrator", "genre", "series", "volume", "year", "publisher", "summary", "languageCode"]
        let metadata = objectSchema(Dictionary(uniqueKeysWithValues: metadataKeys.map { ($0, schema("string")) }), required: metadataKeys)
        let strings: MCPValue = .object(["type": .string("array"), "items": schema("string")])
        let properties: [String: MCPValue] = [
            "metadata": metadata, "format": schema("string", values: Book.Format.allCases.map { .string($0.rawValue) }),
            "sourceName": schema("string"), "chapterCount": schema("integer"),
            "chapterTitles": strings, "importNotes": strings
        ]
        return objectSchema(properties, required: properties.keys.sorted())
    }()

    private static let jobOutput = objectSchema([
        "jobId": schema("string"), "outputPath": schema("string"),
        "status": schema("string", values: ExportJob.Status.allCases.map { .string($0.rawValue) }),
        "phase": schema("string", values: ExportJob.Phase.allCases.map { .string($0.rawValue) }),
        "progress": schema("number", "Fraction of the current phase completed, between 0 and 1, when known."),
        "message": schema("string", "Current detail or error message."), "title": schema("string"),
        "completedSections": schema("integer"), "totalSections": schema("integer"),
        "chapterCount": schema("integer"), "durationSeconds": schema("number"), "bytes": schema("integer")
    ], required: ["jobId", "outputPath", "status", "phase"])

    private static func schema(_ type: String, _ description: String? = nil, values: [MCPValue] = []) -> MCPValue {
        var schema: [String: MCPValue] = ["type": .string(type)]
        if let description { schema["description"] = .string(description) }
        if !values.isEmpty { schema["enum"] = .array(values) }
        return .object(schema)
    }

    private static func objectSchema(_ properties: [String: MCPValue], required: [String]) -> MCPValue {
        .object([
            "type": .string("object"), "properties": .object(properties),
            "required": .array(required.map(MCPValue.string)), "additionalProperties": .bool(false)
        ])
    }
}

private extension VoiceModel {
    static var mcpModels: [Self] { allCases.filter { $0 != .clone } }
}
