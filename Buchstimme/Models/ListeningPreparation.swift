import Foundation

enum ListeningMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, adapted
    var id: Self { self }

    var label: String { label(in: .current) }

    func label(in language: AppLanguage) -> String {
        switch self {
        case .original: language.text("Originalgetreu")
        case .adapted: language.text("Fürs Hören aufbereiten")
        }
    }
}

enum PreparationProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case local, openAI, anthropic
    var id: Self { self }

    var label: String { label(in: .current) }

    func label(in language: AppLanguage) -> String {
        switch self {
        case .local: language.text("MLX auf diesem Mac")
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        }
    }

    var defaultModel: String {
        switch self {
        case .local: "mlx-community/Qwen3-4B-Instruct-2507-4bit"
        case .openAI: "gpt-5.4-mini"
        case .anthropic: "claude-haiku-5-5"
        }
    }

    var modelPreference: String { "textaufbereitung.modell.\(rawValue)" }

    var configuredModel: String {
        guard self != .local else { return defaultModel }
        let value = UserDefaults.standard.string(forKey: modelPreference)?.trimmed ?? ""
        return value.isEmpty ? defaultModel : value
    }
}

enum DirectionPolicy: String, CaseIterable, Identifiable, Codable, Sendable {
    case off, whenHelpful, everySection
    var id: Self { self }

    var label: String { label(in: .current) }

    func label(in language: AppLanguage) -> String {
        switch self {
        case .off: language.text("Aus")
        case .whenHelpful: language.text("Bei Bedarf")
        case .everySection: language.text("Für jeden Abschnitt")
        }
    }
}

struct PreparationOptions: Codable, Equatable, Sendable {
    var reviseText = true
    var directions = DirectionPolicy.whenHelpful

    var isEnabled: Bool { reviseText || directions != .off }
}

struct PreparationRecipe: Codable, Equatable, Sendable {
    let provider: PreparationProvider
    let model: String
    let options: PreparationOptions
}

struct ListeningProject: Codable, Sendable {
    var mode = ListeningMode.original
    var provider = PreparationProvider.local
    var edits: [String: SectionReview] = [:]
    var unassigned: [UnassignedReview]?
    private var storedOptions: PreparationOptions?

    var options: PreparationOptions {
        get { storedOptions ?? PreparationOptions() }
        set { storedOptions = newValue }
    }

    var recipe: PreparationRecipe {
        PreparationRecipe(provider: provider, model: provider.configuredModel, options: options)
    }
}

struct UnassignedReview: Identifiable, Codable, Sendable {
    var id = UUID()
    let chapterID: UUID
    let textHash: String
    let previousIndex: Int
    let review: SectionReview
    var mayRestoreWhenUnique: Bool
}

private struct StoredSection {
    let id: String
    let index: Int
    let hash: String
    let review: SectionReview

    init?(_ id: String, review: SectionReview) {
        let fields = id.split(separator: "/")
        guard fields.count == 3, let index = Int(fields[1]) else { return nil }
        self.id = id
        self.index = index
        hash = String(fields[2])
        self.review = review
    }

    func unassigned(in chapter: UUID, mayRestore: Bool) -> UnassignedReview {
        UnassignedReview(chapterID: chapter, textHash: hash, previousIndex: index, review: review, mayRestoreWhenUnique: mayRestore)
    }
}

struct SectionReview: Codable, Sendable {
    struct ManualChoice: Codable, Sendable {
        let recipe: PreparationRecipe
        let context: String
    }
    var suggestion: ListeningEdit?
    var accepted: ListeningEdit?
    var preparedWith: PreparationRecipe?
    var preparationContext: String?
    var manualChoice: ManualChoice?

    func hasManualChoice(for section: PreparationSection, recipe: PreparationRecipe) -> Bool {
        manualChoice?.recipe == recipe && manualChoice?.context == section.contextKey
    }

    func keepsOriginal(for section: PreparationSection, recipe: PreparationRecipe) -> Bool {
        accepted == nil && hasManualChoice(for: section, recipe: recipe)
    }

    func suggestion(matching recipe: PreparationRecipe, for section: PreparationSection) -> ListeningEdit? {
        preparedWith == recipe && preparationContext == section.contextKey ? suggestion : nil
    }
}

struct InvalidPreparation: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ListeningEdit: Codable, Equatable, Sendable {
    let text: String
    let direction: String
    let note: String

    func localizedNote(in language: AppLanguage) -> String {
        let fallback = "Kein verwertbarer Modellvorschlag. "
        if note.hasPrefix(fallback) {
            let caption = String(note.dropFirst(fallback.count))
            return language.text("Kein verwertbarer Modellvorschlag. %@", Self.localizedBuiltInNote(caption, in: language))
        }
        return Self.localizedBuiltInNote(note, in: language)
    }

    private static func localizedBuiltInNote(_ note: String, in language: AppLanguage) -> String {
        switch note {
        case "Regiehinweis ergänzt.", "Seitenverweise entfernt.",
             "Wiederholte Überschrift ausgelassen.", "Wiederholten Teil der Kapitelüberschrift ausgelassen.",
             "Bildunterschrift verwendet.", "Abbildungsbezeichnung verwendet.", "Keine Bildunterschrift vorhanden.":
            language.text(note)
        default:
            note
        }
    }

    func changes(_ section: PreparationSection) -> Bool {
        text != section.originalText || !direction.isEmpty
    }

    func forReading(_ options: PreparationOptions, section: PreparationSection) -> Self {
        let words = options.reviseText ? text : section.originalText
        let cue = options.directions == .off || words.isEmpty ? "" : direction
        let description = options.reviseText && cue == direction ? note
            : (words == section.text && !cue.isEmpty ? "Regiehinweis ergänzt." : "")
        return Self(text: words, direction: cue, note: description)
    }

    func validated(for section: PreparationSection, options: PreparationOptions = .init()) throws -> Self {
        let proposed = text.narrationText
        let words = options.reviseText && section.figure == nil && section.isContents
            ? proposed.replacing(PreparationSection.pageReference, with: ".") : proposed
        let description = words != proposed && note.trimmed.isEmpty ? "Seitenverweise entfernt." : note.narrationText
        let cleaned = Self(text: words, direction: direction.narrationText, note: description)
        let prepared = cleaned.forReading(options, section: section)
        let visualDescription = options.reviseText && section.figure?.jpeg != nil
        let maxLength = visualDescription ? max(650, section.text.count) : max(section.text.count * 2, 120)
        guard prepared.text.count <= maxLength,
              prepared.direction.count <= 250, prepared.note.count <= 300,
              !prepared.text.contains("\0"), !prepared.direction.contains("\0"),
              !prepared.text.isEmpty || section.allowsOmission,
              visualDescription || section.allowsOmission || prepared.text.count >= section.text.count / 2 else {
            throw InvalidPreparation(message: L10n.text("Der Vorschlag weicht zu stark vom Abschnitt ab."))
        }
        if !visualDescription && !section.isContents && !prepared.text.isEmpty &&
            Self.quantities(in: section.text) != Self.quantities(in: prepared.text) {
            throw InvalidPreparation(message: L10n.text("Der Vorschlag ändert Zahlen im Abschnitt."))
        }
        if options.directions == .everySection && !prepared.text.isEmpty && prepared.direction.isEmpty {
            throw InvalidPreparation(message: L10n.text("Das Textmodell hat keinen Regiehinweis für den Abschnitt geliefert."))
        }
        return prepared
    }

    private static func quantities(in text: String) -> [String] {
        text.matches(of: /[+\-−]?\p{Nd}+(?:[.,:\/–-]\p{Nd}+)*(?:\h?%)?/)
            .map { String($0.output).replacingOccurrences(of: " ", with: "") }
    }
}

struct PreparationSection: Identifiable, Sendable {
    fileprivate static var pageReference: Regex<Substring> {
        /\h*(?:\.\h*){3,}\p{Nd}+(?:\.(?=\s|$))?(?=\s|$)/
    }

    let id: String
    let chapterID: UUID
    let chapterTitle: String
    let textHash: String
    let index: Int
    let text: String
    let figure: BookFigure?
    /// Empty for a full repetition, or the still-unheard part of a compound chapter heading.
    let headingReading: String?
    var isRepeatedHeading: Bool { headingReading == "" }
    var manuscriptLanguage = ""
    var previousContext = ""
    var nextContext = ""

    var originalText: String { figure?.caption ?? text }

    var contextKey: String {
        Data(["hörfassung-2", chapterTitle, manuscriptLanguage, previousContext, nextContext].joined(separator: "\u{0}").utf8).sha256
    }

    init(chapter: Chapter, index: Int, text: String, figure: BookFigure? = nil, headingReading: String? = nil) {
        self.chapterID = chapter.id
        self.chapterTitle = chapter.title
        self.index = index
        self.text = text
        self.figure = figure
        self.headingReading = headingReading
        if let figure {
            textHash = Data(("abbildung\u{0}" + (figure.imageDigest ?? "") + "\u{0}" + text).utf8).sha256
        } else if let headingReading {
            textHash = Data(["wiederholung", headingReading, text].joined(separator: "\u{0}").utf8).sha256
        } else {
            textHash = Data(text.utf8).sha256
        }
        self.id = "\(chapter.id.uuidString)/\(index)/\(textHash)"
    }

    var isContents: Bool {
        guard figure == nil else { return false }
        let headings = ["inhalt", "inhaltsverzeichnis", "table of contents", "contents",
                        "sommaire", "table des matières", "indice", "índice", "目次", "目录", "목차", "оглавление"]
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        if [chapterTitle, firstLine].contains(where: {
            headings.contains($0.trimmed.lowercased().trimmingCharacters(in: .punctuationCharacters))
        }) {
            return true
        }
        // Plain PDF text can preserve the dot leaders but lose the table's heading and line breaks.
        return text.matches(of: Self.pageReference).count >= 2
    }

    var allowsOmission: Bool {
        isRepeatedHeading || isContents || (figure == nil && text.wholeMatch(of: /(?i:seite|page)\s+\p{Nd}+\.?/) != nil)
    }
}

extension ListeningProject {
    fileprivate func hasReviews(in chapter: UUID) -> Bool {
        let prefix = chapter.uuidString + "/"
        return edits.keys.contains { $0.hasPrefix(prefix) } || unassigned?.contains { $0.chapterID == chapter } == true
    }

    /// Section numbers identify records in existing project files. Reassign them from a snapshot
    /// so moving one record can never overwrite another record that still needs to move.
    @discardableResult
    fileprivate mutating func reconcile(_ previous: [PreparationSection], with current: [PreparationSection], in chapter: UUID) -> Bool {
        let oldGroups = Dictionary(grouping: previous, by: \.textHash)
        let newGroups = Dictionary(grouping: current, by: \.textHash)
        let anchors = Set(oldGroups.keys.filter { oldGroups[$0]?.count == 1 && newGroups[$0]?.count == 1 })
        let oldContexts = Self.groupsByContext(previous, anchors: anchors)
        let newContexts = Self.groupsByContext(current, anchors: anchors)
        var destinations: [String: String] = [:]
        for (context, former) in oldContexts {
            guard let matches = newContexts[context], former.count == matches.count else { continue }
            for (old, new) in zip(former, matches) { destinations[old.id] = new.id }
        }
        let oldIDs = Set(previous.map(\.id))
        let prefix = chapter.uuidString + "/"
        let records = edits.filter { $0.key.hasPrefix(prefix) }
        var pending = unassigned ?? []

        for id in records.keys { edits.removeValue(forKey: id) }
        for (id, record) in records {
            if let destination = destinations[id] {
                edits[destination] = record
                continue
            }
            guard let stored = StoredSection(id, review: record) else { edits[id] = record; continue }
            let canRestore = oldIDs.contains(id) && oldGroups[stored.hash]?.count == 1 && newGroups[stored.hash] == nil
            pending.append(stored.unassigned(in: chapter, mayRestore: canRestore))
        }

        // Typing can temporarily split a section or merge it with a neighbour. Allow its exact
        // wording to return, provided neither the stored nor the new occurrence is ambiguous.
        let pendingCounts = Dictionary(grouping: pending.filter { $0.chapterID == chapter }, by: \.textHash)
        pending = pending.compactMap { item in
            guard item.chapterID == chapter, item.mayRestoreWhenUnique, let matches = newGroups[item.textHash] else { return item }
            if matches.count == 1, pendingCounts[item.textHash]?.count == 1, let target = matches.first, edits[target.id] == nil {
                edits[target.id] = item.review
                return nil
            }
            var ambiguous = item
            ambiguous.mayRestoreWhenUnique = false
            return ambiguous
        }
        unassigned = pending.isEmpty ? nil : pending
        return pending.contains { $0.chapterID == chapter && newGroups[$0.textHash] != nil }
    }

    private struct Context: Hashable {
        let text: String
        var preceding: String?
        var following: String?
    }

    private static func groupsByContext(_ sections: [PreparationSection], anchors: Set<String>) -> [Context: [PreparationSection]] {
        var preceding: String?
        var contexts = sections.map { section in
            let context = Context(text: section.textHash, preceding: preceding)
            if anchors.contains(section.textHash) { preceding = section.textHash }
            return context
        }
        var following: String?
        for i in sections.indices.reversed() {
            let hash = sections[i].textHash
            if anchors.contains(hash) {
                // A unique passage identifies itself, even when reordered.
                contexts[i] = Context(text: hash)
                following = hash
            } else {
                contexts[i].following = following
            }
        }
        return Dictionary(grouping: sections) { contexts[$0.index] }
    }

    func unassignedReviews(for section: PreparationSection) -> [UnassignedReview] {
        (unassigned ?? []).filter { $0.chapterID == section.chapterID && $0.textHash == section.textHash }
            .sorted { $0.previousIndex < $1.previousIndex }
    }

    mutating func assign(_ item: UnassignedReview, to section: PreparationSection) {
        guard item.chapterID == section.chapterID, item.textHash == section.textHash,
              unassigned?.contains(where: { $0.id == item.id }) == true else { return }
        var review = item.review
        if review.accepted != nil || review.manualChoice != nil {
            review.manualChoice = .init(recipe: recipe, context: section.contextKey)
        }
        edits[section.id] = review
        discard(item)
    }

    mutating func discard(_ item: UnassignedReview) {
        unassigned?.removeAll { $0.id == item.id }
        if unassigned?.isEmpty == true { unassigned = nil }
    }
}

struct SpeechExcerpt: Equatable, Sendable {
    let text: String
    var direction = ""

    func cacheInput(for voice: VoiceModel) -> String {
        guard voice.usesSectionDirection, !direction.isEmpty else { return text }
        return "\0\(direction.utf8.count):\(direction)\(text)"
    }
}

extension Draft {
    var listening: ListeningProject {
        get { preparation ?? ListeningProject() }
        set { preparation = newValue }
    }

    func preparationSections(in chapter: Chapter) -> [PreparationSection] {
        let earlier = book.chapters.prefix { $0.id != chapter.id }
        let title = NarrationPassages.headingKey(chapter.title)
        let previous = earlier.last(where: \.included)
        let continuing = previous.map {
            NarrationPassages.headingKey($0.title) == title && $0.text.split(whereSeparator: \.isNewline).contains {
                NarrationPassages.headingKey(String($0)) == title
            }
        } ?? false
        var running = book.format == .pdf ? Set((chapter.headings ?? []).map(NarrationPassages.headingKey)) : []
        let bookTitle = NarrationPassages.headingKey(book.metadata.title)
        if !bookTitle.isEmpty && chapter.text.split(whereSeparator: \.isNewline).contains(where: {
            $0.count <= 180 && NarrationPassages.headingKey(String($0)) == bookTitle
        }) { running.insert(bookTitle) }
        var heard: Set<String> = []
        if !running.isEmpty {
            for prior in earlier where prior.included {
                var candidates = Set((prior.headings ?? []).map(NarrationPassages.headingKey)).intersection(running)
                if running.contains(bookTitle) { candidates.insert(bookTitle) }
                candidates.subtract(heard)
                if !candidates.isEmpty {
                    for line in prior.text.split(whereSeparator: \.isNewline) where line.count <= 180 {
                        let key = NarrationPassages.headingKey(String(line))
                        if candidates.contains(key) { heard.insert(key) }
                    }
                }
                if heard == running { break }
            }
        }
        var sections = NarrationPassages.sections(in: chapter, bookTitle: book.metadata.title, language: voice.language,
                                                 continuingTitle: continuing, runningHeadings: running, previouslyHeard: heard)
        let language = book.metadata.languageCode.trimmed.isEmpty ? voice.language.rawValue : book.metadata.languageCode
        for index in sections.indices { sections[index].manuscriptLanguage = language }
        // Earlier projects could approve a single passage containing both a heading and prose.
        // Keep those author-approved passages intact when a new structural boundary crosses one.
        if chapter.text.contains("\n"), chapter.figures?.isEmpty != false,
           let edits = preparation?.edits, !edits.isEmpty {
            let ids = Set(sections.map(\.id))
            guard edits.contains(where: { $0.key.hasPrefix(chapter.id.uuidString + "/") && !ids.contains($0.key) && $0.value.accepted != nil }) else { return sections }
            var legacy = Segmentation.parts(chapter.text, language: voice.language).enumerated().map {
                PreparationSection(chapter: chapter, index: $0.offset, text: $0.element)
            }
            if legacy.contains(where: { old in
                guard !ids.contains(old.id), edits[old.id]?.accepted != nil else { return false }
                return !sections.indices.contains(old.index) || sections[old.index].text != old.text
            }) {
                for index in legacy.indices { legacy[index].manuscriptLanguage = language }
                NarrationPassages.addContext(to: &legacy)
                return legacy
            }
        }
        return sections
    }

    @discardableResult
    mutating func replaceChapter(at index: Int, with chapter: Chapter) -> Bool {
        let previous = book.chapters[index]
        var needsReview = false
        if previous.text != chapter.text, var listening = preparation, listening.hasReviews(in: chapter.id) {
            needsReview = listening.reconcile(preparationSections(in: previous), with: preparationSections(in: chapter), in: chapter.id)
            preparation = listening
        }
        book.chapters[index] = chapter
        return needsReview
    }

    /// In an already-edited legacy project only the old index and text hash are available.
    /// If one occurrence has shifted, even exact indices of other copies are suspect.
    mutating func recoverUnassignedReviews() {
        guard var listening = preparation, !listening.edits.isEmpty else { return }
        let records = listening.edits.compactMap { StoredSection($0.key, review: $0.value) }
        let byChapter = Dictionary(grouping: records) { $0.id.prefix { $0 != "/" } }
        for chapter in book.chapters {
            guard let stored = byChapter[Substring(chapter.id.uuidString)] else { continue }
            let current = Dictionary(grouping: preparationSections(in: chapter), by: \.textHash)
            for (hash, entries) in Dictionary(grouping: stored, by: \.hash) {
                let matches = current[hash] ?? []
                let ids = Set(matches.map(\.id))
                guard entries.contains(where: { !ids.contains($0.id) }) else { continue }
                for entry in entries { listening.edits.removeValue(forKey: entry.id) }
                if entries.count == 1, matches.count == 1,
                   listening.unassignedReviews(for: matches[0]).isEmpty {
                    listening.edits[matches[0].id] = entries[0].review
                } else {
                    var pending = listening.unassigned ?? []
                    pending.append(contentsOf: entries.map { $0.unassigned(in: chapter.id, mayRestore: false) })
                    listening.unassigned = pending
                }
            }
            // Older projects record the approval and its recipe, but lack a context stamp.
            // Only migrate approvals that still have an identifiable location after reconciliation.
            for section in current.values.joined() {
                guard let record = listening.edits[section.id], record.accepted != nil,
                      record.manualChoice == nil, record.preparationContext == nil, let recipe = record.preparedWith else { continue }
                listening.edits[section.id]?.manualChoice = .init(recipe: recipe, context: section.contextKey)
            }
        }
        preparation = listening
    }

    func preparationSectionsForBook() throws -> [PreparationSection] {
        try book.chapters.filter(\.included).flatMap { chapter in
            try Task.checkCancellation()
            return preparationSections(in: chapter)
        }
    }

    func speech(in chapter: Chapter, sections: [PreparationSection]? = nil) -> [SpeechExcerpt] {
        let spokenTitle = SpeechExcerpt(text: chapter.title.trimmed.isEmpty ? "Kapitel" : chapter.title.trimmed)
        guard let preparation, preparation.mode == .adapted else {
            let text = chapter.originalSpeechText(chapter.text)
            if text.trimmed.isEmpty, chapter.figures?.isEmpty == false, !chapter.text.trimmed.isEmpty { return [spokenTitle] }
            return Segmentation.parts(text, language: voice.language).map { SpeechExcerpt(text: $0) }
        }

        let source = sections ?? preparationSections(in: chapter)
        let script = source.flatMap { section -> [SpeechExcerpt] in
            guard let accepted = preparation.edits[section.id]?.accepted else {
                guard let figure = section.figure else { return [SpeechExcerpt(text: section.text)] }
                return Segmentation.parts(figure.caption, language: voice.language).map { SpeechExcerpt(text: $0) }
            }
            let edit = accepted.forReading(preparation.options, section: section)
            if section.figure == nil && edit.text == section.text { return [SpeechExcerpt(text: section.text, direction: edit.direction)] }
            return Segmentation.parts(edit.text, language: voice.language).map {
                SpeechExcerpt(text: $0, direction: edit.direction)
            }
        }
        if script.isEmpty && source.contains(where: { !$0.isRepeatedHeading }) {
            // Keep a chapter made of navigation entries or uncaptioned figures accessible.
            return [spokenTitle]
        }
        return script
    }
}
