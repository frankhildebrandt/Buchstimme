import Foundation
@preconcurrency import libxml2
import ZIPFoundation

enum EPUBImport {
    private struct Link {
        let path: String
        let fragment: String?
    }

    private struct TOCEntry {
        let link: Link
        let title: String
    }

    static func read(_ url: URL, progress: @Sendable (Double) -> Void) throws -> Book {
        let (source, packagePath, package) = try openPackage(url)
        let manifest = package.rootElement()?.element("manifest")?.elements("item") ?? []
        let byID = Dictionary(manifest.compactMap { item in item.attribute("id").map { ($0, item) } },
                              uniquingKeysWith: { first, _ in first })
        let spine = package.rootElement()?.element("spine")
        let items = spine?.elements("itemref").filter { $0.attribute("linear") != "no" } ?? []
        let readingOrder = items.compactMap { $0.attribute("idref").flatMap { byID[$0] } }
        let toc = contents(source, manifest: manifest, ncx: spine?.attribute("toc").flatMap { byID[$0] }, in: packagePath)
        let titles = Dictionary(grouping: toc, by: \.link.path)
        var chapters: [Chapter] = []
        var unreadable = 0
        let figures = FigureImport()

        for (index, item) in readingOrder.enumerated() {
            try Task.checkCancellation()
            progress(Double(index + 1) / Double(readingOrder.count))
            guard !item.tokens("properties").contains("nav"), let href = item.attribute("href"),
                  let link = resolve(href, in: packagePath) else { continue }
            guard let data = try? source.data(link.path), let document = try? parseHTML(data),
                  let root = document.rootElement() else {
                unreadable += 1
                continue
            }
            let body = root.element("body") ?? root
            var content = SpokenHTML { caption, reference, vector in
                figures.figure(caption: caption) {
                    if let vector { return Data(vector.xmlString.utf8) }
                    guard let reference, let target = resolve(reference, in: link.path) else { return nil }
                    return try? source.data(target.path)
                }
            }
            content.visit(body)
            try Task.checkCancellation()
            let entries = titles[link.path] ?? []
            let heading = body.elements(named: ["h1", "h2", "h3"]).first?.stringValue?.narrationText
            chapters.append(contentsOf: split(content, using: entries, heading: heading, after: chapters.count))
        }
        guard !chapters.isEmpty else {
            throw StudioError.localized("In diesem EPUB wurde kein vorlesbarer Text gefunden.")
        }
        let meta = package.rootElement()?.element("metadata")
        let extra = meta?.elements("meta") ?? []
        let coverID = extra.first { $0.attribute("name") == "cover" }?.attribute("content")
        let coverItem = manifest.first { $0.tokens("properties").contains("cover-image") } ?? coverID.flatMap { byID[$0] }
        let guideCover = package.rootElement()?.element("guide")?.elements("reference").first {
            $0.tokens("type").contains("cover")
        }?.attribute("href")
        let cover = coverImage(coverItem?.attribute("href") ?? guideCover, in: packagePath, source: source)
        let notes = (unreadable > 0 ? ["\(unreadable) EPUB-Abschnitte konnten nicht gelesen werden."] : []) + figures.notes
        return Book(metadata: metadata(meta, for: url), chapters: chapters, cover: cover,
                    sourceName: url.lastPathComponent, format: .epub, importNotes: notes)
    }

    static func metadata(for url: URL) throws -> BookMetadata {
        let (_, _, package) = try openPackage(url)
        return metadata(package.rootElement()?.element("metadata"), for: url)
    }

    private static func openPackage(_ url: URL) throws -> (EPUBSource, String, XMLDocument) {
        let source = try EPUBSource(url)
        try checkProtection(source)
        let container = try source.xml("META-INF/container.xml")
        let roots = try container.nodes(forXPath: "//*[local-name()='rootfile']").compactMap {
            ($0 as? XMLElement)?.attribute("full-path")
        }
        guard let root = roots.first, let packageLink = resolve(root, in: "") else {
            throw StudioError.localized("Das EPUB enthält kein lesbares Inhaltsverzeichnis des Pakets.")
        }
        return (source, packageLink.path, try source.xml(packageLink.path))
    }

    private static func metadata(_ meta: XMLElement?, for url: URL) -> BookMetadata {
        let date = meta?.text("date") ?? ""
        let year = String(date.prefix(4))
        var metadata = BookMetadata(
            title: meta?.text("title") ?? url.deletingPathExtension().lastPathComponent,
            author: meta?.elements("creator").compactMap { $0.stringValue?.narrationText }.joined(separator: ", ") ?? "",
            year: year.count == 4 && year.allSatisfy(\.isNumber) ? year : "",
            publisher: meta?.text("publisher") ?? "",
            summary: meta?.text("description") ?? "",
            languageCode: meta?.text("language") ?? ""
        )
        let extra = meta?.elements("meta") ?? []
        if let series = extra.first(where: { $0.attribute("property") == "belongs-to-collection" }) {
            metadata.series = series.stringValue?.trimmed ?? ""
            let id = series.attribute("id").map { "#" + $0 }
            metadata.volume = extra.first {
                $0.attribute("property") == "group-position" && $0.attribute("refines") == id
            }?.stringValue?.trimmed ?? ""
        } else {
            metadata.series = extra.first { $0.attribute("name") == "calibre:series" }?.attribute("content") ?? ""
            metadata.volume = extra.first { $0.attribute("name") == "calibre:series_index" }?.attribute("content") ?? ""
        }

        return metadata
    }

    private static func checkProtection(_ source: EPUBSource) throws {
        let message = StudioError.localized("Dieses EPUB enthält geschützte Inhalte. Wähle ein EPUB, dessen Text als Datei lesbar ist.")
        if source.contains("META-INF/sinf.xml") || source.contains("META-INF/rights.xml") { throw message }
        guard source.contains("META-INF/encryption.xml") else { return }
        let encryption = try source.xml("META-INF/encryption.xml")
        let algorithms = try encryption.nodes(forXPath: "//*[local-name()='EncryptionMethod']")
        let fontAlgorithms = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
        if algorithms.contains(where: { node in
            guard let value = (node as? XMLElement)?.attribute("Algorithm") else { return true }
            return !fontAlgorithms.contains(value)
        }) {
            throw message
        }
    }

    private static func contents(_ source: EPUBSource, manifest: [XMLElement], ncx: XMLElement?, in package: String) -> [TOCEntry] {
        if let item = manifest.first(where: { $0.tokens("properties").contains("nav") }),
           let href = item.attribute("href"), let link = resolve(href, in: package),
           let data = try? source.data(link.path), let doc = try? parseHTML(data) {
            let nav = doc.rootElement()?.elements(named: ["nav"]).first {
                $0.tokens("type").contains("toc") || $0.tokens("role").contains("doc-toc")
            }
            let entries = nav?.elements(named: ["a"]).compactMap { item -> TOCEntry? in
                guard let href = item.attribute("href"), let target = resolve(href, in: link.path),
                      let title = item.stringValue?.narrationText, !title.isEmpty else { return nil }
                return TOCEntry(link: target, title: title)
            } ?? []
            if !entries.isEmpty { return entries }
        }

        let item = ncx ?? manifest.first { $0.attribute("media-type") == "application/x-dtbncx+xml" }
        guard let href = item?.attribute("href"), let link = resolve(href, in: package),
              let doc = try? source.xml(link.path) else { return [] }
        return doc.rootElement()?.elements(named: ["navPoint"]).compactMap { item in
            guard let href = item.element("content")?.attribute("src"), let target = resolve(href, in: link.path),
                  let title = item.element("navLabel")?.text("text") else { return nil }
            return TOCEntry(link: target, title: title)
        } ?? []
    }

    private static func split(_ content: SpokenHTML, using entries: [TOCEntry], heading: String?, after count: Int) -> [Chapter] {
        let text = content.text as NSString
        var figures = content.figures[...]
        var headings = content.headings[...]
        func chapter(_ title: String, from start: Int, to end: Int) -> Chapter? {
            let body = text.substring(with: NSRange(location: start, length: end - start)).narrationText
            let images = figures.prefix { $0.offset < end }.map(\.value)
            let labels = headings.prefix { $0.offset < end }.map(\.value)
            figures = figures.dropFirst(images.count)
            headings = headings.dropFirst(labels.count)
            guard !body.isEmpty else { return nil }
            var chapter = Chapter(title: title, text: body)
            chapter.figures = images.isEmpty ? nil : images
            chapter.headings = labels.isEmpty ? nil : labels
            return chapter
        }
        var seen: Set<Int> = []
        let starts = entries.compactMap { entry -> (offset: Int, title: String)? in
            let offset = entry.link.fragment.flatMap { content.anchors[$0] } ?? (entry.link.fragment == nil ? 0 : nil)
            guard let offset, offset < text.length, seen.insert(offset).inserted else { return nil }
            return (offset, entry.title)
        }.sorted { $0.offset < $1.offset }
        guard !starts.isEmpty else {
            let title = entries.first?.title ?? heading ?? "Abschnitt \(count + 1)"
            return chapter(title, from: 0, to: text.length).map { [$0] } ?? []
        }
        return starts.enumerated().compactMap { index, marker in
            let start = index == 0 ? 0 : marker.offset
            let end = index + 1 < starts.count ? starts[index + 1].offset : text.length
            return chapter(marker.title, from: start, to: end)
        }
    }

    private static func coverImage(_ href: String?, in package: String, source: EPUBSource) -> Data? {
        guard let href, let link = resolve(href, in: package), let data = try? source.data(link.path) else { return nil }
        if let jpeg = CoverImage.jpeg(from: data) { return jpeg }
        guard let doc = try? parseHTML(data),
              let images = doc.rootElement()?.elements(named: ["img", "image"]) else { return nil }
        return images.lazy.compactMap { item -> Data? in
            guard let href = item.attribute("src") ?? item.attribute("href"), let resource = resolve(href, in: link.path),
                  let bytes = try? source.data(resource.path) else { return nil }
            return CoverImage.jpeg(from: bytes)
        }.first
    }

    private static func parseHTML(_ data: Data) throws -> XMLDocument {
        // Foundation's XML reader drops whitespace-only nodes between inline elements.
        let options = Int32(XML_PARSE_NONET.rawValue | XML_PARSE_NOERROR.rawValue | XML_PARSE_NOWARNING.rawValue)
        let parsed = data.withUnsafeBytes { buffer in
            xmlReadMemory(buffer.bindMemory(to: CChar.self).baseAddress, Int32(buffer.count), nil, nil, options)
        }
        if let parsed {
            defer { xmlFreeDoc(parsed) }
            if let root = xmlDocGetRootElement(parsed) { return XMLDocument(rootElement: htmlElement(root, in: parsed)) }
        }
        let fallback: XMLNode.Options = [.nodeLoadExternalEntitiesNever]
        if let document = try? XMLDocument(data: data, options: fallback) { return document }
        return try XMLDocument(data: data, options: fallback.union(.documentTidyHTML))
    }

    private static func htmlElement(_ node: xmlNodePtr, in document: xmlDocPtr) -> XMLElement {
        let element = XMLElement(name: String(cString: node.pointee.name))
        var attributes: [String: String] = [:]
        var attribute = node.pointee.properties
        while let item = attribute {
            let localName = String(cString: item.pointee.name)
            let prefix = item.pointee.ns?.pointee.prefix.map { String(cString: $0) }
            let name = prefix.map { $0 + ":" + localName } ?? localName
            if let value = xmlNodeListGetString(document, item.pointee.children, 1) {
                attributes[name] = String(cString: value)
                xmlFree(value)
            } else {
                attributes[name] = ""
            }
            attribute = item.pointee.next
        }
        element.setAttributesWith(attributes)

        var child = node.pointee.children
        while let item = child {
            switch item.pointee.type {
            case XML_ELEMENT_NODE:
                element.addChild(htmlElement(item, in: document))
            case XML_TEXT_NODE, XML_CDATA_SECTION_NODE, XML_ENTITY_REF_NODE:
                if let value = xmlNodeGetContent(item) {
                    let text = XMLNode(kind: .text)
                    text.stringValue = String(cString: value)
                    xmlFree(value)
                    element.addChild(text)
                }
            default: break
            }
            child = item.pointee.next
        }
        return element
    }

    private static func resolve(_ href: String, in source: String) -> Link? {
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let encoded = parts.first?.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        guard let decoded = encoded.removingPercentEncoding, !decoded.hasPrefix("/"),
              !decoded.contains(":"), !decoded.contains("\\"), !decoded.contains("\0") else { return nil }
        let fragment = parts.count > 1 && !parts[1].isEmpty ? parts[1].removingPercentEncoding : nil
        if decoded.isEmpty { return source.isEmpty ? nil : Link(path: source, fragment: fragment) }
        var components = Array(source.split(separator: "/").dropLast())
        for component in decoded.split(separator: "/") {
            switch component {
            case ".": continue
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default: components.append(component)
            }
        }
        guard !components.isEmpty else { return nil }
        return Link(path: components.joined(separator: "/"), fragment: fragment)
    }
}

private enum EPUBSource {
    case archive(Archive)
    case directory(URL)

    init(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey])
        if values.isDirectory == true {
            self = .directory(url.resolvingSymlinksInPath())
        } else {
            self = .archive(try Archive(url: url, accessMode: .read))
        }
    }

    func contains(_ path: String) -> Bool {
        switch self {
        case .archive(let archive): archive[path]?.type == .file
        case .directory(let root): Self.file(path, inside: root).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }

    func data(_ path: String) throws -> Data {
        let limit = 32 * 1_024 * 1_024
        let error = StudioError.localized("Eine benötigte EPUB-Ressource fehlt oder ist zu groß.")
        switch self {
        case .archive(let archive):
            guard let entry = archive[path], entry.type == .file, entry.uncompressedSize <= limit else { throw error }
            var bytes = Data()
            let checksum = try archive.extract(entry) { chunk in
                guard chunk.count <= limit - bytes.count else { throw error }
                bytes.append(chunk)
            }
            guard checksum == entry.checksum else { throw StudioError.localized("Das EPUB-Archiv enthält beschädigte Daten.") }
            return bytes
        case .directory(let root):
            guard let file = Self.file(path, inside: root),
                  let size = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]).fileSize,
                  size <= limit, try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw error }
            return try Data(contentsOf: file, options: .mappedIfSafe)
        }
    }

    func xml(_ path: String) throws -> XMLDocument {
        try XMLDocument(data: data(path), options: [.nodeLoadExternalEntitiesNever])
    }

    private static func file(_ path: String, inside root: URL) -> URL? {
        let file = root.appendingPathComponent(path).resolvingSymlinksInPath()
        return file.path.hasPrefix(root.path + "/") ? file : nil
    }
}

private struct SpokenHTML {
    private static let ignored: Set<String> = ["script", "style", "nav", "canvas", "rt", "rp", "head"]
    private static let headingTags: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
    private static let blocks: Set<String> = [
        "article", "aside", "blockquote", "caption", "dd", "div", "dt", "figcaption", "h1", "h2", "h3",
        "h4", "h5", "h6", "hr", "li", "p", "pre", "section", "table", "tr"
    ]

    var text = ""
    var anchors: [String: Int] = [:]
    var figures: [(offset: Int, value: BookFigure)] = []
    var headings: [(offset: Int, value: String)] = []
    private var length = 0
    private let figure: (String, String?, XMLElement?) -> BookFigure?

    init(figure: @escaping (String, String?, XMLElement?) -> BookFigure?) { self.figure = figure }

    mutating func visit(_ node: XMLNode, caption: String? = nil) {
        if node.kind == .text {
            let value = (node.stringValue ?? "").replacingOccurrences(of: "[\\t\\r\\n]+", with: " ", options: .regularExpression)
            append(value)
            return
        }
        guard let element = node as? XMLElement, let name = element.localName?.lowercased(),
              !Self.ignored.contains(name), element.attribute("aria-hidden") != "true",
              element.attribute("hidden") == nil, !element.tokens("type").contains("noteref"),
              !element.tokens("role").contains("doc-noteref") else { return }
        if Self.blocks.contains(name) || name == "br" { append(name == "br" ? "\n" : "\n\n") }
        if let id = element.attribute("id") ?? (name == "a" ? element.attribute("name") : nil) {
            anchors[id] = anchors[id] ?? length
        }
        if name == "img" || name == "svg" {
            guard !element.tokens("role").contains(where: { ["presentation", "none"].contains($0) }) else { return }
            let alt = element.attribute("alt") ?? element.attribute("aria-label") ?? element.text("desc")
                ?? element.text("title") ?? element.attribute("title")
            guard alt?.trimmed.isEmpty != true || caption != nil else { return }
            let reference = name == "img" ? element.attribute("src")
                : element.elements(named: ["image"]).first?.attribute("href")
            let descriptions = [alt, caption].compactMap { $0?.narrationText }.filter { !$0.isEmpty }
            let description = descriptions.first == descriptions.last ? descriptions.first ?? "" : descriptions.joined(separator: "\n")
            let vector = name == "svg" && reference == nil ? element : nil
            if let image = figure(description, reference, vector) {
                append("\n\n")
                figures.append((length, image))
                append(image.marker + "\n\n")
            }
            return
        }
        let start = length
        let textStart = text.endIndex
        if name == "figure", let label = element.element("figcaption"),
           let value = label.stringValue?.narrationText, !value.isEmpty,
           element.elements(named: ["img", "svg"]).count == 1 {
            let previous = figures.count
            for child in element.children ?? [] where child !== label { visit(child, caption: value) }
            if figures.count == previous { visit(label) }
        } else {
            for child in element.children ?? [] { visit(child, caption: caption) }
        }
        if Self.headingTags.contains(name) {
            let title = String(text[textStart...]).narrationText
            if !title.isEmpty { headings.append((start, title)) }
        }
        if Self.blocks.contains(name) { append("\n\n") }
        if name == "td" || name == "th" { append(" ") }
    }

    private mutating func append(_ value: String) {
        text += value
        length += value.utf16.count
    }
}

private extension XMLElement {
    func attribute(_ name: String) -> String? {
        attribute(forName: name)?.stringValue ?? attributes?.first { $0.localName == name }?.stringValue
    }

    func element(_ name: String) -> XMLElement? { elements(name).first }

    func elements(_ name: String) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
    }

    func elements(named names: Set<String>) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.flatMap { child in
            (names.contains(child.localName ?? "") ? [child] : []) + child.elements(named: names)
        }
    }

    func tokens(_ name: String) -> [String] {
        attribute(name)?.split(whereSeparator: \.isWhitespace).map(String.init) ?? []
    }

    func text(_ name: String) -> String? {
        guard let text = element(name)?.stringValue?.narrationText, !text.isEmpty else { return nil }
        return text
    }
}
