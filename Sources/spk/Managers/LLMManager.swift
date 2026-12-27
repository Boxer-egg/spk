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
        guard !key.isEmpty else {
            completionOnMain(.failure(LLMManagerError.missingAPIKey), completion: completion)
            return
        }
        guard !base.isEmpty, let url = URL(string: base + "/models"),
            let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else {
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
                        LLMManagerError.httpError(
                            statusCode: code, detail: Self.serverErrorMessage(statusCode: code, data: data)))
                }
            }
            self?.completionOnMain(result, completion: completion)
        }.resume()
    }

    struct CorrectionJudgment: Equatable {
        struct Change: Equatable {
            enum Kind: String { case rule, vocab }
            let source: String
            let target: String
            let kind: Kind
        }
        let shouldLearn: Bool
        let changes: [Change]
    }

    private static func parseBoolValue(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    /// Resolves the model-provided text to the exact substring present in the
    /// real text. Tolerates surrounding whitespace and case drift, rejects
    /// anything not actually there (hallucination guard).
    private static func resolvedSubstring(_ candidate: String, in text: String) -> String? {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range: Range<String.Index>?
        if let exact = text.range(of: trimmed) {
            range = exact
        } else {
            range = text.range(of: trimmed, options: .caseInsensitive)
        }
        guard let r = range else { return nil }

        // Expand partial Latin-word fragments to whole word tokens (letters and
        // digits only; spaces and punctuation stop expansion so multi-word
        // phrases like "get hub" are preserved as-is when complete).
        var lower = r.lowerBound
        var upper = r.upperBound
        func isLatinWordChar(_ c: Character) -> Bool {
            !ReplacementEngine.isCJK(c) && (c.isLetter || c.isNumber)
        }
        while lower > text.startIndex {
            let prev = text[text.index(before: lower)]
            guard isLatinWordChar(prev) else { break }
            lower = text.index(before: lower)
        }
        while upper < text.endIndex {
            let next = text[upper]
            guard isLatinWordChar(next) else { break }
            upper = text.index(after: upper)
        }
        return String(text[lower..<upper])
    }

    /// Parses the LLM's JSON verdict tolerantly (bare JSON, ```json fences,
    /// string booleans, single-change or multi-change forms) and enforces that
    /// each source/target is a substring of the actual edited slices.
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
            let shouldLearn = parseBoolValue(obj["shouldLearn"])
        else {
            throw LLMManagerError.invalidResponse
        }

        if !shouldLearn {
            return CorrectionJudgment(shouldLearn: false, changes: [])
        }

        var rawChanges: [[String: Any]] = []
        if let array = obj["changes"] as? [[String: Any]] {
            rawChanges = array
        } else if obj["source"] != nil || obj["target"] != nil {
            rawChanges = [[
                "source": obj["source"] ?? "",
                "target": obj["target"] ?? "",
                "kind": obj["kind"] ?? "rule",
            ]]
        }

        var changes: [CorrectionJudgment.Change] = []
        for raw in rawChanges.prefix(3) {
            guard let rawSource = raw["source"] as? String,
                let rawTarget = raw["target"] as? String,
                let source = resolvedSubstring(rawSource, in: original),
                let target = resolvedSubstring(rawTarget, in: corrected)
            else { continue }
            let kindRaw = ((raw["kind"] as? String) ?? "rule").lowercased()
            let kind: CorrectionJudgment.Change.Kind = kindRaw == "vocab" ? .vocab : .rule
            guard source != target, source.count <= 60, target.count <= 60,
                !source.contains("\n"), !target.contains("\n"),
                !CorrectionDiff.isPinyinLikePair(source: source, target: target)
            else { continue }
            if !changes.contains(where: { $0.source == source && $0.target == target }) {
                changes.append(CorrectionJudgment.Change(source: source, target: target, kind: kind))
            }
        }
            guard !changes.isEmpty else { throw LLMManagerError.invalidResponse }
        // De-duplicate by target too so one noisy duplicate fragment doesn't
        // produce a second, conflicting card for the same learned word.
        var seenTargets = Set<String>()
        var deduped: [CorrectionJudgment.Change] = []
        for c in changes {
            let key = c.target.lowercased()
            if !seenTargets.contains(key) {
                seenTargets.insert(key)
                deduped.append(c)
            }
        }
        return CorrectionJudgment(shouldLearn: true, changes: deduped)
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
            你是中文语音听写纠错助手。用户听写了一段文字后在输入框里手动修改了它。请判断这次修改是不是在纠正「听写识别错误」，并提取所有最小对应的改动（最多 3 处）。
            只输出 JSON（不要任何解释、不要 Markdown）：
            {"shouldLearn":true,"changes":[{"source":"原文中的错误片段","target":"改后的正确片段","kind":"rule或vocab"}]}
            如果只是语气润色、口语习惯、措辞或语序调整（不是纠正听错）→ 输出 {"shouldLearn":false,"changes":[]}。
            规则：
            1. 纠正听错的人名、术语、同音/近音错别字、英文词误识别（如 接送→json、萨布莱姆test→sublime text）→ shouldLearn=true。
            2. 必须按「完整单词或完整词组」对齐，严禁截取单词内部的半截字母！例如用户把 get hub 删一部分再补字变成 github，这是「同一个词被纠正」，应输出一条 {"source":"get hub","target":"github"}，绝不能拆成 "et"→"it" 或输出 "gh" 这类半截字母。
            3. 绝不包含用户没改的相邻词（例如把「胖帮我」里的「胖」改成「盘」，帮我 没改，绝不能写进 source 或 target）。source 必须逐字出现在「原文片段」中，target 必须逐字出现在「改后片段」中。
            4. 宁缺毋滥：只返回你确定是听写识别错误的改动（最多 3 处）。如果只是同一处术语纠正，就只返回这一条，不要额外附带其他猜测性的无关改动（例如不要把别的词配上一个半截字母）。纯语气/措辞修改（如「什么呢」改「啥呢」）不要返回。
            5. kind 取值："rule" 表示明确的错别字/错词替换规则（包括中文错字、固定错误写法）；"vocab" 表示 target 是正确的专有名词/术语（如 github、Arion、JSON），适合加入词表让识别模型偏置。注意：只要 kind 为 vocab 且是识别错误，系统也会同时保存 source→target 的替换对应关系。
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
                        Diag.log("learn AI parse failed (\(error.localizedDescription)); raw=\(content.prefix(300))")
                        completion(.failure(error))
                    }
                case .failure(let error):
                    Diag.log("learn AI request failed: \(error.localizedDescription)")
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
        guard let scheme = URL(string: base)?.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let url = URL(string: base + "/chat/completions")
        else {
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
                        LLMManagerError.httpError(
                            statusCode: code, detail: Self.serverErrorMessage(statusCode: code, data: data)))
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

enum LLMManagerError: LocalizedError, Equatable {
    case invalidBaseURL
    case missingAPIKey
    case invalidResponse
    case httpError(statusCode: Int, detail: String)
    case serverMessage(String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL: return "Invalid API Base URL"
        case .missingAPIKey: return "API key is empty"
        case .invalidResponse: return "Invalid response from LLM API"
        case .httpError(let statusCode, let detail): return "\(detail) (HTTP \(statusCode))"
        case .serverMessage(let message): return message
        }
    }
}
