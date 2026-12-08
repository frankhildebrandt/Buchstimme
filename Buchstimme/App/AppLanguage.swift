import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case german = "de"
    case formalGerman = "de-formal"
    case english = "en"
    case french = "fr"
    case italian = "it"
    case luxembourgish = "lb"
    case dutch = "nl"
    case swissGerman = "gsw"

    var id: Self { self }

    var name: String {
        switch self {
        case .german: "Deutsch (du)"
        case .formalGerman: "Deutsch (Sie)"
        case .english: "English"
        case .french: "Français"
        case .italian: "Italiano"
        case .luxembourgish: "Lëtzebuergesch"
        case .dutch: "Nederlands"
        case .swissGerman: "Schwiizerdütsch"
        }
    }

    static var current: Self { stored(in: .standard) }

    static func stored(in defaults: UserDefaults) -> Self {
        defaults.string(forKey: AppPreferences.Key.appLanguage).flatMap(Self.init(rawValue:)) ?? .german
    }

    var locale: Locale {
        Locale(identifier: self == .swissGerman ? "gsw-CH" : resourceLanguage)
    }

    var languageForModel: String {
        switch self {
        case .german: "German, using du if addressing the reader"
        case .formalGerman: "German, using Sie if addressing the reader"
        case .english: "English"
        case .french: "French"
        case .italian: "Italian"
        case .luxembourgish: "Luxembourgish (Lëtzebuergesch)"
        case .dutch: "Dutch"
        case .swissGerman: "Swiss German (Schwiizerdütsch) as spoken in the Zurich region"
        }
    }

    private var resourceLanguage: String { self == .formalGerman ? "de" : rawValue }

    private static let bundles: [Self: Bundle] = Dictionary(uniqueKeysWithValues: allCases.compactMap { language in
        guard let url = Bundle.main.url(forResource: language.resourceLanguage, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return nil }
        return (language, bundle)
    })

    func text(_ key: String, _ arguments: CVarArg...) -> String { text(key, arguments: arguments) }

    fileprivate func text(_ key: String, arguments: [CVarArg]) -> String {
        let table = self == .formalGerman ? "Formal" : nil
        let format = Self.bundles[self]?.localizedString(forKey: key, value: key, table: table) ?? key
        return arguments.isEmpty ? format : String(format: format, locale: locale, arguments: arguments)
    }
}

enum L10n {
    static func text(_ key: String, _ arguments: CVarArg...) -> String {
        AppLanguage.current.text(key, arguments: arguments)
    }
}

extension EnvironmentValues {
    @Entry var appLanguage: AppLanguage = .german
}
