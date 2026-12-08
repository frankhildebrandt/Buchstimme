import AppKit

/// Hands exported audiobooks to the Apple Books app.
@MainActor
enum AppleBooksHandoff {
    static var app: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iBooksX")
    }

    static var isAvailable: Bool { app != nil }

    static func open(_ url: URL, activate: Bool = true) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw StudioError.localized("Die exportierte Datei befindet sich nicht mehr an diesem Ort.")
        }
        guard let books = app else {
            throw StudioError.localized("Apple Bücher konnte auf diesem Mac nicht gefunden werden.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activate
        do {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: books, configuration: configuration)
        } catch {
            throw StudioError.message(L10n.text("Apple Bücher konnte das Hörbuch nicht übernehmen. %@", error.localizedDescription))
        }
    }
}
