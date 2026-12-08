import Foundation

/// One recipe and one lazily opened backend are shared by all chapters in an operation.
@MainActor
final class BookPreparationRun {
    enum Purpose { case suggestions, automatic, export }
    struct Progress: Sendable {
        let section: PreparationSection
        let index: Int
        let count: Int
        var loading: String?
        var fraction: Double?
    }
    typealias Update = @MainActor @Sendable (Progress) -> Void

    let recipe: PreparationRecipe
    private(set) var listening: ListeningProject
    private(set) var generated = 0
    private(set) var accepted = 0
    private(set) var rejected = 0
    private let engine: TextPreparationEngine
    private let configure: (PreparationRecipe) async throws -> TextPreparationEngine.Backend
    private let checkpoint: (ListeningProject) throws -> Void
    private var backend: TextPreparationEngine.Backend?
    private var unsaved = 0
    private var nextSave = ContinuousClock.now + .seconds(15)

    init(listening: ListeningProject, engine: TextPreparationEngine,
         configure: @escaping (PreparationRecipe) async throws -> TextPreparationEngine.Backend,
         checkpoint: @escaping (ListeningProject) throws -> Void) {
        self.listening = listening
        self.recipe = listening.recipe
        self.engine = engine
        self.configure = configure
        self.checkpoint = checkpoint
    }

    private func needsWork(_ section: PreparationSection, purpose: Purpose) -> Bool {
        guard let record = listening.edits[section.id] else { return true }
        if purpose == .export && record.hasManualChoice(for: section, recipe: recipe) { return false }
        guard let known = record.suggestion(matching: recipe, for: section) else { return true }
        switch purpose {
        case .suggestions: return false
        default: return record.manualChoice != nil || record.accepted != (known.changes(section) ? known : nil)
        }
    }

    func process(_ sections: [PreparationSection], purpose: Purpose, regenerate: Bool = false,
                 skipInvalid: Bool = false, update: @escaping Update) async throws {
        try Task.checkCancellation()
        let targets = regenerate ? sections : sections.filter { needsWork($0, purpose: purpose) }
        do {
            for (index, section) in targets.enumerated() {
                try Task.checkCancellation()
                let step = Progress(section: section, index: index, count: targets.count)
                update(step)
                var record = listening.edits[section.id] ?? SectionReview()
                let edit: ListeningEdit
                if !regenerate, let known = record.suggestion(matching: recipe, for: section) {
                    edit = known
                } else {
                    do {
                        edit = try await generate(section) { title, fraction in
                            var loading = step
                            loading.loading = title
                            loading.fraction = fraction
                            update(loading)
                        }
                    } catch is InvalidPreparation where skipInvalid {
                        rejected += 1
                        continue
                    } catch {
                        try Task.checkCancellation()
                        throw StudioError.message(L10n.text("„%@“, Abschnitt %lld: %@", section.chapterTitle, section.index + 1, error.localizedDescription))
                    }
                    try Task.checkCancellation()
                    if purpose == .suggestions, record.accepted != nil, record.manualChoice == nil,
                       let previous = record.preparedWith, let context = record.preparationContext {
                        record.manualChoice = .init(recipe: previous, context: context)
                    }
                    record.suggestion = edit
                    record.preparedWith = recipe
                    record.preparationContext = section.contextKey
                    generated += 1
                }
                if purpose != .suggestions {
                    let proposed = edit.changes(section) ? edit : nil
                    if record.accepted != proposed { accepted += 1 }
                    record.accepted = proposed
                    record.manualChoice = nil
                }
                listening.edits[section.id] = record
                unsaved += 1
                if unsaved >= 8 || ContinuousClock.now >= nextSave { try save() }
            }
            try Task.checkCancellation()
        } catch {
            try save()
            throw error
        }
        try save()
    }

    private func generate(_ section: PreparationSection, update: @escaping TextPreparationEngine.Update) async throws -> ListeningEdit {
        if let edit = TextPreparationEngine.directEdit(for: section, provider: recipe.provider, options: recipe.options) {
            return edit
        }
        let current: TextPreparationEngine.Backend
        if let backend { current = backend }
        else {
            current = try await configure(recipe)
            backend = current
        }
        return try await engine.prepare(section, using: current, options: recipe.options, update: update)
    }

    private func save() throws {
        guard unsaved > 0 else { return }
        try checkpoint(listening)
        unsaved = 0
        nextSave = .now + .seconds(15)
    }
}
