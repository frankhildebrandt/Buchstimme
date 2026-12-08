import Foundation
import NaturalLanguage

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
