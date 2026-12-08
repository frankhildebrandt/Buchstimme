import Foundation

/// Keep structural boundaries stable when a chapter is moved or excluded.
enum NarrationPassages {
    static func sections(in chapter: Chapter, bookTitle: String, language: VoiceLanguage,
                         continuingTitle: Bool, runningHeadings: Set<String>, previouslyHeard: Set<String>) -> [PreparationSection] {
        let figures = Dictionary((chapter.figures ?? []).map { ($0.marker, $0) }, uniquingKeysWith: { first, _ in first })
        let titles = ([chapter.title, bookTitle] + (chapter.headings ?? [])).map(headingKey)
        var known = Set(titles.filter { !$0.isEmpty })
        for title in titles { known.formUnion(headingComponents(title)) }
        let chapterKeys = headingComponents(headingKey(chapter.title))
        let recurring = chapterKeys.union(runningHeadings).union([headingKey(bookTitle)])
        var heard = previouslyHeard
        if continuingTitle { heard.formUnion(chapterKeys) }
        var lastHeading: Set<String> = []
        var sections: [PreparationSection] = []
        var prose: [String] = []

        func flushText() {
            for text in Segmentation.parts(prose.joined(separator: "\n"), language: language) {
                sections.append(PreparationSection(chapter: chapter, index: sections.count, text: text))
            }
            prose.removeAll(keepingCapacity: true)
        }

        for line in chapter.linesSeparatingFigures {
            let trimmed = line.trimmed
            if let figure = figures[trimmed] {
                flushText()
                lastHeading = []
                let caption = figure.caption.trimmed
                sections.append(PreparationSection(chapter: chapter, index: sections.count,
                                                   text: caption.isEmpty ? figure.label : caption, figure: figure))
                continue
            }

            if !trimmed.isEmpty, trimmed.count <= 180 {
                let key = headingKey(trimmed)
                let components = headingComponents(key)
                let compound = compoundHeading(trimmed)
                // A numbered line by itself can also be a list item. Imported headings,
                // chapter titles and explicit chapter labels provide structural evidence.
                if !components.isEmpty, known.contains(key) || explicitChapter(key) || compound.map({ known.contains(headingKey($0.1)) }) == true {
                    flushText()
                    let alreadySpoken = heard.union(lastHeading)
                    var reading: String?
                    if components.isSubset(of: alreadySpoken) {
                        reading = ""
                    } else if let (label, title) = compound {
                        if alreadySpoken.contains(headingKey(label)) { reading = title }
                        else if alreadySpoken.contains(headingKey(title)) { reading = label }
                    }
                    sections.append(PreparationSection(chapter: chapter, index: sections.count,
                                                       text: trimmed, headingReading: reading))
                    lastHeading = components
                    heard.formUnion(components.intersection(recurring))
                    if let (label, _) = compound { heard.insert(headingKey(label)) }
                    if explicitChapter(key) { heard.formUnion(components) }
                    continue
                } else { lastHeading = [] }
            } else if !trimmed.isEmpty { lastHeading = [] }
            prose.append(line)
        }
        flushText()
        addContext(to: &sections)
        return sections
    }

    static func addContext(to sections: inout [PreparationSection]) {
        var before = ""
        for index in sections.indices {
            sections[index].previousContext = before
            if !sections[index].isRepeatedHeading { before = String((sections[index].headingReading ?? sections[index].text).suffix(180)) }
        }
        var after = ""
        for index in sections.indices.reversed() {
            sections[index].nextContext = after
            if !sections[index].isRepeatedHeading { after = String((sections[index].headingReading ?? sections[index].text).prefix(180)) }
        }
    }

    static func headingKey(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func explicitChapter(_ key: String) -> Bool {
        key.wholeMatch(of: /(?:kapitel|chapter|chapitre|capitolo|capítulo|teil|part)\s+(?:\d+|[ivxlcdm]+)[.:]?/) != nil
    }

    private static func headingComponents(_ key: String) -> Set<String> {
        guard !key.isEmpty else { return [] }
        if let (label, title) = compoundHeading(key) { return [headingKey(label), headingKey(title)] }
        if explicitChapter(key) { return [key.trimmingCharacters(in: CharacterSet(charactersIn: ".:"))] }
        return [key]
    }

    private static func compoundHeading(_ text: String) -> (String, String)? {
        guard let match = text.wholeMatch(of: /((?i:kapitel|chapter|chapitre|capitolo|capítulo|teil|part)\s+(?:\d+|(?i:[ivxlcdm]+)))\s*(?:[:.\-–—]\s*|\s+)(.+)/)
        else { return nil }
        return (String(match.1), String(match.2).trimmed)
    }
}
