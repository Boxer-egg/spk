import XCTest

@testable import Spk

final class OpenFinderSkillTests: XCTestCase {
    private var revealed: [URL] = []
    private var openedFinder: [URL] = []

    /// Opens nothing: records what would have been revealed/opened.
    private func run(_ args: [String: String]) -> Result<Void, Error> {
        revealed = []
        openedFinder = []
        let skill = OpenFinderSkill(
            reveal: { [weak self] in self?.revealed.append($0) },
            openFinder: { [weak self] in self?.openedFinder.append($0) }
        )
        let expectation = XCTestExpectation(description: "execute")
        var result: Result<Void, Error>?
        skill.execute(
            context: SkillContext(originalText: "", text: ""), args: args
        ) {
            result = $0
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        return result ?? .failure(NSError(domain: "test", code: 0))
    }

    func testAllowedPathInHomeDirectory() {
        let path = FileManager.default.homeDirectoryForCurrentUser.path + "/Documents"
        _ = run(["path": path])
        XCTAssertEqual(revealed.map(\.path), [path])
        XCTAssertTrue(openedFinder.isEmpty)
    }

    func testAllowedPathInApplications() {
        _ = run(["path": "/Applications/Safari.app"])
        XCTAssertEqual(revealed.map(\.path), ["/Applications/Safari.app"])
        XCTAssertTrue(openedFinder.isEmpty)
    }

    func testRejectsPathTraversal() {
        _ = run(["path": "../../../etc/passwd"])
        XCTAssertTrue(revealed.isEmpty)
        XCTAssertEqual(
            openedFinder.map(\.path), ["/System/Library/CoreServices/Finder.app"])
    }

    func testRejectsSystemPathOutsideAllowed() {
        _ = run(["path": "/etc/passwd"])
        XCTAssertTrue(revealed.isEmpty)
        XCTAssertEqual(
            openedFinder.map(\.path), ["/System/Library/CoreServices/Finder.app"])
    }

    func testRejectsRelativePathOutsideHome() {
        _ = run(["path": "/usr/bin/whoami"])
        XCTAssertTrue(revealed.isEmpty)
        XCTAssertEqual(
            openedFinder.map(\.path), ["/System/Library/CoreServices/Finder.app"])
    }

    func testFallbackWhenNoPathProvided() {
        _ = run([:])
        XCTAssertTrue(revealed.isEmpty)
        XCTAssertEqual(
            openedFinder.map(\.path), ["/System/Library/CoreServices/Finder.app"])
    }
}
