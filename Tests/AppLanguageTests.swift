import XCTest
@testable import Buchstimme

final class AppLanguageTests: XCTestCase {
    func testAppLoadsEveryLanguageFromItsBundle() {
        let expected = ["Buch öffnen …", "Buch öffnen …", "Open Book …", "Ouvrir un livre…",
                        "Apri libro…", "Buch opmaachen …", "Boek openen …", "Buech ufmache …"]
        XCTAssertEqual(AppLanguage.allCases.map { $0.text("Buch öffnen …") }, expected)
        XCTAssertEqual(AppLanguage.german.text("Beschreibe die gewünschte Stimme."), "Beschreibe die gewünschte Stimme.")
        XCTAssertEqual(AppLanguage.formalGerman.text("Beschreibe die gewünschte Stimme."), "Beschreiben Sie die gewünschte Stimme.")
    }

    func testSelectedLanguageFormatsMessagesAndNumbers() {
        let english = AppLanguage.english
        let french = AppLanguage.french
        XCTAssertEqual(english.text("Kapitel %lld von %lld · %@", 2, 9, "Example"), "Chapter 2 of 9 · Example")
        XCTAssertEqual(french.text("Kapitel %lld von %lld · %@", 2, 9, "Exemple"), "Chapitre 2 sur 9 · Exemple")
        XCTAssertEqual(Formatting.decimal(1.25, language: english), "1.25")
        XCTAssertEqual(Formatting.decimal(1.25, language: french), "1,25")
        XCTAssertEqual(Formatting.duration(3_900, language: english), "1 hr 5 min")
    }

    func testStoredLanguageSurvivesReadingPreferencesAgain() throws {
        let suite = "de.buchstimme.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(AppLanguage.stored(in: defaults), .german)
        defaults.set(AppLanguage.formalGerman.rawValue, forKey: AppPreferences.Key.appLanguage)
        XCTAssertEqual(AppLanguage.stored(in: try XCTUnwrap(UserDefaults(suiteName: suite))), .formalGerman)
        defaults.set("unknown", forKey: AppPreferences.Key.appLanguage)
        XCTAssertEqual(AppLanguage.stored(in: defaults), .german)
    }
}
