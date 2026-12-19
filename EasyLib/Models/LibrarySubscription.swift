import Foundation
import Observation
import SwiftData

@Model
final class LibraryFeed {
    var id: UUID
    var title: String
    var feedURL: String
    var subtitle: String
    var categoryName: String
    var etag: String?
    var lastSyncedAt: Date?
    var cachedCatalogData: Data?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        feedURL: String,
        subtitle: String = "",
        categoryName: String = "订阅文库",
        etag: String? = nil,
        lastSyncedAt: Date? = nil,
        cachedCatalogData: Data? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.feedURL = feedURL
        self.subtitle = subtitle
        self.categoryName = categoryName
        self.etag = etag
        self.lastSyncedAt = lastSyncedAt
        self.cachedCatalogData = cachedCatalogData
        self.createdAt = createdAt
    }

    var cachedCatalog: RemoteLibraryCatalog? {
        guard let cachedCatalogData else { return nil }
        return try? JSONDecoder().decode(RemoteLibraryCatalog.self, from: cachedCatalogData)
    }

    var catalogBaseURL: URL? {
        URL(string: feedURL)
    }
}

struct RemoteLibraryCatalog: Codable, Equatable {
    let schemaVersion: Int
    let id: String
    let title: String
    let description: String?
    let category: String?
    let homepage: String?
    let generatedAt: String?
    let items: [RemoteLibraryArticle]
}

enum LibraryArticleSortOrder: String, CaseIterable, Identifiable {
    case addedAt = "最新入库"
    case publishedAt = "原文发布"

    var id: String { rawValue }
}

struct RemoteLibraryArticle: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String?
    let author: String
    let publishedAt: String
    let addedAt: String?
    let summary: String
    let estimatedMinutes: Int?
    let imageCount: Int?
    let cover: String?
    let epub: String
    let webUrl: String?
    let sourceUrl: String?
    let sha256: String
    let fileSize: Int64
    let inlineHTML: String?
    let categoryTag: String?

    init(
        id: String,
        title: String,
        subtitle: String?,
        author: String,
        publishedAt: String,
        addedAt: String? = nil,
        summary: String,
        estimatedMinutes: Int?,
        imageCount: Int?,
        cover: String?,
        epub: String,
        webUrl: String?,
        sourceUrl: String?,
        sha256: String,
        fileSize: Int64,
        inlineHTML: String? = nil,
        categoryTag: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.author = author
        self.publishedAt = publishedAt
        self.addedAt = addedAt
        self.summary = summary
        self.estimatedMinutes = estimatedMinutes
        self.imageCount = imageCount
        self.cover = cover
        self.epub = epub
        self.webUrl = webUrl
        self.sourceUrl = sourceUrl
        self.sha256 = sha256
        self.fileSize = fileSize
        self.inlineHTML = inlineHTML
        self.categoryTag = categoryTag
    }

    func resolvedEPUBURL(relativeTo catalogURL: URL) -> URL? {
        URL(string: epub, relativeTo: catalogURL)?.absoluteURL
    }

    func resolvedCoverURL(relativeTo catalogURL: URL) -> URL? {
        guard let cover, !cover.isEmpty else { return nil }
        return URL(string: cover, relativeTo: catalogURL)?.absoluteURL
    }

    func resolvedWebURL(relativeTo catalogURL: URL) -> URL? {
        guard let webUrl, !webUrl.isEmpty else { return nil }
        return URL(string: webUrl, relativeTo: catalogURL)?.absoluteURL
    }

    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    func sortTimestamp(for order: LibraryArticleSortOrder) -> String {
        if order == .addedAt,
           let added = addedAt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !added.isEmpty {
            return added
        }
        let pub = publishedAt.trimmingCharacters(in: .whitespacesAndNewlines)
        return pub.contains("T") ? pub : "\(pub)T00:00:00Z"
    }

    func yearMonthKey(for order: LibraryArticleSortOrder) -> String {
        let source: String
        if order == .addedAt,
           let added = addedAt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !added.isEmpty {
            source = added
        } else {
            source = publishedAt.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let datePart = source.split(separator: "T").first.map(String.init) ?? source
        let parts = datePart.split(separator: "-")
        if parts.count >= 2,
           parts[0].count == 4, Int(parts[0]) != nil,
           let month = Int(parts[1]), (1...12).contains(month) {
            return String(format: "%@-%02d", String(parts[0]), month)
        }
        return "unknown"
    }

    func yearMonthTitle(for order: LibraryArticleSortOrder) -> String {
        let parts = yearMonthKey(for: order).split(separator: "-")
        if parts.count == 2, let month = Int(parts[1]) {
            return "\(parts[0])年\(month)月"
        }
        return "其他时间"
    }

    var yearMonthKey: String {
        yearMonthKey(for: .publishedAt)
    }

    var yearMonthTitle: String {
        yearMonthTitle(for: .publishedAt)
    }
}

struct LibraryArticleMonthGroup: Identifiable, Equatable {
    let id: String // e.g. "2026-12" or "unknown"
    let title: String // e.g. "2026年12月"
    let articles: [RemoteLibraryArticle]
}

enum LibraryArticleSyncState {
    case notDownloaded
    case downloaded(Book)
    case updateAvailable(Book)

    var localBook: Book? {
        switch self {
        case .notDownloaded:
            return nil
        case .downloaded(let book), .updateAvailable(let book):
            return book
        }
    }

    var needsSync: Bool {
        switch self {
        case .notDownloaded, .updateAvailable:
            return true
        case .downloaded:
            return false
        }
    }
}

// MARK: - Library Article Favorites Store (Decoupled from Bookshelf / Bookmarks / Notes)

struct LibraryFavoriteRecord: Codable, Identifiable, Equatable {
    let id: String // Composite key: "\(feedURL)#\(articleID)" or articleID
    let articleID: String
    let feedURL: String
    let feedTitle: String
    var title: String
    var subtitle: String?
    var author: String
    var publishedAt: String
    var summary: String
    var estimatedMinutes: Int?
    var imageCount: Int?
    var cover: String?
    var epub: String
    var webUrl: String?
    var sourceUrl: String?
    var sha256: String
    var fileSize: Int64
    let favoritedAt: Date

    var asRemoteArticle: RemoteLibraryArticle {
        RemoteLibraryArticle(
            id: articleID,
            title: title,
            subtitle: subtitle,
            author: author,
            publishedAt: publishedAt,
            summary: summary,
            estimatedMinutes: estimatedMinutes,
            imageCount: imageCount,
            cover: cover,
            epub: epub,
            webUrl: webUrl,
            sourceUrl: sourceUrl,
            sha256: sha256,
            fileSize: fileSize
        )
    }

    static func makeKey(articleID: String, feedURL: String) -> String {
        let trimmedFeed = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedFeed.isEmpty ? articleID : "\(trimmedFeed)#\(articleID)"
    }
}

@Observable
final class LibraryFavoritesStore {
    static let shared = LibraryFavoritesStore()

    private(set) var items: [LibraryFavoriteRecord] = []
    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = BookStoragePaths.documentsDirectory.appendingPathComponent("library_favorites.json")
        }
        load()
    }

    func isFavorited(articleID: String, feedURL: String? = nil) -> Bool {
        if let feedURL, !feedURL.isEmpty {
            let key = LibraryFavoriteRecord.makeKey(articleID: articleID, feedURL: feedURL)
            if items.contains(where: { $0.id == key }) {
                return true
            }
        }
        return items.contains(where: { $0.articleID == articleID })
    }

    func isFavorited(book: Book) -> Bool {
        guard let articleID = book.sourceArticleID, !articleID.isEmpty else { return false }
        return isFavorited(articleID: articleID, feedURL: book.sourceFeedURL)
    }

    @discardableResult
    func toggle(article: RemoteLibraryArticle, feed: LibraryFeed) -> Bool {
        let key = LibraryFavoriteRecord.makeKey(articleID: article.id, feedURL: feed.feedURL)
        if let idx = items.firstIndex(where: { $0.id == key || $0.articleID == article.id }) {
            items.remove(at: idx)
            save()
            return false
        }
        let record = LibraryFavoriteRecord(
            id: key,
            articleID: article.id,
            feedURL: feed.feedURL,
            feedTitle: feed.title,
            title: article.title,
            subtitle: article.subtitle,
            author: article.author,
            publishedAt: article.publishedAt,
            summary: article.summary,
            estimatedMinutes: article.estimatedMinutes,
            imageCount: article.imageCount,
            cover: article.cover,
            epub: article.epub,
            webUrl: article.webUrl,
            sourceUrl: article.sourceUrl,
            sha256: article.sha256,
            fileSize: article.fileSize,
            favoritedAt: Date()
        )
        items.insert(record, at: 0)
        save()
        return true
    }

    @discardableResult
    func toggle(book: Book, matchingFeed: LibraryFeed? = nil) -> Bool {
        guard let articleID = book.sourceArticleID, !articleID.isEmpty else { return false }
        let feedURL = matchingFeed?.feedURL ?? book.sourceFeedURL ?? ""
        let key = LibraryFavoriteRecord.makeKey(articleID: articleID, feedURL: feedURL)
        if let idx = items.firstIndex(where: { $0.id == key || $0.articleID == articleID }) {
            items.remove(at: idx)
            save()
            return false
        }

        if let feed = matchingFeed,
           let article = feed.cachedCatalog?.items.first(where: { $0.id == articleID }) {
            return toggle(article: article, feed: feed)
        }

        let record = LibraryFavoriteRecord(
            id: key,
            articleID: articleID,
            feedURL: feedURL,
            feedTitle: matchingFeed?.title ?? book.category,
            title: book.title,
            subtitle: nil,
            author: book.author,
            publishedAt: "",
            summary: "",
            estimatedMinutes: nil,
            imageCount: nil,
            cover: nil,
            epub: "",
            webUrl: nil,
            sourceUrl: nil,
            sha256: book.fileHash,
            fileSize: book.fileSize,
            favoritedAt: Date()
        )
        items.insert(record, at: 0)
        save()
        return true
    }

    func refreshMetadata(from catalog: RemoteLibraryCatalog, feed: LibraryFeed) {
        let byID = Dictionary(uniqueKeysWithValues: catalog.items.map { ($0.id, $0) })
        var changed = false
        for idx in items.indices {
            guard items[idx].feedURL == feed.feedURL || items[idx].feedURL.isEmpty,
                  let fresh = byID[items[idx].articleID] else { continue }
            items[idx].title = fresh.title
            items[idx].subtitle = fresh.subtitle
            items[idx].author = fresh.author
            items[idx].publishedAt = fresh.publishedAt
            items[idx].summary = fresh.summary
            items[idx].estimatedMinutes = fresh.estimatedMinutes
            items[idx].imageCount = fresh.imageCount
            items[idx].cover = fresh.cover
            items[idx].epub = fresh.epub
            items[idx].webUrl = fresh.webUrl
            items[idx].sourceUrl = fresh.sourceUrl
            items[idx].sha256 = fresh.sha256
            items[idx].fileSize = fresh.fileSize
            changed = true
        }
        if changed {
            save()
        }
    }

    func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        save()
    }

    func remove(articleID: String, feedURL: String) {
        let key = LibraryFavoriteRecord.makeKey(articleID: articleID, feedURL: feedURL)
        let before = items.count
        items.removeAll { $0.id == key || $0.articleID == articleID }
        if items.count != before {
            save()
        }
    }

    func removeAll(feedURL: String) {
        let before = items.count
        items.removeAll { $0.feedURL == feedURL }
        if items.count != before {
            save()
        }
    }

    func removeAll() {
        guard !items.isEmpty else { return }
        items.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([LibraryFavoriteRecord].self, from: data) else {
            items = []
            return
        }
        items = decoded.sorted { $0.favoritedAt > $1.favoritedAt }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storageURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

// MARK: - Library Deleted / Hidden Articles Store (Local Hide + Restore)

struct LibraryDeletedArticleRecord: Codable, Identifiable, Equatable {
    let id: String // Composite key: "\(feedURL)#\(articleID)" or articleID
    let articleID: String
    let feedURL: String
    let feedTitle: String
    let title: String
    let author: String
    let publishedAt: String
    let deletedAt: Date
}

@Observable
final class LibraryDeletedArticlesStore {
    static let shared = LibraryDeletedArticlesStore()

    private(set) var items: [LibraryDeletedArticleRecord] = []
    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = BookStoragePaths.documentsDirectory.appendingPathComponent("library_deleted_articles.json")
        }
        load()
    }

    func isDeleted(articleID: String, feedURL: String? = nil) -> Bool {
        if let feedURL, !feedURL.isEmpty {
            let key = LibraryFavoriteRecord.makeKey(articleID: articleID, feedURL: feedURL)
            if items.contains(where: { $0.id == key }) {
                return true
            }
        }
        return items.contains(where: { $0.articleID == articleID })
    }

    func markDeleted(article: RemoteLibraryArticle, feed: LibraryFeed) {
        let key = LibraryFavoriteRecord.makeKey(articleID: article.id, feedURL: feed.feedURL)
        items.removeAll { $0.id == key || $0.articleID == article.id }
        let record = LibraryDeletedArticleRecord(
            id: key,
            articleID: article.id,
            feedURL: feed.feedURL,
            feedTitle: feed.title,
            title: article.title,
            author: article.author,
            publishedAt: article.publishedAt,
            deletedAt: Date()
        )
        items.insert(record, at: 0)
        save()
    }

    func restore(id: String) {
        let before = items.count
        items.removeAll { $0.id == id }
        if items.count != before {
            save()
        }
    }

    func restore(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let before = items.count
        items.removeAll { ids.contains($0.id) }
        if items.count != before {
            save()
        }
    }

    func restoreAll(feedURL: String) {
        let before = items.count
        items.removeAll { $0.feedURL == feedURL }
        if items.count != before {
            save()
        }
    }

    func restoreAll() {
        guard !items.isEmpty else { return }
        items.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([LibraryDeletedArticleRecord].self, from: data) else {
            items = []
            return
        }
        items = decoded.sorted { $0.deletedAt > $1.deletedAt }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storageURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

// MARK: - Library Synced Logical Versions Store (for API / RSS Generated EPUBs)

final class LibrarySyncedVersionsStore {
    static let shared = LibrarySyncedVersionsStore()

    private let lock = NSLock()
    private var versions: [String: String] = [:]
    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = BookStoragePaths.applicationSupportDirectory
                .appendingPathComponent("library_synced_versions.json")
        }
        load()
    }

    func version(articleID: String, feedURL: String?) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let feedURL, !feedURL.isEmpty {
            let key = LibraryFavoriteRecord.makeKey(articleID: articleID, feedURL: feedURL)
            if let value = versions[key] {
                return value
            }
        }
        let suffix = "#\(articleID)"
        return versions.first(where: { $0.key == articleID || $0.key.hasSuffix(suffix) })?.value
    }

    func setVersion(_ version: String, articleID: String, feedURL: String) {
        let key = LibraryFavoriteRecord.makeKey(articleID: articleID, feedURL: feedURL)
        lock.lock()
        versions[key] = version
        let snapshot = versions
        lock.unlock()
        save(snapshot)
    }

    func remove(articleID: String, feedURL: String) {
        let key = LibraryFavoriteRecord.makeKey(articleID: articleID, feedURL: feedURL)
        lock.lock()
        let hadKey = versions.removeValue(forKey: key) != nil
        let snapshot = versions
        lock.unlock()
        if hadKey {
            save(snapshot)
        }
    }

    func removeAll(feedURL: String) {
        let prefix = "\(feedURL.trimmingCharacters(in: .whitespacesAndNewlines))#"
        lock.lock()
        let before = versions.count
        versions = versions.filter { !$0.key.hasPrefix(prefix) }
        let changed = versions.count != before
        let snapshot = versions
        lock.unlock()
        if changed {
            save(snapshot)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            versions = [:]
            return
        }
        versions = decoded
    }

    private func save(_ snapshot: [String: String]) {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: storageURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
