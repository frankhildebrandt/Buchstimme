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

        static func configured(for recipe: PreparationRecipe) throws -> Self {
            let provider = recipe.provider
            guard provider != .local else { return .local }
            guard let key = try PreparationKeychain().key(for: provider) else {
                throw StudioError.message("Hinterlege den API-Schlüssel für \(provider.label) in den Einstellungen.")
            }
            return .cloud(CloudPreparation(provider: provider, model: recipe.model, key: key))
        }
    }

    private let session = URLSession(configuration: .ephemeral, delegate: DirectCloudEndpoint(), delegateQueue: nil)
    private var model: ModelContainer?

    func prepare(_ section: PreparationSection, using backend: Backend, options: PreparationOptions = .init(),
                 update: @escaping Update) async throws -> ListeningEdit {
        let input = try PreparationPrompt.input(for: section)
        let output: String
        switch backend {
        case .local:
            let container = try await load(update: update)
            let chat = ChatSession(container, instructions: PreparationPrompt.instructions(for: options),
                                   generateParameters: .init(maxTokens: 1_024, temperature: 0))
            output = try await chat.respond(to: input)
        case .cloud(let cloud):
            output = try await cloud.response(input: input, options: options, using: session)
        }
        try Task.checkCancellation()
        return try PreparationPrompt.edit(from: output, for: section, options: options)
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
