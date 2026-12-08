import AppKit
import SwiftUI
import XCTest
@testable import Buchstimme

@MainActor
final class PreparationWorkflowUITests: XCTestCase {
    func testOverviewStartsPreparedExportFromOriginalAndCancelLeavesProjectUntouched() async throws {
        let directory = try TextImportFixture.makeWorkspace()
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }
        let model = EditorModel(projects: directory, defaults: defaults, preparationBackend: { _ in .local })
        let chapter = Chapter(title: "Aufbruch", text: "Die Tür geht auf.")
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Test"), chapters: [chapter],
                                     sourceName: "Test.md", format: .markdown))
        draft.listening.provider = .anthropic
        draft.listening.options = .init(reviseText: false, directions: .everySection)
        model.draft = draft
        model.selectedID = chapter.id
        model.showInspector = false
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        let previousWindow = NSApp.keyWindow
        defer {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
            previousWindow?.makeKey()
        }
        window.contentView = NSHostingView(rootView: WorkspaceView(model: model).defaultAppStorage(defaults))
        window.makeKeyAndOrderFront(nil)
        let prepare = try await button("prepareAndExport", title: "Aufbereiten und einsprechen …", in: window)
        var panelPrompt: String?
        var suggestedFile: String?
        let deadline = ContinuousClock.now + .seconds(6)
        let cancelPanel = Timer(timeInterval: 0.04, repeats: true) { _ in
            MainActor.assumeIsolated {
                if let panel = NSApp.modalWindow as? NSSavePanel {
                    panelPrompt = panel.prompt
                    suggestedFile = panel.nameFieldStringValue
                    panel.cancel(nil)
                } else if ContinuousClock.now >= deadline, NSApp.modalWindow != nil {
                    NSApp.abortModal()
                }
            }
        }
        RunLoop.main.add(cancelPanel, forMode: .common)
        RunLoop.main.add(cancelPanel, forMode: .modalPanel)
        defer { cancelPanel.invalidate() }
        _ = prepare.accessibilityPerformPress()
        while panelPrompt == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(panelPrompt, "Aufbereiten und einsprechen")
        XCTAssertEqual(suggestedFile, "Test.m4b")
        XCTAssertEqual(model.draft?.listening.mode, .original)
        XCTAssertNil(model.preparationChapter)
        XCTAssertNil(model.draft?.lastExport)
        XCTAssertNil(model.activity)
    }

    func testMissingCloudKeyStopsBeforeSavePanel() throws {
        let directory = try TextImportFixture.makeWorkspace()
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }
        let model = EditorModel(projects: directory, defaults: defaults, preparationBackend: { _ in
            throw StudioError.message("Hinterlege den API-Schlüssel für Anthropic in den Einstellungen.")
        })
        let chapter = Chapter(title: "Aufbruch", text: "Die Tür geht auf.")
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Test"), chapters: [chapter],
                                     sourceName: "Test.md", format: .markdown))
        draft.listening.provider = .anthropic
        draft.listening.options = .init(reviseText: false, directions: .everySection)
        model.draft = draft
        model.selectedID = chapter.id

        XCTAssertNil(model.prepareAndExportBlocker)
        model.chooseExport(preparing: true)
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertEqual(model.errorMessage, "Hinterlege den API-Schlüssel für Anthropic in den Einstellungen.")
        XCTAssertTrue(model.errorNeedsPreparationSettings)
        XCTAssertNil(model.activity)
        model.errorMessage = nil
        XCTAssertFalse(model.errorNeedsPreparationSettings)

        model.draft?.listening.options = .init(reviseText: false, directions: .off)
        XCTAssertEqual(model.prepareAndExportBlocker, "Aktiviere „Sprechtext bearbeiten“ oder Regiehinweise.")
        model.draft?.book.metadata.title = " "
        XCTAssertEqual(model.prepareAndExportBlocker, "Gib dem Buch im Inspektor einen Titel.")
    }

    private func button(_ id: String, title: String, in window: NSWindow) async throws -> any NSAccessibilityProtocol {
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            window.contentView?.layoutSubtreeIfNeeded()
            var nodes: [Any] = [window]
            var visited: Set<ObjectIdentifier> = []
            while let node = nodes.popLast() {
                guard let item = node as? any NSAccessibilityProtocol, visited.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier() == id || item.accessibilityLabel() == title || item.accessibilityTitle() == title {
                    return item
                }
                nodes.append(contentsOf: item.accessibilityChildren() ?? [])
                if let view = node as? NSView { nodes.append(contentsOf: view.subviews) }
            }
            try await Task.sleep(for: .milliseconds(25))
        } while ContinuousClock.now < deadline
        throw StudioError.message("Schaltfläche \(id) fehlt im Fenster.")
    }
}
