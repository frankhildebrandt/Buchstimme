import Foundation

struct SpeechProgress: Sendable {
    var chapter: String
    var chapterID: UUID?
    var chapterNumber = 1
    var chapterCount = 1
    /// Counts are per chapter when future chapters are still being prepared.
    var countsCurrentChapter = false
    var finished: Int
    var total: Int
    /// Work units for the ETA. Pipelined runs weight each chapter by its source text size.
    var pendingDone = 0
    var pendingTotal = 0
    /// Spoken audio and the time the model needed for it during this run.
    var audioSeconds = 0.0
    var synthesisSeconds = 0.0

    var fractionCompleted: Double {
        if countsCurrentChapter && pendingTotal > 0 { return Double(pendingDone) / Double(pendingTotal) }
        return total > 0 ? Double(finished) / Double(total) : 0
    }

    var realtimeFactor: Double? {
        synthesisSeconds > 5 && audioSeconds > 0 ? audioSeconds / synthesisSeconds : nil
    }
}

struct RenderSummary: Sendable {
    let url: URL
    let duration: TimeInterval
    let chapters: Int
}

enum NarrationProgress: Sendable {
    case loading(VoiceModel, Double?)
    case preparing(String, Double?)
    case speaking(SpeechProgress)
    case exporting
}
