import CoreGraphics
import Foundation
import PDFKit
import Vision

enum PDFImport {
    private struct Marker {
        var page: Int
        var offset: Int
        var title: String
    }

    static func read(_ url: URL, progress: @Sendable (Double) -> Void) throws -> Book {
        let document = try openDocument(url)
        let markers = document.outlineRoot.map { outline($0, in: document) } ?? []
        var pageText: [String] = []
        var scanned = 0
        var empty = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            let page = document.page(at: index)
            var text = page?.string ?? ""
            if !text.unicodeScalars.contains(where: CharacterSet.letters.contains),
               let native = page?.pageRef, let image = render(native, maxSide: 2_200) {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.automaticallyDetectsLanguage = true
                request.usesLanguageCorrection = true
                if (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil {
                    let recognized = request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                    if let recognized, !recognized.trimmed.isEmpty {
                        text = recognized
                        scanned += 1
                    }
                }
            }
            if text.trimmed.isEmpty { empty += 1 }
            pageText.append(text)
            progress(Double(index + 1) / Double(document.pageCount))
        }

        let chapters = split(pageText, at: markers)
        guard !chapters.isEmpty else {
            throw StudioError.message("Die PDF-Datei enthält keinen lesbaren Text. Auch die Texterkennung hat keinen Text gefunden.")
        }
        let cover = document.page(at: 0)?.pageRef.flatMap { render($0, maxSide: 1_400) }.flatMap(CoverImage.jpeg(from:))
        var notes: [String] = []
        if scanned > 0 { notes.append("Texterkennung auf \(scanned) \(scanned == 1 ? "Seite" : "Seiten").") }
        if empty > 0 { notes.append("\(empty) \(empty == 1 ? "Seite" : "Seiten") ohne lesbaren Text.") }
        if markers.isEmpty && chapters.count > 1 { notes.append("Die PDF-Datei wurde in Seitenbereiche aufgeteilt.") }
        return Book(metadata: metadata(document, for: url), chapters: chapters, cover: cover, sourceName: url.lastPathComponent,
                    format: .pdf, importNotes: notes)
    }

    static func metadata(for url: URL) throws -> BookMetadata {
        try metadata(openDocument(url), for: url)
    }

    private static func openDocument(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw StudioError.message("Diese PDF-Datei konnte nicht geöffnet werden.")
        }
        guard !document.isLocked, document.allowsCopying else {
            throw StudioError.message("Diese PDF-Datei ist gesperrt oder erlaubt keine Textextraktion.")
        }
        return document
    }

    private static func metadata(_ document: PDFDocument, for url: URL) -> BookMetadata {
        let attributes = document.documentAttributes
        return BookMetadata(
            title: attribute(.titleAttribute, in: attributes) ?? url.deletingPathExtension().lastPathComponent,
            author: attribute(.authorAttribute, in: attributes) ?? "",
            summary: attribute(.subjectAttribute, in: attributes) ?? ""
        )
    }

    private static func attribute(_ key: PDFDocumentAttribute, in attributes: [AnyHashable: Any]?) -> String? {
        guard let value = (attributes?[key] as? String)?.trimmed, !value.isEmpty else { return nil }
        return value
    }

    private static func outline(_ item: PDFOutline, in document: PDFDocument) -> [Marker] {
        var result: [Marker] = []
        if let destination = item.destination ?? (item.action as? PDFActionGoTo)?.destination,
           let page = destination.page, let title = item.label?.trimmed, !title.isEmpty {
            let index = document.index(for: page)
            if index >= 0 && index < document.pageCount {
                var offset = 0
                if let selection = page.selectionForLine(at: destination.point),
                   selection.numberOfTextRanges(on: page) > 0 {
                    let range = selection.range(at: 0, on: page)
                    if range.location != NSNotFound { offset = range.location }
                }
                result.append(Marker(page: index, offset: offset, title: title))
            }
        }
        for index in 0..<item.numberOfChildren {
            if let child = item.child(at: index) { result += outline(child, in: document) }
        }
        return result
    }

    private static func split(_ pages: [String], at markers: [Marker]) -> [Chapter] {
        if markers.isEmpty {
            if pages.count <= 12 { return chapter("Dokument", text: pages.map(cleanPage).joined(separator: "\n\n")).map { [$0] } ?? [] }
            return stride(from: 0, to: pages.count, by: 12).compactMap { start in
                let end = min(start + 12, pages.count)
                return chapter("Seiten \(start + 1)–\(end)", text: pages[start..<end].map(cleanPage).joined(separator: "\n\n"))
            }
        }

        let joined = pages.joined(separator: "\n\n") as NSString
        var position = 0
        let positions = pages.map { page in
            defer { position += page.utf16.count + 2 }
            return position
        }
        var seen: Set<Int> = []
        let stops = markers.compactMap { marker -> (Int, String)? in
            let offset = positions[marker.page] + min(marker.offset, pages[marker.page].utf16.count)
            return seen.insert(offset).inserted ? (offset, marker.title) : nil
        }.sorted { $0.0 < $1.0 }

        var chapters: [Chapter] = []
        if let first = stops.first, first.0 > 0,
           let opening = chapter("Vorspann", text: cleanPage(joined.substring(to: first.0))) {
            chapters.append(opening)
        }
        for (index, stop) in stops.enumerated() {
            let end = index + 1 < stops.count ? stops[index + 1].0 : joined.length
            let slice = joined.substring(with: NSRange(location: stop.0, length: end - stop.0))
            if let section = chapter(stop.1, text: cleanPage(slice)) { chapters.append(section) }
        }
        return chapters
    }

    private static func chapter(_ title: String, text: String) -> Chapter? {
        let cleaned = text.narrationText
        return cleaned.isEmpty ? nil : Chapter(title: title, text: cleaned)
    }

    private static func cleanPage(_ text: String) -> String {
        text.narrationText
            .replacingOccurrences(of: "(?<=\\p{L})-\\n(?=\\p{Ll})", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?<!\\n)\\n(?!\\n)", with: " ", options: .regularExpression)
    }

    private static func render(_ page: CGPDFPage, maxSide: CGFloat) -> CGImage? {
        let box = page.getBoxRect(.cropBox)
        guard !box.isEmpty, box.width.isFinite, box.height.isFinite else { return nil }
        let rotated = abs(Int(page.rotationAngle)) % 180 == 90
        let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
        let scale = maxSide / max(size.width, size.height)
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
