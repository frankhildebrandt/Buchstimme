import Foundation
import ZIPFoundation

enum DOCXImport {
    static func read(_ url: URL, progress: @Sendable (Double) -> Void) throws -> Book {
        let package = try DOCXPackage(url)
        let packageRelationships = try package.xmlIfPresent("_rels/.rels")
        let documentPath = package.target(in: packageRelationships, types: DOCXNamespace.officeDocument) ?? "word/document.xml"
        let document = try package.xml(documentPath)
        guard let root = document.rootElement(), root.docxWordName == "document", let body = root.docxWordChild("body") else {
            throw StudioError.localized("Die DOCX-Datei enthält kein lesbares Word-Dokument.")
        }
        let pathParts = documentPath.split(separator: "/")
        let directory = pathParts.dropLast().map(String.init)
        let relationshipsPath = (directory + ["_rels", "\(pathParts.last ?? "document.xml").rels"]).joined(separator: "/")
        let relationships = try package.xmlIfPresent(relationshipsPath)
        let stylesPath = package.target(in: relationships, types: DOCXNamespace.styles, from: documentPath)
            ?? (directory + ["styles.xml"]).joined(separator: "/")
        let styles = ParagraphStyles(try package.xmlIfPresent(stylesPath))
        let corePath = package.target(in: packageRelationships, types: DOCXNamespace.coreProperties) ?? "docProps/core.xml"
        let core = try package.xmlIfPresent(corePath)
        let images = package.targets(in: relationships, types: DOCXNamespace.image, from: documentPath)
        let imagePaths = Dictionary(images.compactMap { item in item.id.map { ($0, item.path) } }, uniquingKeysWith: { first, _ in first })
        let figures = FigureImport()

        let nodes = body.docxContent
        let reportEvery = max(1, nodes.count / 100)
        var blocks: [Block] = []
        var styledTitle: String?
        for (index, node) in nodes.enumerated() {
            try Task.checkCancellation()
            if index.isMultiple(of: reportEvery) { progress(Double(index) / Double(nodes.count)) }
            var nodeFigures: [BookFigure] = []
            func imageText(_ drawing: XMLElement) -> String {
                guard let image = illustration(in: drawing, paths: imagePaths, package: package, figures: figures) else { return "" }
                nodeFigures.append(image)
                return "\n\n" + image.marker + "\n\n"
            }
            switch node.docxWordName {
            case "p":
                let text = paragraphText(node, imageText: imageText)
                guard !text.isEmpty else { continue }
                if styles.isCaption(node), nodeFigures.isEmpty, let last = blocks.indices.last,
                   blocks[last].figures.count == 1, blocks[last].text.hasSuffix(blocks[last].figures[0].marker) {
                    let caption = blocks[last].figures[0].caption
                    if caption != text { blocks[last].figures[0].caption = caption.isEmpty ? text : caption + "\n" + text }
                    continue
                }
                if styledTitle == nil, styles.isTitle(node) { styledTitle = text }
                blocks.append(Block(text: text, level: styles.outlineLevel(of: node), figures: nodeFigures))
            case "tbl":
                let text = try tableText(node, imageText: imageText)
                if !text.isEmpty { blocks.append(Block(text: text, level: nil, figures: nodeFigures)) }
            default:
                break
            }
        }
        let chapters = chapters(from: blocks)
        guard !chapters.isEmpty else {
            throw StudioError.localized("In dieser DOCX-Datei wurde kein vorlesbarer Text gefunden.")
        }
        let fallbackTitle = styledTitle ?? url.deletingPathExtension().lastPathComponent
        progress(1)
        return Book(metadata: metadata(core, fallbackTitle: fallbackTitle), chapters: chapters, cover: nil,
                    sourceName: url.lastPathComponent, format: .docx, importNotes: figures.notes)
    }

    private struct Block {
        let text: String
        let level: Int?
        var figures: [BookFigure]
    }

    private static func chapters(from blocks: [Block]) -> [Chapter] {
        let chapterLevel = blocks.compactMap(\.level).min()
        var chapters: [Chapter] = []
        var title = chapterLevel == nil ? "Dokument" : "Vorspann"
        var paragraphs: [String] = []
        var figures: [BookFigure] = []
        var headings: [String] = []
        func finishChapter() {
            guard !paragraphs.isEmpty else { return }
            var chapter = Chapter(title: title, text: paragraphs.joined(separator: "\n\n"))
            chapter.figures = figures.isEmpty ? nil : figures
            chapter.headings = headings.isEmpty ? nil : headings
            chapters.append(chapter)
            paragraphs.removeAll(keepingCapacity: true)
            headings.removeAll(keepingCapacity: true)
            figures.removeAll(keepingCapacity: true)
        }
        for block in blocks {
            if let chapterLevel, block.level == chapterLevel {
                finishChapter()
                title = block.text.replacingOccurrences(of: "\n", with: " ")
            }
            paragraphs.append(block.text)
            figures += block.figures
            if block.level != nil { headings.append(block.text) }
        }
        finishChapter()
        return chapters
    }

    private static func paragraphText(_ paragraph: XMLElement, imageText: (XMLElement) -> String) -> String {
        var text = ""
        func append(_ node: XMLElement) {
            switch node.docxWordName {
            case "t": text += node.stringValue ?? ""
            case "tab": text += "\t"
            case "br", "cr": text += "\n"
            case "noBreakHyphen": text += "\u{2011}"
            case "drawing", "pict": text += imageText(node)
            case "p", "r", "hyperlink", "fldSimple", "smartTag", "dir", "bdo": node.docxContent.forEach(append)
            default: break
            }
        }
        append(paragraph)
        return text.narrationText
    }

    private static func tableText(_ table: XMLElement, imageText: (XMLElement) -> String) throws -> String {
        func joined(_ parts: [String], separator: String) -> String {
            parts.dropFirst().reduce(into: parts.first ?? "") { result, part in
                let nextToFigure = result.hasSuffix("⟧") || part.hasPrefix("⟦Abbildung ")
                result += (nextToFigure ? "\n\n" : separator) + part
            }
        }
        let rows = try table.docxContent.filter { $0.docxWordName == "tr" }.compactMap { row -> String? in
            try Task.checkCancellation()
            let cells = try row.docxContent.filter { $0.docxWordName == "tc" }.compactMap { cell -> String? in
                var parts: [String] = []
                for block in cell.docxContent {
                    switch block.docxWordName {
                    case "p": parts.append(paragraphText(block, imageText: imageText))
                    case "tbl": parts.append(try tableText(block, imageText: imageText))
                    default: break
                    }
                }
                let text = joined(parts.filter { !$0.isEmpty }, separator: " ")
                return text.isEmpty ? nil : text
            }
            return cells.isEmpty ? nil : joined(cells, separator: ", ")
        }
        return joined(rows, separator: "\n")
    }

    private static func illustration(in drawing: XMLElement, paths: [String: String],
                                     package: DOCXPackage, figures: FigureImport) -> BookFigure? {
        if let decorative = drawing.docxDescendant("decorative"), decorative.attribute(forName: "val")?.stringValue != "0",
           decorative.attribute(forName: "val")?.stringValue?.lowercased() != "false" { return nil }
        let picture = drawing.docxDescendant("blip") ?? drawing.docxDescendant("imagedata")
        let properties = drawing.docxDescendant("docPr")
        let pictureProperties = drawing.docxDescendant("cNvPr")
        let caption = [properties?.attribute(forName: "descr"), properties?.attribute(forName: "title"),
                       pictureProperties?.attribute(forName: "descr"), pictureProperties?.attribute(forName: "title"),
                       drawing.docxDescendant("shape")?.attribute(forName: "alt")]
            .compactMap { $0?.stringValue?.narrationText }.first { !$0.isEmpty } ?? ""
        let reference = picture?.attributes?.first {
            ["embed", "id"].contains($0.localName ?? "") && DOCXNamespace.reference.contains($0.uri ?? "")
        }?.stringValue
        return figures.figure(caption: caption) {
            guard let reference, let part = paths[reference] else { return nil }
            return try? package.data(part)
        }
    }

    private static func metadata(_ document: XMLDocument?, fallbackTitle: String) -> BookMetadata {
        let root = document?.rootElement()
        func value(_ name: String, namespace: String) -> String? {
            let field = root?.docxElements.first { $0.localName == name && $0.uri == namespace }
            guard let text = field?.stringValue?.narrationText, !text.isEmpty else { return nil }
            return text
        }
        let dc = "http://purl.org/dc/elements/1.1/"
        let year = String((value("created", namespace: "http://purl.org/dc/terms/") ?? "").prefix(4))
        return BookMetadata(title: value("title", namespace: dc) ?? fallbackTitle,
                            author: value("creator", namespace: dc) ?? "",
                            genre: value("category", namespace: "http://schemas.openxmlformats.org/package/2006/metadata/core-properties") ?? "Hörbuch",
                            year: year.count == 4 && year.allSatisfy(\.isASCII) && year.allSatisfy(\.isNumber) ? year : "",
                            publisher: value("publisher", namespace: dc) ?? "",
                            summary: value("description", namespace: dc) ?? "",
                            languageCode: value("language", namespace: dc) ?? "")
    }

    private struct ParagraphStyles {
        private struct Style {
            let name: String?
            let base: String?
            let level: Int?
        }

        private let styles: [String: Style]

        init(_ document: XMLDocument?) {
            let items = document?.rootElement()?.docxElements.filter { $0.docxWordName == "style" } ?? []
            styles = Dictionary(items.compactMap { node -> (String, Style)? in
                guard node.docxWordAttribute("type") == "paragraph", let id = node.docxWordAttribute("styleId") else { return nil }
                let style = Style(name: node.docxWordChild("name")?.docxWordAttribute("val"),
                                  base: node.docxWordChild("basedOn")?.docxWordAttribute("val"),
                                  level: Self.outlineLevel(in: node.docxWordChild("pPr")))
                return (id, style)
            }, uniquingKeysWith: { first, _ in first })
        }

        func outlineLevel(of paragraph: XMLElement) -> Int? {
            let properties = paragraph.docxWordChild("pPr")
            if let direct = Self.outlineLevel(in: properties) { return direct < 9 ? direct : nil }
            var current = properties?.docxWordChild("pStyle")?.docxWordAttribute("val")
            var seen: Set<String> = []
            while let id = current, seen.insert(id).inserted {
                let style = styles[id]
                if let level = style?.level ?? Self.builtInHeading(id) ?? Self.builtInHeading(style?.name ?? "") {
                    return level < 9 ? level : nil
                }
                current = style?.base
            }
            return nil
        }

        func isTitle(_ paragraph: XMLElement) -> Bool {
            guard let id = paragraph.docxWordChild("pPr")?.docxWordChild("pStyle")?.docxWordAttribute("val") else { return false }
            return id.lowercased() == "title" || styles[id]?.name?.lowercased() == "title"
        }

        func isCaption(_ paragraph: XMLElement) -> Bool {
            guard let id = paragraph.docxWordChild("pPr")?.docxWordChild("pStyle")?.docxWordAttribute("val") else { return false }
            return ["caption", "beschriftung"].contains(id.lowercased()) || styles[id]?.name?.lowercased() == "caption"
        }

        private static func outlineLevel(in properties: XMLElement?) -> Int? {
            guard let value = properties?.docxWordChild("outlineLvl")?.docxWordAttribute("val"),
                  let level = Int(value), (0...9).contains(level) else { return nil }
            return level
        }

        private static func builtInHeading(_ name: String) -> Int? {
            let name = name.lowercased().filter { !$0.isWhitespace }
            guard name.hasPrefix("heading"), let number = Int(name.dropFirst("heading".count)), (1...9).contains(number) else { return nil }
            return number - 1
        }
    }
}

private struct DOCXPackage {
    private static let invalidPart = StudioError.localized("Ein benötigter DOCX-Bestandteil fehlt, ist beschädigt oder ist zu groß.")
    private let archive: Archive

    init(_ url: URL) throws {
        try Task.checkCancellation()
        guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil) else {
            throw StudioError.localized("Die Datei ist kein lesbares DOCX-Archiv.")
        }
        self.archive = archive
    }

    func xmlIfPresent(_ part: String) throws -> XMLDocument? {
        guard archive[part] != nil else { return nil }
        return try xml(part)
    }

    func xml(_ part: String) throws -> XMLDocument {
        let data = try data(part)
        guard let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace]),
              document.dtd == nil else { throw Self.invalidPart }
        return document
    }

    func data(_ part: String) throws -> Data {
        let limit = 32 * 1_024 * 1_024
        guard let entry = archive[part], entry.type == .file, entry.uncompressedSize <= limit else { throw Self.invalidPart }
        var data = Data()
        let checksum = try archive.extract(entry) { chunk in
            try Task.checkCancellation()
            guard chunk.count <= limit - data.count else { throw Self.invalidPart }
            data.append(chunk)
        }
        guard checksum == entry.checksum else { throw Self.invalidPart }
        return data
    }

    func target(in relationships: XMLDocument?, types: Set<String>, from part: String = "") -> String? {
        targets(in: relationships, types: types, from: part).first?.path
    }

    func targets(in relationships: XMLDocument?, types: Set<String>, from part: String) -> [(id: String?, path: String)] {
        let root = relationships?.rootElement()
        guard let root, root.localName == "Relationships", root.uri == DOCXNamespace.relationships else { return [] }
        return root.docxElements.compactMap { relationship in
            guard relationship.localName == "Relationship", relationship.uri == DOCXNamespace.relationships,
                  let type = relationship.attribute(forName: "Type")?.stringValue, types.contains(type),
                  relationship.attribute(forName: "TargetMode")?.stringValue != "External",
                  let target = relationship.attribute(forName: "Target")?.stringValue else { return nil }
            guard let path = Self.resolve(target, from: part) else { return nil }
            return (relationship.attribute(forName: "Id")?.stringValue, path)
        }
    }

    private static func resolve(_ target: String, from part: String) -> String? {
        guard let path = target.removingPercentEncoding, !path.hasPrefix("//"),
              !path.contains(where: { ":\\?#\0".contains($0) }) else { return nil }
        var components = path.hasPrefix("/") ? [] : part.split(separator: "/").dropLast().map(String.init)
        for segment in path.split(separator: "/") {
            switch segment {
            case ".": break
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default: components.append(String(segment))
            }
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }
}

private enum DOCXNamespace {
    static let transitional = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    static let strict = "http://purl.oclc.org/ooxml/officeDocument/relationships/"
    static let relationships = "http://schemas.openxmlformats.org/package/2006/relationships"
    static let officeDocument: Set = [transitional + "officeDocument", strict + "officeDocument",
                                      "http://purl.oclc.org/ooxml/relationships/officeDocument"]
    static let styles: Set = [transitional + "styles", strict + "styles"]
    static let image: Set = [transitional + "image", strict + "image"]
    static let reference: Set = [String(transitional.dropLast()), String(strict.dropLast())]
    static let coreProperties: Set = [relationships + "/metadata/core-properties"]
    static let word: Set = ["http://schemas.openxmlformats.org/wordprocessingml/2006/main", "http://purl.oclc.org/ooxml/wordprocessingml/main"]
    static let compatibility = "http://schemas.openxmlformats.org/markup-compatibility/2006"
}

private extension XMLElement {
    var docxElements: [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement } }

    func docxDescendant(_ name: String) -> XMLElement? {
        for child in docxElements {
            if child.localName == name { return child }
            if let nested = child.docxDescendant(name) { return nested }
        }
        return nil
    }

    var docxWordName: String? { DOCXNamespace.word.contains(uri ?? "") ? localName : nil }

    func docxWordAttribute(_ name: String) -> String? {
        attributes?.first { $0.localName == name && DOCXNamespace.word.contains($0.uri ?? "") }?.stringValue
    }

    func docxWordChild(_ name: String) -> XMLElement? { docxElements.first { $0.docxWordName == name } }

    var docxContent: [XMLElement] {
        docxElements.flatMap { node -> [XMLElement] in
            switch node.docxWordName {
            case "sdt": return node.docxWordChild("sdtContent")?.docxContent ?? []
            case "customXml", "ins", "moveTo": return node.docxContent
            case "del", "moveFrom": return []
            default:
                guard node.uri == DOCXNamespace.compatibility, node.localName == "AlternateContent" else { return [node] }
                let branches = node.docxElements.filter { $0.uri == DOCXNamespace.compatibility }
                let branch = branches.first { $0.localName == "Fallback" } ?? branches.first { $0.localName == "Choice" }
                return branch?.docxContent ?? []
            }
        }
    }
}
