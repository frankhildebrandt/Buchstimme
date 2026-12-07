import Foundation

enum ListeningMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, adapted
    var id: Self { self }

    var label: String {
        switch self {
        case .original: "Originalgetreu"
        case .adapted: "Fürs Hören aufbereiten"
        }
    }
}

enum PreparationProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case local, openAI, anthropic
    var id: Self { self }

    var label: String {
        switch self {
        case .local: "MLX auf diesem Mac"
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        }
    }

    var defaultModel: String {
        switch self {
        case .local: "mlx-community/Qwen3-4B-Instruct-2507-4bit"
        case .openAI: "gpt-5.4-mini"
        case .anthropic: "claude-haiku-5-5"
        }
    }

    var modelPreference: String { "textaufbereitung.modell.\(rawValue)" }

    var configuredModel: String {
        guard self != .local else { return defaultModel }
        let value = UserDefaults.standard.string(forKey: modelPreference)?.trimmed ?? ""
        return value.isEmpty ? defaultModel : value
    }
}

enum DirectionPolicy: String, CaseIterable, Identifiable, Codable, Sendable {
    case off, whenHelpful, everySection
    var id: Self { self }

    var label: String {
        switch self {
        case .off: "Aus"
        case .whenHelpful: "Bei Bedarf"
        case .everySection: "Für jeden Abschnitt"
        }
    }
}

struct PreparationOptions: Codable, Equatable, Sendable {
    var reviseText = true
    var directions = DirectionPolicy.whenHelpful

    var isEnabled: Bool { reviseText || directions != .off }
}

struct PreparationRecipe: Codable, Equatable, Sendable {
    let provider: PreparationProvider
    let model: String
    let options: PreparationOptions
}

struct ListeningProject: Codable, Sendable {
    var mode = ListeningMode.original
    var provider = PreparationProvider.local
    var edits: [String: SectionReview] = [:]
    private var storedOptions: PreparationOptions?

    var options: PreparationOptions {
        get { storedOptions ?? PreparationOptions() }
        set { storedOptions = newValue }
    }

    var recipe: PreparationRecipe {
        PreparationRecipe(provider: provider, model: provider.configuredModel, options: options)
    }
}

struct SectionReview: Codable, Sendable {
    var suggestion: ListeningEdit?
    var accepted: ListeningEdit?
    var preparedWith: PreparationRecipe?

    func suggestion(matching recipe: PreparationRecipe) -> ListeningEdit? {
        preparedWith == recipe ? suggestion : nil
    }
}

struct InvalidPreparation: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ListeningEdit: Codable, Equatable, Sendable {
    let text: String
    let direction: String
    let note: String

    func changes(_ section: PreparationSection) -> Bool {
        text != section.text || !direction.isEmpty
    }

    func forReading(_ options: PreparationOptions, section: PreparationSection) -> Self {
        let words = options.reviseText ? text : section.text
        let cue = options.directions == .off || words.isEmpty ? "" : direction
        let description = options.reviseText && cue == direction ? note
            : (words == section.text && !cue.isEmpty ? "Regiehinweis ergänzt." : "")
        return Self(text: words, direction: cue, note: description)
    }

    func validated(for section: PreparationSection, options: PreparationOptions = .init()) throws -> Self {
        let proposed = text.narrationText
        let words = options.reviseText && section.isContents
            ? proposed.replacing(PreparationSection.pageReference, with: ".") : proposed
        let description = words != proposed && note.trimmed.isEmpty ? "Seitenverweise entfernt." : note.narrationText
        let cleaned = Self(text: words, direction: direction.narrationText, note: description)
        let prepared = cleaned.forReading(options, section: section)
        guard prepared.text.count <= max(section.text.count * 2, 120),
              prepared.direction.count <= 250, prepared.note.count <= 300,
              !prepared.text.contains("\0"), !prepared.direction.contains("\0"),
              !prepared.text.isEmpty || section.allowsOmission,
              section.allowsOmission || prepared.text.count >= section.text.count / 2 else {
            throw InvalidPreparation(message: "Der Vorschlag weicht zu stark vom Abschnitt ab.")
        }
        if !section.isContents && !prepared.text.isEmpty &&
            Self.quantities(in: section.text) != Self.quantities(in: prepared.text) {
            throw InvalidPreparation(message: "Der Vorschlag ändert Zahlen im Abschnitt.")
        }
        if options.directions == .everySection && !prepared.text.isEmpty && prepared.direction.isEmpty {
            throw InvalidPreparation(message: "Das Textmodell hat keinen Regiehinweis für den Abschnitt geliefert.")
        }
        return prepared
    }

    private static func quantities(in text: String) -> [String] {
        text.matches(of: /[+\-−]?\p{Nd}+(?:[.,:\/–-]\p{Nd}+)*(?:\h?%)?/)
            .map { String($0.output).replacingOccurrences(of: " ", with: "") }
    }
}

struct PreparationSection: Identifiable, Sendable {
    fileprivate static var pageReference: Regex<Substring> {
        /\h*(?:\.\h*){3,}\p{Nd}+(?:\.(?=\s|$))?(?=\s|$)/
    }

    let id: String
    let chapterID: UUID
    let chapterTitle: String
    let index: Int
    let text: String

    init(chapter: Chapter, index: Int, text: String) {
        self.chapterID = chapter.id
        self.chapterTitle = chapter.title
        self.index = index
        self.text = text
        self.id = "\(chapter.id.uuidString)/\(index)/\(Data(text.utf8).sha256)"
    }

    var isContents: Bool {
        let headings = ["inhalt", "inhaltsverzeichnis", "table of contents", "contents",
                        "sommaire", "table des matières", "indice", "índice", "目次", "目录", "목차", "оглавление"]
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        if [chapterTitle, firstLine].contains(where: {
            headings.contains($0.trimmed.lowercased().trimmingCharacters(in: .punctuationCharacters))
        }) {
            return true
        }
        // Plain PDF text can preserve the dot leaders but lose the table's heading and line breaks.
        return text.matches(of: Self.pageReference).count >= 2
    }

    var allowsOmission: Bool {
        isContents || text.wholeMatch(of: /(?i:seite|page)\s+\p{Nd}+\.?/) != nil
    }
}

struct SpeechExcerpt: Equatable, Sendable {
    let text: String
    var direction = ""

    func cacheInput(for voice: VoiceModel) -> String {
        guard voice.usesSectionDirection, !direction.isEmpty else { return text }
        return "\0\(direction.utf8.count):\(direction)\(text)"
    }
}

extension Draft {
    var listening: ListeningProject {
        get { preparation ?? ListeningProject() }
        set { preparation = newValue }
    }

    func preparationSections(in chapter: Chapter) -> [PreparationSection] {
        Segmentation.parts(chapter.text, language: voice.language).enumerated().map {
            PreparationSection(chapter: chapter, index: $0.offset, text: $0.element)
        }
    }

    func preparationSectionsForBook() throws -> [PreparationSection] {
        try book.chapters.filter(\.included).flatMap { chapter in
            try Task.checkCancellation()
            return preparationSections(in: chapter)
        }
    }

    func speech(in chapter: Chapter) -> [SpeechExcerpt] {
        let source = Segmentation.parts(chapter.text, language: voice.language)
        guard let preparation, preparation.mode == .adapted, !preparation.edits.isEmpty else {
            return source.map { SpeechExcerpt(text: $0) }
        }

        let script = source.enumerated().flatMap { index, text -> [SpeechExcerpt] in
            let section = PreparationSection(chapter: chapter, index: index, text: text)
            guard let accepted = preparation.edits[section.id]?.accepted else { return [SpeechExcerpt(text: text)] }
            let edit = accepted.forReading(preparation.options, section: section)
            if edit.text == text { return [SpeechExcerpt(text: text, direction: edit.direction)] }
            return Segmentation.parts(edit.text, language: voice.language).map {
                SpeechExcerpt(text: $0, direction: edit.direction)
            }
        }
        if script.isEmpty && !source.isEmpty {
            // A fully omitted table of contents still has a spoken title and a chapter marker.
            return [SpeechExcerpt(text: chapter.title.trimmed.isEmpty ? "Kapitel" : chapter.title.trimmed)]
        }
        return script
    }
}
