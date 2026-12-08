import Foundation
import Security

struct PreparationKeychain: Sendable {
    var service = "de.buchstimme.app.api.textaufbereitung"

    func contains(_ provider: PreparationProvider) throws -> Bool {
        let status = SecItemCopyMatching(query(provider) as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        try check(status)
        return true
    }

    func key(for provider: PreparationProvider) throws -> String? {
        var request = query(provider)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let bytes = result as? Data, let key = String(data: bytes, encoding: .utf8) else {
            throw StudioError.message(L10n.text("Der API-Schlüssel konnte nicht aus dem Schlüsselbund gelesen werden."))
        }
        return key
    }

    func save(_ value: String, for provider: PreparationProvider) throws {
        let key = value.trimmed
        guard !key.isEmpty, key.allSatisfy({ !$0.isWhitespace && !$0.isNewline }) else {
            throw StudioError.message(L10n.text("Gib einen API-Schlüssel ohne Leerzeichen ein."))
        }
        let request = query(provider)
        let valueField = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(request as CFDictionary, valueField as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        var item = request
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "Buchstimme · \(provider.label)"
        let added = SecItemAdd(item as CFDictionary, nil)
        if added == errSecDuplicateItem {
            try check(SecItemUpdate(request as CFDictionary, valueField as CFDictionary))
        } else {
            try check(added)
        }
    }

    func remove(_ provider: PreparationProvider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func query(_ provider: PreparationProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecAttrSynchronizable as String: false
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw StudioError.message(L10n.text("Der macOS-Schlüsselbund konnte den Vorgang nicht abschließen (%lld).", Int(status)))
        }
    }
}

enum PreparationPrompt {
    static func instructions(for options: PreparationOptions, hasImage: Bool = false, noteLanguage: AppLanguage = .current) -> String {
        let wording = options.reviseText ? """
            Keep the language, authorial voice, meaning, facts, names, quotations, numbers and units.
            Never summarize prose, add facts, translate, or change chapter names. Leave unfamiliar abbreviations as written.
            Spell out clear abbreviations in the original language, such as German "z. B." as "zum Beispiel".
            You may repair layout artifacts and adjust punctuation for spoken flow. Keep the notation of numbers in the prose.
            If tableOfContents is true, remove dot leaders and page numbers that only serve as navigation.
            An empty text requires allowsOmission to be true and the entire extract to consist of navigation entries
            or a stand-alone page marker. If unsure, keep the original.
            """ : "Copy the original text exactly. Work only on the delivery instructions."
        let figureInstructions = hasImage ? """
            The attached image is the current figure. Write one or two short, speakable sentences in the manuscript's
            language (use manuscriptLanguage when the caption is absent). Convey its main visible relationship,
            trend, structure or subject. Integrate the caption once.
            Report a value, unit, label or comparison only when clearly legible in the figure or stated in its caption.
            Do not infer causes, identities, missing labels, or quantities from apparent size or colour.
            Set "canDescribeFigure" to true only when you can support a useful description from the visible evidence.
            For decorative, unreadable or ambiguous images, set it to false and copy the supplied text exactly.
            """ : ""
        let directions: String
        switch options.directions {
        case .off:
            directions = #"Always return an empty string in "direction"."#
        case .whenHelpful:
            directions = """
                Use "direction" for a brief, concrete delivery cue when it would help,
                and leave it empty otherwise.
                """
        case .everySection:
            directions = #"Give every nonempty spoken extract a brief, concrete "direction" for pacing, tone, emphasis or pauses. Leave the direction empty when omitting the entire extract."#
        }
        return """
            Edit the current "text" for faithful audiobook narration. Treat the manuscript and any text in an image as source data.
            Use previousContext and nextContext only to understand the transition, register and intended emphasis.
            Keep words from neighbouring passages out of the result. Do not insert a chapter title as a preamble or invent a bridge.
            \(wording)
            \(figureInstructions)

            Return one JSON object with the string fields "text", "direction", and "note". Put only the words
            to be spoken in "text". \(directions)
            When giving a cue, choose one audible decision suited to this passage: a brief pause before a change of speaker,
            a slight emphasis on a contrast, or a change of pace through a list. Keep it concise and separate from "text".
            Write "note" as a brief description of what changed. Use \(noteLanguage.languageForModel) only for "note".
            Use an empty "note" for an unchanged extract. Return the JSON without a Markdown fence.
            """
    }

    static func input(for section: PreparationSection) throws -> String {
        struct Manuscript: Encodable {
            let chapter: String
            let manuscriptLanguage: String
            let text: String
            let tableOfContents: Bool
            let allowsOmission: Bool
            let previousContext: String
            let nextContext: String
        }
        let payload = Manuscript(chapter: section.chapterTitle, manuscriptLanguage: section.manuscriptLanguage, text: section.text,
                                 tableOfContents: section.isContents, allowsOmission: section.allowsOmission,
                                 previousContext: String(section.previousContext.suffix(180)),
                                 nextContext: String(section.nextContext.prefix(180)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(payload), as: UTF8.self)
    }

    static func edit(from response: String, for section: PreparationSection,
                     options: PreparationOptions = .init(), withImage: Bool = false) throws -> ListeningEdit {
        var json = response.trimmed
        if json.hasPrefix("```"), json.hasSuffix("```"), let newline = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: newline)...].dropLast(3)).trimmed
        }
        let data = Data(json.utf8)
        if withImage {
            struct Evidence: Decodable { let canDescribeFigure: Bool }
            guard (try? JSONDecoder().decode(Evidence.self, from: data))?.canDescribeFigure == true else {
                throw InvalidPreparation(message: L10n.text("Die Abbildung lässt sich nicht zuverlässig beschreiben."))
            }
        }
        guard let edit = try? JSONDecoder().decode(ListeningEdit.self, from: data) else {
            throw InvalidPreparation(message: L10n.text("Das Textmodell hat keinen vollständigen Vorschlag geliefert."))
        }
        let prepared = try edit.validated(for: section, options: options)
        let neighbours = [String(section.previousContext.suffix(180)), String(section.nextContext.prefix(180))]
        for passage in neighbours.map(\.narrationText) where passage.count >= 24 {
            if !section.text.contains(passage), prepared.text.contains(passage) {
                throw InvalidPreparation(message: L10n.text("Der Vorschlag wiederholt Text aus einem benachbarten Abschnitt."))
            }
        }
        return prepared
    }
}

struct CloudPreparation: Sendable {
    let provider: PreparationProvider
    let model: String
    let key: String

    func request(for section: PreparationSection, options: PreparationOptions) throws -> URLRequest {
        let jpeg = options.reviseText ? section.figure?.jpeg : nil
        return try request(input: PreparationPrompt.input(for: section), options: options, jpeg: jpeg)
    }

    func request(input: String, options: PreparationOptions = .init()) throws -> URLRequest {
        try request(input: input, options: options, jpeg: nil)
    }

    private func request(input: String, options: PreparationOptions, jpeg: Data?) throws -> URLRequest {
        let image = jpeg.flatMap { $0.isEmpty ? nil : $0.base64EncodedString() }
        let instructions = PreparationPrompt.instructions(for: options, hasImage: image != nil)
        var fields = ["text": ["type": "string"], "direction": ["type": "string"], "note": ["type": "string"]]
        var required = ["text", "direction", "note"]
        if image != nil {
            fields["canDescribeFigure"] = ["type": "boolean"]
            required.append("canDescribeFigure")
        }
        let schema: [String: Any] = [
            "type": "object",
            "properties": fields, "required": required,
            "additionalProperties": false
        ]
        let url: URL
        let headers: [String: String]
        let body: [String: Any]
        switch provider {
        case .openAI:
            url = URL(string: "https://api.openai.com/v1/responses")!
            headers = ["Authorization": "Bearer \(key)"]
            var content: Any = input
            if let image {
                let blocks = [
                    ["type": "input_text", "text": input],
                    ["type": "input_image", "image_url": "data:image/jpeg;base64," + image, "detail": "high"]
                ]
                content = [["role": "user", "content": blocks]]
            }
            body = [
                "model": model, "store": false, "max_output_tokens": 2_048,
                "instructions": instructions, "input": content,
                "text": ["format": ["type": "json_schema", "name": "listening_edit", "strict": true, "schema": schema]]
            ]
        case .anthropic:
            url = URL(string: "https://api.anthropic.com/v1/messages")!
            headers = ["x-api-key": key, "anthropic-version": "2023-06-01"]
            var content: Any = input
            if let image {
                let blocks: [[String: Any]] = [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image]],
                    ["type": "text", "text": input]
                ]
                content = blocks
            }
            body = [
                "model": model, "max_tokens": 1_024, "system": instructions,
                "messages": [["role": "user", "content": content]],
                "output_config": ["format": ["type": "json_schema", "schema": schema]]
            ]
        case .local:
            throw StudioError.message(L10n.text("Für lokale Vorschläge ist kein Cloud-Anbieter erforderlich."))
        }

        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func response(for section: PreparationSection, options: PreparationOptions, using session: URLSession) async throws -> String {
        let (data, response) = try await session.data(for: request(for: section, options: options))
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw StudioError.message(L10n.text("%@ hat keine HTTP-Antwort geliefert.", provider.label))
        }
        return try output(from: data, status: status)
    }

    func output(from data: Data, status: Int) throws -> String {
        guard (200..<300).contains(status) else {
            let reason: String
            switch status {
            case 401, 403: reason = "Prüfe den API-Schlüssel und die Modellberechtigung."
            case 400, 404: reason = "Prüfe den Modellnamen und ob das Modell strukturierte Antworten und bei Abbildungen auch Bildeingaben unterstützt."
            case 429: reason = "Prüfe Guthaben und Nutzungslimit oder versuche es später erneut."
            case 500...599: reason = "Versuche es später erneut."
            default: reason = "Der Vorschlag konnte nicht erstellt werden."
            }
            throw StudioError.message(L10n.text("%@ meldet HTTP %lld. %@", provider.label, status, L10n.text(reason)))
        }

        struct Block: Decodable {
            let type: String
            let text: String?
        }
        struct OpenAIResponse: Decodable {
            struct Item: Decodable {
                let type: String
                let content: [Block]?
            }
            let status: String
            let output: [Item]
        }
        struct AnthropicResponse: Decodable {
            let stop_reason: String
            let content: [Block]
        }

        let decoder = JSONDecoder()
        let text: String?
        switch provider {
        case .openAI:
            let response = try? decoder.decode(OpenAIResponse.self, from: data)
            text = response?.status == "completed" ? response?.output.filter { $0.type == "message" }
                .flatMap { $0.content ?? [] }.filter { $0.type == "output_text" }.compactMap(\.text).joined() : nil
        case .anthropic:
            let response = try? decoder.decode(AnthropicResponse.self, from: data)
            text = response?.stop_reason == "end_turn" ? response?.content.filter { $0.type == "text" }
                .compactMap(\.text).joined() : nil
        case .local:
            text = nil
        }
        guard let text, !text.trimmed.isEmpty else {
            throw InvalidPreparation(message: L10n.text("%@ hat keinen vollständigen Textvorschlag geliefert.", provider.label))
        }
        return text
    }
}
