import XCTest

@testable import Spk

final class LLMJudgeTests: XCTestCase {
    func testParseValidRuleJudgment() throws {
        let j = try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "source": "胖", "target": "盘", "kind": "rule"}"#,
            original: "胖帮我试试", corrected: "盘帮我试试")
        XCTAssertEqual(j, LLMManager.CorrectionJudgment(shouldLearn: true, source: "胖", target: "盘", kind: .rule))
    }

    func testParseFencedVocabJudgment() throws {
        let raw = """
            ```json
            {"shouldLearn": true, "source": "刘胖", "target": "刘盘", "kind": "vocab"}
            ```
            """
        let j = try LLMManager.parseJudgment(from: raw, original: "让刘胖帮我试试", corrected: "让刘盘帮我试试")
        XCTAssertEqual(j.kind, .vocab)
        XCTAssertEqual(j.source, "刘胖")
        XCTAssertEqual(j.target, "刘盘")
    }

    func testParseShouldNotLearn() throws {
        let j = try LLMManager.parseJudgment(
            from: #"{"shouldLearn": false, "source": "什么", "target": "啥", "kind": "rule"}"#,
            original: "你看什么呢", corrected: "你看啥呢")
        XCTAssertFalse(j.shouldLearn)
    }

    func testRejectsHallucinatedOrContextGluedStrings() {
        // Hallucinated source that does not appear in the original -> must throw.
        XCTAssertThrowsError(try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "source": "不存在的词", "target": "盘", "kind": "rule"}"#,
            original: "胖帮我试试", corrected: "盘帮我试试"))

        // Target not present in corrected text -> must throw.
        XCTAssertThrowsError(try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "source": "胖", "target": "饭碗", "kind": "rule"}"#,
            original: "胖帮我试试", corrected: "盘帮我试试"))
    }

    func testStoreLearnTermUndoRemovesTerm() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = DictionaryStore(fileURL: dir.appendingPathComponent("d.json"), defaults: defaults)

        let ev = store.learnTerm("盘帮我专用词")
        XCTAssertNotNil(ev)
        XCTAssertEqual(store.terms.count, 1)
        if let ev {
            XCTAssertTrue(store.undo(learningEventID: ev.id))
        }
        XCTAssertEqual(store.terms.count, 0)
    }
}
