import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Codable Backup Schema (v1)

struct EasyLibBackup: Codable {
    static let currentSchemaVersion = 1
    static let expectedAppName = "EasyLib"

    let schemaVersion: Int
    let appName: String
    let exportedAt: Date
    let books: [BookBackupRecord]
    let readingSessions: [ReadingSessionBackupRecord]
    let quickNotes: [QuickNoteBackupRecord]?
}

struct QuickNoteBackupRecord: Codable {
    let id: UUID
    let content: String
    let kindRaw: String
    let isCompleted: Bool
    let completedAt: Date?
    let isPinned: Bool
    let tagsRaw: String
    let inputMethodRaw: String
    let createdAt: Date
    let updatedAt: Date
}

struct BookBackupRecord: Codable {
    let fileHash: String
    let title: String
    let author: String
    let formatRaw: String
    let isPinned: Bool
    let category: String
    let progress: Double
    let currentChapterIndex: Int
    let currentChapterProgress: Double
    let totalChapters: Int
    let readingSeconds: Int
    let lastOpenedAt: Date?
    let highlights: [HighlightBackupRecord]
    let bookmarks: [BookmarkBackupRecord]
}

struct HighlightBackupRecord: Codable {
    let id: UUID
    let selectedText: String
    let note: String
    let colorRaw: String
    let styleRaw: String
    let chapterIndex: Int
    let chapterTitle: String
    let startOffset: Int
    let endOffset: Int
    let pdfRectsJSON: String?
    let createdAt: Date
    let updatedAt: Date
}

struct BookmarkBackupRecord: Codable {
    let id: UUID
    let chapterIndex: Int
    let chapterProgress: Double
    let overallProgress: Double
    let chapterTitle: String
    let excerpt: String
    let createdAt: Date
}

struct ReadingSessionBackupRecord: Codable {
    let id: UUID
    let bookId: UUID
    let bookTitle: String
    let chapterTitle: String
    let startedAt: Date
    let endedAt: Date
    let durationSeconds: Int
    let startProgress: Double
    let endProgress: Double
}

struct BackupRestoreSummary {
    let matchedBooksCount: Int
    let pendingBooksCount: Int
    let restoredHighlightsCount: Int
    let restoredBookmarksCount: Int
    let restoredSessionsCount: Int
    let restoredQuickNotesCount: Int

    var summaryText: String {
        var parts: [String] = []
        if matchedBooksCount > 0 {
            parts.append("恢复 \(matchedBooksCount) 本书进度")
        }
        if restoredHighlightsCount > 0 {
            parts.append("\(restoredHighlightsCount) 条划线想法")
        }
        if restoredBookmarksCount > 0 {
            parts.append("\(restoredBookmarksCount) 个书签")
        }
        if restoredSessionsCount > 0 {
            parts.append("\(restoredSessionsCount) 次阅读记录")
        }
        if restoredQuickNotesCount > 0 {
            parts.append("\(restoredQuickNotesCount) 条速记")
        }

        var message = parts.isEmpty ? "备份数据已是最新，无需重复恢复" : "已" + parts.joined(separator: "、")
        if pendingBooksCount > 0 {
            message += "（另有 \(pendingBooksCount) 本待重导原书后自动挂回）"
        }
        return message
    }
}

struct PendingBookRestoreResult {
    let highlightsRestored: Int
    let bookmarksRestored: Int

    var shortNote: String {
        var parts: [String] = ["历史进度"]
        if highlightsRestored > 0 { parts.append("\(highlightsRestored) 条笔记") }
        if bookmarksRestored > 0 { parts.append("\(bookmarksRestored) 个书签") }
        return "已自动挂回" + parts.joined(separator: "与")
    }
}

enum BackupServiceError: LocalizedError {
    case invalidBackupFile(String)
    case unreadableFile

    var errorDescription: String? {
        switch self {
        case .invalidBackupFile(let reason):
            return "无效的轻阅备份文件：\(reason)"
        case .unreadableFile:
            return "无法读取选中的备份文件"
        }
    }
}

struct BackupJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

enum BackupService {
    private static var pendingRestoreDirectory: URL {
        let dir = BookStoragePaths.documentsDirectory.appendingPathComponent("PendingRestore", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func defaultBackupFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "EasyLib-Backup-\(formatter.string(from: date)).json"
    }

    static func pendingRestoreCount() -> Int {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: pendingRestoreDirectory.path)) ?? []
        return items.filter { $0.hasSuffix(".json") }.count
    }

    // MARK: - Export

    @MainActor
    static func exportBackupData(modelContext: ModelContext) throws -> Data {
        let books = try modelContext.fetch(FetchDescriptor<Book>(sortBy: [SortDescriptor(\.addedAt)]))
        let sessions = try modelContext.fetch(FetchDescriptor<ReadingSession>(sortBy: [SortDescriptor(\.startedAt)]))
        let quickNotes = try modelContext.fetch(FetchDescriptor<QuickNote>(sortBy: [SortDescriptor(\.createdAt)]))

        let bookRecords: [BookBackupRecord] = books.map { book in
            BookBackupRecord(
                fileHash: book.fileHash,
                title: book.title,
                author: book.author,
                formatRaw: book.formatRaw,
                isPinned: book.isPinned,
                category: book.category,
                progress: book.progress,
                currentChapterIndex: book.currentChapterIndex,
                currentChapterProgress: book.currentChapterProgress,
                totalChapters: book.totalChapters,
                readingSeconds: book.readingSeconds,
                lastOpenedAt: book.lastOpenedAt,
                highlights: book.highlights.map { hl in
                    HighlightBackupRecord(
                        id: hl.id,
                        selectedText: hl.selectedText,
                        note: hl.note,
                        colorRaw: hl.colorRaw,
                        styleRaw: hl.styleRaw,
                        chapterIndex: hl.chapterIndex,
                        chapterTitle: hl.chapterTitle,
                        startOffset: hl.startOffset,
                        endOffset: hl.endOffset,
                        pdfRectsJSON: hl.pdfRectsJSON,
                        createdAt: hl.createdAt,
                        updatedAt: hl.updatedAt
                    )
                },
                bookmarks: book.bookmarks.map { bm in
                    BookmarkBackupRecord(
                        id: bm.id,
                        chapterIndex: bm.chapterIndex,
                        chapterProgress: bm.chapterProgress,
                        overallProgress: bm.overallProgress,
                        chapterTitle: bm.chapterTitle,
                        excerpt: bm.excerpt,
                        createdAt: bm.createdAt
                    )
                }
            )
        }

        let sessionRecords: [ReadingSessionBackupRecord] = sessions.map { s in
            ReadingSessionBackupRecord(
                id: s.id,
                bookId: s.bookId,
                bookTitle: s.bookTitle,
                chapterTitle: s.chapterTitle,
                startedAt: s.startedAt,
                endedAt: s.endedAt,
                durationSeconds: s.durationSeconds,
                startProgress: s.startProgress,
                endProgress: s.endProgress
            )
        }

        let quickNoteRecords: [QuickNoteBackupRecord] = quickNotes.map { qn in
            QuickNoteBackupRecord(
                id: qn.id,
                content: qn.content,
                kindRaw: qn.kindRaw,
                isCompleted: qn.isCompleted,
                completedAt: qn.completedAt,
                isPinned: qn.isPinned,
                tagsRaw: qn.tagsRaw,
                inputMethodRaw: qn.inputMethodRaw,
                createdAt: qn.createdAt,
                updatedAt: qn.updatedAt
            )
        }

        let backup = EasyLibBackup(
            schemaVersion: EasyLibBackup.currentSchemaVersion,
            appName: EasyLibBackup.expectedAppName,
            exportedAt: Date(),
            books: bookRecords,
            readingSessions: sessionRecords,
            quickNotes: quickNoteRecords
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    @MainActor
    static func createTemporaryBackupFile(modelContext: ModelContext) throws -> URL {
        let data = try exportBackupData(modelContext: modelContext)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(defaultBackupFileName())
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: - Restore

    @MainActor
    static func restoreBackup(from fileURL: URL, modelContext: ModelContext) throws -> BackupRestoreSummary {
        let accessing = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw BackupServiceError.unreadableFile
        }
        return try restoreBackup(from: data, modelContext: modelContext)
    }

    @MainActor
    static func restoreBackup(from data: Data, modelContext: ModelContext) throws -> BackupRestoreSummary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let backup: EasyLibBackup
        do {
            backup = try decoder.decode(EasyLibBackup.self, from: data)
        } catch {
            throw BackupServiceError.invalidBackupFile("JSON 格式不匹配或已损坏")
        }

        guard backup.appName == EasyLibBackup.expectedAppName else {
            throw BackupServiceError.invalidBackupFile("该 JSON 不是轻阅 EasyLib 导出的备份文件")
        }

        let existingBooks = try modelContext.fetch(FetchDescriptor<Book>())
        var booksByHash: [String: Book] = [:]
        for book in existingBooks {
            booksByHash[book.fileHash] = book
        }

        var matchedBooks = 0
        var pendingBooks = 0
        var totalRestoredHighlights = 0
        var totalRestoredBookmarks = 0

        for record in backup.books {
            let targetBook = booksByHash[record.fileHash] ?? existingBooks.first(where: {
                $0.title == record.title && $0.formatRaw == record.formatRaw
            })

            if let book = targetBook {
                let merged = merge(record: record, into: book, modelContext: modelContext)
                matchedBooks += 1
                totalRestoredHighlights += merged.highlightsRestored
                totalRestoredBookmarks += merged.bookmarksRestored
                removePendingRecord(forHash: record.fileHash)
            } else {
                savePendingRecord(record)
                pendingBooks += 1
            }
        }

        // Merge reading sessions (deduplicated by UUID or start timestamp + title)
        let existingSessions = try modelContext.fetch(FetchDescriptor<ReadingSession>())
        let existingSessionIDs = Set(existingSessions.map(\.id))
        var restoredSessions = 0

        for s in backup.readingSessions {
            if existingSessionIDs.contains(s.id) { continue }
            let nearDuplicate = existingSessions.contains { existing in
                existing.bookTitle == s.bookTitle
                    && abs(existing.startedAt.timeIntervalSince(s.startedAt)) < 2
                    && existing.durationSeconds == s.durationSeconds
            }
            if nearDuplicate { continue }

            let model = ReadingSession(
                id: s.id,
                bookId: s.bookId,
                bookTitle: s.bookTitle,
                chapterTitle: s.chapterTitle,
                startedAt: s.startedAt,
                endedAt: s.endedAt,
                durationSeconds: s.durationSeconds,
                startProgress: s.startProgress,
                endProgress: s.endProgress
            )
            modelContext.insert(model)
            restoredSessions += 1
        }

        // Merge quick notes (backward-compatible with older backups without quickNotes)
        let existingQuickNotes = try modelContext.fetch(FetchDescriptor<QuickNote>())
        let existingQuickNoteIDs = Set(existingQuickNotes.map(\.id))
        var restoredQuickNotes = 0

        for qnRec in backup.quickNotes ?? [] {
            if existingQuickNoteIDs.contains(qnRec.id) { continue }
            let nearDuplicate = existingQuickNotes.contains { existing in
                existing.content == qnRec.content
                    && abs(existing.createdAt.timeIntervalSince(qnRec.createdAt)) < 2
            }
            if nearDuplicate { continue }

            let model = QuickNote(
                id: qnRec.id,
                content: qnRec.content,
                kind: QuickNoteKind(rawValue: qnRec.kindRaw) ?? .idea,
                isCompleted: qnRec.isCompleted,
                completedAt: qnRec.completedAt,
                isPinned: qnRec.isPinned,
                tags: QuickNote.parseTags(from: qnRec.tagsRaw),
                inputMethod: QuickNoteInputMethod(rawValue: qnRec.inputMethodRaw) ?? .text,
                createdAt: qnRec.createdAt,
                updatedAt: qnRec.updatedAt
            )
            modelContext.insert(model)
            restoredQuickNotes += 1
        }

        try modelContext.save()

        return BackupRestoreSummary(
            matchedBooksCount: matchedBooks,
            pendingBooksCount: pendingBooks,
            restoredHighlightsCount: totalRestoredHighlights,
            restoredBookmarksCount: totalRestoredBookmarks,
            restoredSessionsCount: restoredSessions,
            restoredQuickNotesCount: restoredQuickNotes
        )
    }

    /// Called automatically when a user re-imports an original book file whose backup was previously restored.
    @MainActor
    static func applyPendingRestoreIfAvailable(
        for book: Book,
        modelContext: ModelContext
    ) -> PendingBookRestoreResult? {
        let url = pendingFileURL(forHash: book.fileHash)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(BookBackupRecord.self, from: data) else {
            return nil
        }

        let result = merge(record: record, into: book, modelContext: modelContext)
        try? modelContext.save()
        removePendingRecord(forHash: book.fileHash)
        return result
    }

    // MARK: - Internal Merge & Pending Store

    @MainActor
    private static func merge(
        record: BookBackupRecord,
        into book: Book,
        modelContext: ModelContext
    ) -> PendingBookRestoreResult {
        // Prefer whichever has further progress / more reading time / newer open date
        let shouldTakeProgress = record.progress > book.progress
            || (book.progress == 0 && (record.currentChapterIndex > 0 || record.currentChapterProgress > 0))
        if shouldTakeProgress {
            book.progress = record.progress
            book.currentChapterIndex = record.currentChapterIndex
            book.currentChapterProgress = record.currentChapterProgress
            book.totalChapters = max(book.totalChapters, record.totalChapters)
        }
        book.readingSeconds = max(book.readingSeconds, record.readingSeconds)
        book.isPinned = book.isPinned || record.isPinned
        if !book.isLibraryArticle, book.category == "默认", !record.category.isEmpty {
            book.category = record.category
        }
        if let backupOpened = record.lastOpenedAt {
            if let localOpened = book.lastOpenedAt {
                book.lastOpenedAt = max(localOpened, backupOpened)
            } else {
                book.lastOpenedAt = backupOpened
            }
        }
        if (book.author == "未知作者" || book.author == "本地文档"),
           !record.author.isEmpty,
           record.author != "未知作者",
           record.author != "本地文档" {
            book.author = record.author
        }

        // Merge highlights
        var restoredHighlights = 0
        for hlRec in record.highlights {
            if let existing = book.highlights.first(where: {
                $0.id == hlRec.id || (
                    $0.chapterIndex == hlRec.chapterIndex
                    && $0.startOffset == hlRec.startOffset
                    && $0.selectedText == hlRec.selectedText
                )
            }) {
                if existing.note.isEmpty && !hlRec.note.isEmpty {
                    existing.note = hlRec.note
                    existing.updatedAt = max(existing.updatedAt, hlRec.updatedAt)
                }
                continue
            }

            let hl = Highlight(
                id: hlRec.id,
                selectedText: hlRec.selectedText,
                note: hlRec.note,
                color: HighlightColor(rawValue: hlRec.colorRaw) ?? .yellow,
                style: HighlightStyle(rawValue: hlRec.styleRaw) ?? .underline,
                chapterIndex: hlRec.chapterIndex,
                chapterTitle: hlRec.chapterTitle,
                startOffset: hlRec.startOffset,
                endOffset: hlRec.endOffset,
                pdfRectsJSON: hlRec.pdfRectsJSON,
                createdAt: hlRec.createdAt,
                updatedAt: hlRec.updatedAt,
                book: book
            )
            book.highlights.append(hl)
            modelContext.insert(hl)
            restoredHighlights += 1
        }

        // Merge bookmarks
        var restoredBookmarks = 0
        for bmRec in record.bookmarks {
            let exists = book.bookmarks.contains {
                $0.id == bmRec.id || (
                    $0.chapterIndex == bmRec.chapterIndex
                    && abs($0.chapterProgress - bmRec.chapterProgress) < 0.02
                )
            }
            if exists { continue }

            let bm = Bookmark(
                id: bmRec.id,
                chapterIndex: bmRec.chapterIndex,
                chapterProgress: bmRec.chapterProgress,
                overallProgress: bmRec.overallProgress,
                chapterTitle: bmRec.chapterTitle,
                excerpt: bmRec.excerpt,
                createdAt: bmRec.createdAt,
                book: book
            )
            book.bookmarks.append(bm)
            modelContext.insert(bm)
            restoredBookmarks += 1
        }

        return PendingBookRestoreResult(
            highlightsRestored: restoredHighlights,
            bookmarksRestored: restoredBookmarks
        )
    }

    private static func pendingFileURL(forHash hash: String) -> URL {
        let safeHash = hash.replacingOccurrences(of: "/", with: "_")
        return pendingRestoreDirectory.appendingPathComponent("\(safeHash).json")
    }

    private static func savePendingRecord(_ record: BookBackupRecord) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(record) else { return }
        try? data.write(to: pendingFileURL(forHash: record.fileHash), options: .atomic)
    }

    private static func removePendingRecord(forHash hash: String) {
        try? FileManager.default.removeItem(at: pendingFileURL(forHash: hash))
    }
}
