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

    private struct Line {
        let range: NSRange
        let text: String
        let bounds: CGRect
    }

    private struct Edit {
        let range: NSRange
        let text: String
        var order = 0
        var possibleHeader: String?
    }

    private struct PageContent {
        var text: String
        var edits: [Edit] = []
    }

    static func read(_ url: URL, figureByteLimit: Int = 24 * 1_024 * 1_024, progress: @Sendable (Double) -> Void) throws -> Book {
        let document = try openDocument(url)
        var markers = document.outlineRoot.map { outline($0, in: document) } ?? []
        var pages: [PageContent] = []
        var figures: [Int: BookFigure] = [:]
        var imageBudget = figureByteLimit
        var imagesOverBudget = 0
        var scanned = 0
        var empty = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            defer { progress(Double(index + 1) / Double(document.pageCount)) }
            guard let page = document.page(at: index), let native = page.pageRef else {
                empty += 1
                pages.append(PageContent(text: ""))
                continue
            }
            let text = page.string ?? ""
            var content = PageContent(text: text)
            let size = displayedSize(of: native)
            let bounds = CGRect(origin: .zero, size: size)
            let transform = native.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true)
            let lines = nativeLines(on: page, text: text, transform: transform)
            func isPossibleHeader(_ line: Line) -> Bool {
                line.bounds.minY >= size.height * 0.89 && line.text.count <= 100
                    && line.text.unicodeScalars.contains(where: CharacterSet.letters.contains)
            }
            let recognized = needsRecognition(text, on: page)
                ? recognizedLines(in: native, bounds: bounds, nativeLines: lines, textLength: text.utf16.count) : []
            if !recognized.isEmpty { scanned += 1 }
            let graphics = PDFGraphics.scan(native, transform: transform, bounds: bounds)
            let regions = figureRegions(graphics, lines: lines + recognized, page: bounds)
            var recognizedCaptions: Set<Int> = []
            var nativeCaptions: Set<NSRange> = []
            for region in regions {
                try Task.checkCancellation()
                var jpeg: Data?
                if imageBudget <= 0 {
                    imagesOverBudget += 1
                } else if let image = render(native, maxSide: 1_000, crop: region.bounds), let bytes = CoverImage.jpeg(from: image) {
                    if bytes.count <= imageBudget {
                        jpeg = bytes
                        imageBudget -= bytes.count
                    } else {
                        imagesOverBudget += 1
                    }
                }
                let figure = BookFigure(number: figures.count + 1, caption: region.caption?.text ?? "", jpeg: jpeg)
                let range = region.caption?.range ?? NSRange(location: insertionOffset(for: region.bounds, lines: lines,
                                                                                      textLength: text.utf16.count), length: 0)
                var readingOrder = recognized.firstIndex { $0.range.location == range.location && $0.bounds.midY < region.bounds.midY }
                    ?? recognized.endIndex
                if let caption = region.caption {
                    if let index = recognized.firstIndex(where: { $0.bounds == caption.bounds && $0.text == caption.text }) {
                        readingOrder = index
                        recognizedCaptions.insert(index)
                    } else {
                        nativeCaptions.insert(caption.range)
                    }
                }
                content.edits.append(Edit(range: range, text: "\n\n\(figure.marker)\n\n", order: 2 * readingOrder))
                figures[figure.number] = figure
            }
            for line in lines where isPossibleHeader(line) && !nativeCaptions.contains(line.range) {
                content.edits.append(Edit(range: line.range, text: line.text, possibleHeader: line.text))
            }
            for (index, line) in recognized.enumerated() where !recognizedCaptions.contains(index) {
                let addition = line.range.location == text.utf16.count ? "\n" + line.text : line.text + "\n"
                content.edits.append(Edit(range: line.range, text: addition, order: 2 * index + 1,
                                          possibleHeader: isPossibleHeader(line) ? line.text : nil))
            }
            if text.trimmed.isEmpty && content.edits.isEmpty { empty += 1 }
            pages.append(content)
        }

        // A short line is only a running head when it appears in the top margin of at least three distinct pages.
        var headerPages: [String: Int] = [:]
        for page in pages {
            for heading in Set(page.edits.compactMap(\.possibleHeader)) { headerPages[heading, default: 0] += 1 }
        }
        let headings = Set(headerPages.filter { $0.value >= 3 }.keys)
        let pageText = pages.enumerated().map { index, page in
            let edits = page.edits.compactMap { edit -> Edit? in
                guard let header = edit.possibleHeader else { return edit }
                if headings.contains(header) { return Edit(range: edit.range, text: "\n\n\(header)\n\n", order: edit.order) }
                // Ordinary native lines already exist in the source. OCR lines must still be inserted.
                return edit.range.length == 0 ? edit : nil
            }.sorted {
                if $0.range.location != $1.range.location { return $0.range.location < $1.range.location }
                if $0.range.length != $1.range.length { return $0.range.length < $1.range.length }
                return $0.order < $1.order
            }
            let combined = NSMutableString(string: page.text)
            var remaining = combined.length
            for edit in edits.reversed() where NSMaxRange(edit.range) <= remaining {
                combined.replaceCharacters(in: edit.range, with: edit.text)
                remaining = edit.range.location
            }
            for i in markers.indices where markers[i].page == index && markers[i].offset > 0 {
                let original = markers[i].offset
                for edit in edits where NSMaxRange(edit.range) <= original {
                    markers[i].offset += edit.text.utf16.count - edit.range.length
                }
            }
            return combined as String
        }
        var chapters = split(pageText, at: markers)
        guard !chapters.isEmpty else {
            throw StudioError.localized("Die PDF-Datei enthält keinen lesbaren Text. Auch die Texterkennung hat keinen Text gefunden.")
        }
        for index in chapters.indices {
            let paragraphs = chapters[index].text.components(separatedBy: "\n\n").map(\.trimmed)
            let illustrations = paragraphs.compactMap { paragraph -> BookFigure? in
                guard let match = paragraph.wholeMatch(of: /⟦Abbildung ([0-9]+)⟧/), let number = Int(match.1) else { return nil }
                return figures[number]
            }
            let runningHeads = Set(paragraphs).intersection(headings)
            chapters[index].figures = illustrations.isEmpty ? nil : illustrations
            chapters[index].headings = runningHeads.isEmpty ? nil : runningHeads.sorted()
        }
        let cover = document.page(at: 0)?.pageRef.flatMap { render($0, maxSide: 1_400) }.flatMap(CoverImage.jpeg(from:))
        var notes: [String] = []
        if scanned > 0 { notes.append("Texterkennung auf \(scanned) \(scanned == 1 ? "Seite" : "Seiten").") }
        if empty > 0 { notes.append("\(empty) \(empty == 1 ? "Seite" : "Seiten") ohne lesbaren Text.") }
        if imagesOverBudget > 0 {
            let count = imagesOverBudget == 1 ? "einer Abbildung" : "\(imagesOverBudget) Abbildungen"
            notes.append("Bei \(count) wurden die Bilddaten wegen der Speichergrenze für PDF-Abbildungen ausgelassen.")
        }
        if markers.isEmpty && chapters.count > 1 { notes.append("Die PDF-Datei wurde in Seitenbereiche aufgeteilt.") }
        return Book(metadata: metadata(document, for: url), chapters: chapters, cover: cover, sourceName: url.lastPathComponent,
                    format: .pdf, importNotes: notes)
    }

    private static func nativeLines(on page: PDFPage, text: String, transform: CGAffineTransform) -> [Line] {
        let source = text as NSString
        guard source.length > 0, let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else {
            return []
        }
        return selection.selectionsByLine().compactMap { line in
            guard line.numberOfTextRanges(on: page) > 0 else { return nil }
            let range = line.range(at: 0, on: page)
            guard range.location != NSNotFound, NSMaxRange(range) <= source.length else { return nil }
            let words = source.substring(with: range).trimmed
            return words.isEmpty ? nil : Line(range: range, text: words, bounds: line.bounds(for: page).applying(transform))
        }
    }

    private static func insertionOffset(for region: CGRect, lines: [Line], textLength: Int) -> Int {
        let following = lines.filter { $0.bounds.midY < region.midY }
        let sameColumn = following.filter { $0.bounds.maxX >= region.minX && $0.bounds.minX <= region.maxX }
        return (sameColumn.isEmpty ? following : sameColumn).max { $0.bounds.midY < $1.bounds.midY }?.range.location ?? textLength
    }

    private struct FigureRegion {
        let bounds: CGRect
        var caption: Line?
    }

    private static func figureRegions(_ graphics: PDFGraphics, lines: [Line], page: CGRect) -> [FigureRegion] {
        let area = page.width * page.height
        guard area > 0 else { return [] }
        // Page-sized raster images are usually scanned text, even if the PDF has an additional text layer.
        guard !graphics.images.contains(where: { $0.width >= page.width * 0.86 && $0.height >= page.height * 0.83 }) else { return [] }
        func plausible(_ rect: CGRect) -> Bool {
            rect.width >= 48 && rect.height >= 36 && rect.width * rect.height >= area * 0.018
                && rect.width * rect.height < area * 0.72
        }
        var regions: [FigureRegion] = []
        for image in graphics.images where plausible(image) {
            let inside = lines.filter { image.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) }
            let prose = inside.filter { $0.text.count >= 24 }
            if prose.count >= 3 || (!prose.isEmpty && inside.count == lines.count) { continue }
            // A scan can have broad paper margins. Be conservative even when Vision could not read it.
            if lines.isEmpty, image.width >= page.width * 0.65, image.height >= page.height * 0.60 { continue }
            // Coincident masks and image layers describe one visible figure.
            if !regions.contains(where: { $0.bounds.insetBy(dx: -2, dy: -2).contains(image) }) {
                regions.append(FigureRegion(bounds: image))
            }
        }
        let captions = lines.filter {
            $0.text.range(of: #"^(?:Fig(?:ure|ura)?|Abb(?:ildung)?|Grafik|Diagramm|Schaubild|Chart)\.?\s*[0-9]+\b"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
        }
        for caption in captions {
            func distance(_ rect: CGRect) -> CGFloat {
                guard rect.maxX >= caption.bounds.minX - 10, rect.minX <= caption.bounds.maxX + 10 else { return .infinity }
                return max(0, rect.minY - caption.bounds.maxY, caption.bounds.minY - rect.maxY)
            }
            if let index = regions.indices.filter({ regions[$0].caption == nil && distance(regions[$0].bounds) <= 28 })
                .min(by: { distance(regions[$0].bounds) < distance(regions[$1].bounds) }) {
                regions[index].caption = caption
                continue
            }
            // Group chart strokes and filled paths around an explicit figure caption. Require proximity and
            // actual vector paint so plain prose referring to a figure cannot turn a text page into a picture.
            for above in [true, false] {
                let paths = graphics.paths.filter {
                    (above ? $0.midY >= caption.bounds.maxY : $0.midY <= caption.bounds.minY)
                        && $0.width < page.width * 0.94 && $0.height < page.height * 0.65
                }.sorted { distance($0) < distance($1) }
                guard let seed = paths.first, distance(seed) <= 28 else { continue }
                var cluster = seed
                for path in paths.dropFirst() where cluster.insetBy(dx: -32, dy: -24).intersects(path) {
                    cluster = cluster.union(path)
                }
                let rect = cluster.insetBy(dx: -3, dy: -3).intersection(page)
                if plausible(rect), !regions.contains(where: { $0.bounds.intersects(rect) }) {
                    regions.append(FigureRegion(bounds: rect, caption: caption))
                    break
                }
            }
        }
        // A row of adjacent, equally wide bars with different heights gives an uncaptioned chart a
        // recognizable structure. Arbitrary vector decorations have no equally reliable reading cue.
        let bars = graphics.paths.filter { $0.width >= 4 && $0.width <= page.width * 0.15 && $0.height >= 16 }
        let baselines = Dictionary(grouping: bars) { ($0.minY / 2).rounded() }
        for group in baselines.values where group.count >= 3 {
            let sorted = group.sorted { $0.minX < $1.minX }
            var row: [CGRect] = []
            func addRow() {
                guard row.count >= 3, let shortest = row.map(\.height).min(), let tallest = row.map(\.height).max(),
                      tallest >= shortest * 1.2 else { return }
                let rect = row.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -3, dy: -3).intersection(page)
                guard plausible(rect), !regions.contains(where: { $0.bounds.intersects(rect) }) else { return }
                regions.append(FigureRegion(bounds: rect))
            }
            for bar in sorted {
                if let last = row.last,
                   abs(last.width - bar.width) > max(1, last.width * 0.1) || bar.minX < last.maxX - 1
                    || bar.minX - last.maxX > last.width * 2 {
                    addRow()
                    row = []
                }
                row.append(bar)
            }
            addRow()
        }
        return regions.sorted {
            $0.bounds.midY == $1.bounds.midY ? $0.bounds.minX < $1.bounds.minX : $0.bounds.midY > $1.bounds.midY
        }
    }

    private static func needsRecognition(_ text: String, on page: PDFPage) -> Bool {
        // A short text layer may be just a page number, a running header or a watermark.
        if text.unicodeScalars.lazy.filter(CharacterSet.alphanumerics.contains).prefix(80).count < 80 { return true }
        let bounds = page.bounds(for: .cropBox)
        let body = bounds.insetBy(dx: 0, dy: bounds.height * 0.15)
        return page.selection(for: body)?.string?.trimmed.isEmpty != false
    }

    private static func recognizedLines(in page: CGPDFPage, bounds: CGRect, nativeLines: [Line], textLength: Int) -> [Line] {
        guard let image = render(page, maxSide: 2_200) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let results = request.results else { return [] }

        let transform = CGAffineTransform(scaleX: bounds.width, y: bounds.height)
        return results.compactMap { observation in
            guard let value = observation.topCandidates(1).first?.string, !value.trimmed.isEmpty else { return nil }
            let rect = observation.boundingBox.applying(transform)
            // Keep the exact native spelling and punctuation wherever the PDF already has a line.
            guard !nativeLines.contains(where: { $0.bounds.intersects(rect) }) else { return nil }
            let offset = nativeLines.first { $0.bounds.midY < rect.midY }?.range.location ?? textLength
            return Line(range: NSRange(location: offset, length: 0), text: value, bounds: rect)
        }
    }

    static func metadata(for url: URL) throws -> BookMetadata {
        try metadata(openDocument(url), for: url)
    }

    private static func openDocument(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw StudioError.localized("Diese PDF-Datei konnte nicht geöffnet werden.")
        }
        guard !document.isLocked, document.allowsCopying else {
            throw StudioError.localized("Diese PDF-Datei ist gesperrt oder erlaubt keine Textextraktion.")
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

    private static func displayedSize(of page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        return abs(Int(page.rotationAngle)) % 180 == 90 ? CGSize(width: box.height, height: box.width) : box.size
    }

    private static func render(_ page: CGPDFPage, maxSide: CGFloat, crop: CGRect? = nil) -> CGImage? {
        let pageBounds = CGRect(origin: .zero, size: displayedSize(of: page))
        let rect = crop?.intersection(pageBounds) ?? pageBounds
        guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite else { return nil }
        let scale = maxSide / max(rect.width, rect.height)
        let width = max(1, Int((rect.width * scale).rounded()))
        let height = max(1, Int((rect.height * scale).rounded()))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.scaleBy(x: CGFloat(width) / rect.width, y: CGFloat(height) / rect.height)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: pageBounds, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

/// Reads painted geometry in displayed-page coordinates, leaving PDFKit in charge of text and reading order.
private final class PDFGraphics {
    private struct State {
        var transform: CGAffineTransform
        var clip: CGRect
    }

    private(set) var images: [CGRect] = []
    private(set) var paths: [CGRect] = []
    private var state: State
    private var stack: [State] = []
    private var path = CGRect.null
    private var pendingClip = false
    private var depth = 0
    private var scannedForms = 0

    private init(transform: CGAffineTransform, bounds: CGRect) {
        state = State(transform: transform, clip: bounds)
    }

    static func scan(_ page: CGPDFPage, transform: CGAffineTransform, bounds: CGRect) -> PDFGraphics {
        let drawing = PDFGraphics(transform: transform, bounds: bounds)
        guard let table = CGPDFOperatorTableCreate() else { return drawing }
        defer { CGPDFOperatorTableRelease(table) }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let drawing = PDFGraphics.instance(info)
            drawing.stack.append(drawing.state)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let drawing = PDFGraphics.instance(info)
            if let previous = drawing.stack.popLast() { drawing.state = previous }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let matrix = PDFGraphics.numbers(6, scanner) else { return }
            let drawing = PDFGraphics.instance(info)
            drawing.state.transform = PDFGraphics.transformFrom(matrix).concatenating(drawing.state.transform)
        }
        for op in ["m", "l"] {
            CGPDFOperatorTableSetCallback(table, op) { scanner, info in PDFGraphics.instance(info).points(2, scanner) }
        }
        for op in ["v", "y"] {
            CGPDFOperatorTableSetCallback(table, op) { scanner, info in PDFGraphics.instance(info).points(4, scanner) }
        }
        CGPDFOperatorTableSetCallback(table, "c") { scanner, info in PDFGraphics.instance(info).points(6, scanner) }
        CGPDFOperatorTableSetCallback(table, "re") { scanner, info in
            guard let v = PDFGraphics.numbers(4, scanner) else { return }
            let drawing = PDFGraphics.instance(info)
            let rect = CGRect(x: v[0], y: v[1], width: v[2], height: v[3]).standardized
            drawing.path = drawing.path.union(rect.applying(drawing.state.transform))
        }
        for op in ["W", "W*"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in PDFGraphics.instance(info).pendingClip = true }
        }
        CGPDFOperatorTableSetCallback(table, "n") { _, info in PDFGraphics.instance(info).finishPath(painted: false) }
        for op in ["S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in PDFGraphics.instance(info).finishPath(painted: true) }
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in PDFGraphics.instance(info).drawObject(scanner) }

        drawing.table = table
        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        drawing.scan(stream)
        drawing.table = nil
        return drawing
    }

    private var table: CGPDFOperatorTableRef?

    private static func instance(_ info: UnsafeMutableRawPointer?) -> PDFGraphics {
        Unmanaged<PDFGraphics>.fromOpaque(info!).takeUnretainedValue()
    }

    private static func numbers(_ count: Int, _ scanner: CGPDFScannerRef) -> [CGFloat]? {
        var values = [CGFloat](repeating: 0, count: count)
        for index in values.indices.reversed() {
            guard CGPDFScannerPopNumber(scanner, &values[index]), values[index].isFinite else { return nil }
        }
        return values
    }

    private static func transformFrom(_ v: [CGFloat]) -> CGAffineTransform {
        CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    }

    private func points(_ count: Int, _ scanner: CGPDFScannerRef) {
        guard let values = Self.numbers(count, scanner) else { return }
        for i in stride(from: 0, to: count, by: 2) {
            let point = CGPoint(x: values[i], y: values[i + 1]).applying(state.transform)
            path = path.union(CGRect(origin: point, size: .zero))
        }
    }

    private func finishPath(painted: Bool) {
        if !path.isNull {
            let visible = path.insetBy(dx: -0.25, dy: -0.25).intersection(state.clip)
            if painted, paths.count < 4_096, !visible.isEmpty { paths.append(visible) }
            if pendingClip { state.clip = state.clip.intersection(path) }
        }
        pendingClip = false
        path = .null
    }

    private func scan(_ stream: CGPDFContentStreamRef) {
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        _ = CGPDFScannerScan(scanner)
    }

    private func drawObject(_ scanner: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        let parent = CGPDFScannerGetContentStream(scanner)
        guard CGPDFScannerPopName(scanner, &name), let name,
              let object = CGPDFContentStreamGetResource(parent, "XObject", name) else { return }
        var stream: CGPDFStreamRef?
        var subtype: UnsafePointer<CChar>?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let dictionary = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
        switch String(cString: subtype) {
        case "Image":
            let rect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(state.transform).intersection(state.clip)
            if images.count < 256, !rect.isEmpty { images.append(rect) }
        case "Form":
            guard depth < 8, scannedForms < 256 else { return }
            var resources: CGPDFDictionaryRef?
            CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
            let nested = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, parent)
            let saved = (state, stack, path, pendingClip)
            defer {
                (state, stack, path, pendingClip) = saved
                depth -= 1
                CGPDFContentStreamRelease(nested)
            }
            depth += 1
            scannedForms += 1
            if let matrix = array("Matrix", count: 6, in: dictionary) {
                state.transform = Self.transformFrom(matrix).concatenating(state.transform)
            }
            if let box = array("BBox", count: 4, in: dictionary) {
                let rect = CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1])
                state.clip = state.clip.intersection(rect.applying(state.transform))
            }
            stack = []
            path = .null
            pendingClip = false
            scan(nested)
        default:
            break
        }
    }

    private func array(_ key: String, count: Int, in dictionary: CGPDFDictionaryRef) -> [CGFloat]? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, key, &array), let array, CGPDFArrayGetCount(array) == count else { return nil }
        var values = [CGFloat](repeating: 0, count: count)
        for index in values.indices {
            guard CGPDFArrayGetNumber(array, index, &values[index]), values[index].isFinite else { return nil }
        }
        return values
    }
}
