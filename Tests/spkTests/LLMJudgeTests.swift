import XCTest

@testable import Spk

final class LLMJudgeTests: XCTestCase {
    func testParseValidRuleJudgment() throws {
        let j = try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "source": "胖", "target": "盘", "kind": "rule"}"#,
            original: "胖帮我试试", corrected: "盘帮我试试")
        XCTAssertEqual(j.shouldLearn, true)
        XCTAssertEqual(j.changes, [.init(source: "胖", target: "盘", kind: .rule)])
    }

    func testParseMultiChangeJudgment() throws {
        let raw = """
            {"shouldLearn":true,"changes":[
              {"source":"接送","target":"json","kind":"rule"},
              {"source":"萨布莱姆test","target":"sublime text","kind":"rule"}
            ]}
            """
        let original = "有没有哪些专门读接送文件的工具呢？有点类似于萨布莱姆test。"
        let corrected = "有没有哪些专门读json文件的工具呢？有点类似于sublime text"
        let j = try LLMManager.parseJudgment(from: raw, original: original, corrected: corrected)
        XCTAssertEqual(j.changes.count, 2)
        XCTAssertEqual(j.changes[0].source, "接送")
        XCTAssertEqual(j.changes[0].target, "json")
        XCTAssertEqual(j.changes[1].target, "sublime text")
    }

    func testParseFencedVocabJudgment() throws {
        let raw = """
            ```json
            {"shouldLearn": true, "changes": [{"source": "刘胖", "target": "刘盘", "kind": "vocab"}]}
            ```
            """
        let j = try LLMManager.parseJudgment(from: raw, original: "让刘胖帮我试试", corrected: "让刘盘帮我试试")
        XCTAssertEqual(j.changes.first?.kind, .vocab)
        XCTAssertEqual(j.changes.first?.source, "刘胖")
        XCTAssertEqual(j.changes.first?.target, "刘盘")
    }

    func testToleratesStringBooleanAndWhitespaceDrift() throws {
        let raw = #"{"shouldLearn": "true", "changes": [{"source": " don ", "target": "Dawn", "kind": "Rule"}]}"#
        let j = try LLMManager.parseJudgment(from: raw, original: "talk to don", corrected: "talk to Dawn")
        XCTAssertEqual(j.shouldLearn, true)
        XCTAssertEqual(j.changes.first?.source, "don")
        XCTAssertEqual(j.changes.first?.kind, .rule)
    }

    func testParseShouldNotLearn() throws {
        let j = try LLMManager.parseJudgment(
            from: #"{"shouldLearn": false, "changes": []}"#,
            original: "你看什么呢", corrected: "你看啥呢")
        XCTAssertFalse(j.shouldLearn)
        XCTAssertTrue(j.changes.isEmpty)
    }

    func testRejectsHallucinatedOrPinyinChanges() {
        // Hallucinated source that does not appear in the original -> rejected.
        XCTAssertThrowsError(try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "changes": [{"source": "不存在的词", "target": "盘", "kind": "rule"}]}"#,
            original: "胖帮我试试", corrected: "盘帮我试试"))

        // Target not present in corrected text -> rejected.
        XCTAssertThrowsError(try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "changes": [{"source": "胖", "target": "饭碗", "kind": "rule"}]}"#,
            original: "胖帮我试试", corrected: "盘帮我试试"))

        // Uncommitted Pinyin target even if LLM echoes it -> rejected.
        XCTAssertThrowsError(try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "changes": [{"source": "显示", "target": "xian shi", "kind": "rule"}]}"#,
            original: "显示", corrected: "xian shi"))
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

    func testExpandsMidWordFragmentsToWholeLatinTokens() throws {
        // LLM returned partial edge "et hub" and "gh" from get hub → github.
        // Expanding to Latin token boundaries turns them into get hub → github.
        let j = try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "changes": [{"source": "et hub", "target": "github", "kind": "vocab"}]}"#,
            original: "用 get hub 管理", corrected: "用 github 管理")
        XCTAssertEqual(j.changes.first?.source, "get hub")
        XCTAssertEqual(j.changes.first?.target, "github")
    }

    func testPartialLettersInsideWordExpandToWholeWord() throws {
        let j = try LLMManager.parseJudgment(
            from: #"{"shouldLearn": true, "changes": [{"source": "get hub", "target": "gith", "kind": "vocab"}]}"#,
            original: "用 get hub 管理", corrected: "用 github 管理")
        XCTAssertEqual(j.changes.first?.target, "github")
    }
}
