import Foundation
import NaturalLanguage
import UniformTypeIdentifiers

struct Book: Codable, Sendable {
    enum Format: String, CaseIterable, Codable, Sendable {
        case epub = "EPUB"
        case pdf = "PDF"
        case markdown = "Markdown"
        case docx = "DOCX"

        var contentType: UTType {
            switch self {
            case .epub: .epub
            case .pdf: .pdf
            case .markdown: UTType(importedAs: "net.daringfireball.markdown")
            case .docx: UTType(importedAs: "org.openxmlformats.wordprocessingml.document")
            }
        }

        init?(pathExtension: String) {
            switch pathExtension.lowercased() {
            case "epub": self = .epub
            case "pdf": self = .pdf
            case "md", "markdown": self = .markdown
            case "docx": self = .docx
            default: return nil
            }
        }
    }

    var metadata: BookMetadata
    var chapters: [Chapter]
    var cover: Data?
    var sourceName: String
    var format: Format
    var importNotes: [String] = []

    func localizedImportNotes(in language: AppLanguage) -> [String] {
        // Import notices are stored in older projects and returned by MCP in their original form.
        importNotes.map { note in
            if note == "Texterkennung auf 1 Seite." { return language.text("Texterkennung auf 1 Seite.") }
            if let match = note.wholeMatch(of: #/Texterkennung auf ([0-9]+) Seiten\./#), let count = Int(match.1) {
                return language.text("Texterkennung auf %lld Seiten.", count)
            }
            if note == "1 Seite ohne lesbaren Text." { return language.text("1 Seite ohne lesbaren Text.") }
            if let match = note.wholeMatch(of: #/([0-9]+) Seiten ohne lesbaren Text\./#), let count = Int(match.1) {
                return language.text("%lld Seiten ohne lesbaren Text.", count)
            }
            if note == "Bei einer Abbildung wurden die Bilddaten wegen der Speichergrenze für PDF-Abbildungen ausgelassen." {
                return language.text("Bei einer Abbildung wurden die Bilddaten wegen der Speichergrenze für PDF-Abbildungen ausgelassen.")
            }
            if let match = note.wholeMatch(of: #/Bei ([0-9]+) Abbildungen wurden die Bilddaten wegen der Speichergrenze für PDF-Abbildungen ausgelassen\./#),
               let count = Int(match.1) {
                return language.text("Bei %lld Abbildungen wurden die Bilddaten wegen der Speichergrenze für PDF-Abbildungen ausgelassen.", count)
            }
            if let match = note.wholeMatch(of: #/([0-9]+) EPUB-Abschnitte konnten nicht gelesen werden\./#), let count = Int(match.1) {
                return count == 1 ? language.text("1 EPUB-Abschnitt konnte nicht gelesen werden.")
                    : language.text("%lld EPUB-Abschnitte konnten nicht gelesen werden.", count)
            }
            switch note {
            case "Die PDF-Datei wurde in Seitenbereiche aufgeteilt.",
                 "Einige Abbildungen wurden wegen des Bildlimits nur mit vorhandener Beschreibung importiert.":
                return language.text(note)
            default:
                return note
            }
        }
    }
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
    var figures: [BookFigure]?
    var headings: [String]?
}

struct BookFigure: Codable, Sendable {
    let number: Int
    var caption: String
    let jpeg: Data?
    let imageDigest: String?

    var marker: String { "⟦Abbildung \(number)⟧" }
    var label: String { "Abbildung \(number)" }

    func label(in language: AppLanguage) -> String { language.text("Abbildung %lld", number) }

    init(number: Int, caption: String, jpeg: Data?) {
        self.number = number
        self.caption = caption
        self.jpeg = jpeg
        imageDigest = jpeg?.sha256
    }

    // A project saves each immutable image once. Standalone Codable representations embed it.
    static let directoryKey = CodingUserInfoKey(rawValue: "Buchstimme.figureDirectory")!
    private enum CodingKeys: String, CodingKey { case number, caption, jpeg, imageDigest }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(number, forKey: .number)
        try values.encode(caption, forKey: .caption)
        if let directory = encoder.userInfo[Self.directoryKey] as? URL, let imageDigest {
            let url = directory.appendingPathComponent(imageDigest + ".jpg")
            if let jpeg, !FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try jpeg.write(to: url, options: .atomic)
            }
            try values.encode(imageDigest, forKey: .imageDigest)
        } else {
            try values.encodeIfPresent(jpeg, forKey: .jpeg)
        }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        number = try values.decode(Int.self, forKey: .number)
        caption = try values.decode(String.self, forKey: .caption)
        if let hash = try values.decodeIfPresent(String.self, forKey: .imageDigest) {
            guard hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw DecodingError.dataCorruptedError(forKey: .imageDigest, in: values, debugDescription: "Ungültiger Bildverweis")
            }
            imageDigest = hash
            if let directory = decoder.userInfo[Self.directoryKey] as? URL {
                let url = directory.appendingPathComponent(hash + ".jpg")
                jpeg = try? Data(contentsOf: url, options: .mappedIfSafe)
            } else { jpeg = nil }
        } else {
            jpeg = try values.decodeIfPresent(Data.self, forKey: .jpeg)
            imageDigest = jpeg?.sha256
        }
    }
}

extension Chapter {
    var linesSeparatingFigures: [String] {
        let source = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard figures?.isEmpty == false else { return source.components(separatedBy: "\n") }
        return source.replacing(/⟦Abbildung [0-9]+⟧/) { "\n" + $0.output + "\n" }.components(separatedBy: "\n")
    }

    func originalSpeechText(_ text: String) -> String {
        guard let figures, !figures.isEmpty, text.contains("⟦Abbildung ") else { return text }
        let captions = Dictionary(figures.map { ($0.marker, $0.caption) }, uniquingKeysWith: { first, _ in first })
        return text.replacing(/⟦Abbildung [0-9]+⟧/) { captions[String($0.output)] ?? String($0.output) }
    }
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

enum StudioError: LocalizedError {
    case message(String)
    case localized(String)

    var errorDescription: String? {
        switch self {
        case .message(let description): description
        case .localized(let key): L10n.text(key)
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
