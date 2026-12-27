import Foundation
import XCTest

@testable import Spk

final class APIErrorPresenterTests: XCTestCase {
    private func assertPlainUserFacing(_ m: APIErrorPresenter.Message, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(m.summary.isEmpty, file: file, line: line)
        XCTAssertFalse(m.hint.isEmpty, file: file, line: line)
        // GOV.UK: summary & hint must not start with raw technical codes/jargon.
        XCTAssertFalse(m.summary.contains("HTTP "), "Summary should not lead with HTTP code: \(m.summary)")
        XCTAssertFalse(m.summary.contains("NSURLError"), "Summary contains error domain: \(m.summary)")
        XCTAssertFalse(m.summary.contains("Invalid response from LLM API"), "Raw technical message leaked into summary")
        XCTAssertFalse(m.summary.contains("..."), "Summary must not contain ASCII triple dots")
    }

    func testMissingKeyGetsFieldSpecificMessage() {
        let m = APIErrorPresenter.message(for: LLMManagerError.missingAPIKey)
        XCTAssertEqual(m.kind, .missingKey)
        assertPlainUserFacing(m)
        XCTAssertTrue(m.summary.contains("API"))
    }

    func test401AuthErrorKeepsHTTPDetailSecondary() {
        let m = APIErrorPresenter.message(for: LLMManagerError.httpError(statusCode: 401, detail: "Incorrect API key"))
        XCTAssertEqual(m.kind, .invalidAuth)
        assertPlainUserFacing(m)
        XCTAssertTrue(m.detail.contains("401"))
        XCTAssertTrue(m.detail.contains("Incorrect API key"))
        // Input fields must be kept: hint guides user how to fix, not to wipe fields.
        XCTAssertFalse(m.hint.contains("清空"))
    }

    func test404SuggestsCheckingBaseURLPath() {
        let m = APIErrorPresenter.message(for: LLMManagerError.httpError(statusCode: 404, detail: "Not Found"))
        XCTAssertEqual(m.kind, .notFound)
        assertPlainUserFacing(m)
        XCTAssertTrue(m.hint.contains("/v1"), "Hint should mention checking path such as /v1")
    }

    func testRateLimit429IsSeparatedFromAuth() {
        let m = APIErrorPresenter.message(for: LLMManagerError.httpError(statusCode: 429, detail: "Too Many Requests"))
        XCTAssertEqual(m.kind, .rateLimited)
        assertPlainUserFacing(m)
    }

    func testService5xxBlamesServiceNotUserInput() {
        let m = APIErrorPresenter.message(for: LLMManagerError.httpError(statusCode: 503, detail: "Service Unavailable"))
        XCTAssertEqual(m.kind, .serviceUnavailable)
        assertPlainUserFacing(m)
    }

    func testURLErrorsClassifyTimeoutNetworkAndTLS() {
        let timeout = APIErrorPresenter.message(for: URLError(.timedOut))
        XCTAssertEqual(timeout.kind, .timeout)
        assertPlainUserFacing(timeout)

        let offline = APIErrorPresenter.message(for: URLError(.notConnectedToInternet))
        XCTAssertEqual(offline.kind, .network)
        assertPlainUserFacing(offline)

        let tls = APIErrorPresenter.message(for: URLError(.serverCertificateUntrusted))
        XCTAssertEqual(tls.kind, .tls)
        assertPlainUserFacing(tls)
    }

    func testInvalidBaseURLAndEmptyModelsHaveActionableHints() {
        let badURL = APIErrorPresenter.message(for: LLMManagerError.invalidBaseURL)
        XCTAssertEqual(badURL.kind, .invalidURL)
        assertPlainUserFacing(badURL)

        let empty = APIErrorPresenter.emptyModelsMessage()
        XCTAssertEqual(empty.kind, .emptyModels)
        assertPlainUserFacing(empty)
    }

    func testUnknownErrorFallsBackToFriendlyGenericMessage() {
        let err = NSError(domain: "CustomDomain", code: 42, userInfo: [NSLocalizedDescriptionKey: "weird raw payload {json:"])
        let m = APIErrorPresenter.message(for: err)
        XCTAssertEqual(m.kind, .generic)
        assertPlainUserFacing(m)
        XCTAssertTrue(m.detail.contains("weird raw payload"), "Raw detail preserved in secondary line")
    }

    func testFetchModelsRejectsMissingKeyWithoutNetwork() {
        let exp = expectation(description: "completion called")
        LLMManager.shared.fetchModels(apiBaseURL: "https://api.deepseek.com/v1", apiKey: "   ") { result in
            switch result {
            case .failure(let error):
                XCTAssertEqual((error as? LLMManagerError), LLMManagerError.missingAPIKey)
                let m = APIErrorPresenter.message(for: error)
                XCTAssertEqual(m.kind, .missingKey)
            case .success:
                XCTFail("Should not succeed with empty API key")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
    }
}
