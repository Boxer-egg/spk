import Foundation

class LLMManager {
    static let shared = LLMManager()

    /// Trims whitespace and trailing slashes so `/chat/completions` and
    /// `/models` can be appended cleanly.
    static func normalizedBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// Parses the OpenAI-compatible `GET /models` response and keeps chat
    /// models, sorted by id.
    static func parseModels(from data: Data) throws -> [String] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let entries = json["data"] as? [[String: Any]]
        else {
            throw LLMManagerError.invalidResponse
        }

        let nonChatKeywords = [
            "embedding", "embed", "tts", "whisper", "dall-e", "moderation",
            "rerank", "transcribe", "transcription", "speech", "audio", "babbage", "davinci",
        ]
        var ids: [String] = []
        var seen = Set<String>()
        for entry in entries {
            guard let id = entry["id"] as? String, !id.isEmpty, !seen.contains(id) else { continue }
            let lower = id.lowercased()
            if nonChatKeywords.contains(where: { lower.contains($0) }) { continue }
            seen.insert(id)
            ids.append(id)
        }
        return ids.sorted()
    }

    /// Extracts a human-readable message from a non-2xx API response.
    static func serverErrorMessage(statusCode: Int, data: Data?) -> String {
        if let data,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = json["message"] as? String { return message }
        }
        return "HTTP \(statusCode)"
    }

    /// Fetches available models from the provider's OpenAI-compatible
    /// `/models` endpoint. Completion is always delivered on the main queue.
    func fetchModels(
        apiBaseURL: String, apiKey: String,
        completion: @escaping (Result<[String], Error>) -> Void
    ) {
        let base = Self.normalizedBaseURL(apiBaseURL)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !key.isEmpty, let url = URL(string: base + "/models") else {
            completionOnMain(.failure(LLMManagerError.invalidBaseURL), completion: completion)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let result: Result<[String], Error>
            if let error {
                result = .failure(error)
            } else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code), let data {
                    do {
                        result = .success(try Self.parseModels(from: data))
                    } catch {
                        result = .failure(error)
                    }
                } else {
                    result = .failure(
                        LLMManagerError.serverMessage(
                            Self.serverErrorMessage(statusCode: code, data: data)))
                }
            }
            self?.completionOnMain(result, completion: completion)
        }.resume()
    }

    struct CorrectionJudgment: Equatable {
        enum Kind: String { case rule, vocab }
        let shouldLearn: Bool
        let source: String
        let target: String
        let kind: Kind
    }

    /// Parses the LLM's JSON verdict tolerantly (accepts bare JSON or fenced
    /// ```json blocks) and enforces that source/target are substrings of the
    /// actual edited slices — a hard guard against model hallucination.
    static func parseJudgment(
        from content: String, original: String, corrected: String
    ) throws -> CorrectionJudgment {
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if let fenceEnd = text.range(of: "```", options: .backwards) {
                text = String(text[..<fenceEnd.lowerBound])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let braceStart = text.firstIndex(of: "{"), let braceEnd = text.lastIndex(of: "}") else {
            throw LLMManagerError.invalidResponse
        }
        let jsonText = String(text[braceStart...braceEnd])
        guard let data = jsonText.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let shouldLearn = obj["shouldLearn"] as? Bool
        else {
            throw LLMManagerError.invalidResponse
        }

        let source = (obj["source"] as? String) ?? ""
        let target = (obj["target"] as? String) ?? ""
        let kindRaw = (obj["kind"] as? String) ?? "rule"
        let kind: CorrectionJudgment.Kind = (kindRaw == "vocab") ? .vocab : .rule

        if !shouldLearn {
            return CorrectionJudgment(shouldLearn: false, source: "", target: "", kind: .rule)
        }

        guard !source.isEmpty, !target.isEmpty, source != target,
            source.count <= 60, target.count <= 60,
            !source.contains("\n"), !target.contains("\n"),
            original.contains(source), corrected.contains(target)
        else {
            throw LLMManagerError.invalidResponse
        }
        return CorrectionJudgment(shouldLearn: true, source: source, target: target, kind: kind)
    }

    /// Calls the configured LLM once to judge a manual correction. Only runs
    /// when an API key is configured; works even when `isLLMEnabled` is off.
    func judgeCorrection(
        original: String, corrected: String, contextBefore: String, contextAfter: String,
        completion: @escaping (Result<CorrectionJudgment, Error>) -> Void
    ) {
        let settings = SettingsManager.shared
        guard !settings.apiKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            completion(.failure(LLMManagerError.invalidBaseURL))
            return
        }

        let clipOriginal = String(original.prefix(600))
        let clipCorrected = String(corrected.prefix(600))
        let sys = """
            你是中文语音听写纠错助手。用户听写了一段文字后在输入框里手动修改了它。请判断这次修改是不是在纠正「听写识别错误」，并提取最小对应的改动。
            只输出 JSON（不要任何解释、不要 Markdown）：
            {"shouldLearn":true或false,"source":"...","target":"...","kind":"rule或vocab"}
            规则：
            1. 纠正听错的人名、术语、同音/近音错别字 → shouldLearn=true；若只是语气润色、口语习惯、措辞或语序调整（例如「什么呢」改成「啥呢」、加删语气词）→ shouldLearn=false。
            2. source 和 target 只包含被修改的最小完整字、词或短语，绝不包含用户没改的相邻词（例如把「胖帮我」里的「胖」改成「盘」，帮我 没改，绝不能写进 source 或 target）。source 必须逐字出现在「原文片段」中，target 必须逐字出现在「改后片段」中。
            3. kind 取值："rule" 表示可作为替换规则自动替换（明确的错别字/错词纠正，包括用户改对的单个汉字如 胖→盘，都选 rule）；"vocab" 表示把 target 加入词表让识别模型偏置（适合英文专名/术语，如 Arion）。
            """
        let user = """
            上文：\(contextBefore)
            原文片段：\(clipOriginal)
            改后片段：\(clipCorrected)
            下文：\(contextAfter)
            """
        performChatCompletion(
            apiBaseURL: settings.apiBaseURL, apiKey: settings.apiKey, model: settings.model,
            systemPrompt: sys, userText: user, timeout: 12,
            completion: { result in
                switch result {
                case .success(let content):
                    do {
                        completion(.success(try Self.parseJudgment(from: content, original: clipOriginal, corrected: clipCorrected)))
                    } catch {
                        completion(.failure(error))
                    }
                case .failure(let error):
                    completion(.failure(error))
                }
            })
    }

    func refineText(systemPrompt: String, userText: String, completion: @escaping (Result<String, Error>) -> Void) {
        let settings = SettingsManager.shared
        guard settings.isLLMEnabled, !settings.apiKey.isEmpty else {
            completion(.success(userText))
            return
        }
        let systemWithVocabulary = Self.buildSystemPrompt(
            base: systemPrompt, terms: DictionaryStore.shared.activeTerms)
        performChatCompletion(
            apiBaseURL: settings.apiBaseURL, apiKey: settings.apiKey, model: settings.model,
            systemPrompt: systemWithVocabulary, userText: userText, completion: completion)
    }

    /// Appends the user's vocabulary terms so LLM refinement preserves proper
    /// nouns and technical spellings. Capped to stay within a small token budget.
    static func buildSystemPrompt(base: String, terms: [String]) -> String {
        let capped = terms.filter { !$0.isEmpty }.prefix(200)
        guard !capped.isEmpty else { return base }
        var joined = capped.joined(separator: "、")
        if joined.count > 2000 {
            joined = String(joined.prefix(2000))
        }
        return base + "\n\n以下专有名词和术语请保持正确拼写（用户自定义词表）：\n" + joined
    }

    /// Tests connectivity directly, regardless of whether AI refine is toggled
    /// on — clicking "Test Connection" must always make a real request.
    func testConnection(completion: @escaping (Result<String, Error>) -> Void) {
        let settings = SettingsManager.shared
        performChatCompletion(
            apiBaseURL: settings.apiBaseURL, apiKey: settings.apiKey, model: settings.model,
            systemPrompt: "You are a helpful assistant.", userText: "Hello",
            completion: { result in
                switch result {
                case .success:
                    completion(.success("Connection Successful!"))
                case .failure(let error):
                    completion(.failure(error))
                }
            })
    }

    private func performChatCompletion(
        apiBaseURL: String, apiKey: String, model: String,
        systemPrompt: String, userText: String,
        timeout: TimeInterval = 30,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let base = Self.normalizedBaseURL(apiBaseURL)
        guard !base.isEmpty, let url = URL(string: base + "/chat/completions") else {
            completionOnMain(.failure(LLMManagerError.invalidBaseURL), completion: completion)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userText],
            ],
            "temperature": 0.3,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let result: Result<String, Error>
            if let error {
                result = .failure(error)
            } else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if !(200..<300).contains(code) {
                    result = .failure(
                        LLMManagerError.serverMessage(
                            Self.serverErrorMessage(statusCode: code, data: data)))
                } else if let data,
                    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let choices = json["choices"] as? [[String: Any]],
                    let message = choices.first?["message"] as? [String: Any],
                    let content = message["content"] as? String
                {
                    result = .success(content.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    result = .failure(LLMManagerError.invalidResponse)
                }
            }
            self?.completionOnMain(result, completion: completion)
        }.resume()
    }

    private func completionOnMain<T>(
        _ result: Result<T, Error>, completion: @escaping (Result<T, Error>) -> Void
    ) {
        DispatchQueue.main.async {
            completion(result)
        }
    }
}

enum LLMManagerError: LocalizedError {
    case invalidBaseURL
    case invalidResponse
    case serverMessage(String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL: return "Invalid API Base URL"
        case .invalidResponse: return "Invalid response from LLM API"
        case .serverMessage(let message): return message
        }
    }
}
