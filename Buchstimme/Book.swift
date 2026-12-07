import Foundation
import NaturalLanguage

struct Book: Codable, Sendable {
    enum Format: String, Codable, Sendable {
        case epub = "EPUB"
        case pdf = "PDF"
    }

    var metadata: BookMetadata
    var chapters: [Chapter]
    var cover: Data?
    var sourceName: String
    var format: Format
    var importNotes: [String] = []
}

struct BookMetadata: Codable, Sendable {
    var title: String
    var author = ""
    var narrator = ""
    var genre = "Hörbuch"
    var series = ""
    var volume = ""
    var year = ""
    var publisher = ""
    var summary = ""
    var languageCode = ""
}

struct Chapter: Identifiable, Codable, Sendable {
    var id = UUID()
    var title: String
    var text: String
    var included = true
}

struct Draft: Identifiable, Codable, Sendable {
    var id = UUID()
    var book: Book
    var voice = VoiceSettings()
    var output = ExportSettings()
    var lastExport: URL?
    var preparation: ListeningProject?

    init(book: Book) {
        self.book = book
        voice.language = VoiceLanguage.recognize(book)
    }
}

struct ExportSettings: Codable, Sendable {
    var chapterPause = 0.85
    var segmentPause = 0.12
}

enum VoiceLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto, de, en, fr, it, es, pt, zh, ja, ko, ru
    var id: Self { self }

    var label: String {
        switch self {
        case .auto: "Automatisch"
        case .de: "Deutsch"
        case .en: "Englisch"
        case .fr: "Französisch"
        case .it: "Italienisch"
        case .es: "Spanisch"
        case .pt: "Portugiesisch"
        case .zh: "Chinesisch"
        case .ja: "Japanisch"
        case .ko: "Koreanisch"
        case .ru: "Russisch"
        }
    }

    var modelLanguage: String {
        switch self {
        case .auto: "auto"
        case .de: "German"
        case .en: "English"
        case .fr: "French"
        case .it: "Italian"
        case .es: "Spanish"
        case .pt: "Portuguese"
        case .zh: "Chinese"
        case .ja: "Japanese"
        case .ko: "Korean"
        case .ru: "Russian"
        }
    }

    var iso639: String {
        switch self {
        case .auto: "und"
        case .de: "deu"
        case .en: "eng"
        case .fr: "fra"
        case .it: "ita"
        case .es: "spa"
        case .pt: "por"
        case .zh: "zho"
        case .ja: "jpn"
        case .ko: "kor"
        case .ru: "rus"
        }
    }

    static func recognize(_ book: Book) -> Self {
        let code = book.metadata.languageCode.lowercased().prefix { $0 != "-" && $0 != "_" }
        if let language = Self(rawValue: String(code)) { return language }
        if let language = allCases.first(where: { $0.iso639 == code }) { return language }

        let recognizer = NLLanguageRecognizer()
        let sample = book.chapters.prefix(4).map { String($0.text.prefix(900)) }.joined(separator: " ")
        recognizer.processString(sample)
        return recognizer.dominantLanguage.flatMap { Self(rawValue: $0.rawValue) } ?? .auto
    }
}

enum VoiceModel: String, CaseIterable, Identifiable, Codable, Sendable {
    case custom, compact, design, clone
    var id: Self { self }

    var label: String {
        switch self {
        case .custom: "Sprecherstimme"
        case .compact: "Sprecherstimme kompakt"
        case .design: "Stimme entwerfen"
        case .clone: "Referenzstimme"
        }
    }

    var variant: String {
        switch self {
        case .custom: "1.7B-CustomVoice"
        case .compact: "0.6B-CustomVoice"
        case .design: "1.7B-VoiceDesign"
        case .clone: "1.7B-Base"
        }
    }

    var repo: String { "mlx-community/Qwen3-TTS-12Hz-\(variant)-8bit" }
    var isPreset: Bool { self == .custom || self == .compact }
    var usesSectionDirection: Bool { self == .custom }
    var checkpointType: String {
        switch self {
        case .custom, .compact: "custom_voice"
        case .design: "voice_design"
        case .clone: "base"
        }
    }
}

struct VoiceSettings: Codable, Sendable {
    var model = VoiceModel.custom
    var language = VoiceLanguage.auto
    var speaker = "Ryan"
    var instruction = "Calm, clear audiobook narration with natural pauses and subtle expression."
    var design = "A warm, clear mid-range voice with a calm, unhurried audiobook delivery."
    var reference: ReferenceAudio?
    var referenceText = ""
    var localCheckpoint: URL?
    var temperature = 0.75
    var topP = 0.95
    var topK = 50
    var repetitionPenalty = 1.05

    static let speakers = ["Ryan", "Aiden", "Vivian", "Serena", "Dylan", "Eric", "Uncle_Fu", "Ono_Anna", "Sohee"]

    var narratorName: String {
        model.isPreset ? "\(speaker.replacingOccurrences(of: "_", with: " ")) (Qwen3-TTS)" : "Qwen3-TTS"
    }

    func presetPrompt(sectionDirection: String = "") -> String {
        guard model.usesSectionDirection else { return speaker }
        let style = [instruction.trimmed, sectionDirection.trimmed].filter { !$0.isEmpty }.joined(separator: " ")
        return style.isEmpty ? speaker : "\(speaker), \(style)"
    }

    var validationMessage: String? {
        switch model {
        case .design where design.trimmed.isEmpty:
            "Beschreibe die gewünschte Stimme."
        case .clone where reference == nil || referenceText.trimmed.isEmpty:
            "Wähle eine Stimmprobe und trage ihren Wortlaut ein."
        default:
            nil
        }
    }
}

struct ReferenceAudio: Codable, Sendable {
    var file: String
    var name: String
}

enum StudioError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let description): description
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var narrationText: String {
        replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "[\\t\\p{Zs}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " *\\n *", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmed
    }
}
