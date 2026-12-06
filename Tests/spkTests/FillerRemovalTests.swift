import XCTest

@testable import Spk

final class FillerRemovalTests: XCTestCase {
    func testRemovesEnglishFillersWithTheirComma() {
        XCTAssertEqual(FillerRemoval.strip("Um, hello there."), "Hello there.")
        XCTAssertEqual(FillerRemoval.strip("uh hello"), "Hello")
        XCTAssertEqual(FillerRemoval.strip("So um, I think so"), "So I think so")
    }

    func testRemovesChineseInterjectionAtClauseStart() {
        XCTAssertEqual(FillerRemoval.strip("嗯，我们今天开始"), "我们今天开始")
        XCTAssertEqual(FillerRemoval.strip("好的。嗯，开始"), "好的。开始")
        XCTAssertEqual(FillerRemoval.strip("呃我们今天去"), "我们今天去")
    }

    func testKeepsInterjectionInsideAWord() {
        XCTAssertEqual(FillerRemoval.strip("他嗯了一声"), "他嗯了一声")
        XCTAssertEqual(FillerRemoval.strip("human summary"), "human summary")
    }

    func testDoesNotRecapitalizeUrlsOrFileNames() {
        XCTAssertEqual(FillerRemoval.strip("um check example.com"), "Check example.com")
        XCTAssertEqual(FillerRemoval.strip("uh open notes.txt"), "Open notes.txt")
    }

    func testReturnsInputUnchangedWhenThereIsNothingToStrip() {
        let text = "Hey, this is fine."
        XCTAssertEqual(FillerRemoval.strip(text), text)
    }
}
