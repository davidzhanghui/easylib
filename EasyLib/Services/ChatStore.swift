import Foundation
import Observation
import PDFKit
import UIKit

// MARK: - Persistent Chat & LLM Configuration Store

@Observable
final class ChatStore {
    static let shared = ChatStore()

    private(set) var providers: [LLMProviderConfig] = []
    private(set) var conversations: [ChatConversation] = []
    private(set) var sortedConversations: [ChatConversation] = []
    private(set) var deepSeekToolsConfig: DeepSeekToolsConfig = DeepSeekToolsConfig()
    var activeConversationID: UUID?
    var selectedProviderID: UUID? {
        didSet { rememberSelectedProvider() }
    }

    private static let selectedProviderDefaultsKey = "AgentChat.selectedProviderID"
    private static let deepSeekToolsKeychainAccount = "deepseek.tools.apiKey"

    let baseDirectory: URL
    private let providersFileURL: URL
    private let conversationsFileURL: URL
    private let deepSeekToolsFileURL: URL
    private let attachmentsDirectoryURL: URL
    let ttsCacheDirectoryURL: URL
    private let keychain: KeychainStore
    private let usesCustomDirectory: Bool

    private let persistenceQueue = DispatchQueue(label: "com.easylib.chat-persistence", qos: .utility)
    private var pendingDebouncedSave: DispatchWorkItem?
    private var hasUnsavedDebouncedChanges = false

    init(baseDirectory: URL? = nil, keychain: KeychainStore? = nil) {
        self.usesCustomDirectory = (baseDirectory != nil)

        if let customDir = baseDirectory {
            self.baseDirectory = customDir
            self.keychain = keychain ?? KeychainStore.scoped(for: customDir)
        } else {
            let targetRoot = BookStoragePaths.agentChatDirectory
            Self.migrateLegacyDocumentsDirectoryIfNeeded(to: targetRoot)
            self.baseDirectory = targetRoot
            self.keychain = keychain ?? KeychainStore.shared
        }

        self.providersFileURL = self.baseDirectory.appendingPathComponent("llm_providers.json")
        self.conversationsFileURL = self.baseDirectory.appendingPathComponent("chat_conversations.json")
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
        keychain.delete(account: Self.providerKeychainAccount(for: id))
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
        guard !usesCustomDirectory else { return }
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
        refreshSortedConversations()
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
        refreshSortedConversations()
        saveConversations()
    }

    func markLLMTitleAttempted(id: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].hasLLMTitle = true
        syncConversationInSortedCache(conversations[idx])
        saveConversations()
    }

    func applyGeneratedTitle(id: UUID, title: String) {
        let cleaned = ChatContextHelper.sanitizeShortTitle(title, maxLength: 16)
        guard !cleaned.isEmpty, let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        guard !conversations[idx].isTitleManuallyEdited else { return }
        conversations[idx].title = cleaned
        conversations[idx].hasLLMTitle = true
        syncConversationInSortedCache(conversations[idx])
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
        refreshSortedConversations()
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
        refreshSortedConversations()
        saveConversations()
    }

    func togglePinConversation(id: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].isPinned.toggle()
        refreshSortedConversations()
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
        syncConversationInSortedCache(conversations[idx])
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
        refreshSortedConversations()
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
        refreshSortedConversations()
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
        refreshSortedConversations()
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
        persist: Bool = false,
        debouncedPersist: Bool = false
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
        syncConversationInSortedCache(conversations[cIdx], reorderIfNeeded: persist)
        if persist {
            saveConversations(debounced: false)
        } else if debouncedPersist {
            saveConversations(debounced: true)
        }
    }

    func removeTrailingAssistantMessageIfNeeded(in conversationID: UUID) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let last = conversations[cIdx].messages.last,
              last.role == .assistant else { return }
        conversations[cIdx].messages.removeLast()
        conversations[cIdx].updatedAt = Date()
        refreshSortedConversations()
        saveConversations()
    }

    // MARK: - Sorted Cache Maintenance

    private func refreshSortedConversations() {
        sortedConversations = conversations.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func syncConversationInSortedCache(_ updated: ChatConversation, reorderIfNeeded: Bool = false) {
        if let idx = sortedConversations.firstIndex(where: { $0.id == updated.id }) {
            sortedConversations[idx] = updated
            if reorderIfNeeded {
                let needsReorder: Bool = {
                    if idx > 0 {
                        let prev = sortedConversations[idx - 1]
                        if prev.isPinned == updated.isPinned && updated.updatedAt > prev.updatedAt {
                            return true
                        }
                    }
                    return false
                }()
                if needsReorder {
                    refreshSortedConversations()
                }
            }
        } else {
            refreshSortedConversations()
        }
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

        // 恢复上次使用的模型；若已被删除或禁用则回退到第一个启用项
        if !usesCustomDirectory,
           let raw = UserDefaults.standard.string(forKey: Self.selectedProviderDefaultsKey),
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
        refreshSortedConversations()
        activeConversationID = sortedConversations.first?.id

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
            hasUnsavedDebouncedChanges = true
            pendingDebouncedSave?.cancel()
            let snapshot = conversations
            let fileURL = conversationsFileURL
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hasUnsavedDebouncedChanges = false
                Self.writeConversationsSnapshot(snapshot, to: fileURL)
            }
            pendingDebouncedSave = workItem
            persistenceQueue.asyncAfter(deadline: .now() + 0.65, execute: workItem)
        } else {
            pendingDebouncedSave?.cancel()
            pendingDebouncedSave = nil
            hasUnsavedDebouncedChanges = false
            let snapshot = conversations
            let fileURL = conversationsFileURL
            // Synchronously drain the persistence queue so immediate reloads observe the latest snapshot
            persistenceQueue.sync {
                Self.writeConversationsSnapshot(snapshot, to: fileURL)
            }
        }
    }

    /// Immediately writes any throttled conversation updates to disk (e.g. when entering background).
    func flushPendingSaves() {
        guard hasUnsavedDebouncedChanges || pendingDebouncedSave != nil else { return }
        saveConversations(debounced: false)
    }

    private static func writeConversationsSnapshot(_ snapshot: [ChatConversation], to url: URL) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(
            to: url,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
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
