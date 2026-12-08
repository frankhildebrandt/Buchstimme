import Foundation
import NaturalLanguage

enum VoiceLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto, de, en, fr, it, es, pt, zh, ja, ko, ru
    var id: Self { self }

    var label: String { label(in: .current) }

    func label(in language: AppLanguage) -> String {
        switch self {
        case .auto: language.text("Automatisch")
        case .de: language.text("Deutsch")
        case .en: language.text("Englisch")
        case .fr: language.text("Französisch")
        case .it: language.text("Italienisch")
        case .es: language.text("Spanisch")
        case .pt: language.text("Portugiesisch")
        case .zh: language.text("Chinesisch")
        case .ja: language.text("Japanisch")
        case .ko: language.text("Koreanisch")
        case .ru: language.text("Russisch")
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
    case custom, customBF16, compact, design, clone
    var id: Self { self }

    var label: String { label(in: .current) }

    func label(in language: AppLanguage) -> String {
        switch self {
        case .custom: language.text("Sprecherstimme")
        case .customBF16: language.text("Sprecherstimme (BF16)")
        case .compact: language.text("Sprecherstimme kompakt")
        case .design: language.text("Stimme entwerfen")
        case .clone: language.text("Referenzstimme")
        }
    }

    var variant: String {
        switch self {
        case .custom, .customBF16: "1.7B-CustomVoice"
        case .compact: "0.6B-CustomVoice"
        case .design: "1.7B-VoiceDesign"
        case .clone: "1.7B-Base"
        }
    }

    var repo: String {
        let precision = self == .customBF16 ? "bf16" : "8bit"
        return "mlx-community/Qwen3-TTS-12Hz-\(variant)-\(precision)"
    }

    var isPreset: Bool { usesSectionDirection || self == .compact }
    var usesSectionDirection: Bool { self == .custom || self == .customBF16 }
    var checkpointType: String {
        switch self {
        case .custom, .customBF16, .compact: "custom_voice"
        case .design: "voice_design"
        case .clone: "base"
        }
    }
}

struct VoiceSettings: Codable, Equatable, Sendable {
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

    var validationMessage: String? { validationMessage(in: .current) }

    func validationMessage(in language: AppLanguage) -> String? {
        switch model {
        case .design where design.trimmed.isEmpty:
            language.text("Beschreibe die gewünschte Stimme.")
        case .clone where reference == nil || referenceText.trimmed.isEmpty:
            language.text("Wähle eine Stimmprobe und trage ihren Wortlaut ein.")
        default:
            nil
        }
    }
}

struct ReferenceAudio: Codable, Equatable, Sendable {
    var file: String
    var name: String
}
