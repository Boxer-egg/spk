import XCTest

@testable import Spk

final class SpeechActivityTrackerTests: XCTestCase {
    private func feed(_ tracker: inout SpeechActivityTracker, rms: Float, seconds: Double) {
        // 0.1 s buffers at 48 kHz
        let frames = Int(48_000 * seconds)
        tracker.ingest(sampleCount: frames, sampleRate: 48_000, rms: rms)
    }

    func testPauseFollowedBySpeechIsReported() {
        var tracker = SpeechActivityTracker()
        feed(&tracker, rms: 0.05, seconds: 1.0)
        feed(&tracker, rms: 0.001, seconds: 2.5)
        feed(&tracker, rms: 0.05, seconds: 0.2)

        let pause = tracker.consumePendingPause()
        XCTAssertGreaterThan(pause, 2.0)
        XCTAssertEqual(tracker.consumePendingPause(), 0, "pause is consumed once")
    }

    func testContinuousSpeechHasNoPendingPause() {
        var tracker = SpeechActivityTracker()
        for _ in 0..<20 {
            feed(&tracker, rms: 0.05, seconds: 0.1)
        }
        XCTAssertEqual(tracker.consumePendingPause(), 0)
    }

    func testShortGapDoesNotCountAsPause() {
        var tracker = SpeechActivityTracker()
        feed(&tracker, rms: 0.05, seconds: 1.0)
        feed(&tracker, rms: 0.001, seconds: 0.4)
        feed(&tracker, rms: 0.05, seconds: 0.2)

        XCTAssertEqual(tracker.consumePendingPause(), 0)
    }

    func testResetClearsTimeline() {
        var tracker = SpeechActivityTracker()
        feed(&tracker, rms: 0.05, seconds: 1.0)
        feed(&tracker, rms: 0.001, seconds: 2.0)
        feed(&tracker, rms: 0.05, seconds: 0.1)
        tracker.reset()

        XCTAssertEqual(tracker.audioTime, 0)
        XCTAssertEqual(tracker.consumePendingPause(), 0)
    }
}
