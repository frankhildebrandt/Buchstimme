import Foundation
import XCTest
@testable import Buchstimme

final class ProgressTests: XCTestCase {
    func testEstimateFollowsSteadyProgress() throws {
        var estimator = ProgressEstimator()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertNil(estimator.finish(phase: "sprache", done: 0, total: 100, now: start))
        XCTAssertNil(estimator.finish(phase: "sprache", done: 2, total: 100, now: start.addingTimeInterval(2)),
                     "Too little history for an estimate")
        // One unit per second: 90 units remain after 10 seconds.
        let finish = try XCTUnwrap(estimator.finish(phase: "sprache", done: 10, total: 100, now: start.addingTimeInterval(10)))
        XCTAssertEqual(finish.timeIntervalSince(start), 100, accuracy: 1)
    }

    func testNewPhaseStartsAFreshEstimate() {
        var estimator = ProgressEstimator()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        _ = estimator.finish(phase: "laden", done: 0, total: 1, now: start)
        _ = estimator.finish(phase: "laden", done: 0.5, total: 1, now: start.addingTimeInterval(10))
        XCTAssertNil(estimator.finish(phase: "sprache", done: 5, total: 100, now: start.addingTimeInterval(11)))
    }

    func testDurationsReadNaturally() {
        XCTAssertEqual(Formatting.duration(42), "42 Sek.")
        XCTAssertEqual(Formatting.duration(42, approximate: true), "unter 1 Min.")
        XCTAssertEqual(Formatting.duration(18 * 60 + 10, approximate: true), "ca. 18 Min.")
        XCTAssertEqual(Formatting.duration(6 * 3_600 + 12 * 60), "6 Std. 12 Min.")
        XCTAssertEqual(Formatting.duration(2 * 3_600), "2 Std.")
        XCTAssertEqual(Formatting.clock(75), "1:15")
        XCTAssertEqual(Formatting.clock(3_725), "1:02:05")
    }

    func testRealtimeFactorNeedsEnoughMeasurement() {
        var progress = SpeechProgress(chapter: "Eins", finished: 1, total: 4)
        progress.audioSeconds = 12
        progress.synthesisSeconds = 3
        XCTAssertNil(progress.realtimeFactor)
        progress.synthesisSeconds = 8
        XCTAssertEqual(progress.realtimeFactor ?? 0, 1.5, accuracy: 0.001)
    }
}
