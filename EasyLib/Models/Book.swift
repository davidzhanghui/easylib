import Foundation
import SwiftData

@Model
final class Book {
    var id: UUID
    var title: String
    var author: String
    var formatRaw: String
    var fileName: String
    var fileHash: String
    var fileSize: Int64
    var coverFileName: String?
    var addedAt: Date
    var lastOpenedAt: Date?
    var isPinned: Bool
    var category: String
    var progress: Double
    var currentChapterIndex: Int
    var currentChapterProgress: Double
    var totalChapters: Int
    var readingSeconds: Int
    var sourceFeedURL: String?
    var sourceArticleID: String?

    @Relationship(deleteRule: .cascade, inverse: \Highlight.book)
    var highlights: [Highlight] = []

    @Relationship(deleteRule: .cascade, inverse: \Bookmark.book)
    var bookmarks: [Bookmark] = []

    init(
        id: UUID = UUID(),
        title: String,
        author: String = "未知作者",
        format: BookFormat,
        fileName: String,
        fileHash: String,
        fileSize: Int64,
        coverFileName: String? = nil,
        addedAt: Date = Date(),
        lastOpenedAt: Date? = nil,
        isPinned: Bool = false,
        category: String = "默认",
        progress: Double = 0,
        currentChapterIndex: Int = 0,
        currentChapterProgress: Double = 0,
        totalChapters: Int = 1,
        readingSeconds: Int = 0,
        sourceFeedURL: String? = nil,
        sourceArticleID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.formatRaw = format.rawValue
        self.fileName = fileName
        self.fileHash = fileHash
        self.fileSize = fileSize
        self.coverFileName = coverFileName
        self.addedAt = addedAt
        self.lastOpenedAt = lastOpenedAt
        self.isPinned = isPinned
        self.category = category
        self.progress = progress
        self.currentChapterIndex = currentChapterIndex
        self.currentChapterProgress = currentChapterProgress
        self.totalChapters = max(totalChapters, 1)
        self.readingSeconds = readingSeconds
        self.sourceFeedURL = sourceFeedURL
        self.sourceArticleID = sourceArticleID
    }

    var format: BookFormat {
        BookFormat(rawValue: formatRaw) ?? .txt
    }

    var isLibraryArticle: Bool {
        if let sourceArticleID, !sourceArticleID.isEmpty {
            return true
        }
        if let sourceFeedURL, !sourceFeedURL.isEmpty {
            return true
        }
        return false
    }

    var fileURL: URL {
        BookStoragePaths.booksDirectory.appendingPathComponent(fileName)
    }

    var coverURL: URL? {
        guard let coverFileName, !coverFileName.isEmpty else { return nil }
        return BookStoragePaths.coversDirectory.appendingPathComponent(coverFileName)
    }

    var extractedEPUBDirectory: URL {
        BookStoragePaths.epubCacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    var progressPercentageText: String {
        let hasStarted = progress > 0.00001 || currentChapterIndex > 0 || currentChapterProgress > 0.01 || readingSeconds >= 5
        if !hasStarted {
            return "未读"
        }
        let pct = min(max(progress * 100.0, 0.0), 100.0)
        if pct >= 99.9 {
            return "已读完"
        }
        if pct < 0.1 {
            return "已读 <0.1%"
        }
        return String(format: "已读 %.1f%%", pct)
    }

    var currentLocationSummary: String {
        if format == .pdf {
            return "第 \(min(currentChapterIndex + 1, totalChapters))/\(totalChapters) 页"
        }
        return "第 \(min(currentChapterIndex + 1, totalChapters))/\(totalChapters) 章"
    }

    var formattedReadingTime: String {
        let minutes = readingSeconds / 60
        if minutes < 1 {
            return readingSeconds > 0 ? "不足 1 分钟" : "未开始"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        if hours > 0 {
            return "\(hours) 小时 \(remMinutes) 分钟"
        }
        return "\(minutes) 分钟"
    }

    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var sortDate: Date {
        lastOpenedAt ?? addedAt
    }
}

enum BookStoragePaths {
    static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var applicationSupportDirectory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        prepareProtectedDirectory(url, excludeFromBackup: false)
        return url
    }

    static var booksDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("Books", isDirectory: true)
        prepareProtectedDirectory(url, excludeFromBackup: false)
        return url
    }

    static var coversDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("Covers", isDirectory: true)
        prepareProtectedDirectory(url, excludeFromBackup: false)
        return url
    }

    static var epubCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = caches.appendingPathComponent("EPUBExtracted", isDirectory: true)
        prepareProtectedDirectory(url, excludeFromBackup: true)
        return url
    }

    /// Private directory for AI chat conversations, configs, and attachments (outside file-shared Documents).
    static var agentChatDirectory: URL {
        let url = applicationSupportDirectory.appendingPathComponent("AgentChat", isDirectory: true)
        prepareProtectedDirectory(url, excludeFromBackup: false)
        return url
    }

    /// Legacy AgentChat path under Documents (kept only for one-time automatic migration).
    static var legacyAgentChatDirectory: URL {
        documentsDirectory.appendingPathComponent("AgentChat", isDirectory: true)
    }

    /// Creates a directory (if needed), sets `completeUntilFirstUserAuthentication` data protection,
    /// and optionally marks it excluded from iCloud backups.
    static func prepareProtectedDirectory(_ url: URL, excludeFromBackup: Bool) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
        } else {
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        }
        if excludeFromBackup {
            setExcludedFromBackup(url, excluded: true)
        }
    }

    static func setExcludedFromBackup(_ url: URL, excluded: Bool) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        try? mutableURL.setResourceValues(values)
    }
}
