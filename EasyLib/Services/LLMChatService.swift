import Foundation

enum LLMChatError: LocalizedError {
    case invalidBaseURL
    case missingModel
    case missingAPIKey
    case httpError(Int, String)
    case emptyResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Base URL 无效，请检查地址格式（如 https://api.openai.com/v1）"
        case .missingModel:
            return "请先填写模型名称"
        case .missingAPIKey:
            return "请先填写 API Key"
        case .httpError(let code, let detail):
            let clean = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "接口请求失败（HTTP \(code)）" : "接口返回 HTTP \(code)：\(clean)"
        case .emptyResponse:
            return "模型未返回有效内容"
        case .cancelled:
            return "已停止生成"
        }
    }
}

struct LLMToolCallDelta: Equatable {
    let index: Int
    var id: String?
    var name: String?
    var argumentsDelta: String = ""
}

struct LLMCompletedToolCall: Equatable {
    let id: String
    let name: String
    let argumentsJSON: String
}

struct LLMReActToolTurn: Equatable {
    let assistantText: String
    let assistantReasoning: String
    let toolCalls: [LLMCompletedToolCall]
    let toolResults: [(callID: String, toolName: String, output: String)]

    static func == (lhs: LLMReActToolTurn, rhs: LLMReActToolTurn) -> Bool {
        lhs.assistantText == rhs.assistantText
            && lhs.assistantReasoning == rhs.assistantReasoning
            && lhs.toolCalls == rhs.toolCalls
            && lhs.toolResults.count == rhs.toolResults.count
            && zip(lhs.toolResults, rhs.toolResults).allSatisfy {
                $0.callID == $1.callID && $0.toolName == $1.toolName && $0.output == $1.output
            }
    }
}

struct ReActSearchBudget: Equatable {
    static let defaultMaxSearchCalls = 10
    static let defaultMaxFetchCalls = 4
    static let defaultMaxSteps = 10
    static let perObservationMaxChars = 3_500
    static let totalObservationMaxChars = 24_000

    let maxSearchCalls: Int
    let maxFetchCalls: Int
    let maxSteps: Int
    private(set) var searchCallsUsed: Int = 0
    private(set) var fetchCallsUsed: Int = 0
    private(set) var executedQueries: Set<String> = []
    private(set) var executedURLs: Set<String> = []
    private(set) var totalObservationChars: Int = 0

    init(
        maxSearchCalls: Int = defaultMaxSearchCalls,
        maxFetchCalls: Int = defaultMaxFetchCalls,
        maxSteps: Int = defaultMaxSteps
    ) {
        self.maxSearchCalls = maxSearchCalls
        self.maxFetchCalls = maxFetchCalls
        self.maxSteps = maxSteps
    }

    var hasAnyToolBudgetRemaining: Bool {
        (searchCallsUsed < maxSearchCalls || fetchCallsUsed < maxFetchCalls)
            && totalObservationChars < Self.totalObservationMaxChars
    }

    mutating func consumeSearch(query: String) -> String? {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else {
            return "搜索词为空，请提供具体关键词。"
        }
        if executedQueries.contains(normalized) {
            return "该搜索词「\(query)」本轮已检索过，请勿重复调用；请换新关键词或基于已有资料作答。"
        }
        guard searchCallsUsed < maxSearchCalls else {
            return "已达到单轮搜索上限（最多 \(maxSearchCalls) 次 /v1/tools/search），请直接基于已有信息完成回答。"
        }
        guard totalObservationChars < Self.totalObservationMaxChars else {
            return "本轮检索上下文已达字符上限，请直接基于已有信息完成回答。"
        }
        searchCallsUsed += 1
        executedQueries.insert(normalized)
        return nil
    }

    mutating func consumeFetch(url: String) -> String? {
        let normalized = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return "URL 为空，请提供有效的 http/https 链接。"
        }
        if executedURLs.contains(normalized) {
            return "该网页 \(normalized) 本轮已抓取过，请勿重复调用。"
        }
        guard fetchCallsUsed < maxFetchCalls else {
            return "已达到单轮网页抓取上限（最多 \(maxFetchCalls) 个 URL 的 /v1/tools/fetch），请直接基于已有信息完成回答。"
        }
        guard totalObservationChars < Self.totalObservationMaxChars else {
            return "本轮检索上下文已达字符上限，请直接基于已有信息完成回答。"
        }
        fetchCallsUsed += 1
        executedURLs.insert(normalized)
        return nil
    }

    mutating func clipObservation(_ raw: String) -> String {
        let remaining = max(200, Self.totalObservationMaxChars - totalObservationChars)
        let cap = min(Self.perObservationMaxChars, remaining)
        let clipped = raw.count > cap ? String(raw.prefix(cap)) + "\n…[内容已截断以防 Token 溢出]" : raw
        totalObservationChars += clipped.count
        return clipped
    }
}

struct LLMStreamDelta: Equatable {
    var contentDelta: String = ""
    var reasoningDelta: String = ""
    var isDone: Bool = false
    var promptTokens: Int?
    var completionTokens: Int?
    var totalTokens: Int?
    var webSources: [ChatWebSource] = []
    var toolCallDeltas: [LLMToolCallDelta] = []
    var statusText: String?
    var streamError: String?
}

struct LLMStreamResult: Equatable {
    let content: String
    let reasoning: String
    let usage: ChatTokenUsage
    let durationSeconds: Double
    let webSources: [ChatWebSource]
    var toolCalls: [LLMCompletedToolCall] = []
}

struct DeepSeekWebSearchBundle: Equatable {
    let promptContext: String
    let sources: [ChatWebSource]
}

struct LLMConnectionTestResult: Equatable {
    let succeeded: Bool
    let latencyMs: Int
    let message: String
}

enum LLMChatService {
    /// Resolves the final endpoint URL for the given provider protocol.
    static func endpointURL(for provider: LLMProviderConfig) throws -> URL {
        let raw = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw LLMChatError.invalidBaseURL }
        let normalized = raw.hasSuffix("/") ? String(raw.dropLast()) : raw

        let targetString: String
        switch provider.apiProtocol {
        case .openAIChatCompletions:
            if normalized.hasSuffix("/chat/completions") {
                targetString = normalized
            } else {
                targetString = "\(normalized)/chat/completions"
            }
        case .openAIResponses:
            if normalized.hasSuffix("/responses") {
                targetString = normalized
            } else {
                targetString = "\(normalized)/responses"
            }
        case .anthropicMessages:
            if normalized.hasSuffix("/messages") {
                targetString = normalized
            } else if normalized.hasSuffix("/v1") {
                targetString = "\(normalized)/messages"
            } else {
                targetString = "\(normalized)/v1/messages"
            }
        }

        guard let url = URL(string: targetString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            throw LLMChatError.invalidBaseURL
        }
        return url
    }

    /// Builds a protocol-compliant URLRequest for OpenAI Chat Completions, OpenAI Responses, or Anthropic Messages.
    static func buildRequest(
        provider: LLMProviderConfig,
        messages: [ChatMessage],
        stream: Bool,
        compressedContext: String? = nil,
        webSearchContext: String? = nil,
        enableDeepSeekNativeWebTools: Bool = false,
        enableGenericWebTools: Bool = false,
        reactTurns: [LLMReActToolTurn] = [],
        systemPromptOverride: String? = nil,
        maxTokensOverride: Int? = nil,
        includeStreamUsage: Bool = true,
        disableThinkingOverride: Bool = false,
        imageBase64Provider: (ChatImageAttachment) -> String?,
        fileTextProvider: (ChatFileAttachment) -> String? = { _ in nil }
    ) throws -> URLRequest {
        let model = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw LLMChatError.missingModel }
        let apiKey = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw LLMChatError.missingAPIKey }

        let url = try endpointURL(for: provider)
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: stream ? 180 : 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if stream {
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        }

        var systemSections: [String] = []
        let baseSys = (systemPromptOverride ?? provider.systemPrompt).trimmingCharacters(in: .whitespacesAndNewlines)
        if !baseSys.isEmpty {
            systemSections.append(baseSys)
        }
        let compressed = (compressedContext ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !compressed.isEmpty {
            systemSections.append("""
            【历史对话压缩上下文（已自动提炼前序轮次的关键记忆，请据此无缝延续对话）】
            \(compressed)
            """)
        }
        let searchCtx = (webSearchContext ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !searchCtx.isEmpty {
            systemSections.append("""
            【实时联网检索结果（请结合以下最新信息作答，并在适当位置引用对应来源）】
            \(searchCtx)
            """)
        }
        if enableGenericWebTools && systemPromptOverride == nil {
            systemSections.append("""
            【联网工具使用指引】
            你可以自主决定是否调用 `web_search`（最多 10 次）搜索实时信息，或调用 `web_fetch`（最多 4 个 URL）阅读网页全文。请以 ReAct 方式按需检索，获取足够信息后立即综合来源给出准确回答，切勿重复执行相同查询。
            """)
        }
        let sysPrompt = systemSections.joined(separator: "\n\n")

        let validMessages = messages.filter { !$0.isError }
        let lastUserID = validMessages.last(where: { $0.role == .user })?.id
        let effectiveThinkingMode: LLMThinkingMode = disableThinkingOverride ? .disabled : provider.thinkingMode

        func composedText(for msg: ChatMessage) -> String {
            let base = (msg.id == lastUserID && systemPromptOverride == nil)
                ? provider.applyUserTemplate(to: msg.content)
                : msg.content
            guard !msg.fileAttachments.isEmpty else { return base }
            var sections: [String] = []
            for file in msg.fileAttachments {
                if let extracted = fileTextProvider(file), !extracted.isEmpty {
                    let meta = file.isPDF && file.pageCount != nil ? "（\(file.pageCount!)页）" : ""
                    sections.append("【附件文档：\(file.displayName)\(meta)】\n\(extracted)\n【附件结束】")
                } else {
                    sections.append("【附件文档：\(file.displayName)】")
                }
            }
            let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedBase.isEmpty {
                sections.append(trimmedBase)
            } else {
                sections.append("请阅读并分析以上附件文档内容。")
            }
            return sections.joined(separator: "\n\n")
        }

        let bodyObj: [String: Any]

        switch provider.apiProtocol {
        case .openAIChatCompletions:
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            var apiMessages: [[String: Any]] = []
            if !sysPrompt.isEmpty {
                apiMessages.append(["role": "system", "content": sysPrompt])
            }
            for msg in validMessages {
                let text = composedText(for: msg)
                if msg.role == .user && !msg.attachments.isEmpty {
                    var parts: [[String: Any]] = []
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        parts.append(["type": "text", "text": text])
                    }
                    for att in msg.attachments {
                        if let b64 = imageBase64Provider(att) {
                            parts.append([
                                "type": "image_url",
                                "image_url": ["url": "data:\(att.mimeType);base64,\(b64)"]
                            ])
                        }
                    }
                    apiMessages.append(["role": "user", "content": parts])
                } else {
                    apiMessages.append(["role": msg.role.rawValue, "content": text])
                }
            }

            // Append prior ReAct tool turns (assistant tool_calls -> tool observation messages)
            for turn in reactTurns {
                let rawCalls: [[String: Any]] = turn.toolCalls.map { call in
                    [
                        "id": call.id,
                        "type": "function",
                        "function": [
                            "name": call.name,
                            "arguments": call.argumentsJSON
                        ]
                    ]
                }
                var assistantTurn: [String: Any] = [
                    "role": "assistant",
                    "tool_calls": rawCalls
                ]
                assistantTurn["content"] = turn.assistantText.isEmpty ? NSNull() : turn.assistantText
                // DeepSeek thinking models require `reasoning_content` on assistant tool-call turns
                if !turn.assistantReasoning.isEmpty {
                    assistantTurn["reasoning_content"] = turn.assistantReasoning
                }
                apiMessages.append(assistantTurn)

                for res in turn.toolResults {
                    apiMessages.append([
                        "role": "tool",
                        "tool_call_id": res.callID,
                        "content": res.output
                    ])
                }
            }

            var payload: [String: Any] = [
                "model": model,
                "messages": apiMessages,
                "stream": stream
            ]
            if stream && includeStreamUsage {
                payload["stream_options"] = ["include_usage": true]
            }
            if let maxTokensOverride {
                payload["max_tokens"] = maxTokensOverride
            }
            if systemPromptOverride == nil {
                if enableDeepSeekNativeWebTools {
                    payload["tools"] = [
                        ["type": "deepseek_web_search"],
                        ["type": "deepseek_read_url"]
                    ]
                } else if enableGenericWebTools {
                    payload["tools"] = genericWebToolsSchema(for: .openAIChatCompletions)
                }
            }
            switch effectiveThinkingMode {
            case .default:
                break
            case .enabled:
                if enableDeepSeekNativeWebTools {
                    payload["thinking"] = ["type": "enabled"]
                } else {
                    payload["reasoning_effort"] = "high"
                }
            case .disabled:
                if !disableThinkingOverride {
                    if enableDeepSeekNativeWebTools {
                        payload["thinking"] = ["type": "disabled"]
                    } else {
                        payload["reasoning_effort"] = "none"
                    }
                }
            }
            bodyObj = payload

        case .openAIResponses:
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            var inputItems: [[String: Any]] = []
            for msg in validMessages {
                let text = composedText(for: msg)
                var contentParts: [[String: Any]] = []
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    contentParts.append([
                        "type": msg.role == .user ? "input_text" : "output_text",
                        "text": text
                    ])
                }
                if msg.role == .user {
                    for att in msg.attachments {
                        if let b64 = imageBase64Provider(att) {
                            contentParts.append([
                                "type": "input_image",
                                "image_url": "data:\(att.mimeType);base64,\(b64)"
                            ])
                        }
                    }
                }
                if !contentParts.isEmpty {
                    inputItems.append([
                        "role": msg.role.rawValue,
                        "content": contentParts
                    ])
                }
            }

            // Append prior ReAct tool turns for Responses API
            for turn in reactTurns {
                for call in turn.toolCalls {
                    inputItems.append([
                        "type": "function_call",
                        "call_id": call.id,
                        "name": call.name,
                        "arguments": call.argumentsJSON
                    ])
                }
                for res in turn.toolResults {
                    inputItems.append([
                        "type": "function_call_output",
                        "call_id": res.callID,
                        "output": res.output
                    ])
                }
            }

            var payload: [String: Any] = [
                "model": model,
                "input": inputItems,
                "stream": stream
            ]
            if !sysPrompt.isEmpty {
                payload["instructions"] = sysPrompt
            }
            if let maxTokensOverride {
                payload["max_output_tokens"] = maxTokensOverride
            }
            if systemPromptOverride == nil {
                if enableDeepSeekNativeWebTools {
                    payload["tools"] = [
                        ["type": "deepseek_web_search"],
                        ["type": "deepseek_read_url"]
                    ]
                } else if enableGenericWebTools {
                    payload["tools"] = genericWebToolsSchema(for: .openAIResponses)
                }
            }
            switch effectiveThinkingMode {
            case .default:
                break
            case .enabled:
                payload["reasoning"] = ["effort": "high", "summary": "auto"]
            case .disabled:
                if !disableThinkingOverride {
                    payload["reasoning"] = ["effort": "low"]
                }
            }
            bodyObj = payload

        case .anthropicMessages:
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

            var apiMessages: [[String: Any]] = []
            for msg in validMessages {
                let text = composedText(for: msg)
                if msg.role == .user && !msg.attachments.isEmpty {
                    var blocks: [[String: Any]] = []
                    for att in msg.attachments {
                        if let b64 = imageBase64Provider(att) {
                            blocks.append([
                                "type": "image",
                                "source": [
                                    "type": "base64",
                                    "media_type": att.mimeType,
                                    "data": b64
                                ]
                            ])
                        }
                    }
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append(["type": "text", "text": text])
                    }
                    apiMessages.append(["role": "user", "content": blocks])
                } else {
                    apiMessages.append(["role": msg.role.rawValue, "content": text])
                }
            }

            // Append prior ReAct tool turns for Anthropic Messages API
            for turn in reactTurns {
                var assistantBlocks: [[String: Any]] = []
                if !turn.assistantText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    assistantBlocks.append(["type": "text", "text": turn.assistantText])
                }
                for call in turn.toolCalls {
                    let inputDict = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
                    assistantBlocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": inputDict
                    ])
                }
                apiMessages.append(["role": "assistant", "content": assistantBlocks])

                let toolResultBlocks: [[String: Any]] = turn.toolResults.map { res in
                    [
                        "type": "tool_result",
                        "tool_use_id": res.callID,
                        "content": res.output
                    ]
                }
                apiMessages.append(["role": "user", "content": toolResultBlocks])
            }

            let baseMaxTokens = maxTokensOverride ?? (effectiveThinkingMode == .enabled ? 8192 : 4096)
            var payload: [String: Any] = [
                "model": model,
                "max_tokens": baseMaxTokens,
                "messages": apiMessages,
                "stream": stream
            ]
            if !sysPrompt.isEmpty {
                payload["system"] = sysPrompt
            }
            if systemPromptOverride == nil {
                if enableDeepSeekNativeWebTools {
                    payload["tools"] = [
                        ["type": "deepseek_web_search", "name": "deepseek_web_search"],
                        ["type": "deepseek_read_url", "name": "deepseek_read_url"]
                    ]
                } else if enableGenericWebTools {
                    payload["tools"] = genericWebToolsSchema(for: .anthropicMessages)
                }
            }
            if maxTokensOverride == nil && !disableThinkingOverride {
                switch effectiveThinkingMode {
                case .default:
                    break
                case .enabled:
                    payload["thinking"] = [
                        "type": "enabled",
                        "budget_tokens": 4096
                    ]
                case .disabled:
                    payload["thinking"] = ["type": "disabled"]
                }
            }
            bodyObj = payload
        }

        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        return req
    }

    static func genericWebToolsSchema(for apiProtocol: LLMAPIProtocol) -> [[String: Any]] {
        let searchParams: [String: Any] = [
            "type": "object",
            "properties": [
                "query": [
                    "type": "string",
                    "description": "搜索关键词（1-128 字符，支持 site:、after:、lang: 等搜索语法）"
                ],
                "count": [
                    "type": "integer",
                    "description": "返回结果条数（1-10，默认 5）"
                ]
            ],
            "required": ["query"]
        ]
        let fetchParams: [String: Any] = [
            "type": "object",
            "properties": [
                "url": [
                    "type": "string",
                    "description": "需要读取正文内容的完整 http/https 网页链接"
                ]
            ],
            "required": ["url"]
        ]

        switch apiProtocol {
        case .openAIChatCompletions:
            return [
                [
                    "type": "function",
                    "function": [
                        "name": "web_search",
                        "description": "调用 DeepSeek 搜索引擎实时检索最新网页信息，返回结构化标题、摘要和链接。",
                        "parameters": searchParams
                    ]
                ],
                [
                    "type": "function",
                    "function": [
                        "name": "web_fetch",
                        "description": "抓取单个网页链接的 Markdown 正文内容，适合深入阅读搜索结果或用户提供的网址。",
                        "parameters": fetchParams
                    ]
                ]
            ]

        case .openAIResponses:
            return [
                [
                    "type": "function",
                    "name": "web_search",
                    "description": "调用 DeepSeek 搜索引擎实时检索最新网页信息，返回结构化标题、摘要和链接。",
                    "parameters": searchParams
                ],
                [
                    "type": "function",
                    "name": "web_fetch",
                    "description": "抓取单个网页链接的 Markdown 正文内容，适合深入阅读搜索结果或用户提供的网址。",
                    "parameters": fetchParams
                ]
            ]

        case .anthropicMessages:
            return [
                [
                    "name": "web_search",
                    "description": "调用 DeepSeek 搜索引擎实时检索最新网页信息，返回结构化标题、摘要和链接。",
                    "input_schema": searchParams
                ],
                [
                    "name": "web_fetch",
                    "description": "抓取单个网页链接的 Markdown 正文内容，适合深入阅读搜索结果或用户提供的网址。",
                    "input_schema": fetchParams
                ]
            ]
        }
    }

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
        }
    }

    /// Parses a non-streaming JSON response across all 3 protocols (content, reasoning, usage, & tool calls).
    static func parseNonStreamingResponse(
        _ data: Data,
        protocol apiProtocol: LLMAPIProtocol
    ) -> (content: String, reasoning: String, usage: ChatTokenUsage?, toolCalls: [LLMCompletedToolCall]) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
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
        }
    }

    private static func parseUsageDict(_ usage: [String: Any]?) -> ChatTokenUsage? {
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

    private static func executeStreamChat(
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

    // MARK: - DeepSeek Generic Search & Fetch Tools API (/v1/tools/search & /v1/tools/fetch)

    private static func normalizedDeepSeekToolsRoot(_ baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBase = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        let root = cleanBase.hasSuffix("/v1") ? String(cleanBase.dropLast(3)) : cleanBase
        return root.isEmpty ? "https://api.deepseek.com" : root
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

    private static func fallbackUsage(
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
}
