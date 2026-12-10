import Compression
import CryptoKit
import Foundation

// MARK: - Retention Policy, Index Metadata & Storage Breakdown Models

enum ChatReasoningRetentionPolicy: String, Codable, CaseIterable, Identifiable {
    case keepAll = "keep_all"
    case days7 = "days_7"
    case days30 = "days_30"
    case days90 = "days_90"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .keepAll: return "永久保留"
        case .days7: return "仅保留 7 天"
        case .days30: return "仅保留 30 天"
        case .days90: return "仅保留 90 天"
        }
    }

    var shortDescription: String {
        switch self {
        case .keepAll: return "保留所有历史思考过程，可在下方随时手动清理"
        case .days7: return "自动清理 7 天前非置顶会话中的 AI 思考内容（保留正文）"
        case .days30: return "自动清理 30 天前非置顶会话中的 AI 思考内容（保留正文）"
        case .days90: return "自动清理 90 天前非置顶会话中的 AI 思考内容（保留正文）"
        }
    }

    var days: Int? {
        switch self {
        case .keepAll: return nil
        case .days7: return 7
        case .days30: return 30
        case .days90: return 90
        }
    }

    var maxAgeSeconds: TimeInterval? {
        days.map { TimeInterval($0) * 24 * 60 * 60 }
    }
}

struct ChatConversationIndexEntry: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var providerID: UUID?
    var modelID: String?
    var isPinned: Bool
    let createdAt: Date
    var updatedAt: Date
    var messageCount: Int
    var hasCompressedContext: Bool
    var hasReasoningContent: Bool
    var reasoningMessageCount: Int
    var reasoningTextBytes: Int64
    var contentTextBytes: Int64
    var compressedFileBytes: Int64
    var externalBlobCount: Int
    var attachmentFileNames: [String]
    var blobFileNames: [String]
    var isIdeaExported: Bool
    var isTaskExported: Bool
    var searchSnippet: String

    static func sortPredicate(_ lhs: ChatConversationIndexEntry, _ rhs: ChatConversationIndexEntry) -> Bool {
        if lhs.isPinned != rhs.isPinned {
            return lhs.isPinned && !rhs.isPinned
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString > rhs.id.uuidString
    }
}

struct ChatStorageBreakdown: Equatable {
    let conversationCount: Int
    let pinnedConversationCount: Int
    let totalMessageCount: Int
    let conversationsDiskBytes: Int64
    let externalBlobsDiskBytes: Int64
    let attachmentsDiskBytes: Int64
    let ttsCacheDiskBytes: Int64
    let exportCacheDiskBytes: Int64
    let externalBlobCount: Int
    let reasoningTextBytes: Int64
    let reasoningMessageCount: Int
    let uncompressedTextBytes: Int64

    var totalDiskBytes: Int64 {
        conversationsDiskBytes + externalBlobsDiskBytes + attachmentsDiskBytes + ttsCacheDiskBytes + exportCacheDiskBytes
    }

    var cacheDiskBytes: Int64 {
        ttsCacheDiskBytes + exportCacheDiskBytes
    }

    var compressedPayloadDiskBytes: Int64 {
        conversationsDiskBytes + externalBlobsDiskBytes
    }

    var compressedSavingsBytes: Int64 {
        max(0, uncompressedTextBytes - compressedPayloadDiskBytes)
    }
}

struct ChatStorageCleanupResult: Equatable {
    let affectedConversations: Int
    let affectedMessages: Int
    let removedFiles: Int
    let freedBytes: Int64
}

// MARK: - Native LZFSE Compression Codec

enum ChatLZFSECodec {
    private static let lzfseMagic: [UInt8] = [0x45, 0x4C, 0x5A, 0x31] // "ELZ1"
    private static let rawMagic: [UInt8] = [0x45, 0x4C, 0x52, 0x31]   // "ELR1"
    private static let maxAllowedDecodedBytes = 64 * 1024 * 1024

    static func compress(_ data: Data) -> Data {
        if data.count > 64 {
            let dstCapacity = data.count
            var dst = [UInt8](repeating: 0, count: dstCapacity)
            let compressedSize: Int = data.withUnsafeBytes { rawBuf in
                guard let srcPtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return dst.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dstPtr = dstBuf.baseAddress else { return 0 }
                    return compression_encode_buffer(
                        dstPtr,
                        dstCapacity,
                        srcPtr,
                        data.count,
                        nil,
                        COMPRESSION_LZFSE
                    )
                }
            }
            if compressedSize > 0 && compressedSize < data.count {
                var out = Data()
                out.reserveCapacity(8 + compressedSize)
                out.append(contentsOf: lzfseMagic)
                appendUInt32LE(UInt32(data.count), to: &out)
                out.append(contentsOf: dst.prefix(compressedSize))
                return out
            }
        }

        var rawOut = Data()
        rawOut.reserveCapacity(8 + data.count)
        rawOut.append(contentsOf: rawMagic)
        appendUInt32LE(UInt32(data.count), to: &rawOut)
        rawOut.append(data)
        return rawOut
    }

    static func decompress(_ data: Data) -> Data? {
        if data.count >= 8 {
            let header = [data[data.startIndex], data[data.startIndex + 1], data[data.startIndex + 2], data[data.startIndex + 3]]
            if header == rawMagic {
                let expected = Int(readUInt32LE(data, offset: 4))
                guard expected >= 0, expected <= maxAllowedDecodedBytes, data.count - 8 == expected else {
                    return nil
                }
                return data.subdata(in: (data.startIndex + 8)..<data.endIndex)
            }
            if header == lzfseMagic {
                let expected = Int(readUInt32LE(data, offset: 4))
                guard expected >= 0, expected <= maxAllowedDecodedBytes else {
                    return nil
                }
                if expected == 0 {
                    return Data()
                }
                let payload = data.subdata(in: (data.startIndex + 8)..<data.endIndex)
                var dst = [UInt8](repeating: 0, count: expected)
                let decodedSize: Int = payload.withUnsafeBytes { rawBuf in
                    guard let srcPtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return dst.withUnsafeMutableBufferPointer { dstBuf in
                        guard let dstPtr = dstBuf.baseAddress else { return 0 }
                        return compression_decode_buffer(
                            dstPtr,
                            expected,
                            srcPtr,
                            payload.count,
                            nil,
                            COMPRESSION_LZFSE
                        )
                    }
                }
                guard decodedSize == expected else { return nil }
                return Data(dst)
            }
        }

        // Backward-compatibility for uncompressed raw JSON payloads
        if let firstNonWhitespace = data.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }),
           firstNonWhitespace == 0x7B || firstNonWhitespace == 0x5B {
            return data
        }
        return nil
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }
}

// MARK: - Per-Conversation Split Storage Engine

final class ChatStorageEngine {
    static let externalBlobThresholdBytes = 32 * 1024

    private struct PersistedConversationEnvelope: Codable {
        var version: Int
        var conversation: ChatConversation
        var externalizedFields: [String: String]
    }

    let baseDirectory: URL
    let indexFileURL: URL
    let conversationsDirectoryURL: URL
    let blobsDirectoryURL: URL
    let legacyConversationsFileURL: URL

    init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
        self.indexFileURL = baseDirectory.appendingPathComponent("conversations_index.json")
        self.conversationsDirectoryURL = baseDirectory.appendingPathComponent("Conversations", isDirectory: true)
        self.blobsDirectoryURL = baseDirectory.appendingPathComponent("Blobs", isDirectory: true)
        self.legacyConversationsFileURL = baseDirectory.appendingPathComponent("chat_conversations.json")

        BookStoragePaths.prepareProtectedDirectory(conversationsDirectoryURL, excludeFromBackup: false)
        BookStoragePaths.prepareProtectedDirectory(blobsDirectoryURL, excludeFromBackup: false)
    }

    func conversationFileURL(for id: UUID) -> URL {
        conversationsDirectoryURL.appendingPathComponent("\(id.uuidString).json.lzfse", isDirectory: false)
    }

    func blobFileURL(for fileName: String) -> URL {
        blobsDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    // MARK: - Index Load & Legacy Migration

    func loadIndexOrMigrateLegacy() -> [ChatConversationIndexEntry] {
        let fm = FileManager.default
        if fm.fileExists(atPath: indexFileURL.path),
           let data = try? Data(contentsOf: indexFileURL),
           let decoded = try? JSONDecoder().decode([ChatConversationIndexEntry].self, from: data) {
            // Migrate any leftover legacy file if somehow still present alongside empty index
            if decoded.isEmpty && fm.fileExists(atPath: legacyConversationsFileURL.path) {
                return migrateLegacySingleFile()
            }
            return decoded.sorted(by: ChatConversationIndexEntry.sortPredicate)
        }

        if fm.fileExists(atPath: legacyConversationsFileURL.path) {
            return migrateLegacySingleFile()
        }

        // Recovery fallback: reconstruct index from existing split conversation files if index file went missing
        return rebuildIndexFromConversationFiles()
    }

    private func migrateLegacySingleFile() -> [ChatConversationIndexEntry] {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: legacyConversationsFileURL),
              let legacyConversations = try? JSONDecoder().decode([ChatConversation].self, from: data) else {
            return rebuildIndexFromConversationFiles()
        }

        var entries: [ChatConversationIndexEntry] = []
        entries.reserveCapacity(legacyConversations.count)
        for conv in legacyConversations {
            let entry = saveConversation(conv)
            entries.append(entry)
        }
        entries.sort(by: ChatConversationIndexEntry.sortPredicate)
        saveIndex(entries)
        try? fm.removeItem(at: legacyConversationsFileURL)
        return entries
    }

    private func rebuildIndexFromConversationFiles() -> [ChatConversationIndexEntry] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: conversationsDirectoryURL, includingPropertiesForKeys: nil) else {
            return []
        }
        var entries: [ChatConversationIndexEntry] = []
        for url in urls where url.lastPathComponent.hasSuffix(".json.lzfse") {
            let idPart = String(url.lastPathComponent.dropLast(".json.lzfse".count))
            guard let uuid = UUID(uuidString: idPart),
                  let conv = loadConversation(id: uuid) else {
                continue
            }
            entries.append(makeIndexEntry(from: conv, fileURL: url))
        }
        entries.sort(by: ChatConversationIndexEntry.sortPredicate)
        if !entries.isEmpty {
            saveIndex(entries)
        }
        return entries
    }

    // MARK: - Save & Load Single Conversation

    @discardableResult
    func saveConversation(_ conversation: ChatConversation) -> ChatConversationIndexEntry {
        var compactConv = conversation
        var externalizedFields: [String: String] = [:]
        var referencedBlobs: [String] = []

        for idx in compactConv.messages.indices {
            let msg = compactConv.messages[idx]

            let contentByteCount = msg.content.utf8.count
            if contentByteCount > Self.externalBlobThresholdBytes,
               let blobName = storeExternalBlob(text: msg.content) {
                externalizedFields[Self.blobFieldKey(messageID: msg.id, field: "content")] = blobName
                referencedBlobs.append(blobName)
                compactConv.messages[idx].content = ""
            }

            let reasoningByteCount = msg.reasoningContent.utf8.count
            if reasoningByteCount > Self.externalBlobThresholdBytes,
               let blobName = storeExternalBlob(text: msg.reasoningContent) {
                externalizedFields[Self.blobFieldKey(messageID: msg.id, field: "reasoning")] = blobName
                referencedBlobs.append(blobName)
                compactConv.messages[idx].reasoningContent = ""
            }
        }

        let envelope = PersistedConversationEnvelope(
            version: 1,
            conversation: compactConv,
            externalizedFields: externalizedFields
        )

        let fileURL = conversationFileURL(for: conversation.id)
        var writtenBytes: Int64 = 0
        if let jsonData = try? JSONEncoder().encode(envelope) {
            let compressedData = ChatLZFSECodec.compress(jsonData)
            do {
                try compressedData.write(
                    to: fileURL,
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                )
                writtenBytes = Int64(compressedData.count)
            } catch {
                writtenBytes = Self.fileSizeBytes(at: fileURL)
            }
        }

        return makeIndexEntry(
            from: conversation,
            compressedFileBytes: writtenBytes,
            blobFileNames: Array(Set(referencedBlobs)).sorted()
        )
    }

    func loadConversation(id: UUID) -> ChatConversation? {
        let url = conversationFileURL(for: id)
        guard let rawData = try? Data(contentsOf: url),
              let jsonData = ChatLZFSECodec.decompress(rawData) else {
            return nil
        }

        if let envelope = try? JSONDecoder().decode(PersistedConversationEnvelope.self, from: jsonData) {
            var conv = envelope.conversation
            if !envelope.externalizedFields.isEmpty {
                for idx in conv.messages.indices {
                    let msgID = conv.messages[idx].id
                    if let blobName = envelope.externalizedFields[Self.blobFieldKey(messageID: msgID, field: "content")],
                       let restored = loadExternalBlob(fileName: blobName) {
                        conv.messages[idx].content = restored
                    }
                    if let blobName = envelope.externalizedFields[Self.blobFieldKey(messageID: msgID, field: "reasoning")],
                       let restored = loadExternalBlob(fileName: blobName) {
                        conv.messages[idx].reasoningContent = restored
                    }
                }
            }
            return conv
        }

        return try? JSONDecoder().decode(ChatConversation.self, from: jsonData)
    }

    func deleteConversationFile(id: UUID) {
        try? FileManager.default.removeItem(at: conversationFileURL(for: id))
    }

    func saveIndex(_ entries: [ChatConversationIndexEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(
            to: indexFileURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    // MARK: - Search & Blob Maintenance

    func conversationMatches(id: UUID, lowercaseQuery: String) -> Bool {
        guard let conv = loadConversation(id: id) else { return false }
        if conv.title.lowercased().contains(lowercaseQuery) {
            return true
        }
        return conv.messages.contains { $0.content.lowercased().contains(lowercaseQuery) }
    }

    @discardableResult
    func sweepOrphanedBlobs(referencedBlobNames: Set<String>) -> (removedCount: Int, freedBytes: Int64) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: blobsDirectoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else {
            return (0, 0)
        }

        var removed = 0
        var freed: Int64 = 0
        for url in files where !referencedBlobNames.contains(url.lastPathComponent) {
            let size = Self.fileSizeBytes(at: url)
            if (try? fm.removeItem(at: url)) != nil {
                removed += 1
                freed += size
            }
        }
        return (removed, freed)
    }

    // MARK: - Helpers

    func makeIndexEntry(
        from conversation: ChatConversation,
        fileURL: URL? = nil,
        compressedFileBytes: Int64? = nil,
        blobFileNames: [String]? = nil
    ) -> ChatConversationIndexEntry {
        var reasoningCount = 0
        var reasoningBytes: Int64 = 0
        var contentBytes: Int64 = 0
        var attachmentNames = Set<String>()
        var detectedBlobs = Set<String>(blobFileNames ?? [])
        var snippetParts: [String] = []
        var snippetLength = 0

        for msg in conversation.messages {
            let cBytes = Int64(msg.content.utf8.count)
            contentBytes += cBytes
            if blobFileNames == nil, cBytes > Int64(Self.externalBlobThresholdBytes) {
                detectedBlobs.insert(Self.blobFileName(for: msg.content))
            }

            let rTrimmed = msg.reasoningContent.trimmingCharacters(in: .whitespacesAndNewlines)
            let rBytes = Int64(msg.reasoningContent.utf8.count)
            if !rTrimmed.isEmpty {
                reasoningCount += 1
                reasoningBytes += rBytes
                if blobFileNames == nil, rBytes > Int64(Self.externalBlobThresholdBytes) {
                    detectedBlobs.insert(Self.blobFileName(for: msg.reasoningContent))
                }
            }

            for img in msg.attachments {
                attachmentNames.insert(img.fileName)
            }
            for file in msg.fileAttachments {
                attachmentNames.insert(file.textFileName)
            }

            if snippetLength < 220 {
                let compact = msg.content
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                if !compact.isEmpty {
                    let take = String(compact.prefix(220 - snippetLength))
                    snippetParts.append(take)
                    snippetLength += take.count + 1
                }
            }
        }

        let trimmedIdea = conversation.exportedIdeaFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedTask = conversation.exportedTaskFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isIdeaExported = !trimmedIdea.isEmpty && !conversation.messages.isEmpty
            && trimmedIdea == conversation.formattedForQuickNote(kind: .idea).trimmingCharacters(in: .whitespacesAndNewlines)
        let isTaskExported = !trimmedTask.isEmpty && !conversation.messages.isEmpty
            && trimmedTask == conversation.formattedForQuickNote(kind: .task).trimmingCharacters(in: .whitespacesAndNewlines)

        let diskBytes = compressedFileBytes ?? Self.fileSizeBytes(at: fileURL ?? conversationFileURL(for: conversation.id))
        let sortedBlobs = Array(detectedBlobs).sorted()

        return ChatConversationIndexEntry(
            id: conversation.id,
            title: conversation.title,
            providerID: conversation.providerID,
            modelID: conversation.modelID,
            isPinned: conversation.isPinned,
            createdAt: conversation.createdAt,
            updatedAt: conversation.updatedAt,
            messageCount: conversation.messages.count,
            hasCompressedContext: !(conversation.compressedContext?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
            hasReasoningContent: reasoningCount > 0,
            reasoningMessageCount: reasoningCount,
            reasoningTextBytes: reasoningBytes,
            contentTextBytes: contentBytes,
            compressedFileBytes: diskBytes,
            externalBlobCount: sortedBlobs.count,
            attachmentFileNames: Array(attachmentNames).sorted(),
            blobFileNames: sortedBlobs,
            isIdeaExported: isIdeaExported,
            isTaskExported: isTaskExported,
            searchSnippet: snippetParts.joined(separator: " ")
        )
    }

    static func directorySizeBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let items = try? fm.contentsOfDirectory(
                  at: url,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return 0
        }
        var total: Int64 = 0
        for item in items {
            total += fileSizeBytes(at: item)
        }
        return total
    }

    static func fileSizeBytes(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile != false else { return 0 }
        return Int64(values?.fileSize ?? 0)
    }

    private func storeExternalBlob(text: String) -> String? {
        let data = Data(text.utf8)
        let fileName = Self.blobFileName(for: data)
        let url = blobFileURL(for: fileName)
        if FileManager.default.fileExists(atPath: url.path) {
            return fileName
        }
        let compressed = ChatLZFSECodec.compress(data)
        do {
            try compressed.write(
                to: url,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            return fileName
        } catch {
            return nil
        }
    }

    private func loadExternalBlob(fileName: String) -> String? {
        let url = blobFileURL(for: fileName)
        guard let raw = try? Data(contentsOf: url),
              let decompressed = ChatLZFSECodec.decompress(raw) else {
            return nil
        }
        return String(data: decompressed, encoding: .utf8)
    }

    private static func blobFieldKey(messageID: UUID, field: String) -> String {
        "\(messageID.uuidString).\(field)"
    }

    private static func blobFileName(for text: String) -> String {
        blobFileName(for: Data(text.utf8))
    }

    private static func blobFileName(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(hex).blob.lzfse"
    }
}
