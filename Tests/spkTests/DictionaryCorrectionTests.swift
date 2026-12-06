import XCTest

@testable import Spk

final class DictionaryCorrectionTests: XCTestCase {
    func testFixesAMangledFirstLetter() {
        XCTAssertEqual(
            DictionaryCorrection.correctFirstLetterMisses(in: "brigade is great", terms: ["Frigade"]),
            "Frigade is great")
    }

    func testLeavesAnExactTermAlone() {
        XCTAssertEqual(
            DictionaryCorrection.correctFirstLetterMisses(in: "Frigade is great", terms: ["Frigade"]),
            "Frigade is great")
    }

    func testIgnoresTermsShorterThanFourLetters() {
        XCTAssertEqual(
            DictionaryCorrection.correctFirstLetterMisses(in: "yap it up", terms: ["Yap"]),
            "yap it up")
    }

    func testIgnoresWordsThatDifferAfterTheFirstLetter() {
        XCTAssertEqual(
            DictionaryCorrection.correctFirstLetterMisses(in: "brigand and brigands", terms: ["Frigade"]),
            "brigand and brigands")
    }

    func testReplacesEveryOccurrence() {
        XCTAssertEqual(
            DictionaryCorrection.correctFirstLetterMisses(
                in: "brigade, then brigade again", terms: ["Frigade"]),
            "Frigade, then Frigade again")
    }
}
