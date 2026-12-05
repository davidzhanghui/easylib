import Foundation
import Observation
import PDFKit
import UIKit

enum LLMAPIProtocol: String, Codable, CaseIterable, Identifiable {
    case openAIChatCompletions = "openai_chat_completions"
    case openAIResponses = "openai_responses"
    case anthropicMessages = "anthropic_messages"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAIChatCompletions: return "Chat Completions"
        case .openAIResponses: return "Responses"
        case .anthropicMessages: return "Anthropic"
        }
    }

    var fullTitle: String {
        switch self {
        case .openAIChatCompletions: return "OpenAI Chat Completions"
        case .openAIResponses: return "OpenAI Responses"
        case .anthropicMessages: return "Anthropic Messages"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAIChatCompletions, .openAIResponses:
            return "https://api.openai.com/v1"
        case .anthropicMessages:
            return "https://api.anthropic.com/v1"
        }
    }

    var defaultModelPlaceholder: String {
        switch self {
        case .openAIChatCompletions: return "gpt-4o / deepseek-chat"
        case .openAIResponses: return "gpt-5 / o3"
        case .anthropicMessages: return "claude-sonnet-4-5"
        }
    }
}

enum LLMThinkingMode: String, Codable, CaseIterable, Identifiable {
    case `default` = "default"
    case enabled = "enabled"
    case disabled = "disabled"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .default: return "默认"
        case .enabled: return "开启"
        case .disabled: return "关闭"
        }
    }
}

struct LLMProviderConfig: Codable, Identifiable, Equatable {
    var id: UUID
    var isEnabled: Bool
    var name: String
    var apiProtocol: LLMAPIProtocol
    var baseURL: String
    var model: String
    var apiKey: String
    var thinkingMode: LLMThinkingMode
    var systemPrompt: String
    var userPromptTemplate: String

    init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        name: String = "新模型配置",
        apiProtocol: LLMAPIProtocol = .openAIChatCompletions,
        baseURL: String = "https://api.openai.com/v1",
        model: String = "gpt-4o-mini",
        apiKey: String = "",
        thinkingMode: LLMThinkingMode = .default,
        systemPrompt: String = "",
        userPromptTemplate: String = ""
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.name = name
        self.apiProtocol = apiProtocol
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.thinkingMode = thinkingMode
        self.systemPrompt = systemPrompt
        self.userPromptTemplate = userPromptTemplate
    }

    var summaryLine: String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty && !u.isEmpty {
            return "\(m) · \(u)"
        }
        return !m.isEmpty ? m : (!u.isEmpty ? u : apiProtocol.fullTitle)
    }

    var isDeepSeekOfficialEndpoint: Bool {
        let host = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() ?? ""
        return host == "api.deepseek.com" || host.hasSuffix(".deepseek.com")
    }

    var supportsDeepSeekNativeWebTools: Bool {
        isDeepSeekOfficialEndpoint && model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().contains("flash")
    }

    func applyUserTemplate(to rawText: String) -> String {
        let tpl = userPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tpl.isEmpty else { return rawText }
        if tpl.contains("{$input}") {
            return tpl.replacingOccurrences(of: "{$input}", with: rawText)
        }
        if tpl.contains("{$query.text}") {
            return tpl.replacingOccurrences(of: "{$query.text}", with: rawText)
        }
        return "\(tpl)\n\n\(rawText)"
    }
}

enum ChatRole: String, Codable {
    case user
    case assistant
}

struct ChatImageAttachment: Codable, Identifiable, Equatable {
    let id: UUID
    let fileName: String
    let mimeType: String

    init(id: UUID = UUID(), fileName: String, mimeType: String = "image/jpeg") {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
    }
}

struct ChatFileAttachment: Codable, Identifiable, Equatable {
    let id: UUID
    let displayName: String
    let fileExtension: String
    let textFileName: String
    let fileSizeBytes: Int64
    let characterCount: Int
    let pageCount: Int?

    init(
        id: UUID = UUID(),
        displayName: String,
        fileExtension: String,
        textFileName: String,
        fileSizeBytes: Int64,
        characterCount: Int,
        pageCount: Int? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.fileExtension = fileExtension
        self.textFileName = textFileName
        self.fileSizeBytes = fileSizeBytes
        self.characterCount = characterCount
        self.pageCount = pageCount
    }

    var isPDF: Bool {
        fileExtension.lowercased() == "pdf"
    }

    var isMarkdown: Bool {
        let ext = fileExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    var subtitleText: String {
        if let pageCount, isPDF {
            return "\(pageCount) 页 · \(formattedSize)"
        }
        let kindTag = isMarkdown ? "MD · " : ""
        return "\(kindTag)\(characterCount.formatted(.number)) 字 · \(formattedSize)"
    }
}

enum ChatFileAttachmentError: LocalizedError {
    case unsupportedFormat
    case unreadableFile
    case emptyExtractedText(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return "目前仅支持上传 PDF、Markdown 和 TXT 文档"
        case .unreadableFile:
            return "无法读取所选文档"
        case .emptyExtractedText(let name):
            return "《\(name)》未能提取到可阅读的文本内容（可能是纯扫描图片 PDF）"
        }
    }
}

struct ChatTokenUsage: Codable, Equatable {
    var promptTokens: Int
    var completionTokens: Int
    var totalTokens: Int
    var isEstimated: Bool

    init(
        promptTokens: Int = 0,
        completionTokens: Int = 0,
        totalTokens: Int? = nil,
        isEstimated: Bool = false
    ) {
        let p = max(0, promptTokens)
        let c = max(0, completionTokens)
        self.promptTokens = p
        self.completionTokens = c
        self.totalTokens = max(0, totalTokens ?? (p + c))
        self.isEstimated = isEstimated
    }

    var isEmpty: Bool {
        promptTokens == 0 && completionTokens == 0 && totalTokens == 0
    }
}

enum ChatWebSearchMode: String, Codable, CaseIterable, Identifiable {
    case auto = "auto"
    case genericAPI = "generic_api"
    case deepseekNative = "deepseek_native"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "智能自动"
        case .genericAPI: return "通用 Search"
        case .deepseekNative: return "DeepSeek 原生"
        }
    }

    var shortBadge: String {
        switch self {
        case .auto: return "自动"
        case .genericAPI: return "通用"
        case .deepseekNative: return "原生"
        }
    }
}

enum ChatVoiceInputEngine: String, Codable, CaseIterable, Identifiable {
    case appleSystem = "apple_system"
    case deepSeekASR = "deepseek_asr"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .appleSystem: return "iOS 系统实时（免费）"
        case .deepSeekASR: return "DeepSeek ASR"
        }
    }

    var shortName: String {
        switch self {
        case .appleSystem: return "系统实时"
        case .deepSeekASR: return "DeepSeek ASR"
        }
    }
}

enum DeepSeekTTSVoice: String, Codable, CaseIterable, Identifiable {
    case stella = "stella"
    case tide = "tide"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stella: return "海星 · 女声"
        case .tide: return "暗潮 · 男声"
        }
    }
}

struct DeepSeekToolsConfig: Codable, Equatable {
    var apiKey: String
    var baseURL: String
    var searchMode: ChatWebSearchMode
    var searchResultCount: Int
    var voiceInputEngine: ChatVoiceInputEngine
    var ttsVoice: DeepSeekTTSVoice

    init(
        apiKey: String = "",
        baseURL: String = "https://api.deepseek.com",
        searchMode: ChatWebSearchMode = .auto,
        searchResultCount: Int = 5,
        voiceInputEngine: ChatVoiceInputEngine = .appleSystem,
        ttsVoice: DeepSeekTTSVoice = .stella
    ) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.searchMode = searchMode
        self.searchResultCount = min(max(1, searchResultCount), 10)
        self.voiceInputEngine = voiceInputEngine
        self.ttsVoice = ttsVoice
    }

    private enum CodingKeys: String, CodingKey {
        case apiKey, baseURL, searchMode, searchResultCount, voiceInputEngine, ttsVoice
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.deepseek.com"
        searchMode = try c.decodeIfPresent(ChatWebSearchMode.self, forKey: .searchMode) ?? .auto
        searchResultCount = min(max(1, try c.decodeIfPresent(Int.self, forKey: .searchResultCount) ?? 5), 10)
        voiceInputEngine = try c.decodeIfPresent(ChatVoiceInputEngine.self, forKey: .voiceInputEngine) ?? .appleSystem
        ttsVoice = try c.decodeIfPresent(DeepSeekTTSVoice.self, forKey: .ttsVoice) ?? .stella
    }
}

struct ChatWebSource: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let url: String
    let siteName: String?
    let snippet: String?

    init(
        id: UUID = UUID(),
        title: String,
        url: String,
        siteName: String? = nil,
        snippet: String? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.siteName = siteName
        self.snippet = snippet
    }
}

struct ChatMessage: Codable, Identifiable, Equatable {
    let id: UUID
    let role: ChatRole
    var content: String
    var reasoningContent: String
    var attachments: [ChatImageAttachment]
    var fileAttachments: [ChatFileAttachment]
    var webSources: [ChatWebSource]
    var modelName: String?
    var createdAt: Date
    var isError: Bool
    var tokenUsage: ChatTokenUsage?
    var durationSeconds: Double?

    init(
        id: UUID = UUID(),
        role: ChatRole,
        content: String,
        reasoningContent: String = "",
        attachments: [ChatImageAttachment] = [],
        fileAttachments: [ChatFileAttachment] = [],
        webSources: [ChatWebSource] = [],
        modelName: String? = nil,
        createdAt: Date = Date(),
        isError: Bool = false,
        tokenUsage: ChatTokenUsage? = nil,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.attachments = attachments
        self.fileAttachments = fileAttachments
        self.webSources = webSources
        self.modelName = modelName
        self.createdAt = createdAt
        self.isError = isError
        self.tokenUsage = tokenUsage
        self.durationSeconds = durationSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, content, reasoningContent, attachments, fileAttachments, webSources, modelName, createdAt, isError, tokenUsage, durationSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        role = try c.decode(ChatRole.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        reasoningContent = try c.decodeIfPresent(String.self, forKey: .reasoningContent) ?? ""
        attachments = try c.decodeIfPresent([ChatImageAttachment].self, forKey: .attachments) ?? []
        fileAttachments = try c.decodeIfPresent([ChatFileAttachment].self, forKey: .fileAttachments) ?? []
        webSources = try c.decodeIfPresent([ChatWebSource].self, forKey: .webSources) ?? []
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? false
        tokenUsage = try c.decodeIfPresent(ChatTokenUsage.self, forKey: .tokenUsage)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
    }
}

struct ChatConversation: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var providerID: UUID?
    var isPinned: Bool
    var messages: [ChatMessage]
    let createdAt: Date
    var updatedAt: Date
    var compressedContext: String?
    var compressedThroughMessageCount: Int
    var lastKnownPromptTokens: Int
    var lastPromptMeasuredAtMessageCount: Int
    var compressionCount: Int
    var hasLLMTitle: Bool
    var isTitleManuallyEdited: Bool
    var exportedIdeaFingerprint: String?
    var exportedTaskFingerprint: String?

    init(
        id: UUID = UUID(),
        title: String = "新对话",
        providerID: UUID? = nil,
        isPinned: Bool = false,
        messages: [ChatMessage] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        compressedContext: String? = nil,
        compressedThroughMessageCount: Int = 0,
        lastKnownPromptTokens: Int = 0,
        lastPromptMeasuredAtMessageCount: Int = 0,
        compressionCount: Int = 0,
        hasLLMTitle: Bool = false,
        isTitleManuallyEdited: Bool = false,
        exportedIdeaFingerprint: String? = nil,
        exportedTaskFingerprint: String? = nil
    ) {
        self.id = id
        self.title = title
        self.providerID = providerID
        self.isPinned = isPinned
        self.messages = messages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.compressedContext = compressedContext
        self.compressedThroughMessageCount = compressedThroughMessageCount
        self.lastKnownPromptTokens = lastKnownPromptTokens
        self.lastPromptMeasuredAtMessageCount = lastPromptMeasuredAtMessageCount
        self.compressionCount = compressionCount
        self.hasLLMTitle = hasLLMTitle
        self.isTitleManuallyEdited = isTitleManuallyEdited
        self.exportedIdeaFingerprint = exportedIdeaFingerprint
        self.exportedTaskFingerprint = exportedTaskFingerprint
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, providerID, isPinned, messages, createdAt, updatedAt
        case compressedContext, compressedThroughMessageCount
        case lastKnownPromptTokens, lastPromptMeasuredAtMessageCount
        case compressionCount, hasLLMTitle, isTitleManuallyEdited
        case exportedIdeaFingerprint, exportedTaskFingerprint
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        providerID = try c.decodeIfPresent(UUID.self, forKey: .providerID)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        compressedContext = try c.decodeIfPresent(String.self, forKey: .compressedContext)
        compressedThroughMessageCount = try c.decodeIfPresent(Int.self, forKey: .compressedThroughMessageCount) ?? 0
        lastKnownPromptTokens = try c.decodeIfPresent(Int.self, forKey: .lastKnownPromptTokens) ?? 0
        lastPromptMeasuredAtMessageCount = try c.decodeIfPresent(Int.self, forKey: .lastPromptMeasuredAtMessageCount) ?? 0
        compressionCount = try c.decodeIfPresent(Int.self, forKey: .compressionCount) ?? 0
        hasLLMTitle = try c.decodeIfPresent(Bool.self, forKey: .hasLLMTitle) ?? false
        isTitleManuallyEdited = try c.decodeIfPresent(Bool.self, forKey: .isTitleManuallyEdited) ?? false
        exportedIdeaFingerprint = try c.decodeIfPresent(String.self, forKey: .exportedIdeaFingerprint)
        exportedTaskFingerprint = try c.decodeIfPresent(String.self, forKey: .exportedTaskFingerprint)
    }

    var previewText: String {
        guard let last = messages.last else { return "暂无消息" }
        let cleaned = last.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            return cleaned.replacingOccurrences(of: "\n", with: " ")
        }
        if !last.attachments.isEmpty {
            return "[图片 ×\(last.attachments.count)]"
        }
        if !last.fileAttachments.isEmpty {
            let names = last.fileAttachments.map(\.displayName).joined(separator: "、")
            return "[文档：\(names)]"
        }
        return "暂无消息"
    }

    /// Formats the conversation as clean Markdown text suitable for QuickNote (灵感 / 待办).
    func formattedForQuickNote(kind: QuickNoteKind) -> String {
        let validMessages = messages.filter { !$0.isError }
        guard !validMessages.isEmpty else { return title }

        if kind == .task {
            // Prefer the last assistant reply if available, else join user prompts concisely
            if let lastAssistant = validMessages.last(where: { $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                let body = lastAssistant.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return "【\(title)】\n\(body)"
            }
        }

        var parts: [String] = ["【\(title)】"]
        for msg in validMessages {
            let roleLabel = msg.role == .user ? "问" : "答"
            let trimmed = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                parts.append("\(roleLabel)：\(trimmed)")
            } else if !msg.attachments.isEmpty {
                parts.append("\(roleLabel)：[附带 \(msg.attachments.count) 张图片]")
            } else if !msg.fileAttachments.isEmpty {
                let names = msg.fileAttachments.map(\.displayName).joined(separator: "、")
                parts.append("\(roleLabel)：[附带文档：\(names)]")
            }
        }
        return parts.joined(separator: "\n\n")
    }
}

// MARK: - Context Token Estimation & 200k Auto-Compression Helper

enum ChatContextHelper {
    /// Automatic LLM context compression threshold (200,000 tokens).
    static let autoCompressionThresholdTokens = 200_000

    /// Lightweight CJK-aware token estimator used both as usage fallback and pre-send context sizing.
    static func estimateTokens(for text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var nonASCIICount = 0
        var asciiCount = 0
        for scalar in text.unicodeScalars {
            if scalar.value > 0x7F {
                nonASCIICount += 1
            } else {
                asciiCount += 1
            }
        }
        let estimated = Double(nonASCIICount) * 0.72 + Double(asciiCount) / 3.8
        return max(1, Int(ceil(estimated)))
    }

    static func estimateTokens(
        for messages: [ChatMessage],
        compressedContext: String? = nil,
        systemPrompt: String = ""
    ) -> Int {
        var total = 0
        if !systemPrompt.isEmpty {
            total += estimateTokens(for: systemPrompt) + 8
        }
        if let compressedContext, !compressedContext.isEmpty {
            total += estimateTokens(for: compressedContext) + 24
        }
        for msg in messages where !msg.isError {
            total += 6
            total += estimateTokens(for: msg.content)
            total += msg.attachments.count * 1_000
            for file in msg.fileAttachments {
                // Estimate tokens for extracted document text (~0.65 token per character)
                total += max(16, Int(ceil(Double(min(file.characterCount, 120_000)) * 0.65)))
            }
        }
        return total
    }

    /// Returns the active (uncompressed) message slice to send alongside `conversation.compressedContext`.
    static func activeContextMessages(for conversation: ChatConversation) -> [ChatMessage] {
        let start = min(max(0, conversation.compressedThroughMessageCount), conversation.messages.count)
        return conversation.messages[start...].filter {
            !$0.isError && (!$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.attachments.isEmpty || !$0.fileAttachments.isEmpty)
        }
    }

    /// Estimates the total prompt tokens that will be sent on the next request,
    /// anchoring on the last API-reported prompt_tokens when available.
    static func estimatedActiveContextTokens(
        for conversation: ChatConversation,
        systemPrompt: String = ""
    ) -> Int {
        let active = activeContextMessages(for: conversation)
        let directEstimate = estimateTokens(
            for: active,
            compressedContext: conversation.compressedContext,
            systemPrompt: systemPrompt
        )

        if conversation.lastKnownPromptTokens > 0,
           conversation.lastPromptMeasuredAtMessageCount > conversation.compressedThroughMessageCount,
           conversation.lastPromptMeasuredAtMessageCount <= conversation.messages.count {
            let newlyAdded = Array(conversation.messages[conversation.lastPromptMeasuredAtMessageCount...])
            let anchored = conversation.lastKnownPromptTokens + estimateTokens(for: newlyAdded)
            return max(directEstimate, anchored)
        }
        return directEstimate
    }

    /// Determines whether the conversation needs automatic context compression and returns the messages to fold.
    static func compressionPlan(
        for conversation: ChatConversation,
        systemPrompt: String = "",
        threshold: Int = autoCompressionThresholdTokens,
        keepRecentMessages: Int = 2
    ) -> (toCompress: [ChatMessage], newCompressedThroughCount: Int)? {
        let currentTokens = estimatedActiveContextTokens(for: conversation, systemPrompt: systemPrompt)
        guard currentTokens > threshold else { return nil }

        let start = min(max(0, conversation.compressedThroughMessageCount), conversation.messages.count)
        let totalCount = conversation.messages.count
        let activeCount = totalCount - start
        guard activeCount >= 2 else { return nil }

        // Always keep at least the latest user message untouched so the LLM directly answers it
        let effectiveKeep = min(max(1, keepRecentMessages), activeCount - 1)
        let cutIndex = totalCount - effectiveKeep
        guard cutIndex > start else { return nil }

        let toCompress = conversation.messages[start..<cutIndex].filter {
            !$0.isError && (!$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.attachments.isEmpty || !$0.fileAttachments.isEmpty)
        }
        guard !toCompress.isEmpty else { return nil }
        return (toCompress, cutIndex)
    }

    /// Builds the payload for manual `/compact`:
    /// If the conversation already has a compressed context, ONLY passes that compressed context
    /// plus any newer uncompressed turns (NEVER resends already-compressed raw messages).
    static func manualCompactPayload(
        for conversation: ChatConversation
    ) -> (existingSummary: String?, activeMessages: [ChatMessage], targetCompressedCount: Int)? {
        let existing = conversation.compressedContext?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExisting = (existing?.isEmpty == false)
        let active = activeContextMessages(for: conversation)
        guard hasExisting || !active.isEmpty else { return nil }
        return (hasExisting ? existing : nil, active, conversation.messages.count)
    }

    static func sanitizeShortTitle(_ raw: String, maxLength: Int = 16) -> String {
        var cleaned = raw
            .replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? raw

        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimChars = CharacterSet(charactersIn: "\"'“”‘’《》【】「」『』#*-•:：。.,!！?？ ")
        cleaned = cleaned.trimmingCharacters(in: trimChars)

        if cleaned.count > maxLength {
            cleaned = String(cleaned.prefix(maxLength))
        }
        return cleaned
    }
}

// MARK: - Persistent Chat & LLM Configuration Store

@Observable
final class ChatStore {
    static let shared = ChatStore()

    private(set) var providers: [LLMProviderConfig] = []
    private(set) var conversations: [ChatConversation] = []
    private(set) var deepSeekToolsConfig: DeepSeekToolsConfig = DeepSeekToolsConfig()
    var activeConversationID: UUID?
    var selectedProviderID: UUID? {
        didSet { rememberSelectedProvider() }
    }

    private static let selectedProviderDefaultsKey = "AgentChat.selectedProviderID"

    private let baseDirectory: URL
    private let providersFileURL: URL
    private let conversationsFileURL: URL
    private let deepSeekToolsFileURL: URL
    private let attachmentsDirectoryURL: URL
    let ttsCacheDirectoryURL: URL

    init(baseDirectory: URL? = nil) {
        let root = baseDirectory ?? BookStoragePaths.documentsDirectory.appendingPathComponent("AgentChat", isDirectory: true)
        self.baseDirectory = root
        self.providersFileURL = root.appendingPathComponent("llm_providers.json")
        self.conversationsFileURL = root.appendingPathComponent("chat_conversations.json")
        self.deepSeekToolsFileURL = root.appendingPathComponent("deepseek_tools.json")
        self.attachmentsDirectoryURL = root.appendingPathComponent("Attachments", isDirectory: true)
        self.ttsCacheDirectoryURL = root.appendingPathComponent("TTSCache", isDirectory: true)

        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: attachmentsDirectoryURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: ttsCacheDirectoryURL, withIntermediateDirectories: true)

        load()
        DeepSeekAudioService.purgeExpiredTTSCache(in: ttsCacheDirectoryURL)
    }

    var enabledProviders: [LLMProviderConfig] {
        providers.filter(\.isEnabled)
    }

    var activeProvider: LLMProviderConfig? {
        if let selectedProviderID, let found = enabledProviders.first(where: { $0.id == selectedProviderID }) {
            return found
        }
        return enabledProviders.first ?? providers.first
    }

    var activeConversation: ChatConversation? {
        if let activeConversationID, let found = conversations.first(where: { $0.id == activeConversationID }) {
            return found
        }
        return conversations.first
    }

    var sortedConversations: [ChatConversation] {
        conversations.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    // MARK: - Provider Management

    @discardableResult
    func addProvider(_ config: LLMProviderConfig = LLMProviderConfig()) -> LLMProviderConfig {
        providers.append(config)
        if selectedProviderID == nil && config.isEnabled {
            selectedProviderID = config.id
        }
        saveProviders()
        rememberSelectedProvider()
        return config
    }

    func updateProvider(_ config: LLMProviderConfig) {
        guard let idx = providers.firstIndex(where: { $0.id == config.id }) else { return }
        providers[idx] = config
        if selectedProviderID == config.id && !config.isEnabled {
            selectedProviderID = enabledProviders.first?.id
        } else if selectedProviderID == nil && config.isEnabled {
            selectedProviderID = config.id
        }
        saveProviders()
        rememberSelectedProvider()
    }

    func deleteProvider(id: UUID) {
        providers.removeAll { $0.id == id }
        if selectedProviderID == id {
            selectedProviderID = enabledProviders.first?.id
        }
        saveProviders()
        rememberSelectedProvider()
        if let convID = activeConversationID,
           let idx = conversations.firstIndex(where: { $0.id == convID }),
           conversations[idx].providerID == id {
            conversations[idx].providerID = selectedProviderID
            saveConversations()
        }
    }

    /// 切换当前使用的模型，并把该选择写入当前会话，使每个会话记住自己的模型。
    func selectProvider(id: UUID) {
        guard enabledProviders.contains(where: { $0.id == id }) else { return }
        guard selectedProviderID != id else { return }

        selectedProviderID = id

        guard let convID = activeConversationID,
              let idx = conversations.firstIndex(where: { $0.id == convID }) else { return }
        if conversations[idx].providerID != id {
            conversations[idx].providerID = id
            saveConversations()
        }
    }

    private func rememberSelectedProvider() {
        let defaults = UserDefaults.standard
        if let id = selectedProviderID {
            defaults.set(id.uuidString, forKey: Self.selectedProviderDefaultsKey)
        } else {
            defaults.removeObject(forKey: Self.selectedProviderDefaultsKey)
        }
    }

    func moveProviderUp(id: UUID) {
        guard let idx = providers.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        providers.swapAt(idx, idx - 1)
        saveProviders()
    }

    func moveProviderDown(id: UUID) {
        guard let idx = providers.firstIndex(where: { $0.id == id }), idx < providers.count - 1 else { return }
        providers.swapAt(idx, idx + 1)
        saveProviders()
    }

    // MARK: - DeepSeek Web Tools Config

    func updateDeepSeekToolsConfig(_ config: DeepSeekToolsConfig) {
        var sanitized = config
        sanitized.searchResultCount = min(max(1, config.searchResultCount), 10)
        deepSeekToolsConfig = sanitized
        saveDeepSeekToolsConfig()
    }

    func resolvedDeepSeekToolsAPIKey(for provider: LLMProviderConfig?) -> String? {
        let dedicated = deepSeekToolsConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dedicated.isEmpty { return dedicated }
        if let provider, provider.isDeepSeekOfficialEndpoint {
            let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { return key }
        }
        return nil
    }

    func resolvedWebSearchMode(for provider: LLMProviderConfig) -> ChatWebSearchMode {
        switch deepSeekToolsConfig.searchMode {
        case .auto:
            return provider.supportsDeepSeekNativeWebTools ? .deepseekNative : .genericAPI
        case .genericAPI:
            return .genericAPI
        case .deepseekNative:
            return .deepseekNative
        }
    }

    // MARK: - Conversation Management

    @discardableResult
    func createConversation(title: String = "新对话", providerID: UUID? = nil) -> ChatConversation {
        let conv = ChatConversation(
            title: title,
            providerID: providerID ?? selectedProviderID ?? activeProvider?.id
        )
        conversations.insert(conv, at: 0)
        activeConversationID = conv.id
        saveConversations()
        return conv
    }

    func ensureActiveConversation() -> ChatConversation {
        if let current = activeConversation {
            activeConversationID = current.id
            return current
        }
        return createConversation()
    }

    func selectConversation(id: UUID) {
        guard let conv = conversations.first(where: { $0.id == id }) else { return }
        activeConversationID = conv.id
        if let pid = conv.providerID, enabledProviders.contains(where: { $0.id == pid }) {
            selectedProviderID = pid
        }
    }

    func renameConversation(id: UUID, title: String) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].title = cleaned
        conversations[idx].isTitleManuallyEdited = true
        conversations[idx].updatedAt = Date()
        saveConversations()
    }

    func markLLMTitleAttempted(id: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].hasLLMTitle = true
        saveConversations()
    }

    func applyGeneratedTitle(id: UUID, title: String) {
        let cleaned = ChatContextHelper.sanitizeShortTitle(title, maxLength: 16)
        guard !cleaned.isEmpty, let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        guard !conversations[idx].isTitleManuallyEdited else { return }
        conversations[idx].title = cleaned
        conversations[idx].hasLLMTitle = true
        saveConversations()
    }

    @discardableResult
    func forkConversation(id: UUID) -> ChatConversation? {
        guard let source = conversations.first(where: { $0.id == id }) else { return nil }
        let baseTitle = source.title.hasSuffix("· 分支")
            ? source.title
            : "\(ChatContextHelper.sanitizeShortTitle(source.title, maxLength: 12)) · 分支"

        // Deep-copy messages and attachment files so branches are fully independent on delete
        let clonedMessages: [ChatMessage] = source.messages.map { msg in
            let clonedImages: [ChatImageAttachment] = msg.attachments.map { att in
                let newID = UUID()
                let ext = (att.fileName as NSString).pathExtension
                let newFileName = ext.isEmpty ? newID.uuidString : "\(newID.uuidString).\(ext)"
                let srcURL = attachmentURL(for: att)
                let dstURL = attachmentsDirectoryURL.appendingPathComponent(newFileName)
                try? FileManager.default.copyItem(at: srcURL, to: dstURL)
                return ChatImageAttachment(id: newID, fileName: newFileName, mimeType: att.mimeType)
            }
            let clonedFiles: [ChatFileAttachment] = msg.fileAttachments.map { file in
                let newID = UUID()
                let newTextFile = "\(newID.uuidString).txt"
                let srcURL = fileAttachmentTextURL(for: file)
                let dstURL = attachmentsDirectoryURL.appendingPathComponent(newTextFile)
                try? FileManager.default.copyItem(at: srcURL, to: dstURL)
                return ChatFileAttachment(
                    id: newID,
                    displayName: file.displayName,
                    fileExtension: file.fileExtension,
                    textFileName: newTextFile,
                    fileSizeBytes: file.fileSizeBytes,
                    characterCount: file.characterCount,
                    pageCount: file.pageCount
                )
            }
            return ChatMessage(
                id: UUID(),
                role: msg.role,
                content: msg.content,
                reasoningContent: msg.reasoningContent,
                attachments: clonedImages,
                fileAttachments: clonedFiles,
                webSources: msg.webSources,
                modelName: msg.modelName,
                createdAt: msg.createdAt,
                isError: msg.isError,
                tokenUsage: msg.tokenUsage,
                durationSeconds: msg.durationSeconds
            )
        }

        let forked = ChatConversation(
            title: baseTitle,
            providerID: source.providerID,
            isPinned: false,
            messages: clonedMessages,
            createdAt: Date(),
            updatedAt: Date(),
            compressedContext: source.compressedContext,
            compressedThroughMessageCount: source.compressedThroughMessageCount,
            lastKnownPromptTokens: source.lastKnownPromptTokens,
            lastPromptMeasuredAtMessageCount: source.lastPromptMeasuredAtMessageCount,
            compressionCount: source.compressionCount,
            hasLLMTitle: true,
            isTitleManuallyEdited: false
        )
        conversations.insert(forked, at: 0)
        activeConversationID = forked.id
        saveConversations()
        return forked
    }

    func applyCompressedContext(conversationID: UUID, summary: String, throughMessageCount: Int) {
        let cleaned = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].compressedContext = cleaned
        conversations[idx].compressedThroughMessageCount = min(max(0, throughMessageCount), conversations[idx].messages.count)
        conversations[idx].compressionCount += 1
        conversations[idx].lastKnownPromptTokens = 0
        conversations[idx].lastPromptMeasuredAtMessageCount = conversations[idx].compressedThroughMessageCount
        conversations[idx].updatedAt = Date()
        saveConversations()
    }

    func togglePinConversation(id: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].isPinned.toggle()
        saveConversations()
    }

    func markConversationExported(id: UUID, kind: QuickNoteKind, contentFingerprint: String) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        switch kind {
        case .idea:
            conversations[idx].exportedIdeaFingerprint = contentFingerprint
        case .task:
            conversations[idx].exportedTaskFingerprint = contentFingerprint
        }
        saveConversations()
    }

    func deleteConversation(id: UUID) {
        if let target = conversations.first(where: { $0.id == id }) {
            for msg in target.messages {
                for att in msg.attachments {
                    try? FileManager.default.removeItem(at: attachmentURL(for: att))
                }
                for file in msg.fileAttachments {
                    try? FileManager.default.removeItem(at: fileAttachmentTextURL(for: file))
                }
                removeCachedTTSFiles(forMessageID: msg.id)
            }
        }
        conversations.removeAll { $0.id == id }
        if activeConversationID == id {
            activeConversationID = sortedConversations.first?.id
        }
        saveConversations()
        cleanupOrphanedAttachments()
    }

    func clearMessages(in conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        for msg in conversations[idx].messages {
            for att in msg.attachments {
                try? FileManager.default.removeItem(at: attachmentURL(for: att))
            }
            for file in msg.fileAttachments {
                try? FileManager.default.removeItem(at: fileAttachmentTextURL(for: file))
            }
            removeCachedTTSFiles(forMessageID: msg.id)
        }
        conversations[idx].messages.removeAll()
        conversations[idx].title = "新对话"
        conversations[idx].compressedContext = nil
        conversations[idx].compressedThroughMessageCount = 0
        conversations[idx].lastKnownPromptTokens = 0
        conversations[idx].lastPromptMeasuredAtMessageCount = 0
        conversations[idx].compressionCount = 0
        conversations[idx].hasLLMTitle = false
        conversations[idx].isTitleManuallyEdited = false
        conversations[idx].exportedIdeaFingerprint = nil
        conversations[idx].exportedTaskFingerprint = nil
        conversations[idx].updatedAt = Date()
        saveConversations()
        cleanupOrphanedAttachments()
    }

    func removeCachedTTSFiles(forMessageID messageID: UUID) {
        let prefix = messageID.uuidString
        guard let items = try? FileManager.default.contentsOfDirectory(at: ttsCacheDirectoryURL, includingPropertiesForKeys: nil) else {
            return
        }
        for url in items where url.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Sweeps any unreferenced image/text/TTS cache files left behind on disk.
    func cleanupOrphanedAttachments() {
        var referencedFiles = Set<String>()
        var referencedMessagePrefixes = Set<String>()
        for conv in conversations {
            for msg in conv.messages {
                referencedMessagePrefixes.insert(msg.id.uuidString)
                for img in msg.attachments { referencedFiles.insert(img.fileName) }
                for file in msg.fileAttachments { referencedFiles.insert(file.textFileName) }
            }
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: attachmentsDirectoryURL, includingPropertiesForKeys: nil) {
            for url in files where !referencedFiles.contains(url.lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        DeepSeekAudioService.purgeExpiredTTSCache(in: ttsCacheDirectoryURL)
        if let ttsFiles = try? FileManager.default.contentsOfDirectory(at: ttsCacheDirectoryURL, includingPropertiesForKeys: nil) {
            for url in ttsFiles {
                let name = url.lastPathComponent
                let belongs = referencedMessagePrefixes.contains(where: { name.hasPrefix($0) })
                if !belongs {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    func appendMessage(_ message: ChatMessage, to conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].messages.append(message)
        conversations[idx].updatedAt = Date()
        if message.role == .user && conversations[idx].title == "新对话" && !conversations[idx].isTitleManuallyEdited {
            let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
                let short = ChatContextHelper.sanitizeShortTitle(firstLine, maxLength: 14)
                conversations[idx].title = short.isEmpty ? "新对话" : (firstLine.count > 14 ? "\(short)…" : short)
            } else if !message.attachments.isEmpty {
                conversations[idx].title = "图片对话"
            } else if let firstFile = message.fileAttachments.first {
                let stem = (firstFile.displayName as NSString).deletingPathExtension
                let short = ChatContextHelper.sanitizeShortTitle(stem, maxLength: 14)
                conversations[idx].title = short.isEmpty ? "文档对话" : short
            }
        }
        saveConversations()
    }

    func updateMessage(
        id messageID: UUID,
        in conversationID: UUID,
        content: String,
        reasoningContent: String,
        isError: Bool = false,
        webSources: [ChatWebSource]? = nil,
        tokenUsage: ChatTokenUsage? = nil,
        durationSeconds: Double? = nil,
        completedAt: Date? = nil,
        persist: Bool = false
    ) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let mIdx = conversations[cIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[cIdx].messages[mIdx].content = content
        conversations[cIdx].messages[mIdx].reasoningContent = reasoningContent
        conversations[cIdx].messages[mIdx].isError = isError
        if let webSources {
            conversations[cIdx].messages[mIdx].webSources = webSources
        }
        if let tokenUsage {
            conversations[cIdx].messages[mIdx].tokenUsage = tokenUsage
            if !tokenUsage.isEstimated && tokenUsage.promptTokens > 0 {
                conversations[cIdx].lastKnownPromptTokens = tokenUsage.promptTokens
                conversations[cIdx].lastPromptMeasuredAtMessageCount = mIdx
            }
        }
        if let durationSeconds {
            conversations[cIdx].messages[mIdx].durationSeconds = durationSeconds
        }
        if let completedAt {
            conversations[cIdx].messages[mIdx].createdAt = completedAt
        }
        conversations[cIdx].updatedAt = Date()
        if persist {
            saveConversations()
        }
    }

    func removeTrailingAssistantMessageIfNeeded(in conversationID: UUID) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let last = conversations[cIdx].messages.last,
              last.role == .assistant else { return }
        conversations[cIdx].messages.removeLast()
        conversations[cIdx].updatedAt = Date()
        saveConversations()
    }

    // MARK: - Image Attachments

    func saveImageAttachment(_ image: UIImage) -> ChatImageAttachment? {
        let resized = Self.downscaleImageIfNeeded(image, maxDimension: 1600)
        guard let data = resized.jpegData(compressionQuality: 0.82) else { return nil }
        let id = UUID()
        let fileName = "\(id.uuidString).jpg"
        let url = attachmentsDirectoryURL.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
            return ChatImageAttachment(id: id, fileName: fileName, mimeType: "image/jpeg")
        } catch {
            return nil
        }
    }

    func attachmentURL(for attachment: ChatImageAttachment) -> URL {
        attachmentsDirectoryURL.appendingPathComponent(attachment.fileName)
    }

    func loadAttachmentImage(_ attachment: ChatImageAttachment) -> UIImage? {
        UIImage(contentsOfFile: attachmentURL(for: attachment).path)
    }

    func loadAttachmentBase64(_ attachment: ChatImageAttachment) -> String? {
        guard let data = try? Data(contentsOf: attachmentURL(for: attachment)) else { return nil }
        return data.base64EncodedString()
    }

    // MARK: - TXT / PDF File Attachments

    func saveFileAttachment(from sourceURL: URL) throws -> ChatFileAttachment {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let displayName = sourceURL.lastPathComponent
        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "pdf" || ext == "txt" || ext == "md" || ext == "markdown" else {
            throw ChatFileAttachmentError.unsupportedFormat
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let fileSize = (attrs?[.size] as? Int64) ?? 0

        let extractedText: String
        var pageCount: Int?

        if ext == "pdf" {
            guard let doc = PDFDocument(url: sourceURL) else {
                throw ChatFileAttachmentError.unreadableFile
            }
            pageCount = max(doc.pageCount, 1)
            var pages: [String] = []
            for idx in 0..<doc.pageCount {
                let text = (doc.page(at: idx)?.string ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    pages.append("[第 \(idx + 1) 页]\n\(text)")
                }
            }
            extractedText = pages.joined(separator: "\n\n")
        } else {
            guard let data = try? Data(contentsOf: sourceURL) else {
                throw ChatFileAttachmentError.unreadableFile
            }
            extractedText = TXTParser.decodeText(from: data)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !extractedText.isEmpty else {
            throw ChatFileAttachmentError.emptyExtractedText(displayName)
        }

        let id = UUID()
        let textFileName = "\(id.uuidString).txt"
        let destURL = attachmentsDirectoryURL.appendingPathComponent(textFileName)
        try Data(extractedText.utf8).write(to: destURL, options: .atomic)

        return ChatFileAttachment(
            id: id,
            displayName: displayName,
            fileExtension: ext,
            textFileName: textFileName,
            fileSizeBytes: fileSize > 0 ? fileSize : Int64(extractedText.utf8.count),
            characterCount: extractedText.count,
            pageCount: pageCount
        )
    }

    func fileAttachmentTextURL(for attachment: ChatFileAttachment) -> URL {
        attachmentsDirectoryURL.appendingPathComponent(attachment.textFileName)
    }

    func loadFileAttachmentText(_ attachment: ChatFileAttachment, maxChars: Int = 120_000) -> String? {
        guard let data = try? Data(contentsOf: fileAttachmentTextURL(for: attachment)),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else {
            return nil
        }
        if text.count <= maxChars {
            return text
        }
        let head = String(text.prefix(maxChars - 2_000))
        let tail = String(text.suffix(1_800))
        return "\(head)\n\n…[文档过长，中间已省略 \(text.count - maxChars + 200) 字符]…\n\n\(tail)"
    }

    func deleteUnreferencedFileAttachment(_ attachment: ChatFileAttachment) {
        try? FileManager.default.removeItem(at: fileAttachmentTextURL(for: attachment))
    }

    private static func downscaleImageIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    // MARK: - Persistence

    private func load() {
        if let data = try? Data(contentsOf: providersFileURL),
           let decoded = try? JSONDecoder().decode([LLMProviderConfig].self, from: data) {
            providers = decoded
        }

        // 恢复上次使用的模型；若已被删除或禁用则回退到第一个启用项
        if let raw = UserDefaults.standard.string(forKey: Self.selectedProviderDefaultsKey),
           let savedID = UUID(uuidString: raw),
           enabledProviders.contains(where: { $0.id == savedID }) {
            selectedProviderID = savedID
        } else {
            selectedProviderID = enabledProviders.first?.id
        }

        if let data = try? Data(contentsOf: conversationsFileURL),
           let decoded = try? JSONDecoder().decode([ChatConversation].self, from: data) {
            conversations = decoded
        }
        activeConversationID = sortedConversations.first?.id

        if let data = try? Data(contentsOf: deepSeekToolsFileURL),
           let decoded = try? JSONDecoder().decode(DeepSeekToolsConfig.self, from: data) {
            deepSeekToolsConfig = decoded
        }
    }

    func saveProviders() {
        guard let data = try? JSONEncoder().encode(providers) else { return }
        try? data.write(to: providersFileURL, options: .atomic)
    }

    func saveConversations() {
        guard let data = try? JSONEncoder().encode(conversations) else { return }
        try? data.write(to: conversationsFileURL, options: .atomic)
    }

    func saveDeepSeekToolsConfig() {
        guard let data = try? JSONEncoder().encode(deepSeekToolsConfig) else { return }
        try? data.write(to: deepSeekToolsFileURL, options: .atomic)
    }
}
