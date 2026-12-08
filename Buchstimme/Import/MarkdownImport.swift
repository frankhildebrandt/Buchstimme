import Foundation

enum MarkdownImport {
    static func read(_ url: URL, progress: @Sendable (Double) -> Void) throws -> Book {
        try Task.checkCancellation()
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let encoding: String.Encoding = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? .utf16 : .utf8
        guard var source = String(data: data, encoding: encoding) else {
            throw StudioError.localized("Die Markdown-Datei konnte nicht als UTF-8 oder UTF-16 gelesen werden.")
        }
        if source.first == "\u{FEFF}" { source.removeFirst() }
        try Task.checkCancellation()

        let markdown = try AttributedString(markdown: source, options: .init(interpretedSyntax: .full, appliesSourcePositionAttributes: true))
        try Task.checkCancellation()
        progress(0.2)

        let filename = url.deletingPathExtension().lastPathComponent
        var documentTitle: String?
        var chapterTitle = filename
        var chapterHeading: String?
        var chapters: [Chapter] = []
        var paragraphs: [String] = []
        var blockID: Int?
        var headingLevel: Int?
        var blockText = ""
        var blockFigures: [BookFigure] = []
        var chapterFigures: [BookFigure] = []
        let figures = FigureImport()
        let directory = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()

        func finishChapter() {
            let text = paragraphs.joined(separator: "\n\n").narrationText
            if !chapterFigures.isEmpty || text.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                let narration = chapterHeading.map { $0 + "\n\n" + text } ?? text
                var chapter = Chapter(title: chapterTitle, text: narration)
                chapter.figures = chapterFigures.isEmpty ? nil : chapterFigures
                chapters.append(chapter)
            }
            paragraphs.removeAll(keepingCapacity: true)
            chapterFigures.removeAll(keepingCapacity: true)
        }

        func finishBlock() {
            let text = blockText.trimmed
            blockText.removeAll(keepingCapacity: true)
            defer { blockFigures.removeAll(keepingCapacity: true) }
            guard !text.isEmpty else { return }
            if let headingLevel {
                var title = text.narrationText
                for image in blockFigures { title = title.replacingOccurrences(of: image.marker, with: image.caption) }
                title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if title.isEmpty, !blockFigures.isEmpty {
                    paragraphs.append(text)
                    chapterFigures += blockFigures
                    return
                }
                guard title.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return }
                finishChapter()
                chapterTitle = title
                chapterHeading = text
                if headingLevel == 1, documentTitle == nil { documentTitle = title }
            } else {
                paragraphs.append(text)
            }
            chapterFigures += blockFigures
        }

        let runs = markdown.runs
        let runCount = runs.count
        let reportInterval = max(1, runCount / 50)
        for (index, run) in runs.enumerated() {
            try Task.checkCancellation()
            if index > 0, index.isMultiple(of: reportInterval) {
                progress(0.2 + 0.8 * Double(index) / Double(runCount))
            }

            guard let components = run.presentationIntent?.components, let block = components.first,
                  run.inlinePresentationIntent?.contains(.inlineHTML) != true else { continue }
            if blockID != block.identity {
                finishBlock()
                switch block.kind {
                case .header(let level) where components.count == 1:
                    headingLevel = level
                case .paragraph, .header, .tableCell, .codeBlock:
                    headingLevel = nil
                default:
                    continue
                }
                blockID = block.identity
            }
            let value = String(markdown[run.range].characters)
            if let reference = run.imageURL {
                let caption = value.replacingOccurrences(of: "\u{FFFC}", with: "")
                if let image = figures.figure(caption: caption, image: { localImage(reference, in: directory) }) {
                    blockText += "\n\n" + image.marker + "\n\n"
                    blockFigures.append(image)
                }
            } else {
                blockText += value
            }
        }
        finishBlock()
        finishChapter()
        try Task.checkCancellation()
        guard !chapters.isEmpty else {
            throw StudioError.localized("Die Markdown-Datei enthält keinen vorlesbaren Text.")
        }
        progress(1)
        return Book(metadata: BookMetadata(title: documentTitle ?? filename), chapters: chapters,
                    sourceName: url.lastPathComponent, format: .markdown, importNotes: figures.notes)
    }

    private static func localImage(_ reference: URL, in directory: URL) -> Data? {
        let path = reference.path(percentEncoded: false)
        guard reference.scheme == nil, reference.host == nil, !path.isEmpty, !path.hasPrefix("/"),
              !path.contains("\\"), !path.contains("\0") else { return nil }
        let file = directory.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.pathComponents.starts(with: directory.pathComponents),
              let properties = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              properties.isRegularFile == true, let size = properties.fileSize, size <= FigureImport.inputLimit,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: FigureImport.inputLimit + 1)
    }
}
