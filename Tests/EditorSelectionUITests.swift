import AppKit
import SwiftUI
import XCTest
@testable import Buchstimme

@MainActor
final class EditorSelectionUITests: XCTestCase {
    func testNativeChapterSelectionChangesPreviewAndClearingRestoresChapterPreview() async throws {
        let directory = try TextImportFixture.makeWorkspace()
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }
        let model = EditorModel(projects: directory, defaults: defaults)
        let passage = "Über die Brücke 👣"
        let chapter = Chapter(title: "Spaziergang", text: "🏞️ Am Morgen. \(passage) geht es weiter.")
        model.draft = Draft(book: Book(metadata: BookMetadata(title: "Test"), chapters: [chapter],
                                       sourceName: "Test.md", format: .markdown))
        model.selectedID = chapter.id
        model.showInspector = false
        let host = NSHostingView(rootView: WorkspaceView(model: model).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = host
        let previousWindow = NSApp.keyWindow
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
            previousWindow?.makeKey()
        }

        let deadline = ContinuousClock.now + .seconds(5)
        while chapterEditor(in: host, text: chapter.text) == nil && ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let editor = try XCTUnwrap(chapterEditor(in: host, text: chapter.text))
        // BookWorkspace initially puts keyboard focus on the chapter list after 60 ms.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(window.makeFirstResponder(editor))
        XCTAssertTrue(window.firstResponder === editor)
        let range = (chapter.text as NSString).range(of: passage)
        editor.setSelectedRange(NSRange(location: range.location, length: 0))
        for _ in passage { editor.moveForwardAndModifySelection(nil) }
        XCTAssertEqual(editor.selectedRange(), range)
        try await waitForPreview(passage, in: model)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(), range)
        XCTAssertEqual(model.previewTitle, "Markierung probehören")

        editor.moveRight(nil)
        XCTAssertEqual(editor.selectedRange().length, 0)
        try await waitForPreview(nil, in: model)
        XCTAssertEqual(model.previewTitle, "Hörprobe")
    }

    private func chapterEditor(in view: NSView, text: String) -> NSTextView? {
        if let editor = view as? NSTextView, editor.string == text { return editor }
        for child in view.subviews {
            if let match = chapterEditor(in: child, text: text) { return match }
        }
        return nil
    }

    private func waitForPreview(_ expected: String?, in model: EditorModel) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while model.selectedPreviewText != expected && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.selectedPreviewText, expected,
                       "SwiftUI selection: \(String(describing: model.editorSelection)), chapter: \(String(describing: model.selectedID))")
    }
}
