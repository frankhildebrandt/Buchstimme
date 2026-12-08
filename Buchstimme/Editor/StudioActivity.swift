import Foundation

struct StudioActivity {
    enum Kind {
        case general, importing, loading, speaking, writing, preparing
    }

    var titleKey: String
    var loadingModel: VoiceModel?
    var detail: ((AppLanguage) -> String)?
    var fraction: Double?
    var kind = Kind.general
    /// Estimated end of the current phase.
    var finish: Date?
    /// Spoken audio per second of computing time.
    var speed: Double?
    var cancelling = false
    var concurrentPreparation: ((AppLanguage) -> String)?

    var title: String { title(in: .current) }

    func title(in language: AppLanguage) -> String {
        if let loadingModel { return language.text(titleKey, loadingModel.label(in: language)) }
        return language.text(titleKey)
    }
}

/// Estimates the remaining time from recent progress, so earlier, faster or slower phases do not distort it.
struct ProgressEstimator {
    private var phase: String?
    private var samples: [(time: Date, value: Double)] = []
    private var smoothed: Date?

    mutating func reset() {
        phase = nil
        samples = []
        smoothed = nil
    }

    mutating func finish(phase: String, done: Double, total: Double, now: Date = .now) -> Date? {
        if phase != self.phase { reset(); self.phase = phase }
        guard total > 0 else { return nil }
        let value = min(1, max(0, done / total))
        if samples.last?.value != value { samples.append((now, value)) }
        while samples.count > 2, now.timeIntervalSince(samples[1].time) > 180 { samples.removeFirst() }
        guard let first = samples.first, let last = samples.last else { return nil }
        let span = last.time.timeIntervalSince(first.time)
        guard span >= 6, last.value > first.value, value < 1 else { return value >= 1 ? now : nil }
        let rate = (last.value - first.value) / span
        let estimate = last.time.addingTimeInterval((1 - value) / rate)
        if let smoothed {
            let blended = smoothed.timeIntervalSinceReferenceDate * 0.65 + estimate.timeIntervalSinceReferenceDate * 0.35
            self.smoothed = Date(timeIntervalSinceReferenceDate: blended)
        } else {
            smoothed = estimate
        }
        return smoothed
    }
}
