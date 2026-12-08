import Foundation
import SwiftUI
import XCTest
@testable import Buchstimme

@MainActor
final class LastSettingsTests: XCTestCase {
    func testInspectorBindingsSurviveRestartAndOpeningAnOlderProject() async throws {
        let directory = try TextImportFixture.makeWorkspace()
        let suite = "de.buchstimme.last-settings.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        let model = EditorModel(projects: directory, defaults: defaults)
        var historical = Draft(book: book("Älteres Buch", language: "en"))
        historical.voice.speaker = "Aiden"
        model.draft = historical
        XCTAssertTrue(model.saveNow())
        model.draft = Draft(book: book("Heute", language: "fr"))
        @Bindable var editor = model
        let current = try XCTUnwrap(Binding($editor.draft))
        current.voice.model.wrappedValue = .customBF16
        current.voice.speaker.wrappedValue = "Serena"
        current.voice.instruction.wrappedValue = "Ruhig und deutlich."
        current.voice.topK.wrappedValue = 23
        current.listening.mode.wrappedValue = .adapted
        current.listening.provider.wrappedValue = .anthropic
        current.listening.options.reviseText.wrappedValue = false
        current.listening.options.directions.wrappedValue = .everySection
        model.draft?.listening.edits["nur-in-diesem-Buch"] = SectionReview()

        model.reopen(RecentDraft(id: historical.id, title: historical.book.metadata.title))
        XCTAssertEqual(model.draft?.voice.speaker, "Aiden")
        XCTAssertEqual(model.draft?.listening.mode, .original)
        model.draft?.book.metadata.author = "Nachtrag"
        model.draft?.voice.temperature = 0.45
        model.draft?.listening.provider = .openAI

        let restarted = EditorModel(projects: directory, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        restarted.importBook(try TextImportFixture.makeDOCX(in: directory))
        try await waitForImport(restarted)
        let fresh = try XCTUnwrap(restarted.draft)
        XCTAssertEqual(fresh.voice.model, .customBF16)
        XCTAssertEqual(fresh.voice.speaker, "Serena")
        XCTAssertEqual(fresh.voice.instruction, "Ruhig und deutlich.")
        XCTAssertEqual(fresh.voice.topK, 23)
        XCTAssertEqual(fresh.voice.temperature, 0.45)
        XCTAssertEqual(fresh.voice.language, .de)
        XCTAssertEqual(fresh.listening.mode, .adapted)
        XCTAssertEqual(fresh.listening.provider, .openAI)
        XCTAssertFalse(fresh.listening.options.reviseText)
        XCTAssertEqual(fresh.listening.options.directions, .everySection)
        XCTAssertTrue(fresh.listening.edits.isEmpty)
    }

    func testExplicitLanguageAndAutomaticDetection() throws {
        let directory = try TextImportFixture.makeWorkspace()
        let suite = "de.buchstimme.last-language.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        let settings = LastEditorSettings(defaults: defaults, projects: directory)
        let model = EditorModel(projects: directory, defaults: defaults)
        model.draft = settings.newDraft(for: book("Französisch", language: "fr"))
        model.draft?.voice.language = .it
        XCTAssertEqual(settings.newDraft(for: book("Englisch", language: "en")).voice.language, .it)
        model.draft?.voice.language = .auto
        XCTAssertEqual(settings.newDraft(for: book("Englisch", language: "en")).voice.language, .en)
    }

    func testReferenceVoiceStillWorksAfterOriginalProjectIsDeleted() async throws {
        let directory = try TextImportFixture.makeWorkspace()
        let suite = "de.buchstimme.last-reference.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        let model = EditorModel(projects: directory, defaults: defaults)
        let original = Draft(book: book("Quelle", language: "de"))
        model.draft = original
        XCTAssertTrue(model.saveNow())
        let clip = directory.appendingPathComponent(original.id.uuidString).appendingPathComponent("probe.wav")
        try PCM.save(Array(repeating: 0.1, count: 72_000), to: clip)
        let bytes = try Data(contentsOf: clip)
        model.draft?.voice.model = .clone
        model.draft?.voice.reference = ReferenceAudio(file: clip.lastPathComponent, name: "Meine Stimme.wav")
        model.draft?.voice.referenceText = "Hier spricht meine Stimme."
        let checkpoint = directory.appendingPathComponent("MLX-Modell", isDirectory: true)
        try FileManager.default.createDirectory(at: checkpoint, withIntermediateDirectories: true)
        model.draft?.voice.localCheckpoint = checkpoint
        model.closeProject()
        model.deleteProject(original.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: clip.path))

        let restarted = EditorModel(projects: directory, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        restarted.importBook(try TextImportFixture.makeDOCX(in: directory))
        try await waitForImport(restarted)
        let fresh = try XCTUnwrap(restarted.draft)
        let reference = try XCTUnwrap(fresh.voice.reference)
        XCTAssertEqual(fresh.voice.model, .clone)
        XCTAssertEqual(reference.name, "Meine Stimme.wav")
        XCTAssertEqual(fresh.voice.referenceText, "Hier spricht meine Stimme.")
        XCTAssertEqual(fresh.voice.localCheckpoint, checkpoint)
        XCTAssertNil(fresh.voice.validationMessage)
        let copy = directory.appendingPathComponent(fresh.id.uuidString).appendingPathComponent(reference.file)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        LastEditorSettings(defaults: defaults, projects: directory).resetVoiceAndPauses()
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertNil(AppPreferences.storedVoice(in: defaults).reference)
    }

    func testUpgradeUsesMostRecentProjectOnceAndHonorsExistingDefaults() async throws {
        for hasExplicitVoice in [false, true] {
            let directory = try TextImportFixture.makeWorkspace()
            let suite = "de.buchstimme.upgrade.\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer {
                try? FileManager.default.removeItem(at: directory)
                defaults.removePersistentDomain(forName: suite)
            }
            defaults.set(false, forKey: AppPreferences.Key.restoreLastProject)
            var old = Draft(book: book("Gestern", language: "fr"))
            old.voice.speaker = "Serena"
            old.listening.mode = .adapted
            old.listening.provider = .anthropic
            old.listening.options.directions = .off
            let location = directory.appendingPathComponent(old.id.uuidString)
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
            let file = location.appendingPathComponent("Projekt.json")
            try JSONEncoder().encode(old).write(to: file)
            let recent = RecentDraft(id: old.id, title: "Gestern")
            defaults.set(try JSONEncoder().encode([recent]), forKey: "recentProjects")
            if hasExplicitVoice {
                var configured = VoiceSettings()
                configured.speaker = "Aiden"
                defaults.set(try JSONEncoder().encode(configured), forKey: AppPreferences.Key.voiceDefaults)
            }
            let model = EditorModel(projects: directory, defaults: defaults)
            model.restore()
            XCTAssertNil(model.draft)
            model.importBook(try TextImportFixture.makeDOCX(in: directory))
            try await waitForImport(model)
            XCTAssertEqual(model.draft?.voice.speaker, hasExplicitVoice ? "Aiden" : "Serena")
            XCTAssertEqual(model.draft?.voice.language, .de)
            XCTAssertEqual(model.draft?.listening.provider, .anthropic)
            XCTAssertEqual(model.draft?.listening.mode, .adapted)
            XCTAssertEqual(model.draft?.listening.options.directions, .off)

            // Resetting after an upgrade must not import the old choice a second time.
            LastEditorSettings(defaults: defaults, projects: directory).resetVoiceAndPauses()
            defaults.set(try JSONEncoder().encode([recent]), forKey: "recentProjects")
            let restarted = EditorModel(projects: directory, defaults: defaults)
            restarted.restore()
            XCTAssertNil(defaults.data(forKey: AppPreferences.Key.voiceDefaults))
        }
    }

    private func book(_ title: String, language: String) -> Book {
        Book(metadata: BookMetadata(title: title, languageCode: language), chapters: [Chapter(title: "Anfang", text: "Text")],
             sourceName: title + ".md", format: .markdown)
    }

    private func waitForImport(_ model: EditorModel) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while model.isBusy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.isBusy)
        XCTAssertNil(model.errorMessage)
    }
}
