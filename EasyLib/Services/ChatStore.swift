import Foundation
import Observation
import PDFKit
import UIKit

// MARK: - Persistent Chat & LLM Configuration Store

struct ActiveLLMSelection: Equatable {
    let provider: LLMProviderConfig
    let model: LLMModelConfig

    var requestConfig: LLMProviderConfig {
        provider.resolvedRequestConfig(for: model.id)
    }
}

@Observable
final class ChatStore {
    static let shared = ChatStore()
    static let chatIdleNewConversationInterval: TimeInterval = 60 * 60
    private static let maxCachedConversations = 12

    private(set) var providers: [LLMProviderConfig] = []
    private(set) var conversationIndex: [ChatConversationIndexEntry] = []
    private(set) var draftConversation: ChatConversation?
    private(set) var deepSeekToolsConfig: DeepSeekToolsConfig = DeepSeekToolsConfig()
    private(set) var lastChatTabUsedAt: Date?

    var isInDraftConversation: Bool {
        guard let draft = draftConversation else { return false }
        return activeConversationID == draft.id
    }

    var reasoningRetentionPolicy: ChatReasoningRetentionPolicy = .keepAll {
        didSet {
            guard !isApplyingLoadedState else { return }
            rememberReasoningRetentionPolicy()
            if let days = reasoningRetentionPolicy.days {
                pruneReasoningContent(olderThanDays: days, includePinned: false)
            }
        }
    }

    var activeConversationID: UUID? {
        didSet {
            guard !isApplyingLoadedState else { return }
            if let draft = draftConversation, activeConversationID != draft.id {
                draftConversation = nil
            }
            rememberActiveConversation()
            if let activeConversationID, activeConversationID != draftConversation?.id {
                preloadConversationIfNeeded(id: activeConversationID)
            }
        }
    }

    var selectedProviderID: UUID? {
        didSet { rememberSelectedProvider() }
    }

    var selectedModelID: String? {
        didSet { rememberSelectedModel() }
    }

    private static let selectedProviderDefaultsKey = "AgentChat.selectedProviderID"
    private static let selectedModelDefaultsKey = "AgentChat.selectedModelID"
    private static let lastActiveConversationDefaultsKey = "AgentChat.lastActiveConversationID"
    private static let lastChatTabUsedAtDefaultsKey = "AgentChat.lastChatTabUsedAt"
    private static let reasoningRetentionPolicyDefaultsKey = "AgentChat.reasoningRetentionPolicy"
    private static let deepSeekToolsKeychainAccount = "deepseek.tools.apiKey"

    let baseDirectory: URL
    let storageEngine: ChatStorageEngine
    private let providersFileURL: URL
    private let deepSeekToolsFileURL: URL
    private let attachmentsDirectoryURL: URL
    let ttsCacheDirectoryURL: URL
    private let keychain: KeychainStore
    private let userDefaults: UserDefaults?

    private var loadedConversations: [UUID: ChatConversation] = [:]
    private var lruConversationIDs: [UUID] = []
    private var dirtyConversationIDs: Set<UUID> = []
    private var isApplyingLoadedState = false

    private let persistenceQueue = DispatchQueue(label: "com.easylib.chat-persistence", qos: .utility)
    private var pendingDebouncedSave: DispatchWorkItem?
    private var hasUnsavedDebouncedChanges = false

    init(
        baseDirectory: URL? = nil,
        keychain: KeychainStore? = nil,
        userDefaults: UserDefaults? = nil
    ) {
        self.userDefaults = userDefaults ?? (baseDirectory == nil ? .standard : nil)

        if let customDir = baseDirectory {
            self.baseDirectory = customDir
            self.keychain = keychain ?? KeychainStore.scoped(for: customDir)
        } else {
            let targetRoot = BookStoragePaths.agentChatDirectory
            Self.migrateLegacyDocumentsDirectoryIfNeeded(to: targetRoot)
            self.baseDirectory = targetRoot
            self.keychain = keychain ?? KeychainStore.shared
        }

        self.storageEngine = ChatStorageEngine(baseDirectory: self.baseDirectory)
        self.providersFileURL = self.baseDirectory.appendingPathComponent("llm_providers.json")
        self.deepSeekToolsFileURL = self.baseDirectory.appendingPathComponent("deepseek_tools.json")
        self.attachmentsDirectoryURL = self.baseDirectory.appendingPathComponent("Attachments", isDirectory: true)
        self.ttsCacheDirectoryURL = self.baseDirectory.appendingPathComponent("TTSCache", isDirectory: true)

        BookStoragePaths.prepareProtectedDirectory(self.baseDirectory, excludeFromBackup: false)
        BookStoragePaths.prepareProtectedDirectory(self.attachmentsDirectoryURL, excludeFromBackup: false)
        BookStoragePaths.prepareProtectedDirectory(self.ttsCacheDirectoryURL, excludeFromBackup: true)

        load()
        DeepSeekAudioService.purgeExpiredTTSCache(in: ttsCacheDirectoryURL)
    }

    deinit {
        pendingDebouncedSave?.cancel()
    }

    var enabledProviders: [LLMProviderConfig] {
        providers.filter(\.isEnabled)
    }

    /// Only enabled providers with at least 1 selected model appear in chat pickers.
    var selectableProviders: [LLMProviderConfig] {
        providers.filter { $0.isEnabled && $0.hasSelectedModels }
    }

    var activeSelection: ActiveLLMSelection? {
        guard !selectableProviders.isEmpty else { return nil }
        if let selectedProviderID,
           let provider = selectableProviders.first(where: { $0.id == selectedProviderID }) {
            if let selectedModelID,
               let model = provider.selectedModels.first(where: { $0.id == selectedModelID }) {
                return ActiveLLMSelection(provider: provider, model: model)
            }
            if let firstModel = provider.selectedModels.first {
                return ActiveLLMSelection(provider: provider, model: firstModel)
            }
        }
        guard let fallbackProvider = selectableProviders.first,
              let fallbackModel = fallbackProvider.selectedModels.first else {
            return nil
        }
        return ActiveLLMSelection(provider: fallbackProvider, model: fallbackModel)
    }

    var activeProvider: LLMProviderConfig? {
        activeSelection?.requestConfig
    }

    /// Read-only access to the active conversation without mutating observable state inside the getter.
    var activeConversation: ChatConversation? {
        if let activeConversationID {
            if let draft = draftConversation, draft.id == activeConversationID {
                return draft
            }
            if let cached = loadedConversations[activeConversationID] {
                return cached
            }
            if conversationIndex.contains(where: { $0.id == activeConversationID }) {
                return storageEngine.loadConversation(id: activeConversationID)
            }
        }
        if let draft = draftConversation {
            return draft
        }
        if let firstID = conversationIndex.first?.id {
            return loadedConversations[firstID] ?? storageEngine.loadConversation(id: firstID)
        }
        return nil
    }

    /// Backward-compatible sorted view of all conversations (reads uncached entries from disk on demand).
    var sortedConversations: [ChatConversation] {
        conversationIndex.compactMap { entry in
            loadedConversations[entry.id] ?? storageEngine.loadConversation(id: entry.id)
        }
    }

    /// Backward-compatible collection of all conversations.
    var conversations: [ChatConversation] {
        sortedConversations
    }

    func isConversationLoaded(id: UUID) -> Bool {
        loadedConversations[id] != nil
    }

    func conversation(id: UUID) -> ChatConversation? {
        if let draft = draftConversation, draft.id == id {
            return draft
        }
        if let cached = loadedConversations[id] {
            touchLoadedConversationLRU(id)
            return cached
        }
        guard conversationIndex.contains(where: { $0.id == id }),
              let loaded = storageEngine.loadConversation(id: id) else {
            return nil
        }
        cacheLoadedConversation(loaded)
        return loaded
    }

    func filteredConversationIndex(matching query: String) -> [ChatConversationIndexEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return conversationIndex }
        return conversationIndex.filter { entry in
            if entry.title.lowercased().contains(q) || entry.searchSnippet.lowercased().contains(q) {
                return true
            }
            if let cached = loadedConversations[entry.id] {
                return cached.messages.contains { $0.content.lowercased().contains(q) }
            }
            return storageEngine.conversationMatches(id: entry.id, lowercaseQuery: q)
        }
    }

    // MARK: - Legacy Directory Migration (Documents/AgentChat -> Application Support/AgentChat)

    static func migrateLegacyDocumentsDirectoryIfNeeded(
        from legacyRoot: URL = BookStoragePaths.legacyAgentChatDirectory,
        to targetRoot: URL
    ) {
        let fm = FileManager.default
        guard legacyRoot.standardizedFileURL != targetRoot.standardizedFileURL,
              fm.fileExists(atPath: legacyRoot.path) else {
            return
        }

        BookStoragePaths.prepareProtectedDirectory(targetRoot, excludeFromBackup: false)
        guard let items = try? fm.contentsOfDirectory(at: legacyRoot, includingPropertiesForKeys: nil) else {
            return
        }

        var allMigrated = true
        for srcURL in items {
            let dstURL = targetRoot.appendingPathComponent(srcURL.lastPathComponent)
            if fm.fileExists(atPath: dstURL.path) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: srcURL.path, isDirectory: &isDir), isDir.boolValue,
                   let subItems = try? fm.contentsOfDirectory(at: srcURL, includingPropertiesForKeys: nil) {
                    for subSrc in subItems {
                        let subDst = dstURL.appendingPathComponent(subSrc.lastPathComponent)
                        if !fm.fileExists(atPath: subDst.path) {
                            do {
                                try fm.moveItem(at: subSrc, to: subDst)
                            } catch {
                                allMigrated = false
                            }
                        }
                    }
                    try? fm.removeItem(at: srcURL)
                } else {
                    try? fm.removeItem(at: srcURL)
                }
            } else {
                do {
                    try fm.moveItem(at: srcURL, to: dstURL)
                } catch {
                    allMigrated = false
                }
            }
        }

        if allMigrated {
            try? fm.removeItem(at: legacyRoot)
        }
    }

    // MARK: - Provider Management

    @discardableResult
    func addProvider(_ config: LLMProviderConfig = LLMProviderConfig()) -> LLMProviderConfig {
        providers.append(config)
        reconcileActiveSelection()
        saveProviders()
        rememberSelectedProvider()
        rememberSelectedModel()
        return config
    }

    func updateProvider(_ config: LLMProviderConfig) {
        guard let idx = providers.firstIndex(where: { $0.id == config.id }) else { return }
        providers[idx] = config
        reconcileActiveSelection()
        saveProviders()
        rememberSelectedProvider()
        rememberSelectedModel()
    }

    func deleteProvider(id: UUID) {
        providers.removeAll { $0.id == id }
        keychain.delete(account: Self.providerKeychainAccount(for: id))
        reconcileActiveSelection()
        saveProviders()
        rememberSelectedProvider()
        rememberSelectedModel()
        if var draft = draftConversation, draft.providerID == id {
            draft.providerID = selectedProviderID
            draft.modelID = selectedModelID
            draftConversation = draft
        }
        if let convID = activeConversationID,
           convID != draftConversation?.id,
           let current = conversation(id: convID),
           current.providerID == id {
            mutateConversation(id: convID, persist: true) { conv in
                conv.providerID = selectedProviderID
                conv.modelID = selectedModelID
            }
        }
    }

    private func reconcileActiveSelection() {
        if let sel = activeSelection {
            if selectedProviderID != sel.provider.id {
                selectedProviderID = sel.provider.id
            }
            if selectedModelID != sel.model.id {
                selectedModelID = sel.model.id
            }
        } else {
            if selectedProviderID != nil {
                selectedProviderID = nil
            }
            if selectedModelID != nil {
                selectedModelID = nil
            }
        }
    }

    /// 切换当前使用的供应商与模型，并把该选择写入当前会话，使每个会话记住自己的模型。
    func selectModel(providerID: UUID, modelID: String) {
        guard let provider = selectableProviders.first(where: { $0.id == providerID }),
              provider.selectedModels.contains(where: { $0.id == modelID }) else {
            return
        }
        guard selectedProviderID != providerID || selectedModelID != modelID else { return }

        selectedProviderID = providerID
        selectedModelID = modelID

        if var draft = draftConversation, activeConversationID == draft.id {
            draft.providerID = providerID
            draft.modelID = modelID
            draftConversation = draft
            return
        }

        guard let convID = activeConversationID,
              let current = conversation(id: convID),
              current.providerID != providerID || current.modelID != modelID else { return }
        mutateConversation(id: convID, persist: true) { conv in
            conv.providerID = providerID
            conv.modelID = modelID
        }
    }

    /// 切换当前使用的供应商（默认选中其首个已勾选模型），并把该选择写入当前会话。
    func selectProvider(id: UUID) {
        guard let provider = selectableProviders.first(where: { $0.id == id }),
              let firstModel = provider.selectedModels.first else { return }
        selectModel(providerID: id, modelID: firstModel.id)
    }

    private func rememberSelectedProvider() {
        guard let userDefaults else { return }
        if let id = selectedProviderID {
            userDefaults.set(id.uuidString, forKey: Self.selectedProviderDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: Self.selectedProviderDefaultsKey)
        }
    }

    private func rememberSelectedModel() {
        guard let userDefaults else { return }
        if let modelID = selectedModelID, !modelID.isEmpty {
            userDefaults.set(modelID, forKey: Self.selectedModelDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: Self.selectedModelDefaultsKey)
        }
    }

    private func rememberActiveConversation() {
        guard let userDefaults else { return }
        if let id = activeConversationID, id == draftConversation?.id {
            return
        }
        if let id = activeConversationID {
            userDefaults.set(id.uuidString, forKey: Self.lastActiveConversationDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: Self.lastActiveConversationDefaultsKey)
        }
    }

    private func rememberLastChatTabUsedAt() {
        guard let userDefaults else { return }
        if let lastChatTabUsedAt {
            userDefaults.set(lastChatTabUsedAt.timeIntervalSince1970, forKey: Self.lastChatTabUsedAtDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: Self.lastChatTabUsedAtDefaultsKey)
        }
    }

    private func rememberReasoningRetentionPolicy() {
        guard let userDefaults else { return }
        userDefaults.set(reasoningRetentionPolicy.rawValue, forKey: Self.reasoningRetentionPolicyDefaultsKey)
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
        if let deepSeekProvider = providers.first(where: {
            $0.isEnabled
                && $0.isDeepSeekOfficialEndpoint
                && !$0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            return deepSeekProvider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// 开启一段仅存在于内存的草稿态新对话，直到发出第一条消息才真正落盘与写入会话列表。
    @discardableResult
    func startNewConversation(
        providerID: UUID? = nil,
        modelID: String? = nil,
        createdAt: Date = Date()
    ) -> ChatConversation {
        if var existingDraft = draftConversation, activeConversationID == existingDraft.id {
            if let providerID {
                existingDraft.providerID = providerID
                if let modelID {
                    existingDraft.modelID = modelID
                }
                draftConversation = existingDraft
            }
            return existingDraft
        }
        let resolvedProviderID = providerID ?? selectedProviderID ?? activeSelection?.provider.id
        let resolvedModelID = modelID ?? selectedModelID ?? activeSelection?.model.id
        let draft = ChatConversation(
            title: "新对话",
            providerID: resolvedProviderID,
            modelID: resolvedModelID,
            createdAt: createdAt,
            updatedAt: createdAt
        )
        draftConversation = draft
        activeConversationID = draft.id
        return draft
    }

    @discardableResult
    func createConversation(
        title: String = "新对话",
        providerID: UUID? = nil,
        modelID: String? = nil,
        createdAt: Date = Date()
    ) -> ChatConversation {
        if title.trimmingCharacters(in: .whitespacesAndNewlines) == "新对话" {
            return startNewConversation(providerID: providerID, modelID: modelID, createdAt: createdAt)
        }
        draftConversation = nil
        let resolvedProviderID = providerID ?? selectedProviderID ?? activeSelection?.provider.id
        let resolvedModelID = modelID ?? selectedModelID ?? activeSelection?.model.id
        let conv = ChatConversation(
            title: title,
            providerID: resolvedProviderID,
            modelID: resolvedModelID,
            createdAt: createdAt,
            updatedAt: createdAt
        )
        cacheLoadedConversation(conv)
        persistSingleConversationImmediately(conv, reorderIndex: true)
        activeConversationID = conv.id
        return conv
    }

    func ensureActiveConversation() -> ChatConversation {
        if let current = activeConversation {
            if current.id != draftConversation?.id {
                activeConversationID = current.id
                preloadConversationIfNeeded(id: current.id)
            }
            return current
        }
        return startNewConversation()
    }

    func selectConversation(id: UUID) {
        guard let entry = conversationIndex.first(where: { $0.id == id }) else { return }
        draftConversation = nil
        preloadConversationIfNeeded(id: id)
        activeConversationID = entry.id
        if let pid = entry.providerID,
           let provider = selectableProviders.first(where: { $0.id == pid }) {
            selectedProviderID = pid
            if let mid = entry.modelID,
               provider.selectedModels.contains(where: { $0.id == mid }) {
                selectedModelID = mid
            } else {
                selectedModelID = provider.selectedModels.first?.id
            }
        }
    }

    /// 记录聊天 Tab 最近一次活跃时间（切走、退后台或发送消息时刷新）。
    func recordChatTabActivity(at date: Date = Date()) {
        lastChatTabUsedAt = date
        rememberLastChatTabUsedAt()
    }

    /// 每次进入/回到聊天 Tab 时检查距离上次使用是否已超过阈值；超时且当前不在空白会话则自动开启草稿态新会话。
    @discardableResult
    func handleChatTabEntered(
        at now: Date = Date(),
        inactivityThreshold: TimeInterval = ChatStore.chatIdleNewConversationInterval,
        isBusy: Bool = false
    ) -> Bool {
        defer { recordChatTabActivity(at: now) }

        guard !isBusy, !conversationIndex.isEmpty, !isInDraftConversation else {
            return false
        }

        guard let referenceDate = lastChatTabUsedAt ?? conversationIndex.map(\.updatedAt).max(),
              now.timeIntervalSince(referenceDate) >= inactivityThreshold else {
            return false
        }

        if let current = activeConversation,
           current.messages.isEmpty,
           current.compressedContext == nil {
            return false
        }

        _ = startNewConversation(createdAt: now)
        return true
    }

    func renameConversation(id: UUID, title: String) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        mutateConversation(id: id, persist: true) { conv in
            conv.title = cleaned
            conv.isTitleManuallyEdited = true
            conv.updatedAt = Date()
        }
    }

    func markLLMTitleAttempted(id: UUID) {
        mutateConversation(id: id, persist: true) { conv in
            conv.hasLLMTitle = true
        }
    }

    func applyGeneratedTitle(id: UUID, title: String) {
        let cleaned = ChatContextHelper.sanitizeShortTitle(title, maxLength: 16)
        guard !cleaned.isEmpty else { return }
        mutateConversation(id: id, persist: true) { conv in
            guard !conv.isTitleManuallyEdited else { return }
            conv.title = cleaned
            conv.hasLLMTitle = true
        }
    }

    @discardableResult
    func forkConversation(id: UUID) -> ChatConversation? {
        guard let source = conversation(id: id) else { return nil }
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

        let now = Date()
        let forked = ChatConversation(
            title: baseTitle,
            providerID: source.providerID,
            modelID: source.modelID,
            isPinned: false,
            messages: clonedMessages,
            createdAt: now,
            updatedAt: now,
            compressedContext: source.compressedContext,
            compressedThroughMessageCount: source.compressedThroughMessageCount,
            lastKnownPromptTokens: source.lastKnownPromptTokens,
            lastPromptMeasuredAtMessageCount: source.lastPromptMeasuredAtMessageCount,
            compressionCount: source.compressionCount,
            hasLLMTitle: true,
            isTitleManuallyEdited: false
        )
        cacheLoadedConversation(forked)
        persistSingleConversationImmediately(forked, reorderIndex: true)
        draftConversation = nil
        activeConversationID = forked.id
        return forked
    }

    func applyCompressedContext(conversationID: UUID, summary: String, throughMessageCount: Int) {
        let cleaned = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        mutateConversation(id: conversationID, persist: true) { conv in
            conv.compressedContext = cleaned
            conv.compressedThroughMessageCount = min(max(0, throughMessageCount), conv.messages.count)
            conv.compressionCount += 1
            conv.lastKnownPromptTokens = 0
            conv.lastPromptMeasuredAtMessageCount = conv.compressedThroughMessageCount
            conv.updatedAt = Date()
        }
    }

    func togglePinConversation(id: UUID) {
        mutateConversation(id: id, reorderIndex: true, persist: true) { conv in
            conv.isPinned.toggle()
        }
    }

    func markConversationExported(id: UUID, kind: QuickNoteKind, contentFingerprint: String) {
        mutateConversation(id: id, persist: true) { conv in
            switch kind {
            case .idea:
                conv.exportedIdeaFingerprint = contentFingerprint
            case .task:
                conv.exportedTaskFingerprint = contentFingerprint
            }
        }
    }

    func deleteConversation(id: UUID) {
        if draftConversation?.id == id {
            draftConversation = nil
            if activeConversationID == id {
                activeConversationID = conversationIndex.first?.id
            }
            return
        }

        if let target = loadedConversations[id] ?? storageEngine.loadConversation(id: id) {
            for msg in target.messages {
                for att in msg.attachments {
                    try? FileManager.default.removeItem(at: attachmentURL(for: att))
                }
                for file in msg.fileAttachments {
                    try? FileManager.default.removeItem(at: fileAttachmentTextURL(for: file))
                }
                removeCachedTTSFiles(forMessageID: msg.id)
            }
        } else if let entry = conversationIndex.first(where: { $0.id == id }) {
            for attName in entry.attachmentFileNames {
                try? FileManager.default.removeItem(at: attachmentsDirectoryURL.appendingPathComponent(attName))
            }
        }

        loadedConversations.removeValue(forKey: id)
        lruConversationIDs.removeAll { $0 == id }
        dirtyConversationIDs.remove(id)
        conversationIndex.removeAll { $0.id == id }

        let indexSnapshot = conversationIndex
        persistenceQueue.sync {
            storageEngine.deleteConversationFile(id: id)
            storageEngine.saveIndex(indexSnapshot)
        }

        if activeConversationID == id {
            activeConversationID = conversationIndex.first?.id
        }
        cleanupOrphanedAttachments()
    }

    func clearMessages(in conversationID: UUID) {
        if draftConversation?.id == conversationID {
            return
        }
        guard let existing = conversation(id: conversationID) else { return }
        let wasActive = (activeConversationID == conversationID)
        let preservedProviderID = existing.providerID

        for msg in existing.messages {
            for att in msg.attachments {
                try? FileManager.default.removeItem(at: attachmentURL(for: att))
            }
            for file in msg.fileAttachments {
                try? FileManager.default.removeItem(at: fileAttachmentTextURL(for: file))
            }
            removeCachedTTSFiles(forMessageID: msg.id)
        }

        loadedConversations.removeValue(forKey: conversationID)
        lruConversationIDs.removeAll { $0 == conversationID }
        dirtyConversationIDs.remove(conversationID)
        conversationIndex.removeAll { $0.id == conversationID }

        let indexSnapshot = conversationIndex
        persistenceQueue.sync {
            storageEngine.deleteConversationFile(id: conversationID)
            storageEngine.saveIndex(indexSnapshot)
        }

        if wasActive {
            _ = startNewConversation(providerID: preservedProviderID)
        }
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

    /// Sweeps any unreferenced image/text/blob/TTS cache files left behind on disk.
    @discardableResult
    func cleanupOrphanedAttachments() -> ChatStorageCleanupResult {
        var referencedFiles = Set<String>()
        var referencedBlobs = Set<String>()

        for entry in conversationIndex {
            for fileName in entry.attachmentFileNames {
                referencedFiles.insert(fileName)
            }
            for blobName in entry.blobFileNames {
                referencedBlobs.insert(blobName)
            }
        }
        for (_, cached) in loadedConversations {
            for msg in cached.messages {
                for img in msg.attachments { referencedFiles.insert(img.fileName) }
                for file in msg.fileAttachments { referencedFiles.insert(file.textFileName) }
            }
        }

        var removedCount = 0
        var freedBytes: Int64 = 0

        if let files = try? FileManager.default.contentsOfDirectory(
            at: attachmentsDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) {
            for url in files where !referencedFiles.contains(url.lastPathComponent) {
                let size = ChatStorageEngine.fileSizeBytes(at: url)
                if (try? FileManager.default.removeItem(at: url)) != nil {
                    removedCount += 1
                    freedBytes += size
                }
            }
        }

        let blobResult = storageEngine.sweepOrphanedBlobs(referencedBlobNames: referencedBlobs)
        removedCount += blobResult.removedCount
        freedBytes += blobResult.freedBytes

        let ttsPurged = DeepSeekAudioService.purgeExpiredTTSCache(in: ttsCacheDirectoryURL)
        removedCount += ttsPurged

        if let ttsFiles = try? FileManager.default.contentsOfDirectory(
            at: ttsCacheDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ), !ttsFiles.isEmpty {
            var referencedMessagePrefixes = Set<String>()
            for entry in conversationIndex {
                if let conv = loadedConversations[entry.id] ?? storageEngine.loadConversation(id: entry.id) {
                    for msg in conv.messages {
                        referencedMessagePrefixes.insert(msg.id.uuidString)
                    }
                }
            }
            for url in ttsFiles {
                let name = url.lastPathComponent
                let belongs = referencedMessagePrefixes.contains(where: { name.hasPrefix($0) })
                if !belongs {
                    let size = ChatStorageEngine.fileSizeBytes(at: url)
                    if (try? FileManager.default.removeItem(at: url)) != nil {
                        removedCount += 1
                        freedBytes += size
                    }
                }
            }
        }

        return ChatStorageCleanupResult(
            affectedConversations: 0,
            affectedMessages: 0,
            removedFiles: removedCount,
            freedBytes: freedBytes
        )
    }

    func appendMessage(_ message: ChatMessage, to conversationID: UUID) {
        if let draft = draftConversation, draft.id == conversationID {
            let effectiveCreatedAt = max(draft.createdAt, message.createdAt)
            var conv = ChatConversation(
                id: draft.id,
                title: draft.title,
                providerID: draft.providerID ?? selectedProviderID ?? activeSelection?.provider.id,
                modelID: draft.modelID ?? selectedModelID ?? activeSelection?.model.id,
                isPinned: draft.isPinned,
                messages: draft.messages,
                createdAt: effectiveCreatedAt,
                updatedAt: effectiveCreatedAt,
                compressedContext: draft.compressedContext,
                compressedThroughMessageCount: draft.compressedThroughMessageCount,
                lastKnownPromptTokens: draft.lastKnownPromptTokens,
                lastPromptMeasuredAtMessageCount: draft.lastPromptMeasuredAtMessageCount,
                compressionCount: draft.compressionCount,
                hasLLMTitle: draft.hasLLMTitle,
                isTitleManuallyEdited: draft.isTitleManuallyEdited,
                exportedIdeaFingerprint: draft.exportedIdeaFingerprint,
                exportedTaskFingerprint: draft.exportedTaskFingerprint
            )
            draftConversation = nil
            applyAppendedMessage(message, to: &conv)
            cacheLoadedConversation(conv)
            persistSingleConversationImmediately(conv, reorderIndex: true)
            activeConversationID = conv.id
            rememberActiveConversation()
            return
        }

        mutateConversation(id: conversationID, persist: true) { conv in
            applyAppendedMessage(message, to: &conv)
        }
    }

    private func applyAppendedMessage(_ message: ChatMessage, to conv: inout ChatConversation) {
        conv.messages.append(message)
        conv.updatedAt = Date()
        if message.role == .user && conv.title == "新对话" && !conv.isTitleManuallyEdited {
            let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
                let short = ChatContextHelper.sanitizeShortTitle(firstLine, maxLength: 14)
                conv.title = short.isEmpty ? "新对话" : (firstLine.count > 14 ? "\(short)…" : short)
            } else if !message.attachments.isEmpty {
                conv.title = "图片对话"
            } else if let firstFile = message.fileAttachments.first {
                let stem = (firstFile.displayName as NSString).deletingPathExtension
                let short = ChatContextHelper.sanitizeShortTitle(stem, maxLength: 14)
                conv.title = short.isEmpty ? "文档对话" : short
            }
        }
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
        persist: Bool = false,
        debouncedPersist: Bool = false
    ) {
        guard var conv = conversation(id: conversationID),
              let mIdx = conv.messages.firstIndex(where: { $0.id == messageID }) else { return }

        conv.messages[mIdx].content = content
        conv.messages[mIdx].reasoningContent = reasoningContent
        conv.messages[mIdx].isError = isError
        if let webSources {
            conv.messages[mIdx].webSources = webSources
        }
        if let tokenUsage {
            conv.messages[mIdx].tokenUsage = tokenUsage
            if !tokenUsage.isEstimated && tokenUsage.promptTokens > 0 {
                conv.lastKnownPromptTokens = tokenUsage.promptTokens
                conv.lastPromptMeasuredAtMessageCount = mIdx
            }
        }
        if let durationSeconds {
            conv.messages[mIdx].durationSeconds = durationSeconds
        }
        if let completedAt {
            conv.messages[mIdx].createdAt = completedAt
        }
        conv.updatedAt = Date()

        cacheLoadedConversation(conv)

        if persist {
            persistSingleConversationImmediately(conv, reorderIndex: false)
        } else if debouncedPersist {
            updateIndexEntryMetadataInMemory(from: conv)
            scheduleDebouncedSave(for: conv.id)
        }
    }

    func removeTrailingAssistantMessageIfNeeded(in conversationID: UUID) {
        guard let conv = conversation(id: conversationID),
              let last = conv.messages.last,
              last.role == .assistant else { return }
        mutateConversation(id: conversationID, persist: true) { current in
            if current.messages.last?.role == .assistant {
                current.messages.removeLast()
                current.updatedAt = Date()
            }
        }
    }

    // MARK: - Storage Pruning, Breakdown & Cache Maintenance

    @discardableResult
    func pruneReasoningContent(
        olderThanDays: Int? = nil,
        includePinned: Bool = false,
        now: Date = Date()
    ) -> ChatStorageCleanupResult {
        flushPendingSaves()

        let cutoff: Date? = olderThanDays.map { days in
            now.addingTimeInterval(-TimeInterval(max(0, days)) * 24 * 60 * 60)
        }

        var affectedConversations = 0
        var affectedMessages = 0
        var estimatedRawFreedBytes: Int64 = 0
        var conversationFileSavings: Int64 = 0
        var didMutateAny = false

        for idx in conversationIndex.indices {
            let entry = conversationIndex[idx]
            guard entry.hasReasoningContent else { continue }
            if !includePinned && entry.isPinned { continue }
            if let cutoff {
                let referenceDate = max(entry.updatedAt, entry.createdAt)
                guard referenceDate < cutoff else { continue }
            }

            guard var conv = loadedConversations[entry.id] ?? storageEngine.loadConversation(id: entry.id) else {
                continue
            }

            var clearedInConv = 0
            for mIdx in conv.messages.indices where !conv.messages[mIdx].reasoningContent.isEmpty {
                estimatedRawFreedBytes += Int64(conv.messages[mIdx].reasoningContent.utf8.count)
                conv.messages[mIdx].reasoningContent = ""
                clearedInConv += 1
            }

            guard clearedInConv > 0 else { continue }
            affectedConversations += 1
            affectedMessages += clearedInConv
            didMutateAny = true

            if loadedConversations[conv.id] != nil || conv.id == activeConversationID {
                cacheLoadedConversation(conv)
            }

            let oldBytes = entry.compressedFileBytes
            let updatedEntry = persistenceQueue.sync {
                storageEngine.saveConversation(conv)
            }
            conversationFileSavings += max(0, oldBytes - updatedEntry.compressedFileBytes)
            conversationIndex[idx] = updatedEntry
        }

        if didMutateAny {
            conversationIndex.sort(by: ChatConversationIndexEntry.sortPredicate)
            let snapshot = conversationIndex
            persistenceQueue.sync {
                storageEngine.saveIndex(snapshot)
            }
        }

        let referencedBlobs = Set(conversationIndex.flatMap(\.blobFileNames))
        let blobSweep = storageEngine.sweepOrphanedBlobs(referencedBlobNames: referencedBlobs)
        let actualDiskFreed = max(conversationFileSavings + blobSweep.freedBytes, blobSweep.freedBytes)

        return ChatStorageCleanupResult(
            affectedConversations: affectedConversations,
            affectedMessages: affectedMessages,
            removedFiles: blobSweep.removedCount,
            freedBytes: max(actualDiskFreed, estimatedRawFreedBytes > 0 ? actualDiskFreed : 0)
        )
    }

    @discardableResult
    func deleteUnpinnedConversations(olderThanDays days: Int, now: Date = Date()) -> ChatStorageCleanupResult {
        flushPendingSaves()

        let cutoff = now.addingTimeInterval(-TimeInterval(max(0, days)) * 24 * 60 * 60)
        let targets = conversationIndex.filter { entry in
            !entry.isPinned && max(entry.updatedAt, entry.createdAt) < cutoff
        }
        guard !targets.isEmpty else {
            return ChatStorageCleanupResult(affectedConversations: 0, affectedMessages: 0, removedFiles: 0, freedBytes: 0)
        }

        var removedFiles = 0
        var freedBytes: Int64 = 0
        var totalMessages = 0
        let targetIDs = Set(targets.map(\.id))

        for entry in targets {
            totalMessages += entry.messageCount
            if let conv = loadedConversations[entry.id] ?? storageEngine.loadConversation(id: entry.id) {
                for msg in conv.messages {
                    removeCachedTTSFiles(forMessageID: msg.id)
                }
            }
            for attName in entry.attachmentFileNames {
                let url = attachmentsDirectoryURL.appendingPathComponent(attName)
                let size = ChatStorageEngine.fileSizeBytes(at: url)
                if (try? FileManager.default.removeItem(at: url)) != nil {
                    removedFiles += 1
                    freedBytes += size
                }
            }

            let convURL = storageEngine.conversationFileURL(for: entry.id)
            let convBytes = ChatStorageEngine.fileSizeBytes(at: convURL)
            storageEngine.deleteConversationFile(id: entry.id)
            if convBytes > 0 {
                removedFiles += 1
                freedBytes += convBytes
            }

            loadedConversations.removeValue(forKey: entry.id)
            lruConversationIDs.removeAll { $0 == entry.id }
            dirtyConversationIDs.remove(entry.id)
        }

        conversationIndex.removeAll { targetIDs.contains($0.id) }
        let snapshot = conversationIndex
        persistenceQueue.sync {
            storageEngine.saveIndex(snapshot)
        }

        if let activeConversationID, targetIDs.contains(activeConversationID) {
            self.activeConversationID = conversationIndex.first?.id
        }

        let sweepResult = cleanupOrphanedAttachments()
        removedFiles += sweepResult.removedFiles
        freedBytes += sweepResult.freedBytes

        return ChatStorageCleanupResult(
            affectedConversations: targets.count,
            affectedMessages: totalMessages,
            removedFiles: removedFiles,
            freedBytes: freedBytes
        )
    }

    @discardableResult
    func clearTransientCaches() -> ChatStorageCleanupResult {
        let ttsBefore = ChatStorageEngine.directorySizeBytes(at: ttsCacheDirectoryURL)
        let ttsRemoved = DeepSeekAudioService.clearAllTTSCache(in: ttsCacheDirectoryURL)
        let ttsAfter = ChatStorageEngine.directorySizeBytes(at: ttsCacheDirectoryURL)
        let ttsFreed = max(0, ttsBefore - ttsAfter)

        let exportSweep = ChatArtifactExportService.clearAllExportFiles()

        return ChatStorageCleanupResult(
            affectedConversations: 0,
            affectedMessages: 0,
            removedFiles: ttsRemoved + exportSweep.removedCount,
            freedBytes: ttsFreed + exportSweep.freedBytes
        )
    }

    func storageBreakdown() -> ChatStorageBreakdown {
        var pinnedCount = 0
        var totalMessages = 0
        var reasoningBytes: Int64 = 0
        var reasoningMessages = 0
        var contentBytes: Int64 = 0
        var uniqueBlobs = Set<String>()

        for entry in conversationIndex {
            if entry.isPinned { pinnedCount += 1 }
            totalMessages += entry.messageCount
            reasoningBytes += entry.reasoningTextBytes
            reasoningMessages += entry.reasoningMessageCount
            contentBytes += entry.contentTextBytes
            for blob in entry.blobFileNames {
                uniqueBlobs.insert(blob)
            }
        }

        let conversationsDisk = ChatStorageEngine.directorySizeBytes(at: storageEngine.conversationsDirectoryURL)
            + ChatStorageEngine.fileSizeBytes(at: storageEngine.indexFileURL)
        let blobsDisk = ChatStorageEngine.directorySizeBytes(at: storageEngine.blobsDirectoryURL)
        let attachmentsDisk = ChatStorageEngine.directorySizeBytes(at: attachmentsDirectoryURL)
        let ttsDisk = ChatStorageEngine.directorySizeBytes(at: ttsCacheDirectoryURL)
        let exportDisk = ChatArtifactExportService.exportDirectorySizeBytes()

        return ChatStorageBreakdown(
            conversationCount: conversationIndex.count,
            pinnedConversationCount: pinnedCount,
            totalMessageCount: totalMessages,
            conversationsDiskBytes: conversationsDisk,
            externalBlobsDiskBytes: blobsDisk,
            attachmentsDiskBytes: attachmentsDisk,
            ttsCacheDiskBytes: ttsDisk,
            exportCacheDiskBytes: exportDisk,
            externalBlobCount: uniqueBlobs.count,
            reasoningTextBytes: reasoningBytes,
            reasoningMessageCount: reasoningMessages,
            uncompressedTextBytes: contentBytes + reasoningBytes
        )
    }

    // MARK: - In-Memory Cache & Per-Conversation Index Helpers

    private func preloadConversationIfNeeded(id: UUID) {
        if loadedConversations[id] != nil {
            touchLoadedConversationLRU(id)
            return
        }
        guard conversationIndex.contains(where: { $0.id == id }),
              let loaded = storageEngine.loadConversation(id: id) else {
            return
        }
        cacheLoadedConversation(loaded)
    }

    private func cacheLoadedConversation(_ conv: ChatConversation) {
        loadedConversations[conv.id] = conv
        touchLoadedConversationLRU(conv.id)
    }

    private func touchLoadedConversationLRU(_ id: UUID) {
        lruConversationIDs.removeAll { $0 == id }
        lruConversationIDs.append(id)
        evictLoadedConversationsIfNeeded()
    }

    private func evictLoadedConversationsIfNeeded() {
        guard loadedConversations.count > Self.maxCachedConversations else { return }
        for candidate in lruConversationIDs {
            guard loadedConversations.count > Self.maxCachedConversations else { break }
            if candidate == activeConversationID || dirtyConversationIDs.contains(candidate) {
                continue
            }
            loadedConversations.removeValue(forKey: candidate)
            lruConversationIDs.removeAll { $0 == candidate }
        }
    }

    private func mutateConversation(
        id: UUID,
        reorderIndex: Bool = false,
        persist: Bool,
        _ body: (inout ChatConversation) -> Void
    ) {
        if var draft = draftConversation, draft.id == id {
            body(&draft)
            draftConversation = draft
            return
        }
        guard var conv = conversation(id: id) else { return }
        body(&conv)
        cacheLoadedConversation(conv)
        if persist {
            persistSingleConversationImmediately(conv, reorderIndex: reorderIndex)
        } else {
            updateIndexEntryMetadataInMemory(from: conv, reorder: reorderIndex)
        }
    }

    private func updateIndexEntryMetadataInMemory(from conv: ChatConversation, reorder: Bool = false) {
        let existing = conversationIndex.first(where: { $0.id == conv.id })
        let updated = storageEngine.makeIndexEntry(
            from: conv,
            compressedFileBytes: existing?.compressedFileBytes,
            blobFileNames: existing?.blobFileNames
        )
        upsertIndexEntry(updated, reorder: reorder)
    }

    private func upsertIndexEntry(_ entry: ChatConversationIndexEntry, reorder: Bool) {
        if let idx = conversationIndex.firstIndex(where: { $0.id == entry.id }) {
            conversationIndex[idx] = entry
            if reorder {
                conversationIndex.sort(by: ChatConversationIndexEntry.sortPredicate)
            }
        } else {
            conversationIndex.append(entry)
            conversationIndex.sort(by: ChatConversationIndexEntry.sortPredicate)
        }
    }

    private func persistSingleConversationImmediately(_ conv: ChatConversation, reorderIndex: Bool) {
        dirtyConversationIDs.remove(conv.id)
        if dirtyConversationIDs.isEmpty {
            pendingDebouncedSave?.cancel()
            pendingDebouncedSave = nil
            hasUnsavedDebouncedChanges = false
        }

        let entry: ChatConversationIndexEntry = persistenceQueue.sync {
            storageEngine.saveConversation(conv)
        }
        upsertIndexEntry(entry, reorder: reorderIndex)
        let indexSnapshot = conversationIndex
        persistenceQueue.sync {
            storageEngine.saveIndex(indexSnapshot)
        }
    }

    private func scheduleDebouncedSave(for conversationID: UUID) {
        dirtyConversationIDs.insert(conversationID)
        hasUnsavedDebouncedChanges = true
        pendingDebouncedSave?.cancel()

        let dirtySnapshots: [ChatConversation] = dirtyConversationIDs.compactMap { loadedConversations[$0] }
        let indexSnapshot = conversationIndex
        let engine = storageEngine

        let workItem = DispatchWorkItem { [weak self] in
            var nextIndex = indexSnapshot
            for snapshot in dirtySnapshots {
                let entry = engine.saveConversation(snapshot)
                if let idx = nextIndex.firstIndex(where: { $0.id == entry.id }) {
                    nextIndex[idx] = entry
                } else {
                    nextIndex.append(entry)
                    nextIndex.sort(by: ChatConversationIndexEntry.sortPredicate)
                }
            }
            engine.saveIndex(nextIndex)

            let savedIDs = Set(dirtySnapshots.map(\.id))
            DispatchQueue.main.async {
                guard let self else { return }
                for entry in nextIndex where savedIDs.contains(entry.id) {
                    if let idx = self.conversationIndex.firstIndex(where: { $0.id == entry.id }) {
                        // Preserve newer in-memory message counts/updates if user kept streaming during write
                        if self.conversationIndex[idx].updatedAt <= entry.updatedAt {
                            self.conversationIndex[idx] = entry
                        }
                    }
                }
                self.dirtyConversationIDs.subtract(savedIDs)
                if self.dirtyConversationIDs.isEmpty {
                    self.hasUnsavedDebouncedChanges = false
                }
            }
        }
        pendingDebouncedSave = workItem
        persistenceQueue.asyncAfter(deadline: .now() + 0.65, execute: workItem)
    }

    // MARK: - Image Attachments

    func saveImageAttachment(_ image: UIImage) -> ChatImageAttachment? {
        let resized = Self.downscaleImageIfNeeded(image, maxDimension: 1600)
        guard let data = resized.jpegData(compressionQuality: 0.82) else { return nil }
        let id = UUID()
        let fileName = "\(id.uuidString).jpg"
        let url = attachmentsDirectoryURL.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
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
        try Data(extractedText.utf8).write(
            to: destURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )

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

    // MARK: - Persistence & Keychain Secret Migration

    private static func providerKeychainAccount(for id: UUID) -> String {
        "provider.\(id.uuidString)"
    }

    private func load() {
        isApplyingLoadedState = true
        defer { isApplyingLoadedState = false }

        var needsProvidersMigrationRewrite = false
        if let data = try? Data(contentsOf: providersFileURL),
           var decoded = try? JSONDecoder().decode([LLMProviderConfig].self, from: data) {
            for idx in decoded.indices {
                let account = Self.providerKeychainAccount(for: decoded[idx].id)
                let legacyPlaintextKey = decoded[idx].apiKey
                if !legacyPlaintextKey.isEmpty {
                    // One-time migration: move plaintext API key from JSON into Keychain and scrub disk copy
                    keychain.set(legacyPlaintextKey, forAccount: account)
                    needsProvidersMigrationRewrite = true
                } else if let storedKey = keychain.get(account: account) {
                    decoded[idx].apiKey = storedKey
                }
            }
            providers = decoded
        }
        if needsProvidersMigrationRewrite {
            saveProviders()
        }

        // 恢复上次使用的供应商与模型；若已被删除、禁用或取消勾选则回退到首个可选模型
        if let userDefaults,
           let raw = userDefaults.string(forKey: Self.selectedProviderDefaultsKey),
           let savedID = UUID(uuidString: raw),
           let matchedProvider = selectableProviders.first(where: { $0.id == savedID }) {
            selectedProviderID = savedID
            if let savedModelID = userDefaults.string(forKey: Self.selectedModelDefaultsKey),
               matchedProvider.selectedModels.contains(where: { $0.id == savedModelID }) {
                selectedModelID = savedModelID
            } else {
                selectedModelID = matchedProvider.selectedModels.first?.id
            }
        } else {
            reconcileActiveSelection()
        }

        // 仅加载轻量会话索引（首次升级自动从旧版 chat_conversations.json 迁移拆分与压缩）
        conversationIndex = storageEngine.loadIndexOrMigrateLegacy()
        let prunedBlankIDs = prunePersistedBlankConversationsOnLoad()

        if let userDefaults,
           let rawPolicy = userDefaults.string(forKey: Self.reasoningRetentionPolicyDefaultsKey),
           let parsedPolicy = ChatReasoningRetentionPolicy(rawValue: rawPolicy) {
            reasoningRetentionPolicy = parsedPolicy
        } else {
            reasoningRetentionPolicy = .keepAll
        }

        if let userDefaults,
           userDefaults.object(forKey: Self.lastChatTabUsedAtDefaultsKey) != nil {
            let ts = userDefaults.double(forKey: Self.lastChatTabUsedAtDefaultsKey)
            lastChatTabUsedAt = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        } else {
            lastChatTabUsedAt = nil
        }

        if let userDefaults,
           let raw = userDefaults.string(forKey: Self.lastActiveConversationDefaultsKey),
           let savedID = UUID(uuidString: raw) {
            if conversationIndex.contains(where: { $0.id == savedID }) {
                activeConversationID = savedID
            } else if prunedBlankIDs.contains(savedID) {
                let draft = ChatConversation(
                    title: "新对话",
                    providerID: selectedProviderID ?? activeSelection?.provider.id,
                    modelID: selectedModelID ?? activeSelection?.model.id
                )
                draftConversation = draft
                activeConversationID = draft.id
            } else {
                activeConversationID = conversationIndex.first?.id
            }
        } else {
            activeConversationID = conversationIndex.first?.id
        }

        if let activeConversationID, activeConversationID != draftConversation?.id {
            preloadConversationIfNeeded(id: activeConversationID)
        }

        if let days = reasoningRetentionPolicy.days {
            pruneReasoningContent(olderThanDays: days, includePinned: false)
        }

        var needsToolsMigrationRewrite = false
        if let data = try? Data(contentsOf: deepSeekToolsFileURL),
           var decoded = try? JSONDecoder().decode(DeepSeekToolsConfig.self, from: data) {
            if !decoded.apiKey.isEmpty {
                keychain.set(decoded.apiKey, forAccount: Self.deepSeekToolsKeychainAccount)
                needsToolsMigrationRewrite = true
            } else if let storedKey = keychain.get(account: Self.deepSeekToolsKeychainAccount) {
                decoded.apiKey = storedKey
            }
            deepSeekToolsConfig = decoded
        }
        if needsToolsMigrationRewrite {
            saveDeepSeekToolsConfig()
        }
    }

    func saveProviders() {
        // Persist API keys in Keychain and scrub them from the JSON representation on disk
        let sanitized: [LLMProviderConfig] = providers.map { provider in
            let account = Self.providerKeychainAccount(for: provider.id)
            if provider.apiKey.isEmpty {
                keychain.delete(account: account)
            } else {
                keychain.set(provider.apiKey, forAccount: account)
            }
            var copy = provider
            copy.apiKey = ""
            return copy
        }
        guard let data = try? JSONEncoder().encode(sanitized) else { return }
        try? data.write(
            to: providersFileURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    func saveConversations(debounced: Bool = false) {
        if debounced {
            if let activeConversationID, activeConversationID != draftConversation?.id {
                scheduleDebouncedSave(for: activeConversationID)
            }
            return
        }

        pendingDebouncedSave?.cancel()
        pendingDebouncedSave = nil
        hasUnsavedDebouncedChanges = false

        let idsToSave: Set<UUID> = dirtyConversationIDs.isEmpty
            ? (activeConversationID.flatMap { $0 == draftConversation?.id ? nil : [$0] } ?? [])
            : dirtyConversationIDs
        let snapshots = idsToSave.compactMap { loadedConversations[$0] }
        dirtyConversationIDs.removeAll()

        if !snapshots.isEmpty {
            let savedEntries: [ChatConversationIndexEntry] = persistenceQueue.sync {
                snapshots.map { storageEngine.saveConversation($0) }
            }
            for entry in savedEntries {
                upsertIndexEntry(entry, reorder: false)
            }
            let indexSnapshot = conversationIndex
            persistenceQueue.sync {
                storageEngine.saveIndex(indexSnapshot)
            }
        }
    }

    @discardableResult
    private func prunePersistedBlankConversationsOnLoad() -> Set<UUID> {
        let blankIDs = Set(
            conversationIndex
                .filter { $0.messageCount == 0 && !$0.hasCompressedContext && !$0.isPinned && $0.title == "新对话" }
                .map(\.id)
        )
        guard !blankIDs.isEmpty else { return [] }

        conversationIndex.removeAll { blankIDs.contains($0.id) }
        let indexSnapshot = conversationIndex
        let engine = storageEngine
        persistenceQueue.sync {
            for id in blankIDs {
                engine.deleteConversationFile(id: id)
            }
            engine.saveIndex(indexSnapshot)
        }
        return blankIDs
    }

    /// Immediately writes any throttled conversation updates to disk (e.g. when entering background).
    func flushPendingSaves() {
        guard hasUnsavedDebouncedChanges || pendingDebouncedSave != nil || !dirtyConversationIDs.isEmpty else {
            return
        }
        saveConversations(debounced: false)
    }

    func saveDeepSeekToolsConfig() {
        if deepSeekToolsConfig.apiKey.isEmpty {
            keychain.delete(account: Self.deepSeekToolsKeychainAccount)
        } else {
            keychain.set(deepSeekToolsConfig.apiKey, forAccount: Self.deepSeekToolsKeychainAccount)
        }
        var sanitized = deepSeekToolsConfig
        sanitized.apiKey = ""
        guard let data = try? JSONEncoder().encode(sanitized) else { return }
        try? data.write(
            to: deepSeekToolsFileURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }
}
