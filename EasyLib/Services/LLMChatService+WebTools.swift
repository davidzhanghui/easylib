import Foundation

extension LLMChatService {
    // MARK: - DeepSeek Generic Search & Fetch Tools API (/v1/tools/search & /v1/tools/fetch)

    static func normalizedDeepSeekToolsRoot(_ baseURL: String) -> String {
        DeepSeekAudioService.normalizedRootBase(baseURL)
    }

    /// Executes a single `/v1/tools/search` tool call for ReAct or fallback RAG.
    static func executeDeepSeekSearchTool(
        query: String,
        count: Int = 5,
        apiKey: String,
        baseURL: String = "https://api.deepseek.com"
    ) async throws -> (observation: String, sources: [ChatWebSource]) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw LLMChatError.httpError(401, "未配置 DeepSeek 联网搜索 API Key")
        }
        let root = normalizedDeepSeekToolsRoot(baseURL)
        guard let endpoint = URL(string: "\(root)/v1/tools/search") else {
            throw LLMChatError.invalidBaseURL
        }
        let cleanQuery = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
        guard !cleanQuery.isEmpty else { return ("搜索词为空", []) }

        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        let bodyObj: [String: Any] = [
            "query": cleanQuery,
            "ori_question": cleanQuery,
            "count": min(max(1, count), 10),
            "need_content": true
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw LLMChatError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw LLMChatError.httpError(http.statusCode, "DeepSeek 搜索失败：\(extractAPIErrorMessage(from: data))")
        }

        var sources: [ChatWebSource] = []
        var blocks: [String] = []
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let results = obj["results"] as? [[String: Any]] {
            for (idx, item) in results.enumerated() {
                let url = (item["url"] as? String) ?? ""
                let title = (item["title"] as? String) ?? url
                let siteName = item["site_name"] as? String
                let summary = (item["summary"] as? String) ?? ""
                let snippet = (item["snippet"] as? String) ?? ""
                let content = (item["content"] as? String) ?? ""

                if !url.isEmpty {
                    sources.append(ChatWebSource(
                        title: title.isEmpty ? url : title,
                        url: url,
                        siteName: siteName,
                        snippet: summary.isEmpty ? snippet : summary
                    ))
                }
                let chosen = !summary.isEmpty ? summary : (!snippet.isEmpty ? snippet : String(content.prefix(700)))
                if !chosen.isEmpty {
                    blocks.append("[\(idx + 1)] \(title) (\(url))\n\(String(chosen.prefix(800)))")
                }
            }
        }
        let obs = blocks.isEmpty ? "未检索到与「\(cleanQuery)」相关的结果。" : blocks.joined(separator: "\n\n")
        return (obs, sources)
    }

    /// Executes a single `/v1/tools/fetch` tool call to retrieve webpage Markdown content.
    static func executeDeepSeekFetchTool(
        url targetURL: String,
        apiKey: String,
        baseURL: String = "https://api.deepseek.com"
    ) async throws -> (observation: String, source: ChatWebSource?) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw LLMChatError.httpError(401, "未配置 DeepSeek 联网搜索 API Key")
        }
        let root = normalizedDeepSeekToolsRoot(baseURL)
        guard let endpoint = URL(string: "\(root)/v1/tools/fetch") else {
            throw LLMChatError.invalidBaseURL
        }
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["url": targetURL])

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw LLMChatError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw LLMChatError.httpError(http.statusCode, "网页抓取失败：\(extractAPIErrorMessage(from: data))")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("网页内容为空", nil)
        }
        let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? targetURL
        let body = (obj["content"] as? String) ?? (obj["markdown"] as? String) ?? ""
        guard !body.isEmpty else {
            return ("未能提取该网页正文内容（\(targetURL)）", nil)
        }
        let src = ChatWebSource(title: title, url: targetURL, snippet: String(body.prefix(160)))
        let obs = "【网页正文：\(title)】(\(targetURL))\n\(String(body.prefix(3200)))"
        return (obs, src)
    }

    /// Fallback single-pass web search + optional URL fetch (up to 4 URLs) for legacy models without Function Calling.
    static func searchWebWithDeepSeekTools(
        query: String,
        apiKey: String,
        baseURL: String = "https://api.deepseek.com",
        count: Int = 5
    ) async throws -> DeepSeekWebSearchBundle {
        var sources: [ChatWebSource] = []
        var contextBlocks: [String] = []
        var seenURLs = Set<String>()

        for targetURL in extractURLs(from: query).prefix(ReActSearchBudget.defaultMaxFetchCalls) {
            if Task.isCancelled { throw LLMChatError.cancelled }
            if let (obs, src) = try? await executeDeepSeekFetchTool(url: targetURL, apiKey: apiKey, baseURL: baseURL) {
                if let src, !seenURLs.contains(src.url) {
                    seenURLs.insert(src.url)
                    sources.append(src)
                }
                contextBlocks.append(obs)
            }
        }

        let (searchObs, searchSources) = try await executeDeepSeekSearchTool(
            query: query,
            count: count,
            apiKey: apiKey,
            baseURL: baseURL
        )
        for src in searchSources where !seenURLs.contains(src.url) {
            seenURLs.insert(src.url)
            sources.append(src)
        }
        if !searchObs.isEmpty {
            contextBlocks.append(searchObs)
        }

        let joined = String(contextBlocks.joined(separator: "\n\n").prefix(12_000))
        return DeepSeekWebSearchBundle(promptContext: joined, sources: sources)
    }

    static func extractURLs(from text: String) -> [String] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        var urls: [String] = []
        for match in detector.matches(in: text, range: range) {
            if let url = match.url,
               let scheme = url.scheme?.lowercased(),
               (scheme == "http" || scheme == "https") {
                let s = url.absoluteString
                if !urls.contains(s) {
                    urls.append(s)
                }
            }
        }
        return urls
    }

    static func fallbackUsage(
        messages: [ChatMessage],
        compressedContext: String?,
        systemPrompt: String,
        content: String,
        reasoning: String
    ) -> ChatTokenUsage {
        let promptEst = ChatContextHelper.estimateTokens(
            for: messages,
            compressedContext: compressedContext,
            systemPrompt: systemPrompt
        )
        let completionEst = ChatContextHelper.estimateTokens(for: content)
            + ChatContextHelper.estimateTokens(for: reasoning)
        return ChatTokenUsage(
            promptTokens: promptEst,
            completionTokens: completionEst,
            totalTokens: promptEst + completionEst,
            isEstimated: true
        )
    }

    /// Generates a concise short title (<= 12 chars) for a conversation from its first turn via LLM.
    static func generateConversationTitle(
        provider: LLMProviderConfig,
        firstUserMessage: String,
        firstAssistantReply: String
    ) async -> String? {
        let userSnippet = String(firstUserMessage.trimmingCharacters(in: .whitespacesAndNewlines).prefix(320))
        let replySnippet = String(firstAssistantReply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(320))
        guard !userSnippet.isEmpty || !replySnippet.isEmpty else { return nil }

        let prompt = """
        用户首轮消息：\(userSnippet.isEmpty ? "[图片消息]" : userSnippet)
        助手回复摘要：\(replySnippet)
        """
        let sys = "你是标题提炼助手。请根据用户的首次对话内容，生成一个极简、准确的短标题：中文不超过12个字（英文不超过5个词），不要包含引号、书名号、序号、句号或任何解释，只输出标题本身。"

        do {
            let req = try buildRequest(
                provider: provider,
                messages: [ChatMessage(role: .user, content: prompt)],
                stream: false,
                systemPromptOverride: sys,
                maxTokensOverride: 48,
                disableThinkingOverride: true,
                imageBase64Provider: { _ in nil }
            )
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let httpResp = response as? HTTPURLResponse, (200...299).contains(httpResp.statusCode) else {
                return nil
            }
            let parsed = parseNonStreamingResponse(data, protocol: provider.apiProtocol)
            let cleaned = ChatContextHelper.sanitizeShortTitle(parsed.content, maxLength: 16)
            return cleaned.isEmpty ? nil : cleaned
        } catch {
            return nil
        }
    }

    /// Compresses earlier conversation history (+ existing compressed summary) via LLM when context exceeds 200k tokens.
    static func compressConversationContext(
        provider: LLMProviderConfig,
        existingSummary: String?,
        messagesToCompress: [ChatMessage]
    ) async throws -> String {
        let sys = """
        你是长对话上下文压缩专家。请将已有记忆摘要与新增历史对话合并压缩为高密度的结构化中文上下文摘要，供后续对话无缝延续使用。
        必须保留：
        1. 用户的核心目标、约束条件、偏好与背景信息；
        2. 已达成的重要结论、关键数据、技术方案、代码/接口名、文件名与参数；
        3. 尚未解决的问题或待跟进事项。
        要求：去除寒暄和重复措辞，条理清晰、紧凑精炼，控制在 1200 字以内。
        """

        // Cap transcript budget so the compression call itself never overflows the model window
        let maxTranscriptChars = 160_000
        var transcriptParts: [String] = []
        if let existing = existingSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
            transcriptParts.append("【已有历史摘要】\n\(existing)")
        }

        var usedChars = transcriptParts.first?.count ?? 0
        var foldedLines: [String] = []
        for msg in messagesToCompress {
            let roleLabel = msg.role == .user ? "用户" : "助手"
            var body = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty && !msg.attachments.isEmpty {
                body = "[附带 \(msg.attachments.count) 张图片]"
            }
            // Prevent a single giant message from starving all other turns
            if body.count > 16_000 {
                let head = String(body.prefix(12_000))
                let tail = String(body.suffix(3_000))
                body = "\(head)\n…[中间省略 \(body.count - 15_000) 字]…\n\(tail)"
            }
            let entry = "\(roleLabel)：\(body)"
            if usedChars + entry.count > maxTranscriptChars {
                let remaining = max(0, maxTranscriptChars - usedChars)
                if remaining > 200 {
                    foldedLines.append(String(entry.prefix(remaining)) + "…")
                }
                break
            }
            foldedLines.append(entry)
            usedChars += entry.count
        }
        if !foldedLines.isEmpty {
            transcriptParts.append("【待压缩的新增历史对话】\n" + foldedLines.joined(separator: "\n\n"))
        } else if !transcriptParts.isEmpty {
            transcriptParts.append("请将以上已有历史摘要进一步精炼去重，保留全部核心事实、决策与待跟进事项。")
        }

        let req = try buildRequest(
            provider: provider,
            messages: [ChatMessage(role: .user, content: transcriptParts.joined(separator: "\n\n"))],
            stream: false,
            systemPromptOverride: sys,
            maxTokensOverride: 2048,
            disableThinkingOverride: true,
            imageBase64Provider: { _ in nil }
        )

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let httpResp = response as? HTTPURLResponse else {
            throw LLMChatError.emptyResponse
        }
        guard (200...299).contains(httpResp.statusCode) else {
            throw LLMChatError.httpError(httpResp.statusCode, extractAPIErrorMessage(from: data))
        }
        let parsed = parseNonStreamingResponse(data, protocol: provider.apiProtocol)
        let summary = parsed.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else {
            throw LLMChatError.emptyResponse
        }
        return summary
    }

    /// Sends a tiny non-streaming ping request to verify connectivity, API key, and model name.
    static func testConnection(provider: LLMProviderConfig) async -> LLMConnectionTestResult {
        let start = Date()
        do {
            let pingMsg = ChatMessage(role: .user, content: "Hi, reply OK.")
            let req = try buildRequest(
                provider: provider,
                messages: [pingMsg],
                stream: false,
                maxTokensOverride: 16,
                imageBase64Provider: { _ in nil }
            )
            let (data, response) = try await URLSession.shared.data(for: req)
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            guard let httpResp = response as? HTTPURLResponse else {
                return LLMConnectionTestResult(succeeded: false, latencyMs: ms, message: "无效的服务器响应")
            }
            guard (200...299).contains(httpResp.statusCode) else {
                let errText = extractAPIErrorMessage(from: data)
                return LLMConnectionTestResult(
                    succeeded: false,
                    latencyMs: ms,
                    message: "HTTP \(httpResp.statusCode)：\(errText)"
                )
            }
            let parsed = parseNonStreamingResponse(data, protocol: provider.apiProtocol)
            let reply = parsed.content.trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = reply.isEmpty ? "已连通" : "回复：\(String(reply.prefix(32)))"
            return LLMConnectionTestResult(
                succeeded: true,
                latencyMs: ms,
                message: "连接成功（\(ms)ms · \(preview)）"
            )
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return LLMConnectionTestResult(
                succeeded: false,
                latencyMs: ms,
                message: error.localizedDescription
            )
        }
    }

    /// Tests a provider-level configuration: pings the first selected model if available,
    /// otherwise verifies API key & connectivity via the provider's `/models` endpoint.
    static func testProviderEndpoint(provider: LLMProviderConfig) async -> LLMConnectionTestResult {
        let apiKey = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            return LLMConnectionTestResult(
                succeeded: false,
                latencyMs: 1,
                message: LLMChatError.missingAPIKey.localizedDescription
            )
        }
        if let firstSelected = provider.selectedModels.first {
            return await testConnection(provider: provider.resolvedRequestConfig(for: firstSelected.id))
        }
        let start = Date()
        do {
            let models = try await LLMModelCatalogService.fetchModels(for: provider)
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return LLMConnectionTestResult(
                succeeded: true,
                latencyMs: ms,
                message: "连接成功（\(ms)ms · 已拉取 \(models.count) 个模型）"
            )
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return LLMConnectionTestResult(
                succeeded: false,
                latencyMs: ms,
                message: error.localizedDescription
            )
        }
    }
}
