import XCTest

@testable import Spk

final class SpeechSegmentAccumulatorTests: XCTestCase {
    func testPauseSegmentsAreKeptAlongsideTheNextUtterance() {
        var acc = SpeechSegmentAccumulator()
        acc.partial = "1234"
        acc.commit("1234")

        acc.partial = "5678"
        XCTAssertEqual(acc.combined, "1234 5678")
    }

    func testMultiplePausesKeepEverySegmentInOrder() {
        var acc = SpeechSegmentAccumulator()
        acc.commit("第一句话")
        acc.commit("第二句话")
        acc.partial = "第三句话"

        XCTAssertEqual(acc.combined, "第一句话 第二句话 第三句话")
    }

    func testEmptyBoundaryDoesNotAddWhitespace() {
        var acc = SpeechSegmentAccumulator()
        acc.commit("   ")
        acc.partial = ""
        XCTAssertEqual(acc.combined, "")

        acc.commit("1234")
        acc.commit("")
        XCTAssertEqual(acc.combined, "1234")
    }

    func testResetClearsCommittedAndPartialText() {
        var acc = SpeechSegmentAccumulator()
        acc.commit("1234")
        acc.partial = "5678"
        acc.reset()

        XCTAssertEqual(acc.combined, "")
        XCTAssertTrue(acc.committed.isEmpty)
    }
}
