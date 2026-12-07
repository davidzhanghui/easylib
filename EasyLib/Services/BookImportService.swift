import CryptoKit
import Foundation
import SwiftData
import UIKit

enum BookImportResult {
    case imported(Book, restoredNote: String? = nil)
    case duplicate(Book)
}

enum BookImportError: LocalizedError {
    case unsupportedFormat(String)
    case emptyFile
    case unreadableFile(String)
    case storageWriteFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            let suffix = ext.isEmpty ? "无后缀" : ".\(ext)"
            return "暂不支持 \(suffix) 格式，目前仅支持 EPUB、PDF、TXT"
        case .emptyFile:
            return "文件为空（0 字节），无法导入"
        case .unreadableFile(let detail):
            return detail.isEmpty ? "无法读取该电子书文件或文件已损坏" : "无法读取文件：\(detail)"
        case .storageWriteFailed(let detail):
            return "手机保存文件失败，请检查剩余存储空间（\(detail)）"
        }
    }
}

enum BookImportService {
    private struct PreparedFile {
        let bookId: UUID
        let storedFileName: String
        let storedFileURL: URL
        let hash: String
        let fileSize: Int64
    }

    @MainActor
    static func importBook(
        from sourceURL: URL,
        suggestedFileName: String? = nil,
        category: String = "默认",
        sourceFeedURL: String? = nil,
        sourceArticleID: String? = nil,
        modelContext: ModelContext
    ) async throws -> BookImportResult {
        let originalName = suggestedFileName ?? sourceURL.lastPathComponent
        let ext = (originalName as NSString).pathExtension.lowercased()
        guard let format = BookFormat.from(fileExtension: ext) else {
            throw BookImportError.unsupportedFormat(ext)
        }

        let prepared = try await Task.detached(priority: .userInitiated) {
            try prepareAndHashFile(from: sourceURL, format: format)
        }.value

        let hash = prepared.hash
        let descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.fileHash == hash })
        if let existing = try? modelContext.fetch(descriptor).first {
            try? FileManager.default.removeItem(at: prepared.storedFileURL)
            var didMutate = false
            if let sourceFeedURL, existing.sourceFeedURL == nil {
                existing.sourceFeedURL = sourceFeedURL
                didMutate = true
            }
            if let sourceArticleID, existing.sourceArticleID == nil {
                existing.sourceArticleID = sourceArticleID
                didMutate = true
            }
            if category != "默认" && existing.category == "默认" {
                existing.category = category
                didMutate = true
            }
            if didMutate {
                try? modelContext.save()
            }
            return .duplicate(existing)
        }

        let fallbackTitle = (originalName as NSString).deletingPathExtension

        let metadata = await Task.detached(priority: .userInitiated) {
            extractMetadata(
                storedURL: prepared.storedFileURL,
                format: format,
                bookId: prepared.bookId,
                fallbackTitle: fallbackTitle
            )
        }.value

        var coverFileName: String?
        if let coverData = metadata.coverData, !coverData.isEmpty {
            coverFileName = persistCoverImage(coverData, bookId: prepared.bookId)
        }

        let book = Book(
            id: prepared.bookId,
            title: metadata.title,
            author: metadata.author,
            format: format,
            fileName: prepared.storedFileName,
            fileHash: prepared.hash,
            fileSize: prepared.fileSize,
            coverFileName: coverFileName,
            category: category,
            totalChapters: metadata.totalChapters,
            sourceFeedURL: sourceFeedURL,
            sourceArticleID: sourceArticleID
        )

        modelContext.insert(book)
        let pendingRestored = BackupService.applyPendingRestoreIfAvailable(for: book, modelContext: modelContext)
        do {
            try modelContext.save()
        } catch {
            try? FileManager.default.removeItem(at: prepared.storedFileURL)
            throw BookImportError.storageWriteFailed(error.localizedDescription)
        }
        return .imported(book, restoredNote: pendingRestored?.shortNote)
    }

    @MainActor
    static func replaceBookFile(
        for existingBook: Book,
        from sourceURL: URL,
        suggestedFileName: String? = nil,
        category: String? = nil,
        sourceFeedURL: String? = nil,
        sourceArticleID: String? = nil,
        modelContext: ModelContext
    ) async throws -> Book {
        let originalName = suggestedFileName ?? sourceURL.lastPathComponent
        let ext = (originalName as NSString).pathExtension.lowercased()
        guard let format = BookFormat.from(fileExtension: ext) else {
            throw BookImportError.unsupportedFormat(ext)
        }

        let prepared = try await Task.detached(priority: .userInitiated) {
            try prepareAndHashFile(from: sourceURL, format: format)
        }.value

        let fallbackTitle = existingBook.title.isEmpty
            ? (originalName as NSString).deletingPathExtension
            : existingBook.title

        let metadata = await Task.detached(priority: .userInitiated) {
            extractMetadata(
                storedURL: prepared.storedFileURL,
                format: format,
                bookId: prepared.bookId,
                fallbackTitle: fallbackTitle
            )
        }.value

        let fm = FileManager.default
        let oldFileURL = existingBook.fileURL
        let oldExtractDir = existingBook.extractedEPUBDirectory

        // Move freshly extracted EPUB cache under existingBook.id so reader picks up updated chapters
        let tempExtractDir = BookStoragePaths.epubCacheDirectory.appendingPathComponent(prepared.bookId.uuidString, isDirectory: true)
        if fm.fileExists(atPath: oldExtractDir.path) {
            try? fm.removeItem(at: oldExtractDir)
        }
        if fm.fileExists(atPath: tempExtractDir.path) {
            try? fm.moveItem(at: tempExtractDir, to: oldExtractDir)
        }

        if let coverData = metadata.coverData, !coverData.isEmpty {
            if let oldCover = existingBook.coverURL {
                CoverImageCache.shared.invalidate(url: oldCover)
                try? fm.removeItem(at: oldCover)
            }
            existingBook.coverFileName = persistCoverImage(coverData, bookId: existingBook.id)
        }

        existingBook.title = metadata.title
        existingBook.author = metadata.author
        existingBook.formatRaw = format.rawValue
        existingBook.fileName = prepared.storedFileName
        existingBook.fileHash = prepared.hash
        existingBook.fileSize = prepared.fileSize
        existingBook.totalChapters = max(metadata.totalChapters, 1)
        if existingBook.currentChapterIndex >= existingBook.totalChapters {
            existingBook.currentChapterIndex = max(existingBook.totalChapters - 1, 0)
        }
        if let category, !category.isEmpty {
            existingBook.category = category
        }
        if let sourceFeedURL {
            existingBook.sourceFeedURL = sourceFeedURL
        }
        if let sourceArticleID {
            existingBook.sourceArticleID = sourceArticleID
        }

        do {
            try modelContext.save()
            if oldFileURL != prepared.storedFileURL {
                try? fm.removeItem(at: oldFileURL)
            }
        } catch {
            try? fm.removeItem(at: prepared.storedFileURL)
            throw BookImportError.storageWriteFailed(error.localizedDescription)
        }
        return existingBook
    }

    private static func persistCoverImage(_ coverData: Data, bookId: UUID) -> String? {
        let name = "\(bookId.uuidString).jpg"
        let coverURL = BookStoragePaths.coversDirectory.appendingPathComponent(name)
        let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        if let uiImage = UIImage(data: coverData),
           let jpeg = uiImage.jpegData(compressionQuality: 0.85) {
            try? jpeg.write(to: coverURL, options: writeOptions)
            CoverImageCache.shared.invalidate(url: coverURL)
            return name
        } else {
            try? coverData.write(to: coverURL, options: writeOptions)
            CoverImageCache.shared.invalidate(url: coverURL)
            return name
        }
    }

    @MainActor
    @discardableResult
    static func scanSharedFolders(modelContext: ModelContext) async -> Int {
        let fm = FileManager.default
        let docs = BookStoragePaths.documentsDirectory
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        var importedCount = 0

        let foldersToScan = [docs, inbox]
        for folder in foldersToScan {
            guard let items = try? fm.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for itemURL in items {
                let isRegular = (try? itemURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                guard isRegular, BookFormat.from(fileExtension: itemURL.pathExtension) != nil else {
                    continue
                }

                do {
                    let result = try await importBook(from: itemURL, modelContext: modelContext)
                    if case .imported = result {
                        importedCount += 1
                    }
                    try? fm.removeItem(at: itemURL)
                } catch {
                    // Keep file if import fails
                }
            }
        }
        return importedCount
    }

    @MainActor
    static func deleteBook(_ book: Book, modelContext: ModelContext) {
        let fm = FileManager.default
        try? fm.removeItem(at: book.fileURL)
        if let coverURL = book.coverURL {
            CoverImageCache.shared.invalidate(url: coverURL)
            try? fm.removeItem(at: coverURL)
        }
        if book.format == .epub {
            try? fm.removeItem(at: book.extractedEPUBDirectory)
        }
        modelContext.delete(book)
        try? modelContext.save()
    }

    private struct ExtractedMetadata {
        let title: String
        let author: String
        let totalChapters: Int
        let coverData: Data?
    }

    private static func prepareAndHashFile(from sourceURL: URL, format: BookFormat) throws -> PreparedFile {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let bookId = UUID()
        let storedFileName = "\(bookId.uuidString).\(format.rawValue)"
        let storedFileURL = BookStoragePaths.booksDirectory.appendingPathComponent(storedFileName)

        let fm = FileManager.default
        if fm.fileExists(atPath: storedFileURL.path) {
            try? fm.removeItem(at: storedFileURL)
        }

        do {
            try fm.copyItem(at: sourceURL, to: storedFileURL)
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: storedFileURL.path
            )
        } catch {
            throw BookImportError.storageWriteFailed(error.localizedDescription)
        }

        guard let handle = try? FileHandle(forReadingFrom: storedFileURL) else {
            try? fm.removeItem(at: storedFileURL)
            throw BookImportError.unreadableFile("无法打开已保存的文件")
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        var totalSize: Int64 = 0
        while true {
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: 512 * 1024) ?? Data()
            } catch {
                try? fm.removeItem(at: storedFileURL)
                throw BookImportError.unreadableFile(error.localizedDescription)
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            totalSize += Int64(chunk.count)
        }

        guard totalSize > 0 else {
            try? fm.removeItem(at: storedFileURL)
            throw BookImportError.emptyFile
        }

        let digest = hasher.finalize()
        let hashHex = digest.map { String(format: "%02x", $0) }.joined()

        return PreparedFile(
            bookId: bookId,
            storedFileName: storedFileName,
            storedFileURL: storedFileURL,
            hash: hashHex,
            fileSize: totalSize
        )
    }

    private static func extractMetadata(
        storedURL: URL,
        format: BookFormat,
        bookId: UUID,
        fallbackTitle: String
    ) -> ExtractedMetadata {
        switch format {
        case .epub:
            let extractDir = BookStoragePaths.epubCacheDirectory.appendingPathComponent(bookId.uuidString, isDirectory: true)
            if let epub = try? EPUBParser.parse(epubURL: storedURL, extractDirectory: extractDir) {
                return ExtractedMetadata(
                    title: epub.title.isEmpty ? fallbackTitle : epub.title,
                    author: epub.author,
                    totalChapters: max(epub.spine.count, 1),
                    coverData: epub.coverImageData
                )
            }
            return ExtractedMetadata(title: fallbackTitle, author: "未知作者", totalChapters: 1, coverData: nil)

        case .pdf:
            let meta = PDFParser.extractMetadata(from: storedURL)
            return ExtractedMetadata(
                title: meta.title.isEmpty ? fallbackTitle : meta.title,
                author: meta.author,
                totalChapters: meta.pageCount,
                coverData: meta.coverImageData
            )

        case .txt:
            return ExtractedMetadata(
                title: fallbackTitle,
                author: "本地文档",
                totalChapters: TXTParser.estimateChapterCount(fileURL: storedURL),
                coverData: nil
            )
        }
    }
}
