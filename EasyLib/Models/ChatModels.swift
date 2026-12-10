import Foundation

enum LLMAPIProtocol: String, Codable, CaseIterable, Identifiable {
    case openAIChatCompletions = "openai_chat_completions"
    case openAIResponses = "openai_responses"
    case anthropicMessages = "anthropic_messages"
    case googleGemini = "google_gemini"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAIChatCompletions: return "Chat Completions"
        case .openAIResponses: return "Responses"
        case .anthropicMessages: return "Anthropic"
        case .googleGemini: return "Gemini"
        }
    }

    var shortBadgeName: String {
        switch self {
        case .openAIChatCompletions: return "OpenAI"
        case .openAIResponses: return "Responses"
        case .anthropicMessages: return "Anthropic"
        case .googleGemini: return "Gemini"
        }
    }

    var fullTitle: String {
        switch self {
        case .openAIChatCompletions: return "OpenAI Chat Completions"
        case .openAIResponses: return "OpenAI Responses"
        case .anthropicMessages: return "Anthropic Messages"
        case .googleGemini: return "Google Gemini"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAIChatCompletions, .openAIResponses:
            return "https://api.openai.com/v1"
        case .anthropicMessages:
            return "https://api.anthropic.com/v1"
        case .googleGemini:
            return "https://generativelanguage.googleapis.com/v1beta"
        }
    }

    var defaultModelPlaceholder: String {
        switch self {
        case .openAIChatCompletions: return "gpt-4o / deepseek-chat"
        case .openAIResponses: return "gpt-5 / o3"
        case .anthropicMessages: return "claude-sonnet-4-5"
        case .googleGemini: return "gemini-3.5-flash"
        }
    }
}

enum LLMProviderRegion: String, Codable, CaseIterable, Identifiable {
    case china = "china"
    case global = "global"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .china: return "中国大陆 (minimaxi.com)"
        case .global: return "海外国际 (minimax.io)"
        }
    }

    var shortName: String {
        switch self {
        case .china: return "中国大陆"
        case .global: return "海外国际"
        }
    }
}

struct LLMProviderEndpoints: Codable, Equatable {
    var openAI: String
    var responses: String
    var anthropic: String
    var gemini: String
    var models: String

    init(
        openAI: String = "",
        responses: String = "",
        anthropic: String = "",
        gemini: String = "",
        models: String = ""
    ) {
        self.openAI = openAI
        self.responses = responses
        self.anthropic = anthropic
        self.gemini = gemini
        self.models = models
    }

    func url(for proto: LLMAPIProtocol) -> String {
        switch proto {
        case .openAIChatCompletions: return openAI
        case .openAIResponses: return responses
        case .anthropicMessages: return anthropic
        case .googleGemini: return gemini
        }
    }

    mutating func setURL(_ value: String, for proto: LLMAPIProtocol) {
        switch proto {
        case .openAIChatCompletions: openAI = value
        case .openAIResponses: responses = value
        case .anthropicMessages: anthropic = value
        case .googleGemini: gemini = value
        }
    }
}

enum LLMProviderPreset: String, Codable, CaseIterable, Identifiable {
    case deepSeek = "deepseek"
    case miniMax = "minimax"
    case commandCode = "command_code"
    case openCode = "opencode"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .miniMax: return "MiniMax"
        case .commandCode: return "Command Code"
        case .openCode: return "OpenCode"
        case .custom: return "自定义"
        }
    }

    var defaultName: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .miniMax: return "MiniMax"
        case .commandCode: return "Command Code"
        case .openCode: return "OpenCode"
        case .custom: return "自定义供应商"
        }
    }

    var iconName: String {
        switch self {
        case .deepSeek: return "sparkles"
        case .miniMax: return "waveform.path.ecg"
        case .commandCode: return "terminal"
        case .openCode: return "cpu"
        case .custom: return "slider.horizontal.3"
        }
    }

    var supportsRegionSwitch: Bool {
        self == .miniMax
    }

    func defaultEndpoints(region: LLMProviderRegion = .china) -> LLMProviderEndpoints {
        switch self {
        case .deepSeek:
            return LLMProviderEndpoints(
                openAI: "https://api.deepseek.com/v1",
                responses: "https://api.deepseek.com/v1",
                anthropic: "https://api.deepseek.com/anthropic",
                gemini: "",
                models: "https://api.deepseek.com/v1/models"
            )
        case .miniMax:
            let host = region == .china ? "api.minimaxi.com" : "api.minimax.io"
            return LLMProviderEndpoints(
                openAI: "https://\(host)/v1",
                responses: "https://\(host)/v1",
                anthropic: "https://\(host)/anthropic",
                gemini: "",
                models: "https://\(host)/v1/models"
            )
        case .commandCode:
            return LLMProviderEndpoints(
                openAI: "https://api.commandcode.ai/provider/v1",
                responses: "https://api.commandcode.ai/provider/v1",
                anthropic: "https://api.commandcode.ai/provider/v1",
                gemini: "",
                models: "https://api.commandcode.ai/provider/v1/models"
            )
        case .openCode:
            return LLMProviderEndpoints(
                openAI: "https://opencode.ai/inference/openai/v1",
                responses: "https://opencode.ai/inference/openai/v1",
                anthropic: "https://opencode.ai/inference/anthropic/v1",
                gemini: "https://opencode.ai/inference/google/v1beta",
                models: "https://opencode.ai/zen/v1/models"
            )
        case .custom:
            return LLMProviderEndpoints(
                openAI: "https://api.openai.com/v1",
                responses: "",
                anthropic: "",
                gemini: "",
                models: ""
            )
        }
    }

    var fallbackModels: [LLMModelConfig] {
        guard self == .miniMax else { return [] }
        let protos: [LLMAPIProtocol] = [.openAIChatCompletions, .openAIResponses, .anthropicMessages]
        return [
            LLMModelConfig(
                id: "MiniMax-M4",
                displayName: "MiniMax-M4",
                contextLength: 1_000_000,
                family: "minimax-m",
                apiProtocol: .openAIChatCompletions,
                supportedProtocols: protos,
                isSelected: false,
                isManual: false
            ),
            LLMModelConfig(
                id: "MiniMax-M3.1-Flash",
                displayName: "MiniMax-M3.1-Flash",
                contextLength: 1_000_000,
                family: "minimax-m",
                apiProtocol: .openAIChatCompletions,
                supportedProtocols: protos,
                isSelected: false,
                isManual: false
            ),
            LLMModelConfig(
                id: "MiniMax-M3",
                displayName: "MiniMax-M3",
                contextLength: 1_000_000,
                family: "minimax-m",
                apiProtocol: .openAIChatCompletions,
                supportedProtocols: protos,
                isSelected: false,
                isManual: false
            )
        ]
    }

    static func infer(from baseURL: String) -> (preset: LLMProviderPreset, region: LLMProviderRegion) {
        let host = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() ?? ""
        if host == "api.deepseek.com" || host.hasSuffix(".deepseek.com") {
            return (.deepSeek, .china)
        }
        if host == "api.minimaxi.com" || host.hasSuffix(".minimaxi.com") {
            return (.miniMax, .china)
        }
        if host == "api.minimax.io" || host.hasSuffix(".minimax.io") {
            return (.miniMax, .global)
        }
        if host == "api.commandcode.ai" || host.hasSuffix(".commandcode.ai") {
            return (.commandCode, .china)
        }
        if host == "opencode.ai" || host.hasSuffix(".opencode.ai") {
            return (.openCode, .china)
        }
        return (.custom, .china)
    }
}

struct LLMModelConfig: Codable, Identifiable, Equatable {
    let id: String
    var displayName: String
    var contextLength: Int?
    var family: String?
    var apiProtocol: LLMAPIProtocol
    var supportedProtocols: [LLMAPIProtocol]
    var endpointOverrideURL: String?
    var thinkingModeOverride: LLMThinkingMode?
    var isSelected: Bool
    var isManual: Bool
    var releaseDate: String?

    init(
        id: String,
        displayName: String = "",
        contextLength: Int? = nil,
        family: String? = nil,
        apiProtocol: LLMAPIProtocol = .openAIChatCompletions,
        supportedProtocols: [LLMAPIProtocol]? = nil,
        endpointOverrideURL: String? = nil,
        thinkingModeOverride: LLMThinkingMode? = nil,
        isSelected: Bool = false,
        isManual: Bool = false,
        releaseDate: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.contextLength = contextLength
        self.family = family
        self.apiProtocol = apiProtocol
        let resolvedSupported = (supportedProtocols?.isEmpty == false) ? supportedProtocols! : [apiProtocol]
        self.supportedProtocols = resolvedSupported.contains(apiProtocol) ? resolvedSupported : [apiProtocol] + resolvedSupported
        self.endpointOverrideURL = endpointOverrideURL
        self.thinkingModeOverride = thinkingModeOverride
        self.isSelected = isSelected
        self.isManual = isManual
        self.releaseDate = releaseDate
    }

    var effectiveDisplayName: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }

    var formattedContextBadge: String? {
        guard let contextLength, contextLength > 0 else { return nil }
        if contextLength >= 1_000_000 {
            return String(format: "%.1fM", Double(contextLength) / 1_000_000.0)
        }
        if contextLength >= 1_000 {
            return "\(contextLength / 1_000)K"
        }
        return "\(contextLength)"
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
    var preset: LLMProviderPreset
    var region: LLMProviderRegion
    var name: String
    var apiProtocol: LLMAPIProtocol
    var baseURL: String
    var endpoints: LLMProviderEndpoints
    var model: String
    var models: [LLMModelConfig]
    var modelsLastFetchedAt: Date?
    var apiKey: String
    var thinkingMode: LLMThinkingMode
    var systemPrompt: String
    var userPromptTemplate: String

    init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        preset: LLMProviderPreset? = nil,
        region: LLMProviderRegion? = nil,
        name: String = "新模型配置",
        apiProtocol: LLMAPIProtocol = .openAIChatCompletions,
        baseURL: String = "https://api.openai.com/v1",
        endpoints: LLMProviderEndpoints? = nil,
        model: String = "gpt-4o-mini",
        models: [LLMModelConfig]? = nil,
        modelsLastFetchedAt: Date? = nil,
        apiKey: String = "",
        thinkingMode: LLMThinkingMode = .default,
        systemPrompt: String = "",
        userPromptTemplate: String = ""
    ) {
        let inferred = LLMProviderPreset.infer(from: baseURL)
        let resolvedPreset = preset ?? inferred.preset
        let resolvedRegion = region ?? inferred.region
        var resolvedEndpoints = endpoints ?? resolvedPreset.defaultEndpoints(region: resolvedRegion)
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if endpoints == nil && !trimmedBaseURL.isEmpty {
            resolvedEndpoints.setURL(trimmedBaseURL, for: apiProtocol)
        }

        let resolvedModels: [LLMModelConfig]
        if let models {
            resolvedModels = models
        } else {
            let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedModel.isEmpty {
                resolvedModels = []
            } else {
                resolvedModels = [
                    LLMModelConfig(
                        id: trimmedModel,
                        displayName: trimmedModel,
                        apiProtocol: apiProtocol,
                        supportedProtocols: [apiProtocol],
                        isSelected: true,
                        isManual: true
                    )
                ]
            }
        }

        self.id = id
        self.isEnabled = isEnabled
        self.preset = resolvedPreset
        self.region = resolvedRegion
        self.name = name
        self.apiProtocol = apiProtocol
        self.baseURL = baseURL
        self.endpoints = resolvedEndpoints
        self.model = model
        self.models = resolvedModels
        self.modelsLastFetchedAt = modelsLastFetchedAt
        self.apiKey = apiKey
        self.thinkingMode = thinkingMode
        self.systemPrompt = systemPrompt
        self.userPromptTemplate = userPromptTemplate
    }

    static func makePreset(_ preset: LLMProviderPreset, region: LLMProviderRegion = .china) -> LLMProviderConfig {
        let eps = preset.defaultEndpoints(region: region)
        return LLMProviderConfig(
            isEnabled: true,
            preset: preset,
            region: region,
            name: preset.defaultName,
            apiProtocol: .openAIChatCompletions,
            baseURL: eps.openAI,
            endpoints: eps,
            model: "",
            models: [],
            modelsLastFetchedAt: nil,
            apiKey: "",
            thinkingMode: .default
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, isEnabled, preset, region, name, apiProtocol, baseURL, endpoints
        case model, models, modelsLastFetchedAt, apiKey, thinkingMode, systemPrompt, userPromptTemplate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        let name = try c.decodeIfPresent(String.self, forKey: .name) ?? "新模型配置"
        let apiProtocol = try c.decodeIfPresent(LLMAPIProtocol.self, forKey: .apiProtocol) ?? .openAIChatCompletions
        let baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? apiProtocol.defaultBaseURL
        let inferred = LLMProviderPreset.infer(from: baseURL)
        let preset = try c.decodeIfPresent(LLMProviderPreset.self, forKey: .preset) ?? inferred.preset
        let region = try c.decodeIfPresent(LLMProviderRegion.self, forKey: .region) ?? inferred.region

        var endpoints = try c.decodeIfPresent(LLMProviderEndpoints.self, forKey: .endpoints)
            ?? preset.defaultEndpoints(region: region)
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !c.contains(.endpoints) && !trimmedBase.isEmpty {
            endpoints.setURL(trimmedBase, for: apiProtocol)
        }

        let legacyModel = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        let decodedModels: [LLMModelConfig]
        if let existingModels = try c.decodeIfPresent([LLMModelConfig].self, forKey: .models) {
            decodedModels = existingModels
        } else {
            let trimmedModel = legacyModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedModel.isEmpty {
                decodedModels = []
            } else {
                decodedModels = [
                    LLMModelConfig(
                        id: trimmedModel,
                        displayName: trimmedModel,
                        apiProtocol: apiProtocol,
                        supportedProtocols: [apiProtocol],
                        isSelected: true,
                        isManual: true
                    )
                ]
            }
        }

        self.id = id
        self.isEnabled = isEnabled
        self.preset = preset
        self.region = region
        self.name = name
        self.apiProtocol = apiProtocol
        self.baseURL = baseURL
        self.endpoints = endpoints
        self.model = legacyModel
        self.models = decodedModels
        self.modelsLastFetchedAt = try c.decodeIfPresent(Date.self, forKey: .modelsLastFetchedAt)
        self.apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.thinkingMode = try c.decodeIfPresent(LLMThinkingMode.self, forKey: .thinkingMode) ?? .default
        self.systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        self.userPromptTemplate = try c.decodeIfPresent(String.self, forKey: .userPromptTemplate) ?? ""
    }

    var selectedModels: [LLMModelConfig] {
        models.filter(\.isSelected)
    }

    var hasSelectedModels: Bool {
        !selectedModels.isEmpty
    }

    func baseURL(for proto: LLMAPIProtocol) -> String {
        let ep = endpoints.url(for: proto).trimmingCharacters(in: .whitespacesAndNewlines)
        if !ep.isEmpty { return ep }
        let legacy = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacy.isEmpty { return legacy }
        return proto.defaultBaseURL
    }

    func resolvedModelsListURL() -> URL? {
        let explicit = endpoints.models.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: String
        if !explicit.isEmpty {
            candidate = explicit
        } else {
            let openAI = endpoints.openAI.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = !openAI.isEmpty ? openAI : baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = fallback.hasSuffix("/") ? String(fallback.dropLast()) : fallback
            guard !normalized.isEmpty else { return nil }
            candidate = normalized.hasSuffix("/models") ? normalized : "\(normalized)/models"
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return nil
        }
        return url
    }

    func resolvedRequestConfig(for modelID: String?) -> LLMProviderConfig {
        let targetModel: LLMModelConfig? = {
            if let modelID, let exact = models.first(where: { $0.id == modelID }) {
                return exact
            }
            return selectedModels.first ?? models.first
        }()

        guard let targetModel else { return self }
        var copy = self
        copy.apiProtocol = targetModel.apiProtocol
        if let override = targetModel.endpointOverrideURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            copy.baseURL = override
        } else {
            copy.baseURL = baseURL(for: targetModel.apiProtocol)
        }
        copy.model = targetModel.id
        if let thinkingOverride = targetModel.thinkingModeOverride {
            copy.thinkingMode = thinkingOverride
        }
        return copy
    }

    var summaryLine: String {
        let selected = selectedModels
        if !selected.isEmpty {
            let preview = selected.prefix(2).map(\.effectiveDisplayName).joined(separator: "、")
            if selected.count > 2 {
                return "已选 \(selected.count) 个：\(preview) 等"
            }
            return preview
        }
        if !models.isEmpty {
            return "已拉取 \(models.count) 个模型（待勾选）"
        }
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty && !u.isEmpty {
            return "\(m) · \(u)"
        }
        return !m.isEmpty ? m : (!u.isEmpty ? u : preset.displayName)
    }

    var isDeepSeekOfficialEndpoint: Bool {
        if preset == .deepSeek { return true }
        let candidates = [baseURL, endpoints.openAI, endpoints.anthropic]
        return candidates.contains { raw in
            let host = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() ?? ""
            return host == "api.deepseek.com" || host.hasSuffix(".deepseek.com")
        }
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
    var modelID: String?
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
        modelID: String? = nil,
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
        self.modelID = modelID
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
        case id, title, providerID, modelID, isPinned, messages, createdAt, updatedAt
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
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID)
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

enum ChatReasoningPresentation {
    static let inlineMaxCharacters = 320
    static let inlineMaxLines = 8

    static func trimmedText(for reasoning: String) -> String {
        reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func lineCount(for reasoning: String) -> Int {
        let trimmed = trimmedText(for: reasoning)
        guard !trimmed.isEmpty else { return 0 }
        let normalized = trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized.components(separatedBy: "\n").count
    }

    static func shouldPresentInSheet(for reasoning: String) -> Bool {
        let trimmed = trimmedText(for: reasoning)
        guard !trimmed.isEmpty else { return false }
        return trimmed.count > inlineMaxCharacters || lineCount(for: trimmed) > inlineMaxLines
    }
}

struct ChatMessageStatsSummary: Equatable {
    let compact: String
    let full: String

    var isExpandable: Bool {
        compact != full
    }

    private static let compactDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt
    }()

    private static let fullDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt
    }()

    static func make(
        createdAt: Date,
        durationSeconds: Double?,
        tokenUsage: ChatTokenUsage?
    ) -> ChatMessageStatsSummary {
        var compactSegments: [String] = [compactDateFormatter.string(from: createdAt)]
        var fullSegments: [String] = [fullDateFormatter.string(from: createdAt)]

        if let duration = durationSeconds, duration > 0 {
            let formatted: String
            if duration >= 60 {
                let mins = Int(duration) / 60
                let secs = Int(duration) % 60
                formatted = "\(mins)m\(secs)s"
            } else {
                formatted = String(format: "%.1fs", duration)
            }
            compactSegments.append(formatted)
            fullSegments.append("耗时 \(formatted)")
        }

        if let usage = tokenUsage, !usage.isEmpty {
            let prefix = usage.isEstimated ? "~" : ""
            let totalStr = usage.totalTokens.formatted(.number)
            compactSegments.append("Token \(prefix)\(totalStr)")
            if usage.promptTokens > 0 || usage.completionTokens > 0 {
                let pStr = usage.promptTokens.formatted(.number)
                let cStr = usage.completionTokens.formatted(.number)
                fullSegments.append("Token \(prefix)\(totalStr) (输入 \(pStr) / 输出 \(cStr))")
            } else {
                fullSegments.append("Token \(prefix)\(totalStr)")
            }
        }

        return ChatMessageStatsSummary(
            compact: compactSegments.joined(separator: " · "),
            full: fullSegments.joined(separator: " · ")
        )
    }
}

enum ChatReplyQuickNotePolicy {
    static func canConvertToQuickNote(_ content: String) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype html")
            || lower.hasPrefix("<html")
            || lower.hasPrefix("<head")
            || lower.hasPrefix("<body")
            || (lower.contains("<html") && lower.contains("</html>")) {
            return false
        }
        if lower.hasPrefix("<svg") && lower.contains("</svg>") {
            return false
        }
        if lower.hasPrefix("<?xml") {
            return false
        }
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
           let data = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) != nil {
            return false
        }

        let blocks = ChatMarkdownParser.parseCached(trimmed)
        guard !blocks.isEmpty else { return false }

        var hasMarkdownContentBlock = false
        for block in blocks {
            switch block {
            case .artifact:
                return false
            case .heading, .paragraph, .blockquote, .listItem, .table, .mathBlock, .divider:
                hasMarkdownContentBlock = true
            case .codeBlock(_, let language, _, _):
                let lang = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if lang == "markdown" || lang == "md" {
                    hasMarkdownContentBlock = true
                }
            case .mermaid:
                break
            }
        }

        return hasMarkdownContentBlock
    }
}
