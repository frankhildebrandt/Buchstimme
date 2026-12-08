import XCTest
@testable import Buchstimme

final class NarrationFlowTests: XCTestCase {
    private func project(_ chapters: [Chapter], format: Book.Format = .epub) -> Draft {
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Das Reisebuch", languageCode: "de"),
                                     chapters: chapters, sourceName: "Reise", format: format))
        draft.listening.mode = .adapted
        return draft
    }

    func testOnlyRepeatedHeadingsAreOmittedAndFirstOccurrenceIsAudible() throws {
        let chapter = Chapter(title: "Kapitel 2 – Ankunft", text: """
            Kapitel 2 – Ankunft
            Ankunft
            Kapitel 2
            Der Zug hält.
            Uhrzeiten
            Uhrzeiten
            Wartet!
            Wartet!
            Wir lesen Kapitel 2 noch einmal.
            Uhrzeiten
            """, headings: ["Uhrzeiten"])
        var draft = project([chapter])
        let plan = draft.preparationSections(in: chapter)
        XCTAssertEqual(plan.filter(\.isRepeatedHeading).map(\.text), ["Ankunft", "Kapitel 2", "Uhrzeiten"])
        for section in plan where section.isRepeatedHeading {
            let omit = try XCTUnwrap(TextPreparationEngine.directEdit(for: section, provider: .openAI, options: .init()))
            draft.listening.edits[section.id] = SectionReview(accepted: omit)
        }
        let speech = draft.speech(in: chapter).map(\.text).joined(separator: " ")
        XCTAssertTrue(speech.hasPrefix("Kapitel 2 – Ankunft"))
        XCTAssertEqual(speech.components(separatedBy: "Uhrzeiten").count - 1, 2)
        XCTAssertEqual(speech.components(separatedBy: "Wartet!").count - 1, 2)
        XCTAssertTrue(speech.contains("Wir lesen Kapitel 2 noch einmal."))
    }

    func testBookAndRunningHeadsFollowIncludedChaptersWithoutMovingAcceptedProse() throws {
        let a = Chapter(title: "Anreise", text: "Das Reisebuch\nReisen heute\nWir kommen an.", headings: ["Reisen heute"])
        let b = Chapter(title: "Weiterfahrt", text: "Das Reisebuch\nReisen heute\nIn der Ferne pfeift es.", headings: ["Reisen heute"])
        for format in [Book.Format.pdf, .epub] {
            var draft = project([a, b], format: format)
            let sections = draft.preparationSections(in: b)
            let repeated = sections.filter(\.isRepeatedHeading)
            XCTAssertEqual(repeated.map(\.text), format == .pdf ? ["Das Reisebuch", "Reisen heute"] : ["Das Reisebuch"])
            let prose = try XCTUnwrap(sections.last)
            let accepted = ListeningEdit(text: "In der Ferne pfeift ein Zug.", direction: "Ruhig.", note: "")
            draft.listening.edits[prose.id] = SectionReview(accepted: accepted)
            draft.book.chapters[0].included = false
            let first = draft.preparationSections(in: b)
            XCTAssertFalse(first.contains(where: \.isRepeatedHeading))
            XCTAssertEqual(first.last?.id, prose.id)
            XCTAssertEqual(draft.speech(in: b).last?.text, accepted.text)
        }
    }

    func testPreviouslySpokenChapterNumberLeavesTheNewTitleInItsOriginalCase() throws {
        let chapter = Chapter(title: "Kapitel IV – Am See", text: "Kapitel IV\nKapitel IV: Am See\nDer Regen hört auf.")
        var draft = project([chapter])
        let sections = draft.preparationSections(in: chapter)
        XCTAssertEqual(sections.count, 3)
        let title = sections[1]
        XCTAssertEqual(title.headingReading, "Am See")
        let edit = try XCTUnwrap(TextPreparationEngine.directEdit(for: title, provider: .anthropic,
                                                                  options: .init(directions: .everySection)))
        XCTAssertFalse(edit.direction.isEmpty)
        draft.listening.edits[title.id] = SectionReview(accepted: edit)
        XCTAssertEqual(draft.speech(in: chapter).map(\.text), ["Kapitel IV", "Am See", "Der Regen hört auf."])
    }

    func testImageContentContextAndApprovalsDetermineTheReading() throws {
        let figure = BookFigure(number: 2, caption: "Der See im Winter", jpeg: Data([1, 2]))
        var chapter = Chapter(title: "Am Ufer", text: "Der Weg ist frei. \(figure.marker) Weiter geht es.", figures: [figure])
        var draft = project([chapter])
        let sections = draft.preparationSections(in: chapter)
        XCTAssertEqual(sections.map(\.text), ["Der Weg ist frei.", figure.caption, "Weiter geht es."])
        let visual = sections[1]
        XCTAssertEqual(visual.previousContext, sections[0].text)
        XCTAssertEqual(visual.nextContext, sections[2].text)
        XCTAssertEqual(visual.manuscriptLanguage, "de")
        let edit = try ListeningEdit(text: "Zwei Linien zeigen die Temperatur zwischen 2 und 8 Grad.",
                                     direction: "Pause before the range.", note: "Verlauf beschrieben.").validated(for: visual)
        let review = SectionReview(suggestion: edit, preparedWith: draft.listening.recipe, preparationContext: visual.contextKey)
        draft.listening.edits[visual.id] = review
        XCTAssertEqual(draft.speech(in: chapter)[1], SpeechExcerpt(text: figure.caption))
        draft.listening.edits[visual.id]?.accepted = edit
        XCTAssertEqual(draft.speech(in: chapter)[1], SpeechExcerpt(text: edit.text, direction: edit.direction))
        XCTAssertThrowsError(try edit.validated(for: sections[0]))
        chapter.text = "Neuer Auftakt. \(figure.marker) Weiter geht es."
        let changed = try XCTUnwrap(draft.preparationSections(in: chapter).first { $0.figure != nil })
        XCTAssertEqual(visual.id, changed.id)
        XCTAssertNil(review.suggestion(matching: draft.listening.recipe, for: changed))
        XCTAssertEqual(draft.speech(in: chapter)[1].text, edit.text)
        chapter.figures = [BookFigure(number: 2, caption: figure.caption, jpeg: Data([2, 3]))]
        let replaced = try XCTUnwrap(draft.preparationSections(in: chapter).first { $0.figure != nil })
        XCTAssertNotEqual(visual.id, replaced.id)
        XCTAssertEqual(draft.speech(in: chapter)[1].text, figure.caption)
        draft.listening.mode = .original
        let original = draft.speech(in: chapter).map(\.text).joined(separator: " ")
        XCTAssertTrue(original.contains(figure.caption))
        XCTAssertFalse(original.contains(figure.marker))
    }

    func testUncaptionedFigureCanFallBackToLabelAndRespectsDirectionOnlyMode() throws {
        let figure = BookFigure(number: 1, caption: "", jpeg: Data([1]))
        let chapter = Chapter(title: "Kartenblatt", text: figure.marker, figures: [figure])
        var draft = project([chapter])
        let section = try XCTUnwrap(draft.preparationSections(in: chapter).first)
        let edit = try XCTUnwrap(TextPreparationEngine.directEdit(for: section, provider: .local, options: .init()))
        XCTAssertTrue(edit.changes(section))
        draft.listening.edits[section.id] = SectionReview(accepted: edit)
        XCTAssertEqual(draft.speech(in: chapter), [SpeechExcerpt(text: figure.label)])
        draft.listening.options = PreparationOptions(reviseText: false, directions: .whenHelpful)
        XCTAssertEqual(draft.speech(in: chapter), [SpeechExcerpt(text: chapter.title)])
        draft.listening.mode = .original
        XCTAssertEqual(draft.speech(in: chapter), [SpeechExcerpt(text: chapter.title)])
    }

    @MainActor
    func testEditorPersistsFiguresOnceAndAppliesHeadingProposalWithoutCloud() async throws {
        let directory = try TextImportFixture.makeWorkspace()
        let domain = "de.buchstimme.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: domain)
        }
        let data = Data(repeating: 17, count: 16_384)
        let figure = BookFigure(number: 1, caption: "Ein Boot", jpeg: data)
        let other = BookFigure(number: 2, caption: "Dasselbe Boot", jpeg: data)
        let chapter = Chapter(title: "Ankunft", text: "Ankunft\nAnkunft\n\(figure.marker)\n\(other.marker)", figures: [figure, other])
        var draft = project([chapter])
        draft.listening.provider = .openAI
        let model = EditorModel(projects: directory, defaults: defaults)
        model.draft = draft
        let heading = try XCTUnwrap(draft.preparationSections(in: chapter).first(where: \.isRepeatedHeading))
        model.prepareSections([heading])
        let deadline = ContinuousClock.now + .seconds(10)
        while model.isBusy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.isBusy)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.draft?.listening.edits[heading.id]?.suggestion?.text, "")
        model.acceptPreparation(heading)
        model.closeProject()
        let folder = directory.appendingPathComponent(draft.id.uuidString)
        let assets = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Abbildungen").path)
        XCTAssertEqual(assets, [data.sha256 + ".jpg"])
        let manifest = try Data(contentsOf: folder.appendingPathComponent("Projekt.json"))
        XCTAssertLessThan(manifest.count, data.count)
        model.reopen(RecentDraft(id: draft.id, title: "Reise"))
        let reopened = try XCTUnwrap(model.draft)
        XCTAssertEqual(reopened.book.chapters[0].figures?.last?.jpeg, data)
        XCTAssertEqual(reopened.speech(in: reopened.book.chapters[0]).map(\.text), ["Ankunft", figure.caption, other.caption])
    }
}
