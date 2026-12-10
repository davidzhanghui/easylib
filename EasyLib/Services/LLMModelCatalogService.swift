import Foundation

/// Fetches, parses, filters, merges, and groups provider model catalogs.
enum LLMModelCatalogService {
    private static let excludedTypeValues: Set<String> = [
        "embedding", "embeddings", "image", "images", "video", "videos",
        "audio", "transcription", "transcriptions", "tts", "moderation", "realtime"
    ]

    private static let excludedRecommendedAPIs: Set<String> = [
        "embeddings", "images", "videos", "transcriptions", "live", "systemone"
    ]

    private static let excludedIDKeywords: [String] = [
        "embedding", "speech-", "music-", "hailuo", "minimax-h3",
        "whisper", "tts-", "dall-e", "gpt-image", "transcribe",
        "moderation", "sora", "-video"
    ]

    /// Fetches available chat models from the provider's `/models` endpoint.
    static func fetchModels(for provider: LLMProviderConfig) async throws -> [LLMModelConfig] {
        guard let url = provider.resolvedModelsListURL() else {
            throw LLMChatError.invalidBaseURL
        }
        let apiKey = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty && (provider.preset == .deepSeek || provider.preset == .miniMax || provider.preset == .custom) {
            throw LLMChatError.missingAPIKey
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        if !apiKey.isEmpty {
            let host = url.host?.lowercased() ?? ""
            if host.contains("googleapis.com") {
                req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            } else {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                if url.path.lowercased().contains("/anthropic") {
                    req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                }
            }
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let httpResp = response as? HTTPURLResponse else {
            throw LLMChatError.emptyResponse
        }
        guard (200...299).contains(httpResp.statusCode) else {
            let errText = LLMChatService.extractAPIErrorMessage(from: data)
            throw LLMChatError.httpError(httpResp.statusCode, errText)
        }

        return try parseModelsResponse(
            data,
            preset: provider.preset,
            fallbackProtocol: provider.apiProtocol
        )
    }

    /// Parses OpenAI/Command Code/OpenCode/Google `/models` JSON payloads into unchecked `LLMModelConfig` items.
    static func parseModelsResponse(
        _ data: Data,
        preset: LLMProviderPreset,
        fallbackProtocol: LLMAPIProtocol = .openAIChatCompletions
    ) throws -> [LLMModelConfig] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMChatError.emptyResponse
        }
        let rawItems: [[String: Any]]
        if let dataArray = obj["data"] as? [[String: Any]] {
            rawItems = dataArray
        } else if let modelsArray = obj["models"] as? [[String: Any]] {
            rawItems = modelsArray
        } else {
            let errMsg = LLMChatService.extractAPIErrorMessage(from: data)
            if !errMsg.isEmpty {
                throw LLMChatError.httpError(400, errMsg)
            }
            throw LLMChatError.emptyResponse
        }

        var results: [LLMModelConfig] = []
        var seenIDs = Set<String>()

        for item in rawItems {
            let rawID = (item["id"] as? String) ?? (item["name"] as? String) ?? ""
            let cleanedID = (rawID.hasPrefix("models/") ? String(rawID.dropFirst(7)) : rawID)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedID.isEmpty, !seenIDs.contains(cleanedID) else { continue }

            guard isSupportedChatModel(item: item, modelID: cleanedID) else { continue }

            let resolvedProto = resolveProtocols(
                item: item,
                modelID: cleanedID,
                preset: preset,
                fallbackProtocol: fallbackProtocol
            )
            guard let resolvedProto else { continue }

            let displayName: String = {
                if let dn = (item["displayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !dn.isEmpty {
                    return dn
                }
                if let nm = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !nm.isEmpty, !nm.hasPrefix("models/") {
                    return nm
                }
                return cleanedID
            }()

            let contextLength: Int? = (item["context_length"] as? Int)
                ?? ((item["limit"] as? [String: Any])?["context"] as? Int)
                ?? (item["inputTokenLimit"] as? Int)
                ?? (item["context_window"] as? Int)

            let releaseDate = (item["release_date"] as? String)
                ?? (item["last_updated"] as? String)

            let explicitFamily = (item["family"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let family = (explicitFamily?.isEmpty == false) ? explicitFamily : inferFamily(from: cleanedID)

            seenIDs.insert(cleanedID)
            results.append(
                LLMModelConfig(
                    id: cleanedID,
                    displayName: displayName,
                    contextLength: contextLength,
                    family: family,
                    apiProtocol: resolvedProto.primary,
                    supportedProtocols: resolvedProto.supported,
                    endpointOverrideURL: resolvedProto.endpointOverrideURL,
                    thinkingModeOverride: nil,
                    isSelected: false,
                    isManual: false,
                    releaseDate: releaseDate
                )
            )
        }

        return results
    }

    /// Merges newly fetched models with existing catalog, preserving user selections, overrides, and manual entries.
    static func mergeFetchedModels(_ fetched: [LLMModelConfig], into existing: [LLMModelConfig]) -> [LLMModelConfig] {
        let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var fetchedIDs = Set<String>()
        var merged: [LLMModelConfig] = []

        for item in fetched {
            fetchedIDs.insert(item.id)
            var next = item
            if let old = existingByID[item.id] {
                next.isSelected = old.isSelected
                next.thinkingModeOverride = old.thinkingModeOverride
                if next.supportedProtocols.contains(old.apiProtocol) {
                    next.apiProtocol = old.apiProtocol
                }
            }
            merged.append(next)
        }

        for old in existing where old.isManual && !fetchedIDs.contains(old.id) {
            merged.append(old)
        }

        return merged
    }

    /// Returns one representative latest model per model family, preserving catalog ordering.
    static func latestModelsPerFamily(from models: [LLMModelConfig]) -> [LLMModelConfig] {
        var bestByFamily: [String: LLMModelConfig] = [:]
        var orderedFamilies: [String] = []

        for model in models {
            let fam = normalizedFamilyKey(for: model)
            if let currentBest = bestByFamily[fam] {
                if isNewerModel(model, than: currentBest) {
                    bestByFamily[fam] = model
                }
            } else {
                bestByFamily[fam] = model
                orderedFamilies.append(fam)
            }
        }

        let winningIDs = Set(orderedFamilies.compactMap { bestByFamily[$0]?.id })
        return models.filter { winningIDs.contains($0.id) }
    }

    // MARK: - Helpers

    private static func isSupportedChatModel(item: [String: Any], modelID: String) -> Bool {
        if let type = (item["type"] as? String)?.lowercased(),
           excludedTypeValues.contains(type) || (type != "chat" && !type.isEmpty) {
            return false
        }
        if let recAPI = (item["recommended_api"] as? String)?.lowercased(),
           excludedRecommendedAPIs.contains(recAPI) {
            return false
        }
        if let genMethods = item["supportedGenerationMethods"] as? [String],
           !genMethods.contains("generateContent") {
            return false
        }
        let lower = modelID.lowercased()
        if excludedIDKeywords.contains(where: { lower.contains($0) }) {
            return false
        }
        return true
    }

    private struct ResolvedModelProtocols {
        let primary: LLMAPIProtocol
        let supported: [LLMAPIProtocol]
        let endpointOverrideURL: String?
    }

    private static func resolveProtocols(
        item: [String: Any],
        modelID: String,
        preset: LLMProviderPreset,
        fallbackProtocol: LLMAPIProtocol
    ) -> ResolvedModelProtocols? {
        // 1. OpenCode Zen format (`api` dictionary + `recommended_api`)
        if let apiDict = item["api"] as? [String: Any] {
            var supported: [LLMAPIProtocol] = []
            var baseURLByProto: [LLMAPIProtocol: String] = [:]

            let keyMap: [(String, LLMAPIProtocol)] = [
                ("chat-completions", .openAIChatCompletions),
                ("responses", .openAIResponses),
                ("messages", .anthropicMessages),
                ("generate-content", .googleGemini)
            ]
            for (apiKey, proto) in keyMap {
                if let spec = apiDict[apiKey] as? [String: Any] {
                    supported.append(proto)
                    if let url = (spec["base_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !url.isEmpty {
                        baseURLByProto[proto] = url
                    }
                }
            }
            guard !supported.isEmpty else { return nil }

            let recAPI = (item["recommended_api"] as? String)?.lowercased() ?? ""
            let preferred: LLMAPIProtocol?
            switch recAPI {
            case "chat-completions": preferred = .openAIChatCompletions
            case "responses": preferred = .openAIResponses
            case "messages": preferred = .anthropicMessages
            case "interactions", "generate-content": preferred = .googleGemini
            default: preferred = nil
            }
            let primary = (preferred.flatMap { supported.contains($0) ? $0 : nil }) ?? supported[0]
            return ResolvedModelProtocols(
                primary: primary,
                supported: supported,
                endpointOverrideURL: baseURLByProto[primary]
            )
        }

        // 2. Command Code format (`supported_endpoints` array)
        if let endpoints = item["supported_endpoints"] as? [String] {
            var supported: [LLMAPIProtocol] = []
            let endpointMap: [(String, LLMAPIProtocol)] = [
                ("/chat/completions", .openAIChatCompletions),
                ("/responses", .openAIResponses),
                ("/messages", .anthropicMessages)
            ]
            for (path, proto) in endpointMap where endpoints.contains(path) {
                supported.append(proto)
            }
            guard !supported.isEmpty else { return nil }
            let primary: LLMAPIProtocol = supported.contains(.openAIChatCompletions)
                ? .openAIChatCompletions
                : supported[0]
            return ResolvedModelProtocols(primary: primary, supported: supported, endpointOverrideURL: nil)
        }

        // 3. Google Gemini official format
        if item["supportedGenerationMethods"] != nil {
            return ResolvedModelProtocols(primary: .googleGemini, supported: [.googleGemini], endpointOverrideURL: nil)
        }

        // 4. DeepSeek / MiniMax multi-endpoint providers
        if preset == .deepSeek || preset == .miniMax {
            return ResolvedModelProtocols(
                primary: .openAIChatCompletions,
                supported: [.openAIChatCompletions, .openAIResponses, .anthropicMessages],
                endpointOverrideURL: nil
            )
        }

        // 5. Custom OpenAI-compatible relays
        let lower = modelID.lowercased()
        let inferred: LLMAPIProtocol
        if lower.hasPrefix("claude") {
            inferred = .anthropicMessages
        } else if lower.hasPrefix("gemini") {
            inferred = .googleGemini
        } else {
            inferred = fallbackProtocol
        }
        return ResolvedModelProtocols(
            primary: inferred,
            supported: LLMAPIProtocol.allCases,
            endpointOverrideURL: nil
        )
    }

    private static func normalizedFamilyKey(for model: LLMModelConfig) -> String {
        if let explicit = model.family?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !explicit.isEmpty {
            return stripVersionTokens(from: explicit)
        }
        return inferFamily(from: model.id)
    }

    private static func inferFamily(from modelID: String) -> String {
        let lastComponent = modelID.split(separator: "/").last.map(String.init) ?? modelID
        return stripVersionTokens(from: lastComponent.lowercased())
    }

    private static func stripVersionTokens(from raw: String) -> String {
        let strippedSuffixes = raw
            .replacingOccurrences(of: "-free", with: "")
            .replacingOccurrences(of: "-fast", with: "")
        let tokens = strippedSuffixes.split(separator: "-").map(String.init)
        let kept = tokens.filter { token in
            // Drop standalone version tokens like "4", "4.6", "v4.1", "20251001", "0902"
            if token.allSatisfy({ $0.isNumber || $0 == "." }) { return false }
            if token.hasPrefix("v"), token.dropFirst().allSatisfy({ $0.isNumber || $0 == "." }) { return false }
            return true
        }
        return kept.isEmpty ? strippedSuffixes : kept.joined(separator: "-")
    }

    private static func isNewerModel(_ lhs: LLMModelConfig, than rhs: LLMModelConfig) -> Bool {
        let lDate = lhs.releaseDate ?? ""
        let rDate = rhs.releaseDate ?? ""
        if lDate != rDate {
            return lDate > rDate
        }
        let cmp = lhs.id.compare(rhs.id, options: [.numeric, .caseInsensitive])
        if cmp != .orderedSame {
            return cmp == .orderedDescending
        }
        return false
    }
}
