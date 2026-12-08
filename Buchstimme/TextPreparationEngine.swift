import Foundation
import HuggingFace
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

actor TextPreparationEngine {
    typealias Update = @MainActor @Sendable (String, Double?) -> Void

    enum Backend: Sendable {
        case local
        case cloud(CloudPreparation)

        var provider: PreparationProvider {
            switch self {
            case .local: .local
            case .cloud(let cloud): cloud.provider
            }
        }

        static func configured(for recipe: PreparationRecipe) throws -> Self {
            let provider = recipe.provider
            guard provider != .local else { return .local }
            guard let key = try PreparationKeychain().key(for: provider) else {
                throw StudioError.message(L10n.text("Hinterlege den API-Schlüssel für %@ in den Einstellungen.", provider.label))
            }
            return .cloud(CloudPreparation(provider: provider, model: recipe.model, key: key))
        }
    }

    private let session: URLSession
    private var model: ModelContainer?

    init(session: URLSession? = nil) {
        self.session = session ?? URLSession(configuration: .ephemeral, delegate: DirectCloudEndpoint(), delegateQueue: nil)
    }

    static func directEdit(for section: PreparationSection, provider: PreparationProvider,
                           options: PreparationOptions) -> ListeningEdit? {
        if let reading = section.headingReading, options.reviseText {
            let cue = options.directions == .everySection && !reading.isEmpty ? "Introduce the title, then pause briefly." : ""
            return ListeningEdit(text: reading, direction: cue, note: reading.isEmpty
                                 ? "Wiederholte Überschrift ausgelassen." : "Wiederholten Teil der Kapitelüberschrift ausgelassen.")
        }
        guard let figure = section.figure else { return nil }
        if !options.reviseText && options.directions != .off && !figure.caption.trimmed.isEmpty { return nil }
        if options.reviseText && provider != .local && figure.jpeg?.isEmpty == false { return nil }
        return captionReading(for: section, options: options)
    }

    private static func captionReading(for section: PreparationSection, options: PreparationOptions) -> ListeningEdit {
        let words = options.reviseText ? section.text : section.originalText
        let direction = options.directions == .everySection && !words.isEmpty ? "Pause briefly before the figure, then read evenly." : ""
        let note = section.figure?.caption.trimmed.isEmpty == false ? "Bildunterschrift verwendet." : "Abbildungsbezeichnung verwendet."
        return ListeningEdit(text: words, direction: direction, note: words.isEmpty ? "Keine Bildunterschrift vorhanden." : note)
    }

    func prepare(_ section: PreparationSection, using backend: Backend, options: PreparationOptions = .init(),
                 update: @escaping Update) async throws -> ListeningEdit {
        try Task.checkCancellation()
        if let edit = Self.directEdit(for: section, provider: backend.provider, options: options) { return edit }
        do {
            let output: String
            switch backend {
            case .local:
                let input = try PreparationPrompt.input(for: section)
                let container = try await load(update: update)
                let chat = ChatSession(container, instructions: PreparationPrompt.instructions(for: options),
                                       generateParameters: .init(maxTokens: 1_024, temperature: 0))
                output = try await chat.respond(to: input)
            case .cloud(let cloud):
                output = try await cloud.response(for: section, options: options, using: session)
            }
            try Task.checkCancellation()
            let withImage = backend.provider != .local && options.reviseText && section.figure?.jpeg?.isEmpty == false
            return try PreparationPrompt.edit(from: output, for: section, options: options, withImage: withImage)
        } catch is InvalidPreparation where section.figure != nil {
            try Task.checkCancellation()
            let fallback = Self.captionReading(for: section, options: options)
            return ListeningEdit(text: fallback.text, direction: fallback.direction,
                                 note: "Kein verwertbarer Modellvorschlag. " + fallback.note)
        }
    }

    func unload() {
        guard model != nil else { return }
        model = nil
        Memory.clearCache()
    }

    private func load(update: @escaping Update) async throws -> ModelContainer {
        if let model { return model }
        await update("Textmodell laden …", nil)
        let client = HubClient(host: HubClient.defaultHost, bearerToken: nil, cache: .default)
        let repo = Repo.ID(rawValue: PreparationProvider.local.defaultModel)!
        let files = ["*.json", "*.txt", "*.jinja", "*.safetensors"]
        let directory: URL
        if let cached = try? await client.downloadSnapshot(of: repo, matching: files, localFilesOnly: true),
           ["config.json", "tokenizer.json", "model.safetensors"].allSatisfy({
               FileManager.default.fileExists(atPath: cached.appendingPathComponent($0).path)
           }) {
            directory = cached
        } else {
            try Task.checkCancellation()
            directory = try await client.downloadSnapshot(of: repo, matching: files) { progress in
                update("Textmodell laden …", progress.totalUnitCount > 0 ? progress.fractionCompleted : nil)
            }
        }

        await update("Textmodell initialisieren …", nil)
        Memory.cacheLimit = 256 * 1_024 * 1_024
        let loaded = try await LLMModelFactory.shared.loadContainer(from: directory, using: LocalTokenizerLoader())
        try Task.checkCancellation()
        model = loaded
        return loaded
    }
}

private final class DirectCloudEndpoint: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct LocalTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        try await LocalTokenizer(upstream: AutoTokenizer.from(modelFolder: directory))
    }
}

private struct LocalTokenizer: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}
