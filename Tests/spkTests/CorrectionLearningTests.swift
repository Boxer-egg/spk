import XCTest

@testable import Spk

final class CorrectionLearningTests: XCTestCase {
    func testLocateSliceWithAnchorsAfterEdit() {
        // Real capture stores `after` starting immediately after inserted text.
        let field = "今天开会。明天和 Arion 团队对一下 roadmap。谢谢"
        let slice = CorrectionLearner.locateSlice(
            in: field, before: "明天和 ", after: "团队对一下", anchorLocation: 9, insertedLength: 6)
        XCTAssertEqual(slice, "Arion ")
    }

    func testLocateSliceFailsWhenContextDeleted() {
        let slice = CorrectionLearner.locateSlice(
            in: "completely rewritten text", before: "明天和", after: "对一下",
            anchorLocation: 6, insertedLength: 6)
        XCTAssertNil(slice)
    }

    func testIsRewriteAllowsSmallFixRejectsFullRewrite() {
        XCTAssertFalse(CorrectionLearner.isRewrite(original: "明天和 Aron 对一下", current: "明天和 Arion 对一下"))
        XCTAssertTrue(CorrectionLearner.isRewrite(original: "明天和 Aron 对一下", current: "a totally different sentence written from scratch"))
        XCTAssertTrue(CorrectionLearner.isRewrite(original: "明天和 Aron 对一下", current: ""))
    }

    func testCSVRoundTripWithCommasAndQuotesAndChinese() {
        let rule = ReplacementRule(
            id: UUID(), sources: ["Aron, Aeron", "A\"ron"], target: "Arion",
            isEnabled: true, source: .manual, createdAt: Date(), updatedAt: Date())
        let term = VocabularyTerm(
            id: UUID(), term: "雷鸟, Pro", isEnabled: true, source: .manual, createdAt: Date())
        let csv = "\u{FEFF}" + DictionaryCSV.encode(rules: [rule], terms: [term])
        let decoded = DictionaryCSV.decode(csv)
        XCTAssertEqual(decoded.terms, ["雷鸟, Pro"])
        guard decoded.rules.count == 1 else {
            XCTFail("Expected 1 rule, got \(decoded.rules.count)")
            return
        }
        XCTAssertEqual(decoded.rules[0].target, "Arion")
        XCTAssertTrue(decoded.rules[0].sources.contains("Aron, Aeron"))
    }

    func testSystemPromptAppendsVocabularyOnlyWhenNonEmpty() {
        XCTAssertEqual(LLMManager.buildSystemPrompt(base: "Base", terms: []), "Base")
        let out = LLMManager.buildSystemPrompt(base: "Base", terms: ["Arion", "Frigade"])
        XCTAssertTrue(out.contains("Base") && out.contains("Arion") && out.contains("Frigade"))
    }

    func testTranscriptCleanupAppliesRulesEvenWhenFillerCleanupDisabled() {
        let r = ReplacementRule(
            id: UUID(), sources: ["Aron"], target: "Arion", isEnabled: true,
            source: .manual, createdAt: Date(), updatedAt: Date())
        let out = TranscriptCleanup.apply("Aron is here", cleanupEnabled: false, vocabulary: [], rules: [r])
        XCTAssertEqual(out, "Arion is here")
    }
}
