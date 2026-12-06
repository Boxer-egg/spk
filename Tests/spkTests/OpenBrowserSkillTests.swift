import XCTest

@testable import Spk

final class OpenBrowserSkillTests: XCTestCase {
    private var opened: [URL] = []

    /// Opens nothing: records what the skill would have opened.
    private func run(_ args: [String: String]) -> Result<Void, Error> {
        opened = []
        let skill = OpenBrowserSkill(openURL: { [weak self] url in self?.opened.append(url) })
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

    func testAllowedHTTPSURL() {
        _ = run(["url": "https://example.com"])
        XCTAssertEqual(opened.map(\.absoluteString), ["https://example.com"])
    }

    func testAllowedHTTPURL() {
        _ = run(["url": "http://example.com"])
        XCTAssertEqual(opened.map(\.absoluteString), ["http://example.com"])
    }

    func testRejectsFileURL() {
        _ = run(["url": "file:///etc/passwd"])
        XCTAssertEqual(opened.map(\.absoluteString), ["https://www.google.com"])
    }

    func testRejectsJavaScriptURL() {
        _ = run(["url": "javascript:alert(1)"])
        XCTAssertEqual(opened.map(\.absoluteString), ["https://www.google.com"])
    }

    func testRejectsInvalidURL() {
        _ = run(["url": "not-a-url"])
        XCTAssertEqual(opened.map(\.absoluteString), ["https://www.google.com"])
    }

    func testFallbackWhenNoURLProvided() {
        _ = run([:])
        XCTAssertEqual(opened.map(\.absoluteString), ["https://www.google.com"])
    }
}
