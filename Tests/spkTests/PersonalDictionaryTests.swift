import XCTest

@testable import Spk

final class PersonalDictionaryTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        suiteName = "DictionaryTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    private func makeStore() -> DictionaryStore {
        DictionaryStore(fileURL: tempDir.appendingPathComponent("dictionary.json"), defaults: defaults)
    }

    private func rule(_ sources: [String], _ target: String) -> ReplacementRule {
        ReplacementRule(
            id: UUID(), sources: sources, target: target, isEnabled: true,
            source: .manual, createdAt: Date(), updatedAt: Date())
    }

    // MARK: - ReplacementEngine

    func testReplacementCaseInsensitiveAndPreservesTargetCase() {
        let rules = [rule(["Aron"], "Arion")]
        XCTAssertEqual(ReplacementEngine.apply(in: "Talk to aron and ARON", rules: rules), "Talk to Arion and Arion")
    }

    func testReplacementWholeWordBoundary() {
        let rules = [rule(["Aron"], "Arion")]
        XCTAssertEqual(ReplacementEngine.apply(in: "Aronia is not Aron", rules: rules), "Aronia is not Arion")
    }

    func testReplacementDoesNotTouchContractions() {
        let rules = [rule(["Don"], "Dawn")]
        let input = "Don don't don’t DON'T"
        XCTAssertEqual(ReplacementEngine.apply(in: input, rules: rules), "Dawn don't don’t DON'T")
    }

    func testReplacementKeepsPossessive() {
        let rules = [rule(["John"], "Bob")]
        XCTAssertEqual(ReplacementEngine.apply(in: "John's car and John's bag", rules: rules), "Bob's car and Bob's bag")
    }

    func testReplacementLongestFirstAndNoCascading() {
        let longest = [rule(["Mac"], "电脑"), rule(["新 Mac"], "New MacBook")]
        XCTAssertEqual(ReplacementEngine.apply(in: "新 Mac 很好", rules: longest), "New MacBook 很好")

        let cascade = [rule(["A"], "B"), rule(["B"], "C")]
        XCTAssertEqual(ReplacementEngine.apply(in: "A and B", rules: cascade), "B and C")
    }

    func testReplacementChineseSubstring() {
        let rules = [rule(["艾瑞恩"], "Arion")]
        XCTAssertEqual(ReplacementEngine.apply(in: "明天和艾瑞恩对一下艾瑞恩", rules: rules), "明天和Arion对一下Arion")
    }

    func testSingleChineseCharRuleOnlyTouchesStandaloneWordToken() {
        let rules = [rule(["胖"], "盘")]
        XCTAssertEqual(
            ReplacementEngine.apply(in: "胖子胖帮我，他又发胖了，胖说句话", rules: rules),
            "胖子盘帮我，他又发胖了，盘说句话")
    }

    // MARK: - DictionaryStore

    func testStoreAddTermDeduplicatesCaseInsensitivelyAndPersists() throws {
        let store = makeStore()
        try store.addTerm("Frigade")
        XCTAssertThrowsError(try store.addTerm("frigade")) { error in
            XCTAssertEqual(error as? DictionaryStoreError, .duplicate)
        }

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.terms.map(\.term), ["Frigade"])
    }

    func testStoreRuleMergesVariantsAndUndoOnlyRemovesAddedVariant() throws {
        let store = makeStore()
        _ = try store.addRule(sourcesRaw: "Aeron", targetRaw: "Arion")
        let second = try store.addRule(sourcesRaw: "Aron, aron2", targetRaw: "Arion")

        XCTAssertEqual(store.rules.count, 1)
        XCTAssertEqual(Set(store.rules[0].sources), Set(["Aeron", "Aron", "aron2"]))

        XCTAssertTrue(store.undo(learningEventID: second.id))
        XCTAssertEqual(store.rules.count, 1)
        XCTAssertEqual(store.rules[0].sources, ["Aeron"])
        XCTAssertFalse(store.undo(learningEventID: second.id))
    }

    func testStoreRuleConflictIsNeverSilentlyOverwritten() throws {
        let store = makeStore()
        _ = try store.addRule(sourcesRaw: "Aron", targetRaw: "Arion")
        XCTAssertThrowsError(try store.addRule(sourcesRaw: "Aron", targetRaw: "Aaron")) { error in
            XCTAssertEqual(error as? DictionaryStoreError, .conflict(existingTarget: "Arion"))
        }
        XCTAssertNil(store.learnReplacement(source: "Aron", target: "Aaron"))
        XCTAssertEqual(store.rules.count, 1)
        XCTAssertEqual(store.rules[0].target, "Arion")
    }

    func testLegacyMigrationRunsOnce() {
        let store = makeStore()
        store.migrateLegacyVocabularyIfNeeded(["Frigade", "WhisperKit"])
        XCTAssertEqual(store.terms.count, 2)
        store.migrateLegacyVocabularyIfNeeded(["Frigade"])
        XCTAssertEqual(store.terms.count, 2)
    }

    // MARK: - CorrectionDiff

    func testDiffExtractsLatinNameCorrection() {
        let out = CorrectionDiff.extract(original: "明天和 Aron 团队对一下 roadmap", corrected: "明天和 Arion 团队对一下 roadmap")
        XCTAssertTrue(out.contains(where: { $0.source == "Aron" && $0.target == "Arion" }), "\(out)")
    }

    func testDiffExtractsChineseCorrectionWithoutPunctuation() {
        let out = CorrectionDiff.extract(original: "明天和“雷鸟”开会。", corrected: "明天和“天鹰”开会。")
        XCTAssertTrue(out.contains(where: { $0.source == "雷鸟" && $0.target == "天鹰" }), "\(out)")
    }

    func testLocalDiffNeverGluesUnchangedNeighborWords() {
        // Single CJK char edit: local fallback extracts the minimal hunk (胖→盘)
        // and isLearnable rejects 1-char CJK rules rather than widening into 帮我.
        let out = CorrectionDiff.extract(original: "让刘胖帮我试试", corrected: "让刘盘帮我试试")
        XCTAssertFalse(out.contains(where: { $0.source.contains("帮我") || $0.target.contains("帮我") }), "\(out)")
    }

    func testRejectsUncommittedPinyinPairs() {
        XCTAssertTrue(CorrectionDiff.isPinyinLikePair(source: "显示", target: "xian shi"))
        XCTAssertFalse(CorrectionDiff.isLearnable(source: "显示", target: "xian shi"))
        XCTAssertTrue(CorrectionDiff.isPinyinLikePair(source: "打开", target: "da kai"))
        // Real English phrase corrections are not rejected.
        XCTAssertFalse(CorrectionDiff.isPinyinLikePair(source: "艾瑞恩", target: "Arion"))
        XCTAssertFalse(CorrectionDiff.isPinyinLikePair(source: "萨布莱姆test", target: "sublime text"))
        XCTAssertFalse(CorrectionDiff.isPinyinLikePair(source: "萨布莱姆", target: "sublime text"))
        XCTAssertFalse(CorrectionDiff.isPinyinLikePair(source: "hello", target: "git push"))
    }

    func testDiffRejectsTonePhrasingChange() {
        let out = CorrectionDiff.extract(original: "你看什么呢", corrected: "你看啥呢")
        XCTAssertTrue(out.isEmpty, "Phrasing change should not become a replacement rule: \(out)")
    }

    func testDiffRejectsStopwordAndWholeRewrite() {
        XCTAssertTrue(CorrectionDiff.extract(original: "the quick fox", corrected: "a quick fox").isEmpty)
        XCTAssertTrue(
            CorrectionDiff.extract(
                original: "今天天气很好我们一起去公园散步吧",
                corrected: "apple banana cherry orange grape watermelon"
            ).isEmpty)
    }
}
