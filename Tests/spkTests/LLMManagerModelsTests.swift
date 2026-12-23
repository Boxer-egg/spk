import XCTest

@testable import Spk

final class LLMManagerModelsTests: XCTestCase {
    func testNormalizedBaseURLTrimsTrailingSlashesAndWhitespace() {
        XCTAssertEqual(
            LLMManager.normalizedBaseURL("  https://api.deepseek.com/v1/  "),
            "https://api.deepseek.com/v1")
        XCTAssertEqual(LLMManager.normalizedBaseURL("https://api.openai.com/v1"), "https://api.openai.com/v1")
        XCTAssertEqual(LLMManager.normalizedBaseURL("http://localhost:11434/v1///"), "http://localhost:11434/v1")
    }

    func testParseModelsReturnsSortedChatModelsAndFiltersNonChat() throws {
        let json = """
            {
              "object": "list",
              "data": [
                { "id": "whisper-1", "object": "model" },
                { "id": "deepseek-reasoner", "object": "model" },
                { "id": "text-embedding-3-small", "object": "model" },
                { "id": "deepseek-chat", "object": "model" },
                { "id": "tts-1", "object": "model" },
                { "id": "deepseek-chat", "object": "model" }
              ]
            }
            """.data(using: .utf8)!

        let models = try LLMManager.parseModels(from: json)
        XCTAssertEqual(models, ["deepseek-chat", "deepseek-reasoner"])
    }

    func testParseModelsThrowsOnInvalidPayload() {
        XCTAssertThrowsError(try LLMManager.parseModels(from: Data("{\"error\":\"bad\"}".utf8)))
        XCTAssertThrowsError(try LLMManager.parseModels(from: Data("not json".utf8)))
    }

    func testServerErrorMessageExtractsProviderMessage() {
        let body = Data("{\"error\":{\"message\":\"Incorrect API key provided\",\"type\":\"invalid_request_error\"}}".utf8)
        XCTAssertEqual(LLMManager.serverErrorMessage(statusCode: 401, data: body), "Incorrect API key provided")
        XCTAssertEqual(LLMManager.serverErrorMessage(statusCode: 404, data: Data("nope".utf8)), "HTTP 404")
    }
}
