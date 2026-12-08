import Foundation

struct RecentDraft: Identifiable, Codable {
    let id: UUID
    var title: String
}

/// Keeps each project in its own folder below the projects directory: the manifest, its figures and reference audio.
struct ProjectStore: Sendable {
    static let manifestName = "Projekt.json"
    static let figuresFolder = "Abbildungen"
    static let recentsKey = "recentProjects"

    let root: URL

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func manifest(for id: UUID) -> URL { folder(for: id).appendingPathComponent(Self.manifestName) }

    func load(_ id: UUID) throws -> Draft {
        let decoder = JSONDecoder()
        decoder.userInfo[BookFigure.directoryKey] = folder(for: id).appendingPathComponent(Self.figuresFolder)
        var draft = try decoder.decode(Draft.self, from: Data(contentsOf: manifest(for: id)))
        draft.recoverUnassignedReviews()
        return draft
    }

    func save(_ draft: Draft) throws {
        let directory = folder(for: draft.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.userInfo[BookFigure.directoryKey] = directory.appendingPathComponent(Self.figuresFolder)
        try encoder.encode(draft).write(to: manifest(for: draft.id), options: .atomic)
    }

    func delete(_ id: UUID) throws {
        let folder = folder(for: id)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// The recently edited projects, newest first, or `nil` if none were stored or they cannot be read.
    static func recents(in defaults: UserDefaults) -> [RecentDraft]? {
        guard let stored = defaults.data(forKey: recentsKey) else { return nil }
        return try? JSONDecoder().decode([RecentDraft].self, from: stored)
    }

    static func storeRecents(_ recents: [RecentDraft], in defaults: UserDefaults) throws {
        defaults.set(try JSONEncoder().encode(recents), forKey: recentsKey)
    }
}
