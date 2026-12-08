import Foundation

/// Accept the next chapter's final script while the current one is being spoken. Each iteration
/// joins both child tasks; failure or cancellation cannot leave a preparation running in the background.
enum ChapterPipeline {
    private enum Result<State: Sendable>: Sendable {
        case prepared([SpeechExcerpt])
        case spoken(State, RenderedChapter?)
    }

    static func run<State: Sendable>(
        _ chapters: [Chapter], startingWith state: State,
        prepare: @escaping VoiceEngine.PrepareChapter,
        speak: @escaping @Sendable (Int, Chapter, [SpeechExcerpt], State) async throws -> (State, RenderedChapter?)
    ) async throws -> [RenderedChapter] {
        try Task.checkCancellation()
        guard let first = chapters.first else { return [] }
        var ready = try await prepare(first)
        var currentState = state
        var rendered: [RenderedChapter] = []
        for (index, chapter) in chapters.enumerated() {
            try Task.checkCancellation()
            let script = ready
            let prior = currentState
            if index + 1 == chapters.count {
                let (_, result) = try await speak(index, chapter, script, prior)
                if let result { rendered.append(result) }
                break
            }
            let following = chapters[index + 1]
            try await withThrowingTaskGroup(of: Result<State>.self) { group in
                group.addTask {
                    try Task.checkCancellation()
                    let (state, result) = try await speak(index, chapter, script, prior)
                    return .spoken(state, result)
                }
                group.addTask {
                    try Task.checkCancellation()
                    return .prepared(try await prepare(following))
                }
                for try await result in group {
                    switch result {
                    case .prepared(let script):
                        ready = script
                    case .spoken(let state, let chapter):
                        currentState = state
                        if let chapter { rendered.append(chapter) }
                    }
                }
            }
        }
        try Task.checkCancellation()
        return rendered
    }
}
