import Foundation

struct ExportResult: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let author: String
    let cover: Data?
    let duration: TimeInterval
    let chapters: Int
    let bytes: Int64
    var addedToBooks: Bool
    var booksError: String?
}
