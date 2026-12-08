import Foundation

enum Formatting {
    /// Rough narration speed in UTF-8 bytes per second including pauses, used only for estimates.
    static let bytesPerSecond = 12.5

    static func listeningTime(forBytes bytes: Int) -> TimeInterval { Double(bytes) / bytesPerSecond }

    static func duration(_ seconds: TimeInterval, approximate: Bool = false, language: AppLanguage = .current) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 {
            return approximate ? language.text("unter 1 Min.") : language.text("%@ Sek.", number(total, language: language))
        }
        let minutes = (total + (approximate ? 30 : 0)) / 60
        let rest = minutes % 60
        let minuteCount = number(rest, language: language)
        if minutes < 60 { return language.text(approximate ? "ca. %@ Min." : "%@ Min.", minuteCount) }
        let hourCount = number(minutes / 60, language: language)
        if rest == 0 { return language.text(approximate ? "ca. %@ Std." : "%@ Std.", hourCount) }
        return language.text(approximate ? "ca. %@ Std. %@ Min." : "%@ Std. %@ Min.", hourCount, minuteCount)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    static func number(_ value: Int, language: AppLanguage = .current) -> String {
        value.formatted(.number.locale(language.locale))
    }

    static func decimal(_ value: Double, digits: Int = 2, language: AppLanguage = .current) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(language.locale))
    }

    static func bytes(_ value: Int64, language: AppLanguage = .current) -> String {
        value.formatted(.byteCount(style: .file).locale(language.locale))
    }
}
