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
        XCTAssertEqual(acc.combined, "1234，五")

        acc.updatePartial("五六", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("567", segmentCount: 3, timelineStart: 0)
        acc.updatePartial("5678", segmentCount: 4, timelineStart: 0)
        acc.finish("5678")

        XCTAssertEqual(acc.combined, "1234，5678")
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
        XCTAssertEqual(acc.combined, "第一句话说不合适，不合适了我找点其他的代替方案吧")
    }

    /// Exact failure from 17:49: the next utterance started with "在", which
    /// also appears inside the long previous sentence. It must not be treated
    /// as an in-place revision that overwrites the whole previous utterance.
    func testNextUtteranceStartingWithCharFromPreviousSentenceIsKept() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("这回再试试暂停5秒好的5秒到了", segmentCount: 6, timelineStart: 0)
        let outcome = acc.updatePartial("在", segmentCount: 1, timelineStart: 0, pauseBefore: 1.3)
        XCTAssertEqual(outcome, .newUtterance)
        acc.updatePartial("在5", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("在5秒之后试试", segmentCount: 7, timelineStart: 0)
        acc.finish("在5秒之后试试")

        XCTAssertEqual(acc.combined, "这回再试试暂停5秒好的5秒到了，在5秒之后试试")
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

        XCTAssertEqual(acc.combined, "第一句话，第二句话，第三句话")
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
        XCTAssertEqual(acc.combined, "1234，5678")

        // A late placement callback for the already committed "1234" arrives.
        let outcome = acc.updatePartial("1234", segmentCount: 2, timelineStart: 2.0)
        XCTAssertEqual(outcome, .ignoredStale)
        XCTAssertEqual(acc.combined, "1234，5678")
    }

    func testStopAfterPauseWithoutFinalCallbackKeepsCommittedText() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("1234", segmentCount: 2, timelineStart: 0)
        acc.updatePartial("1234", segmentCount: 2, timelineStart: 2.0)
        acc.commitPartial()

        XCTAssertEqual(acc.combined, "1234")
    }

    /// Captured from 19:13: continuous dictation where the recognizer revised
    /// wording with no pause. Its segment count fell (23 -> 22, then >27 -> 27)
    /// while only the text was being rewritten. Those decreases were mistaken
    /// for a fresh utterance, committing the previous partial and appending
    /// the rewritten full sentence again (41, then 51 chars duplicated).
    func testSegmentCountDecreaseDuringRevisionDoesNotDuplicateText() {
        let first = "还有就是我刚刚回来的时候发现启动的是浏览器，但是它长相特别像C room，不知道是"
        let firstCorrected =
            "还有就是我刚刚回来的时候发现启动的是浏览器，但是它长相特别像Chrome，不知道是什么"
        let second =
            "还有就是我刚刚回来的时候发现启动的是浏览器，但是它长相特别像C room，不知道是什么原因，并且我的只"
        let secondRevised =
            "还有就是我刚刚回来的时候发现启动的是A G浏览器，但是它长相特别像Chrome不知道是什么原因，并且我"
        let final =
            "还有就是我刚刚回来的时候发现启动的是A G浏览器，但是它长相特别像Chrome不知道是什么原因，并且我的只是登录了YouTube的，这个并没有登录。"

        var acc = SpeechSegmentAccumulator()
        XCTAssertEqual(
            acc.updatePartial(first, segmentCount: 23, timelineStart: 0), .updated)
        XCTAssertEqual(
            acc.updatePartial(firstCorrected, segmentCount: 22, timelineStart: 0), .updated)
        XCTAssertEqual(acc.combined, firstCorrected)

        XCTAssertEqual(
            acc.updatePartial(second, segmentCount: 27, timelineStart: 0), .updated)
        XCTAssertEqual(
            acc.updatePartial(secondRevised, segmentCount: 26, timelineStart: 0), .updated)
        XCTAssertEqual(acc.combined, secondRevised)

        XCTAssertEqual(
            acc.updatePartial(final, segmentCount: 34, timelineStart: 0), .updated)
        acc.finish(final)
        XCTAssertEqual(acc.combined, final)
        XCTAssertEqual(acc.finalizedText, final)
    }

    func testCollapseToOneSegmentStillStartsANewUtterance() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("1234", segmentCount: 3, timelineStart: 0)
        let outcome = acc.updatePartial("5678", segmentCount: 1, timelineStart: 0)

        XCTAssertEqual(outcome, .newUtterance)
        XCTAssertEqual(acc.combined, "1234，5678")
    }

    /// Regression for 01:27 capture: "有没有必" (2 segments) revised in place to
    /// "有必要" (1 segment, ts=0, pause=0) then grew to the full sentence. The
    /// 2->1 collapse must NOT commit "有没有必" and duplicate the prefix.
    func testTwoToOneSegmentCollapseDuringSharedPrefixRevisionDoesNotSplit() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("有没", segmentCount: 1, timelineStart: 0, pauseBefore: 0)
        XCTAssertEqual(
            acc.updatePartial("有没有必", segmentCount: 2, timelineStart: 0, pauseBefore: 0), .updated)

        let outcome = acc.updatePartial("有必要", segmentCount: 1, timelineStart: 0, pauseBefore: 0)
        XCTAssertEqual(outcome, .updated)

        acc.updatePartial("有必要提交吉他", segmentCount: 4, timelineStart: 0, pauseBefore: 0)
        XCTAssertEqual(
            acc.updatePartial("有必要提交吉他吗", segmentCount: 4, timelineStart: 0, pauseBefore: 0), .updated)
        acc.finish("有必要提交吉他吗？")

        XCTAssertEqual(acc.combined, "有必要提交吉他吗？")
        XCTAssertEqual(acc.finalizedText, "有必要提交吉他吗？")
    }

    func testTwoToOneSegmentCollapseWithUnrelatedTextStillStartsANewUtterance() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("123", segmentCount: 2, timelineStart: 0)
        let outcome = acc.updatePartial("5678", segmentCount: 1, timelineStart: 0, pauseBefore: 0)

        XCTAssertEqual(outcome, .newUtterance)
        XCTAssertEqual(acc.combined, "123，5678")
    }

    func testSingleCharNewPartialOnCollapseDoesNotBlockBoundary() {
        XCTAssertFalse(SpeechSegmentAccumulator.sharesSubstantialOverlap("在吃饭呢", "在"))
        XCTAssertTrue(SpeechSegmentAccumulator.sharesSubstantialOverlap("有没有必", "有必要"))
        XCTAssertFalse(SpeechSegmentAccumulator.sharesSubstantialOverlap("1234", "5678"))
    }

    func testFinishDoesNotShrinkTheLastPartial() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("无秒无秒", segmentCount: 4, timelineStart: 2.0)
        acc.updatePartial("之后", segmentCount: 1, timelineStart: 0, pauseBefore: 1.0)
        acc.updatePartial("之后试试", segmentCount: 3, timelineStart: 0)
        acc.finish("之后")

        XCTAssertEqual(acc.combined, "无秒无秒，之后试试")
    }

    func testTimelinePlacementDoesNotShrinkCurrentUtterance() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("5秒之后", segmentCount: 3, timelineStart: 0)
        let outcome = acc.updatePartial("之后", segmentCount: 1, timelineStart: 13.44)
        XCTAssertEqual(outcome, .updated)
        XCTAssertEqual(acc.combined, "5秒之后")
    }

    func testFinishKeepsBetterLongerFinal() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("一二", segmentCount: 1, timelineStart: 0)
        acc.finish("一二三四")

        XCTAssertEqual(acc.combined, "一二三四")
    }

    func testFinalizedTextMatchesSystemDictationPunctuation() {
        var acc = SpeechSegmentAccumulator()  // defaults to full-width (Chinese)
        acc.updatePartial("本次暂停了5秒", segmentCount: 2, timelineStart: 0)
        let outcome = acc.updatePartial(
            "本次又暂停了5秒", segmentCount: 2, timelineStart: 0, pauseBefore: 3.0)
        XCTAssertEqual(outcome, .newUtterance)
        XCTAssertEqual(acc.combined, "本次暂停了5秒，本次又暂停了5秒")

        acc.finish("本次又暂停了5秒")
        XCTAssertEqual(acc.finalizedText, "本次暂停了5秒，本次又暂停了5秒。")
    }

    func testFinalizedTextDoesNotDoubleExistingPunctuation() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("今天天气真不错。我们出发吧！", segmentCount: 4, timelineStart: 0)
        XCTAssertEqual(acc.finalizedText, "今天天气真不错。我们出发吧！")

        var question = SpeechSegmentAccumulator()
        question.updatePartial("你好吗？", segmentCount: 2, timelineStart: 0)
        XCTAssertEqual(question.finalizedText, "你好吗？")
    }

    func testPunctuatedSegmentsAreNotJoinedWithAnExtraComma() {
        var acc = SpeechSegmentAccumulator()
        acc.updatePartial("第一句。", segmentCount: 2, timelineStart: 2.0)
        acc.updatePartial("第二句。", segmentCount: 2, timelineStart: 0, pauseBefore: 2.0)
        XCTAssertEqual(acc.combined, "第一句。第二句。")
        XCTAssertEqual(acc.finalizedText, "第一句。第二句。")
    }

    func testEnglishUsesHalfWidthPunctuationAndSpaces() {
        var acc = SpeechSegmentAccumulator()
        acc.usesFullWidthPunctuation = false
        acc.updatePartial("hello", segmentCount: 1, timelineStart: 2.0)
        acc.updatePartial("world", segmentCount: 1, timelineStart: 0, pauseBefore: 2.0)
        XCTAssertEqual(acc.combined, "hello, world")
        acc.finish("world")
        XCTAssertEqual(acc.finalizedText, "hello, world.")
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
