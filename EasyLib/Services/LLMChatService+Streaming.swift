import Foundation

extension LLMChatService {
    /// Parses one SSE `data: ...` payload line for the active protocol (including token usage, citations, & tool calls).
    static func parseSSEPayload(
        _ dataPayload: String,
        protocol apiProtocol: LLMAPIProtocol
    ) -> LLMStreamDelta {
        let trimmed = dataPayload.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "[DONE]" {
            return LLMStreamDelta(isDone: true)
        }
        guard let jsonData = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return LLMStreamDelta()
        }

        switch apiProtocol {
        case .openAIChatCompletions:
            var deltaOut = LLMStreamDelta()
            if let errObj = obj["error"] as? [String: Any],
               let msg = errObj["message"] as? String, !msg.isEmpty {
                deltaOut.streamError = msg
                deltaOut.isDone = true
                return deltaOut
            }
            if let usage = obj["usage"] as? [String: Any] {
                deltaOut.promptTokens = (usage["prompt_tokens"] as? Int) ?? (usage["input_tokens"] as? Int)
                deltaOut.completionTokens = (usage["completion_tokens"] as? Int) ?? (usage["output_tokens"] as? Int)
                deltaOut.totalTokens = usage["total_tokens"] as? Int
            }
            if let choices = obj["choices"] as? [[String: Any]], let first = choices.first {
                // DeepSeek Chat Completions native server_tool_event live progress & sources
                if let event = first["server_tool_event"] as? [String: Any],
                   let evType = event["type"] as? String {
                    if evType == "call_started", let call = event["call"] as? [String: Any] {
                        let action = call["action"] as? [String: Any]
                        let actionType = (action?["type"] as? String) ?? ""
                        if actionType == "search", let queries = action?["queries"] as? [String], let q = queries.first {
                            deltaOut.statusText = "正在联网搜索：\(String(q.prefix(26)))"
                        } else if let u = action?["url"] as? String {
                            let host = URL(string: u)?.host ?? String(u.prefix(24))
                            deltaOut.statusText = "正在阅读网页：\(host)"
                        } else {
                            deltaOut.statusText = "正在执行联网检索…"
                        }
                    } else if evType == "call_completed", let call = event["call"] as? [String: Any] {
                        if let sources = call["sources"] as? [[String: Any]] {
                            for item in sources {
                                if let u = item["url"] as? String, !u.isEmpty {
                                    let t = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                                    deltaOut.webSources.append(ChatWebSource(
                                        title: (t?.isEmpty == false ? t! : u),
                                        url: u,
                                        siteName: item["site_name"] as? String,
                                        snippet: item["snippet"] as? String
                                    ))
                                }
                            }
                        }
                        if let page = call["page"] as? [String: Any], let u = page["url"] as? String, !u.isEmpty {
                            let t = (page["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                            deltaOut.webSources.append(ChatWebSource(title: (t?.isEmpty == false ? t! : u), url: u))
                        }
                    }
                }

                if let delta = first["delta"] as? [String: Any] {
                    deltaOut.contentDelta = delta["content"] as? String ?? ""
                    deltaOut.reasoningDelta = (delta["reasoning_content"] as? String)
                        ?? (delta["reasoning"] as? String)
                        ?? ""
                    if let annotations = delta["annotations"] as? [[String: Any]] {
                        for ann in annotations {
                            if let cit = ann["url_citation"] as? [String: Any],
                               let u = cit["url"] as? String, !u.isEmpty {
                                let t = (cit["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                                deltaOut.webSources.append(ChatWebSource(title: (t?.isEmpty == false ? t! : u), url: u))
                            }
                        }
                    }
                    if let toolCalls = delta["tool_calls"] as? [[String: Any]] {
                        for tc in toolCalls {
                            let idx = tc["index"] as? Int ?? 0
                            let id = tc["id"] as? String
                            let fn = tc["function"] as? [String: Any]
                            let name = fn?["name"] as? String
                            let args = fn?["arguments"] as? String ?? ""
                            deltaOut.toolCallDeltas.append(
                                LLMToolCallDelta(index: idx, id: id, name: name, argumentsDelta: args)
                            )
                        }
                    }
                } else if let msg = first["message"] as? [String: Any] {
                    deltaOut.contentDelta = msg["content"] as? String ?? ""
                    deltaOut.reasoningDelta = (msg["reasoning_content"] as? String) ?? ""
                    if let toolCalls = msg["tool_calls"] as? [[String: Any]] {
                        for (idx, tc) in toolCalls.enumerated() {
                            let id = tc["id"] as? String
                            let fn = tc["function"] as? [String: Any]
                            let name = fn?["name"] as? String
                            let args = fn?["arguments"] as? String ?? ""
                            deltaOut.toolCallDeltas.append(
                                LLMToolCallDelta(index: idx, id: id, name: name, argumentsDelta: args)
                            )
                        }
                    }
                    deltaOut.isDone = true
                }
            }
            return deltaOut

        case .openAIResponses:
            let eventType = obj["type"] as? String ?? ""
            if eventType == "response.failed" || eventType == "error" {
                let errMsg = ((obj["error"] as? [String: Any])?["message"] as? String)
                    ?? (((obj["response"] as? [String: Any])?["error"] as? [String: Any])?["message"] as? String)
                    ?? "模型生成失败，请重试"
                return LLMStreamDelta(isDone: true, streamError: errMsg)
            }
            if eventType == "response.output_text.delta" {
                return LLMStreamDelta(contentDelta: obj["delta"] as? String ?? "")
            }
            if eventType == "response.reasoning_summary_text.delta" || eventType == "response.reasoning_text.delta" {
                return LLMStreamDelta(reasoningDelta: obj["delta"] as? String ?? "")
            }
            if eventType == "response.output_item.added",
               let item = obj["item"] as? [String: Any] {
                let itemType = item["type"] as? String ?? ""
                if itemType == "function_call" {
                    let idx = obj["output_index"] as? Int ?? 0
                    let callID = (item["call_id"] as? String) ?? (item["id"] as? String)
                    let name = item["name"] as? String
                    let args = item["arguments"] as? String ?? ""
                    return LLMStreamDelta(toolCallDeltas: [
                        LLMToolCallDelta(index: idx, id: callID, name: name, argumentsDelta: args)
                    ])
                }
                if itemType == "web_search_call", let action = item["action"] as? [String: Any] {
                    if let queries = action["queries"] as? [String], let q = queries.first {
                        return LLMStreamDelta(statusText: "正在联网搜索：\(String(q.prefix(26)))")
                    }
                    if let u = action["url"] as? String {
                        let host = URL(string: u)?.host ?? String(u.prefix(24))
                        return LLMStreamDelta(statusText: "正在阅读网页：\(host)")
                    }
                    return LLMStreamDelta(statusText: "正在联网检索…")
                }
            }
            if eventType == "response.output_item.done",
               let item = obj["item"] as? [String: Any],
               (item["type"] as? String) == "web_search_call",
               let action = item["action"] as? [String: Any],
               let sources = action["sources"] as? [[String: Any]] {
                let mapped = sources.compactMap { s -> ChatWebSource? in
                    guard let u = s["url"] as? String, !u.isEmpty else { return nil }
                    let t = (s["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    return ChatWebSource(
                        title: (t?.isEmpty == false ? t! : u),
                        url: u,
                        siteName: s["site_name"] as? String,
                        snippet: s["snippet"] as? String
                    )
                }
                if !mapped.isEmpty {
                    return LLMStreamDelta(webSources: mapped)
                }
            }
            if eventType == "response.function_call_arguments.delta" {
                let idx = obj["output_index"] as? Int ?? 0
                let deltaArgs = obj["delta"] as? String ?? ""
                return LLMStreamDelta(toolCallDeltas: [
                    LLMToolCallDelta(index: idx, id: nil, name: nil, argumentsDelta: deltaArgs)
                ])
            }
            if eventType == "response.output_text.annotation.added",
               let annotation = obj["annotation"] as? [String: Any],
               let url = annotation["url"] as? String, !url.isEmpty {
                let title = (annotation["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return LLMStreamDelta(webSources: [
                    ChatWebSource(title: (title?.isEmpty == false ? title! : url), url: url)
                ])
            }
            if eventType == "response.completed" || eventType == "response.done" {
                var deltaOut = LLMStreamDelta(isDone: true)
                let usage = (obj["usage"] as? [String: Any])
                    ?? ((obj["response"] as? [String: Any])?["usage"] as? [String: Any])
                if let usage {
                    deltaOut.promptTokens = (usage["input_tokens"] as? Int) ?? (usage["prompt_tokens"] as? Int)
                    deltaOut.completionTokens = (usage["output_tokens"] as? Int) ?? (usage["completion_tokens"] as? Int)
                    deltaOut.totalTokens = usage["total_tokens"] as? Int
                }
                return deltaOut
            }
            return LLMStreamDelta()

        case .anthropicMessages:
            let eventType = obj["type"] as? String ?? ""
            if eventType == "error" {
                let errMsg = ((obj["error"] as? [String: Any])?["message"] as? String) ?? "模型生成失败，请重试"
                return LLMStreamDelta(isDone: true, streamError: errMsg)
            }
            if eventType == "message_start",
               let message = obj["message"] as? [String: Any],
               let usage = message["usage"] as? [String: Any] {
                let baseInput = usage["input_tokens"] as? Int ?? 0
                let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
                let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
                let totalInput = baseInput + cacheRead + cacheCreate
                let out = usage["output_tokens"] as? Int
                return LLMStreamDelta(promptTokens: totalInput > 0 ? totalInput : nil, completionTokens: out)
            }
            if eventType == "content_block_start",
               let block = obj["content_block"] as? [String: Any] {
                let bType = block["type"] as? String ?? ""
                if bType == "tool_use" {
                    let idx = obj["index"] as? Int ?? 0
                    let id = block["id"] as? String
                    let name = block["name"] as? String
                    return LLMStreamDelta(toolCallDeltas: [
                        LLMToolCallDelta(index: idx, id: id, name: name, argumentsDelta: "")
                    ])
                }
                if bType == "server_tool_use" {
                    let input = block["input"] as? [String: Any]
                    if let queries = input?["queries"] as? [String], let q = queries.first {
                        return LLMStreamDelta(statusText: "正在联网搜索：\(String(q.prefix(26)))")
                    }
                    if let u = input?["url"] as? String {
                        let host = URL(string: u)?.host ?? String(u.prefix(24))
                        return LLMStreamDelta(statusText: "正在阅读网页：\(host)")
                    }
                    return LLMStreamDelta(statusText: "正在执行联网检索…")
                }
                if bType == "web_search_tool_result",
                   let results = block["content"] as? [[String: Any]] {
                    let sources = results.compactMap { item -> ChatWebSource? in
                        guard let url = item["url"] as? String, !url.isEmpty else { return nil }
                        let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let siteName = item["site_name"] as? String
                        let snippet = item["snippet"] as? String
                        return ChatWebSource(
                            title: (title?.isEmpty == false ? title! : url),
                            url: url,
                            siteName: siteName,
                            snippet: snippet
                        )
                    }
                    if !sources.isEmpty {
                        return LLMStreamDelta(webSources: sources)
                    }
                }
            }
            if eventType == "content_block_delta", let delta = obj["delta"] as? [String: Any] {
                let deltaType = delta["type"] as? String ?? ""
                if deltaType == "text_delta" {
                    return LLMStreamDelta(contentDelta: delta["text"] as? String ?? "")
                }
                if deltaType == "thinking_delta" {
                    return LLMStreamDelta(reasoningDelta: delta["thinking"] as? String ?? "")
                }
                if deltaType == "input_json_delta" {
                    let idx = obj["index"] as? Int ?? 0
                    return LLMStreamDelta(toolCallDeltas: [
                        LLMToolCallDelta(index: idx, id: nil, name: nil, argumentsDelta: delta["partial_json"] as? String ?? "")
                    ])
                }
                if deltaType == "citations_delta",
                   let citation = delta["citation"] as? [String: Any],
                   let url = citation["url"] as? String, !url.isEmpty {
                    let title = (citation["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let citedText = citation["cited_text"] as? String
                    return LLMStreamDelta(webSources: [
                        ChatWebSource(title: (title?.isEmpty == false ? title! : url), url: url, snippet: citedText)
                    ])
                }
            }
            if eventType == "message_delta", let usage = obj["usage"] as? [String: Any] {
                return LLMStreamDelta(
                    promptTokens: usage["input_tokens"] as? Int,
                    completionTokens: usage["output_tokens"] as? Int
                )
            }
            if eventType == "message_stop" {
                return LLMStreamDelta(isDone: true)
            }
            return LLMStreamDelta()

        case .googleGemini:
            return parseGeminiResponseChunk(obj)
        }
    }

    private static func parseGeminiResponseChunk(_ obj: [String: Any]) -> LLMStreamDelta {
        var deltaOut = LLMStreamDelta()
        if let errObj = obj["error"] as? [String: Any],
           let msg = errObj["message"] as? String, !msg.isEmpty {
            deltaOut.streamError = msg
            deltaOut.isDone = true
            return deltaOut
        }
        if let usage = obj["usageMetadata"] as? [String: Any] {
            if let prompt = usage["promptTokenCount"] as? Int {
                deltaOut.promptTokens = prompt
            }
            let candTokens = usage["candidatesTokenCount"] as? Int ?? 0
            let thoughtTokens = usage["thoughtsTokenCount"] as? Int ?? 0
            if candTokens + thoughtTokens > 0 {
                deltaOut.completionTokens = candTokens + thoughtTokens
            }
            if let total = usage["totalTokenCount"] as? Int {
                deltaOut.totalTokens = total
            }
        }
        if let candidates = obj["candidates"] as? [[String: Any]],
           let first = candidates.first,
           let content = first["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            for (idx, part) in parts.enumerated() {
                if let text = part["text"] as? String, !text.isEmpty {
                    if (part["thought"] as? Bool) == true {
                        deltaOut.reasoningDelta += text
                    } else {
                        deltaOut.contentDelta += text
                    }
                }
                if let fnCall = part["functionCall"] as? [String: Any],
                   let name = fnCall["name"] as? String, !name.isEmpty {
                    let callID = (fnCall["id"] as? String) ?? "gemini_call_\(idx)_\(UUID().uuidString.prefix(6))"
                    let argsObj = fnCall["args"] ?? [:]
                    let argsStr: String
                    if let d = try? JSONSerialization.data(withJSONObject: argsObj, options: [.withoutEscapingSlashes]),
                       let s = String(data: d, encoding: .utf8) {
                        argsStr = s
                    } else {
                        argsStr = "{}"
                    }
                    deltaOut.toolCallDeltas.append(
                        LLMToolCallDelta(index: idx, id: callID, name: name, argumentsDelta: argsStr)
                    )
                }
            }
        }
        return deltaOut
    }

    /// Parses a non-streaming JSON response across all 4 protocols (content, reasoning, usage, & tool calls).
    static func parseNonStreamingResponse(
        _ data: Data,
        protocol apiProtocol: LLMAPIProtocol
    ) -> (content: String, reasoning: String, usage: ChatTokenUsage?, toolCalls: [LLMCompletedToolCall]) {
        guard let rawJSON = try? JSONSerialization.jsonObject(with: data) else {
            return ("", "", nil, [])
        }
        if apiProtocol == .googleGemini {
            let chunks: [[String: Any]]
            if let single = rawJSON as? [String: Any] {
                chunks = [single]
            } else if let array = rawJSON as? [[String: Any]] {
                chunks = array
            } else {
                return ("", "", nil, [])
            }
            var contentText = ""
            var reasoningText = ""
            var latestUsage: ChatTokenUsage?
            var calls: [LLMCompletedToolCall] = []
            for chunk in chunks {
                let parsed = parseGeminiResponseChunk(chunk)
                contentText += parsed.contentDelta
                reasoningText += parsed.reasoningDelta
                if let p = parsed.promptTokens ?? parsed.completionTokens ?? parsed.totalTokens, p > 0 {
                    latestUsage = ChatTokenUsage(
                        promptTokens: parsed.promptTokens ?? 0,
                        completionTokens: parsed.completionTokens ?? 0,
                        totalTokens: parsed.totalTokens,
                        isEstimated: false
                    )
                }
                for (i, tc) in parsed.toolCallDeltas.enumerated() {
                    if let name = tc.name, !name.isEmpty {
                        let cid = (tc.id?.isEmpty == false) ? tc.id! : "gemini_call_\(calls.count + i)"
                        calls.append(LLMCompletedToolCall(id: cid, name: name, argumentsJSON: tc.argumentsDelta.isEmpty ? "{}" : tc.argumentsDelta))
                    }
                }
            }
            return (contentText, reasoningText, latestUsage, calls)
        }
        guard let obj = rawJSON as? [String: Any] else {
            return ("", "", nil, [])
        }

        switch apiProtocol {
        case .openAIChatCompletions:
            let usage = parseUsageDict(obj["usage"] as? [String: Any])
            if let choices = obj["choices"] as? [[String: Any]],
               let first = choices.first,
               let msg = first["message"] as? [String: Any] {
                let content = msg["content"] as? String ?? ""
                let reasoning = (msg["reasoning_content"] as? String) ?? (msg["reasoning"] as? String) ?? ""
                var calls: [LLMCompletedToolCall] = []
                if let rawCalls = msg["tool_calls"] as? [[String: Any]] {
                    for tc in rawCalls {
                        let id = (tc["id"] as? String) ?? "call_\(UUID().uuidString.prefix(8))"
                        if let fn = tc["function"] as? [String: Any], let name = fn["name"] as? String {
                            let args = fn["arguments"] as? String ?? "{}"
                            calls.append(LLMCompletedToolCall(id: id, name: name, argumentsJSON: args))
                        }
                    }
                }
                return (content, reasoning, usage, calls)
            }
            return ("", "", usage, [])

        case .openAIResponses:
            let usage = parseUsageDict(
                (obj["usage"] as? [String: Any])
                ?? ((obj["response"] as? [String: Any])?["usage"] as? [String: Any])
            )
            var texts: [String] = []
            var reasonings: [String] = []
            var calls: [LLMCompletedToolCall] = []
            if let outputs = obj["output"] as? [[String: Any]] {
                for item in outputs {
                    let itemType = item["type"] as? String ?? ""
                    if itemType == "function_call", let name = item["name"] as? String {
                        let callID = (item["call_id"] as? String) ?? (item["id"] as? String) ?? "call_\(UUID().uuidString.prefix(8))"
                        let args = item["arguments"] as? String ?? "{}"
                        calls.append(LLMCompletedToolCall(id: callID, name: name, argumentsJSON: args))
                        continue
                    }
                    if let contents = item["content"] as? [[String: Any]] {
                        for part in contents {
                            let partType = part["type"] as? String ?? ""
                            if (partType == "output_text" || partType == "text"), let t = part["text"] as? String {
                                texts.append(t)
                            } else if partType.contains("reasoning"), let t = part["text"] as? String {
                                reasonings.append(t)
                            }
                        }
                    }
                    if let summaries = item["summary"] as? [[String: Any]] {
                        for s in summaries {
                            if let t = s["text"] as? String {
                                reasonings.append(t)
                            }
                        }
                    }
                }
            }
            if texts.isEmpty, let direct = obj["output_text"] as? String, !direct.isEmpty {
                texts.append(direct)
            }
            return (texts.joined(), reasonings.joined(separator: "\n"), usage, calls)

        case .anthropicMessages:
            let usage = parseUsageDict(obj["usage"] as? [String: Any])
            var texts: [String] = []
            var thinkings: [String] = []
            var calls: [LLMCompletedToolCall] = []
            if let blocks = obj["content"] as? [[String: Any]] {
                for block in blocks {
                    let bType = block["type"] as? String ?? ""
                    if bType == "text", let t = block["text"] as? String {
                        texts.append(t)
                    } else if bType == "thinking", let t = block["thinking"] as? String {
                        thinkings.append(t)
                    } else if bType == "tool_use", let name = block["name"] as? String {
                        let id = (block["id"] as? String) ?? "toolu_\(UUID().uuidString.prefix(8))"
                        let inputObj = block["input"] ?? [:]
                        let argsStr: String
                        if let d = try? JSONSerialization.data(withJSONObject: inputObj),
                           let s = String(data: d, encoding: .utf8) {
                            argsStr = s
                        } else {
                            argsStr = "{}"
                        }
                        calls.append(LLMCompletedToolCall(id: id, name: name, argumentsJSON: argsStr))
                    }
                }
            }
            return (texts.joined(), thinkings.joined(separator: "\n"), usage, calls)

        case .googleGemini:
            return ("", "", nil, [])
        }
    }

    static func parseUsageDict(_ usage: [String: Any]?) -> ChatTokenUsage? {
        guard let usage else { return nil }
        let baseInput = (usage["prompt_tokens"] as? Int) ?? (usage["input_tokens"] as? Int) ?? 0
        let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
        let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
        let prompt = baseInput + cacheRead + cacheCreate
        let completion = (usage["completion_tokens"] as? Int) ?? (usage["output_tokens"] as? Int) ?? 0
        let total = (usage["total_tokens"] as? Int) ?? (prompt + completion)
        guard prompt > 0 || completion > 0 || total > 0 else { return nil }
        return ChatTokenUsage(promptTokens: prompt, completionTokens: completion, totalTokens: total, isEstimated: false)
    }

    static func extractAPIErrorMessage(from data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = obj["message"] as? String {
                return msg
            }
        }
        return String(decoding: data.prefix(240), as: UTF8.self)
    }

    /// Streams an assistant reply using URLSession async bytes, invoking `onDelta` on each chunk
    /// and returning final text, reasoning, token usage (API-reported or estimated), elapsed duration, and web sources.
    static func streamChat(
        provider: LLMProviderConfig,
        messages: [ChatMessage],
        compressedContext: String? = nil,
        webSearchContext: String? = nil,
        initialWebSources: [ChatWebSource] = [],
        enableDeepSeekNativeWebTools: Bool = false,
        imageBase64Provider: (ChatImageAttachment) -> String?,
        fileTextProvider: (ChatFileAttachment) -> String? = { _ in nil },
        onStatusUpdate: (@MainActor (_ statusText: String?) -> Void)? = nil,
        onDelta: @escaping @MainActor (_ content: String, _ reasoning: String) -> Void
    ) async throws -> LLMStreamResult {
        let startTime = Date()
        return try await executeStreamChat(
            provider: provider,
            messages: messages,
            compressedContext: compressedContext,
            webSearchContext: webSearchContext,
            initialWebSources: initialWebSources,
            enableDeepSeekNativeWebTools: enableDeepSeekNativeWebTools,
            enableGenericWebTools: false,
            reactTurns: [],
            includeStreamUsage: true,
            attempt: 0,
            startTime: startTime,
            imageBase64Provider: imageBase64Provider,
            fileTextProvider: fileTextProvider,
            onStatusUpdate: onStatusUpdate,
            onDelta: onDelta
        )
    }

    /// Bounded Client-Side ReAct loop for Generic Web Search mode:
    /// Declares `web_search` and `web_fetch` function tools to ANY LLM across all 3 protocols,
    /// executes DeepSeek `/v1/tools/search` (max 10) and `/v1/tools/fetch` (max 4), feeds observations back,
    /// and guarantees termination via strict step/call/character budgets.
    static func streamChatWithGenericReAct(
        provider: LLMProviderConfig,
        messages: [ChatMessage],
        compressedContext: String? = nil,
        deepSeekToolsAPIKey: String,
        deepSeekToolsBaseURL: String = "https://api.deepseek.com",
        defaultSearchCount: Int = 5,
        imageBase64Provider: (ChatImageAttachment) -> String?,
        fileTextProvider: (ChatFileAttachment) -> String? = { _ in nil },
        onStatusUpdate: @escaping @MainActor (_ statusText: String?) -> Void,
        onDelta: @escaping @MainActor (_ content: String, _ reasoning: String) -> Void
    ) async throws -> LLMStreamResult {
        let startTime = Date()
        var budget = ReActSearchBudget(
            maxSearchCalls: ReActSearchBudget.defaultMaxSearchCalls,
            maxFetchCalls: ReActSearchBudget.defaultMaxFetchCalls,
            maxSteps: ReActSearchBudget.defaultMaxSteps
        )
        var reactTurns: [LLMReActToolTurn] = []
        var collectedSources: [ChatWebSource] = []
        var seenSourceURLs = Set<String>()
        var cumulativePromptTokens = 0
        var cumulativeCompletionTokens = 0
        var anyUsageEstimated = false
        var combinedReasoning = ""

        for step in 0..<budget.maxSteps {
            if Task.isCancelled { throw LLMChatError.cancelled }

            // On the last step or when budgets are exhausted, disable tools to force final answer
            let allowTools = (step < budget.maxSteps - 1) && budget.hasAnyToolBudgetRemaining

            let stepResult: LLMStreamResult
            do {
                stepResult = try await executeStreamChat(
                    provider: provider,
                    messages: messages,
                    compressedContext: compressedContext,
                    webSearchContext: nil,
                    initialWebSources: [],
                    enableDeepSeekNativeWebTools: false,
                    enableGenericWebTools: allowTools,
                    reactTurns: reactTurns,
                    includeStreamUsage: true,
                    attempt: 0,
                    startTime: startTime,
                    imageBase64Provider: imageBase64Provider,
                    fileTextProvider: fileTextProvider,
                    onStatusUpdate: onStatusUpdate,
                    onDelta: { content, reasoning in
                        let mergedReasoning = combinedReasoning.isEmpty
                            ? reasoning
                            : (reasoning.isEmpty ? combinedReasoning : "\(combinedReasoning)\n\n\(reasoning)")
                        onDelta(content, mergedReasoning)
                    }
                )
            } catch LLMChatError.httpError(let code, let detail) where step == 0 && reactTurns.isEmpty && (code == 400 || code == 422) {
                // Graceful single fallback for legacy models/relays that do not support Function Calling `tools`
                let lower = detail.lowercased()
                if lower.contains("tool") || lower.contains("function") || lower.contains("unsupported") || lower.contains("not support") {
                    await onStatusUpdate("当前模型不支持 Function Calling，自动切换为前置联网检索…")
                    let latestQuery = messages.last(where: { $0.role == .user })?.content ?? ""
                    let bundle = try? await searchWebWithDeepSeekTools(
                        query: latestQuery,
                        apiKey: deepSeekToolsAPIKey,
                        baseURL: deepSeekToolsBaseURL,
                        count: defaultSearchCount
                    )
                    await onStatusUpdate(nil)
                    return try await streamChat(
                        provider: provider,
                        messages: messages,
                        compressedContext: compressedContext,
                        webSearchContext: bundle?.promptContext,
                        initialWebSources: bundle?.sources ?? [],
                        enableDeepSeekNativeWebTools: false,
                        imageBase64Provider: imageBase64Provider,
                        fileTextProvider: fileTextProvider,
                        onDelta: onDelta
                    )
                }
                throw LLMChatError.httpError(code, detail)
            }

            cumulativePromptTokens += stepResult.usage.promptTokens
            cumulativeCompletionTokens += stepResult.usage.completionTokens
            if stepResult.usage.isEstimated { anyUsageEstimated = true }

            if !stepResult.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                combinedReasoning = combinedReasoning.isEmpty
                    ? stepResult.reasoning
                    : "\(combinedReasoning)\n\n\(stepResult.reasoning)"
            }

            for src in stepResult.webSources where !seenSourceURLs.contains(src.url) {
                seenSourceURLs.insert(src.url)
                collectedSources.append(src)
            }

            // If model did not emit tool calls (or tools were disabled on final step), return final answer!
            if stepResult.toolCalls.isEmpty || !allowTools {
                await onStatusUpdate(nil)
                let finalUsage = ChatTokenUsage(
                    promptTokens: cumulativePromptTokens,
                    completionTokens: cumulativeCompletionTokens,
                    totalTokens: cumulativePromptTokens + cumulativeCompletionTokens,
                    isEstimated: anyUsageEstimated
                )
                return LLMStreamResult(
                    content: stepResult.content,
                    reasoning: combinedReasoning,
                    usage: finalUsage,
                    durationSeconds: max(0.05, Date().timeIntervalSince(startTime)),
                    webSources: collectedSources,
                    toolCalls: []
                )
            }

            // Execute requested tool calls strictly gated by ReActSearchBudget (search <= 10, fetch <= 4)
            var turnResults: [(callID: String, toolName: String, output: String)] = []
            for call in stepResult.toolCalls {
                if Task.isCancelled { throw LLMChatError.cancelled }

                let args = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
                if call.name == "web_search" {
                    let query = (args["query"] as? String) ?? ""
                    let requestedCount = (args["count"] as? Int) ?? defaultSearchCount
                    if let rejection = budget.consumeSearch(query: query) {
                        turnResults.append((call.id, call.name, rejection))
                        continue
                    }
                    await onStatusUpdate("ReAct 联网搜索 (\(budget.searchCallsUsed)/\(budget.maxSearchCalls))：\(String(query.prefix(24)))")
                    do {
                        let (obs, srcs) = try await executeDeepSeekSearchTool(
                            query: query,
                            count: requestedCount,
                            apiKey: deepSeekToolsAPIKey,
                            baseURL: deepSeekToolsBaseURL
                        )
                        for src in srcs where !seenSourceURLs.contains(src.url) {
                            seenSourceURLs.insert(src.url)
                            collectedSources.append(src)
                        }
                        turnResults.append((call.id, call.name, budget.clipObservation(obs)))
                    } catch {
                        turnResults.append((call.id, call.name, "搜索失败：\(error.localizedDescription)"))
                    }
                } else if call.name == "web_fetch" {
                    let targetURL = (args["url"] as? String) ?? ""
                    if let rejection = budget.consumeFetch(url: targetURL) {
                        turnResults.append((call.id, call.name, rejection))
                        continue
                    }
                    let hostLabel = URL(string: targetURL)?.host ?? String(targetURL.prefix(26))
                    await onStatusUpdate("ReAct 抓取网页 (\(budget.fetchCallsUsed)/\(budget.maxFetchCalls))：\(hostLabel)")
                    do {
                        let (obs, src) = try await executeDeepSeekFetchTool(
                            url: targetURL,
                            apiKey: deepSeekToolsAPIKey,
                            baseURL: deepSeekToolsBaseURL
                        )
                        if let src, !seenSourceURLs.contains(src.url) {
                            seenSourceURLs.insert(src.url)
                            collectedSources.append(src)
                        }
                        turnResults.append((call.id, call.name, budget.clipObservation(obs)))
                    } catch {
                        turnResults.append((call.id, call.name, "抓取网页失败：\(error.localizedDescription)"))
                    }
                } else {
                    turnResults.append((call.id, call.name, "未知工具 `\(call.name)`，仅支持 `web_search` 与 `web_fetch`。"))
                }
            }

            reactTurns.append(LLMReActToolTurn(
                assistantText: stepResult.content,
                assistantReasoning: stepResult.reasoning,
                toolCalls: stepResult.toolCalls,
                toolResults: turnResults
            ))
            await onStatusUpdate("正在结合检索结果推理…")
        }

        await onStatusUpdate(nil)
        throw LLMChatError.emptyResponse
    }

    static func executeStreamChat(
        provider: LLMProviderConfig,
        messages: [ChatMessage],
        compressedContext: String?,
        webSearchContext: String?,
        initialWebSources: [ChatWebSource],
        enableDeepSeekNativeWebTools: Bool,
        enableGenericWebTools: Bool,
        reactTurns: [LLMReActToolTurn],
        includeStreamUsage: Bool,
        attempt: Int,
        startTime: Date,
        imageBase64Provider: (ChatImageAttachment) -> String?,
        fileTextProvider: (ChatFileAttachment) -> String?,
        onStatusUpdate: (@MainActor (_ statusText: String?) -> Void)? = nil,
        onDelta: @escaping @MainActor (_ content: String, _ reasoning: String) -> Void
    ) async throws -> LLMStreamResult {
        let request = try buildRequest(
            provider: provider,
            messages: messages,
            stream: true,
            compressedContext: compressedContext,
            webSearchContext: webSearchContext,
            enableDeepSeekNativeWebTools: enableDeepSeekNativeWebTools,
            enableGenericWebTools: enableGenericWebTools,
            reactTurns: reactTurns,
            includeStreamUsage: includeStreamUsage,
            imageBase64Provider: imageBase64Provider,
            fileTextProvider: fileTextProvider
        )

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            throw LLMChatError.emptyResponse
        }

        if !(200...299).contains(httpResp.statusCode) {
            var errData = Data()
            for try await b in bytes {
                errData.append(b)
                if errData.count > 4096 { break }
            }
            let errText = extractAPIErrorMessage(from: errData)
            let lowerErr = errText.lowercased()
            // Hard-bounded single fallback (attempt == 0 only) ONLY if a proxy explicitly rejects `stream_options`
            let looksLikeStreamOptionsError = lowerErr.contains("stream_options")
                || lowerErr.contains("include_usage")
                || lowerErr.contains("unrecognized")
                || lowerErr.contains("unknown field")
                || lowerErr.contains("extra_forbidden")
            if attempt == 0
                && provider.apiProtocol == .openAIChatCompletions
                && includeStreamUsage
                && (httpResp.statusCode == 400 || httpResp.statusCode == 422)
                && looksLikeStreamOptionsError {
                return try await executeStreamChat(
                    provider: provider,
                    messages: messages,
                    compressedContext: compressedContext,
                    webSearchContext: webSearchContext,
                    initialWebSources: initialWebSources,
                    enableDeepSeekNativeWebTools: enableDeepSeekNativeWebTools,
                    enableGenericWebTools: enableGenericWebTools,
                    reactTurns: reactTurns,
                    includeStreamUsage: false,
                    attempt: attempt + 1,
                    startTime: startTime,
                    imageBase64Provider: imageBase64Provider,
                    fileTextProvider: fileTextProvider,
                    onStatusUpdate: onStatusUpdate,
                    onDelta: onDelta
                )
            }
            throw LLMChatError.httpError(httpResp.statusCode, errText)
        }

        let contentType = (httpResp.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("application/json") && !contentType.contains("event-stream") {
            var fullData = Data()
            for try await b in bytes {
                fullData.append(b)
            }
            let parsed = parseNonStreamingResponse(fullData, protocol: provider.apiProtocol)
            if !parsed.content.isEmpty || !parsed.reasoning.isEmpty {
                await onDelta(parsed.content, parsed.reasoning)
            }
            let usage = parsed.usage ?? fallbackUsage(
                messages: messages,
                compressedContext: compressedContext,
                systemPrompt: provider.systemPrompt,
                content: parsed.content,
                reasoning: parsed.reasoning
            )
            return LLMStreamResult(
                content: parsed.content,
                reasoning: parsed.reasoning,
                usage: usage,
                durationSeconds: max(0.05, Date().timeIntervalSince(startTime)),
                webSources: initialWebSources,
                toolCalls: parsed.toolCalls
            )
        }

        var accumulatedContent = ""
        var accumulatedReasoning = ""
        var rawFallbackBuffer = Data()
        var sawSSELine = false
        var reportedPromptTokens = 0
        var reportedCompletionTokens = 0
        var reportedTotalTokens: Int?
        var collectedSources = initialWebSources
        var seenURLs = Set(initialWebSources.map(\.url))
        var toolCallBuilders: [Int: (id: String, name: String, args: String)] = [:]

        for try await line in bytes.lines {
            if Task.isCancelled {
                throw LLMChatError.cancelled
            }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("data:") {
                sawSSELine = true
                let payload = String(trimmed.dropFirst(5))
                let delta = parseSSEPayload(payload, protocol: provider.apiProtocol)
                if let streamErr = delta.streamError {
                    throw LLMChatError.httpError(200, streamErr)
                }
                if let status = delta.statusText {
                    await onStatusUpdate?(status)
                }
                if let p = delta.promptTokens, p > 0 { reportedPromptTokens = p }
                if let c = delta.completionTokens, c > 0 { reportedCompletionTokens = c }
                if let t = delta.totalTokens, t > 0 { reportedTotalTokens = t }
                for src in delta.webSources where !seenURLs.contains(src.url) {
                    seenURLs.insert(src.url)
                    collectedSources.append(src)
                }
                for tcDelta in delta.toolCallDeltas {
                    if provider.apiProtocol == .googleGemini {
                        let nextIdx = (toolCallBuilders.keys.max() ?? -1) + 1
                        let resolvedID = (tcDelta.id?.isEmpty == false)
                            ? tcDelta.id!
                            : "gemini_call_\(nextIdx)_\(UUID().uuidString.prefix(6))"
                        toolCallBuilders[nextIdx] = (id: resolvedID, name: tcDelta.name ?? "", args: tcDelta.argumentsDelta)
                        continue
                    }
                    var entry = toolCallBuilders[tcDelta.index] ?? (id: "", name: "", args: "")
                    if let id = tcDelta.id, !id.isEmpty { entry.id = id }
                    if let name = tcDelta.name, !name.isEmpty { entry.name = name }
                    entry.args += tcDelta.argumentsDelta
                    toolCallBuilders[tcDelta.index] = entry
                }

                if !delta.contentDelta.isEmpty || !delta.reasoningDelta.isEmpty {
                    if !delta.contentDelta.isEmpty {
                        await onStatusUpdate?(nil)
                    }
                    accumulatedContent += delta.contentDelta
                    accumulatedReasoning += delta.reasoningDelta
                    await onDelta(accumulatedContent, accumulatedReasoning)
                }
                if delta.isDone {
                    break
                }
            } else if !sawSSELine {
                if let d = line.data(using: .utf8) {
                    rawFallbackBuffer.append(d)
                }
            }
        }

        var completedToolCalls: [LLMCompletedToolCall] = toolCallBuilders
            .sorted(by: { $0.key < $1.key })
            .compactMap { idx, entry in
                guard !entry.name.isEmpty else { return nil }
                let id = entry.id.isEmpty ? "call_\(idx)_\(UUID().uuidString.prefix(6))" : entry.id
                let args = entry.args.trimmingCharacters(in: .whitespacesAndNewlines)
                return LLMCompletedToolCall(id: id, name: entry.name, argumentsJSON: args.isEmpty ? "{}" : args)
            }

        var finalUsage: ChatTokenUsage?
        if reportedPromptTokens > 0 || reportedCompletionTokens > 0 || (reportedTotalTokens ?? 0) > 0 {
            finalUsage = ChatTokenUsage(
                promptTokens: reportedPromptTokens,
                completionTokens: reportedCompletionTokens,
                totalTokens: reportedTotalTokens,
                isEstimated: false
            )
        }

        if accumulatedContent.isEmpty && accumulatedReasoning.isEmpty && completedToolCalls.isEmpty && !rawFallbackBuffer.isEmpty {
            let parsed = parseNonStreamingResponse(rawFallbackBuffer, protocol: provider.apiProtocol)
            accumulatedContent = parsed.content
            accumulatedReasoning = parsed.reasoning
            completedToolCalls = parsed.toolCalls
            if finalUsage == nil {
                finalUsage = parsed.usage
            }
            if !accumulatedContent.isEmpty || !accumulatedReasoning.isEmpty {
                await onDelta(accumulatedContent, accumulatedReasoning)
            }
        }

        if accumulatedContent.isEmpty && accumulatedReasoning.isEmpty && completedToolCalls.isEmpty {
            throw LLMChatError.emptyResponse
        }

        let resolvedUsage = finalUsage ?? fallbackUsage(
            messages: messages,
            compressedContext: compressedContext,
            systemPrompt: provider.systemPrompt,
            content: accumulatedContent,
            reasoning: accumulatedReasoning
        )

        return LLMStreamResult(
            content: accumulatedContent,
            reasoning: accumulatedReasoning,
            usage: resolvedUsage,
            durationSeconds: max(0.05, Date().timeIntervalSince(startTime)),
            webSources: collectedSources,
            toolCalls: completedToolCalls
        )
    }
}
