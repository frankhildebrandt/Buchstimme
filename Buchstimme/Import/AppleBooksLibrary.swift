import Foundation

struct LibraryTitle: Identifiable, Sendable {
    let url: URL
    let folder: URL
    let format: Book.Format
    let title: String
    let author: String

    var id: URL { url }
}

struct AppleBooksLibrary: Sendable {
    let titles: [LibraryTitle]
    let restricted: Bool

    static var locations: [URL] {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        return [
            library.appendingPathComponent("Containers/com.apple.BKAgentService/Data/Documents/iBooks/Books", isDirectory: true),
            library.appendingPathComponent("Mobile Documents/iCloud~com~apple~iBooks/Documents", isDirectory: true)
        ]
    }

    static func read(_ locations: [URL]) throws -> Self {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
        ]
        var restricted = false
        var titles: [LibraryTitle] = []
        var seen: Set<URL> = []

        for folder in locations {
            try Task.checkCancellation()
            let access = folder.startAccessingSecurityScopedResource()
            defer { if access { folder.stopAccessingSecurityScopedResource() } }

            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                       options: .skipsHiddenFiles)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                continue
            } catch {
                restricted = true
                continue
            }

            for url in children {
                try Task.checkCancellation()
                guard let format = Book.Format(rawValue: url.pathExtension.uppercased()),
                      let properties = try? url.resourceValues(forKeys: keys),
                      properties.isSymbolicLink != true,
                      properties.isUbiquitousItem != true || properties.ubiquitousItemDownloadingStatus != .notDownloaded,
                      properties.isRegularFile == true || (format == .epub && properties.isDirectory == true),
                      seen.insert(url.standardizedFileURL).inserted else { continue }

                let metadata: BookMetadata?
                switch format {
                case .epub: metadata = try? EPUBImport.metadata(for: url)
                case .pdf: metadata = try? PDFImport.metadata(for: url)
                case .markdown, .docx: continue
                }
                if let metadata {
                    titles.append(LibraryTitle(url: url, folder: folder, format: format, title: metadata.title, author: metadata.author))
                }
            }
        }
        let sorted = titles.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return Self(titles: sorted, restricted: restricted)
    }
}
