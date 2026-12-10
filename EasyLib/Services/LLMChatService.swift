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
    static func endpointURL(for provider: LLMProviderConfig, stream: Bool = true) throws -> URL {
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
        case .googleGemini:
            let rawModel = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let strippedModel = rawModel.hasPrefix("models/") ? String(rawModel.dropFirst(7)) : rawModel
            guard !strippedModel.isEmpty else { throw LLMChatError.missingModel }
            if normalized.contains(":generateContent") || normalized.contains(":streamGenerateContent") {
                targetString = normalized
            } else {
                let modelsBase = normalized.hasSuffix("/models") ? normalized : "\(normalized)/models"
                let encodedModel = strippedModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? strippedModel
                let action = stream ? ":streamGenerateContent?alt=sse" : ":generateContent"
                targetString = "\(modelsBase)/\(encodedModel)\(action)"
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

    /// Builds a protocol-compliant URLRequest for OpenAI Chat Completions, OpenAI Responses, Anthropic Messages, or Google Gemini.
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

        let url = try endpointURL(for: provider, stream: stream)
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

        case .googleGemini:
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            var contents: [[String: Any]] = []
            for msg in validMessages {
                var parts: [[String: Any]] = []
                if msg.role == .user {
                    for att in msg.attachments {
                        if let b64 = imageBase64Provider(att) {
                            parts.append([
                                "inlineData": [
                                    "mimeType": att.mimeType,
                                    "data": b64
                                ]
                            ])
                        }
                    }
                }
                let text = composedText(for: msg)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parts.append(["text": text])
                }
                if !parts.isEmpty {
                    contents.append([
                        "role": msg.role == .user ? "user" : "model",
                        "parts": parts
                    ])
                }
            }

            for turn in reactTurns {
                var modelParts: [[String: Any]] = []
                if !turn.assistantText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    modelParts.append(["text": turn.assistantText])
                }
                for call in turn.toolCalls {
                    let argsObj = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
                    modelParts.append([
                        "functionCall": [
                            "id": call.id,
                            "name": call.name,
                            "args": argsObj
                        ]
                    ])
                }
                if !modelParts.isEmpty {
                    contents.append([
                        "role": "model",
                        "parts": modelParts
                    ])
                }

                let responseParts: [[String: Any]] = turn.toolResults.map { res in
                    [
                        "functionResponse": [
                            "id": res.callID,
                            "name": res.toolName,
                            "response": ["result": res.output]
                        ]
                    ]
                }
                if !responseParts.isEmpty {
                    contents.append([
                        "role": "user",
                        "parts": responseParts
                    ])
                }
            }

            var payload: [String: Any] = [
                "contents": contents
            ]
            if !sysPrompt.isEmpty {
                payload["systemInstruction"] = [
                    "parts": [["text": sysPrompt]]
                ]
            }
            if systemPromptOverride == nil && enableGenericWebTools {
                payload["tools"] = genericWebToolsSchema(for: .googleGemini)
            }
            var generationConfig: [String: Any] = [:]
            if let maxTokensOverride {
                generationConfig["maxOutputTokens"] = maxTokensOverride
            }
            if maxTokensOverride == nil && !disableThinkingOverride {
                switch effectiveThinkingMode {
                case .default:
                    break
                case .enabled:
                    generationConfig["thinkingConfig"] = ["includeThoughts": true]
                case .disabled:
                    generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
                }
            }
            if !generationConfig.isEmpty {
                payload["generationConfig"] = generationConfig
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

        case .googleGemini:
            return [
                [
                    "functionDeclarations": [
                        [
                            "name": "web_search",
                            "description": "调用 DeepSeek 搜索引擎实时检索最新网页信息，返回结构化标题、摘要和链接。",
                            "parameters": searchParams
                        ],
                        [
                            "name": "web_fetch",
                            "description": "抓取单个网页链接的 Markdown 正文内容，适合深入阅读搜索结果或用户提供的网址。",
                            "parameters": fetchParams
                        ]
                    ]
                ]
            ]
        }
    }
}
