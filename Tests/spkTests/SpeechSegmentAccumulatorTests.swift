import XCTest

@testable import Spk

final class SpeechSegmentAccumulatorTests: XCTestCase {
    func testFiveSecondPauseKeepsBothUtterances() {
        // Exact callback sequence captured from on-device SFSpeechRecognizer:
        // "1234" is revised in place, placed on the timeline at 2.19 s, then
        // "5678" starts a new utterance with firstTimestamp == 0 and 1 segment.
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("二", segmentCount: 1, timelineStart: 0)
        acc.updatePartial("二三", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("234", segmentCount: 3, timelineStart: 0)
        let placed = acc.updatePartial("1234", segmentCount: 3, timelineStart: 2.19)
        XCTAssertEqual(placed, .updated, "timeline placement of the active utterance is not a new utterance")
        XCTAssertEqual(acc.combined, "1234")

        let split = acc.updatePartial("五", segmentCount: 1, timelineStart: 0)
        XCTAssertEqual(split, .newUtterance)
        XCTAssertEqual(acc.combined, "1234 五")

        acc.updatePartial("五六", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("567", segmentCount: 3, timelineStart: 0)
        acc.updatePartial("5678", segmentCount: 4, timelineStart: 0)
        acc.finish("5678")

        XCTAssertEqual(acc.combined, "1234 5678")
    }

    /// Regression for the intermittent case: the first utterance was short
    /// (one segment), never received a timeline anchor, and was overwritten
    /// when the next utterance arrived. Only the audio-derived pause reveals
    /// the boundary.
    func testSingleSegmentUnanchoredUtteranceIsKeptWhenAudioDetectedPause() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("第一句话说不合适", segmentCount: 1, timelineStart: 0)
        acc.updatePartial("第一句话说不合适", segmentCount: 1, timelineStart: 0, pauseBefore: 0)

        let outcome = acc.updatePartial(
            "不合适了我找点其他的代替方案吧",
            segmentCount: 1,
            timelineStart: 0,
            pauseBefore: 2.4
        )
        XCTAssertEqual(outcome, .newUtterance)
        XCTAssertEqual(acc.combined, "第一句话说不合适 不合适了我找点其他的代替方案吧")
    }

    func testShortPauseWithoutDivergenceDoesNotSplit() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("123", segmentCount: 1, timelineStart: 0)
        let outcome = acc.updatePartial("1234", segmentCount: 2, timelineStart: 0, pauseBefore: 2.4)
        // New text extends the old one: the utterance was revised in place.
        XCTAssertEqual(outcome, .updated)
        XCTAssertEqual(acc.combined, "1234")
    }

    func testMultiplePausesKeepEverySegmentInOrder() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("第一句话", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("第一句话", segmentCount: 2, timelineStart: 1.5)
        acc.updatePartial("第二句话", segmentCount: 1, timelineStart: 0)
        acc.updatePartial("第二句话", segmentCount: 2, timelineStart: 6.0)
        acc.updatePartial("第三句话", segmentCount: 1, timelineStart: 0, pauseBefore: 1.8)

        XCTAssertEqual(acc.combined, "第一句话 第二句话 第三句话")
    }

    func testContinuousSpeechWithRevisionsIsNotSplit() {
        // Captured from continuous dictation: "今" -> "今天" -> "今天天" -> ...
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("今", segmentCount: 1, timelineStart: 0)
        acc.updatePartial("今天", segmentCount: 1, timelineStart: 0)
        acc.updatePartial("今天天", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("今天天气", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("今天天气不错", segmentCount: 3, timelineStart: 0)
        acc.updatePartial("今天天气不错我们一起去公园散步吧", segmentCount: 9, timelineStart: 0)
        acc.finish("今天天气不错我们一起去公园散步吧")

        XCTAssertEqual(acc.combined, "今天天气不错我们一起去公园散步吧")
    }

    func testRetroactiveCorrectionDuringActiveUtteranceDoesNotSplit() {
        // Digits are often rewritten mid-utterance ("一二" -> "123").
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("一二", segmentCount: 1, timelineStart: 0)
        acc.updatePartial("123", segmentCount: 1, timelineStart: 0)
        acc.updatePartial("1234", segmentCount: 2, timelineStart: 0)

        XCTAssertEqual(acc.combined, "1234")
    }

    func testLatePlacementOfCommittedUtteranceIsIgnored() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("1234", segmentCount: 2, timelineStart: 2.0)
        acc.updatePartial("5678", segmentCount: 1, timelineStart: 0, pauseBefore: 2.0)
        XCTAssertEqual(acc.combined, "1234 5678")

        // A late placement callback for the already committed "1234" arrives.
        let outcome = acc.updatePartial("1234", segmentCount: 2, timelineStart: 2.0)
        XCTAssertEqual(outcome, .ignoredStale)
        XCTAssertEqual(acc.combined, "1234 5678")
    }

    func testStopAfterPauseWithoutFinalCallbackKeepsCommittedText() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("1234", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("1234", segmentCount: 2, timelineStart: 2.0)
        acc.commitPartial()

        XCTAssertEqual(acc.combined, "1234")
    }

    func testResetClearsCommittedAndPartialText() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("1234", segmentCount: 2, timelineStart: 0)
        acc.finish("1234")
        acc.reset()

        XCTAssertEqual(acc.combined, "")
        XCTAssertTrue(acc.committed.isEmpty)
    }
}
