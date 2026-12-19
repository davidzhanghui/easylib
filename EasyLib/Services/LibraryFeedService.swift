import Foundation
import SwiftData

enum LibraryFeedError: LocalizedError {
    case invalidURL
    case badHTTPStatus(Int)
    case invalidCatalogFormat(String)
    case missingEPUBURL

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "订阅源地址无效，请检查 URL 格式（需以 https:// 或 http:// 开头）"
        case .badHTTPStatus(let code):
            return "订阅源响应异常（HTTP \(code)），请稍后重试或切换镜像地址"
        case .invalidCatalogFormat(let detail):
            return "订阅清单格式解析失败：\(detail)"
        case .missingEPUBURL:
            return "该文章缺少有效的 EPUB 下载地址"
        }
    }
}

struct LibraryFeedPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let url: String
    let note: String
}

enum LibraryFeedService {
    static let defaultFeedURL = "https://x-article-translate.zkf15138.workers.dev/catalog.json"
    static let autoRefreshInterval: TimeInterval = 5 * 60
    static let autoRefreshRetryCooldown: TimeInterval = 30

    static func shouldAutoRefresh(
        cachedCatalogData: Data?,
        lastSyncedAt: Date?,
        lastAttemptAt: Date? = nil,
        now: Date = Date(),
        staleInterval: TimeInterval = autoRefreshInterval,
        retryCooldown: TimeInterval = autoRefreshRetryCooldown
    ) -> Bool {
        if let lastAttemptAt {
            let attemptElapsed = now.timeIntervalSince(lastAttemptAt)
            if (0..<retryCooldown).contains(attemptElapsed) {
                return false
            }
        }
        guard cachedCatalogData != nil, let lastSyncedAt else {
            return true
        }
        let elapsed = now.timeIntervalSince(lastSyncedAt)
        return elapsed < 0 || elapsed >= staleInterval
    }

    static let presets: [LibraryFeedPreset] = [
        LibraryFeedPreset(
            id: "x-article-cf",
            title: "X 长文深度研读库（Cloudflare）",
            url: "https://x-article-translate.zkf15138.workers.dev/catalog.json",
            note: "唯一实时主源 · R2 托管 EPUB 与原图（Vercel / GitHub Pages 镜像已停更）"
        )
    ]

    /// Normalize user-entered site or catalog URL so pasting a homepage auto-resolves `/catalog.json`.
    static func normalizeFeedURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withScheme: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            withScheme = trimmed
        } else {
            withScheme = "https://\(trimmed)"
        }

        guard var components = URLComponents(string: withScheme),
              let host = components.host, !host.isEmpty else {
            return nil
        }

        let path = components.path
        if path.isEmpty || path == "/" {
            components.path = "/catalog.json"
        } else if !path.lowercased().hasSuffix(".json") {
            let clean = path.hasSuffix("/") ? path : "\(path)/"
            components.path = "\(clean)catalog.json"
        }

        return components.url?.absoluteString
    }

    /// Seed default feed on first launch when user has not added any subscription yet.
    @MainActor
    @discardableResult
    static func ensureDefaultFeedIfNeeded(modelContext: ModelContext) -> LibraryFeed? {
        let descriptor = FetchDescriptor<LibraryFeed>()
        if let existing = try? modelContext.fetch(descriptor), !existing.isEmpty {
            return existing.first
        }

        let seededKey = "easylib.library.defaultFeedSeeded.v1"
        if UserDefaults.standard.bool(forKey: seededKey) {
            return nil
        }

        let defaultFeed = LibraryFeed(
            title: "X 长文深度研读库",
            feedURL: defaultFeedURL,
            subtitle: "X / Twitter 深度长文采集、高清原图本地化、评论区洞察与中文全文翻译",
            categoryName: "X 长文"
        )
        modelContext.insert(defaultFeed)
        try? modelContext.save()
        UserDefaults.standard.set(true, forKey: seededKey)
        return defaultFeed
    }

    static func groupArticlesByYearMonth(
        _ articles: [RemoteLibraryArticle],
        sortOrder: LibraryArticleSortOrder = .publishedAt
    ) -> [LibraryArticleMonthGroup] {
        var bucketOrder: [String] = []
        var buckets: [String: [RemoteLibraryArticle]] = [:]
        var titles: [String: String] = [:]

        for article in articles {
            let key = article.yearMonthKey(for: sortOrder)
            if buckets[key] == nil {
                bucketOrder.append(key)
                titles[key] = article.yearMonthTitle(for: sortOrder)
            }
            buckets[key, default: []].append(article)
        }

        let sortedKeys = bucketOrder.sorted { lhs, rhs in
            if lhs == "unknown" { return false }
            if rhs == "unknown" { return true }
            return lhs > rhs
        }

        return sortedKeys.map { key in
            let sortedArticles = (buckets[key] ?? []).sorted { lhs, rhs in
                let lt = lhs.sortTimestamp(for: sortOrder)
                let rt = rhs.sortTimestamp(for: sortOrder)
                if lt != rt {
                    return lt > rt
                }
                if lhs.publishedAt != rhs.publishedAt {
                    return lhs.publishedAt > rhs.publishedAt
                }
                return false
            }
            return LibraryArticleMonthGroup(
                id: key,
                title: titles[key] ?? "其他时间",
                articles: sortedArticles
            )
        }
    }

    static func syncState(
        for article: RemoteLibraryArticle,
        feedURL: String,
        localBooks: [Book]
    ) -> LibraryArticleSyncState {
        // 1. Exact match by sourceArticleID (prefer same feed, fallback any feed with same article ID)
        if let matchedBySource = localBooks.first(where: {
            $0.sourceArticleID == article.id && $0.sourceFeedURL == feedURL
        }) ?? localBooks.first(where: { $0.sourceArticleID == article.id }) {
            if matchedBySource.fileHash.lowercased() == article.sha256.lowercased() {
                return .downloaded(matchedBySource)
            }
            return .updateAvailable(matchedBySource)
        }

        // 2. Fallback match by SHA-256 (e.g. user manually imported the EPUB earlier)
        if let matchedByHash = localBooks.first(where: {
            $0.fileHash.lowercased() == article.sha256.lowercased()
        }) {
            return .downloaded(matchedByHash)
        }

        return .notDownloaded
    }

    struct FetchResult {
        let catalog: RemoteLibraryCatalog
        let rawData: Data
        let etag: String?
        let notModified: Bool
    }

    static func fetchRemoteCatalog(
        feedURLString: String,
        etag: String? = nil,
        cachedData: Data? = nil,
        forceReload: Bool = false,
        session: URLSession = .shared
    ) async throws -> FetchResult {
        guard let url = URL(string: feedURLString) else {
            throw LibraryFeedError.invalidURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !forceReload, let etag, !etag.isEmpty, cachedData != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LibraryFeedError.badHTTPStatus(-1)
        }

        if httpResponse.statusCode == 304, let cachedData {
            let catalog = try decodeCatalog(from: cachedData)
            return FetchResult(
                catalog: catalog,
                rawData: cachedData,
                etag: httpResponse.value(forHTTPHeaderField: "ETag") ?? etag,
                notModified: true
            )
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            throw LibraryFeedError.badHTTPStatus(httpResponse.statusCode)
        }

        let catalog = try decodeCatalog(from: data)
        return FetchResult(
            catalog: catalog,
            rawData: data,
            etag: httpResponse.value(forHTTPHeaderField: "ETag"),
            notModified: false
        )
    }

    static func decodeCatalog(from data: Data) throws -> RemoteLibraryCatalog {
        do {
            return try JSONDecoder().decode(RemoteLibraryCatalog.self, from: data)
        } catch {
            throw LibraryFeedError.invalidCatalogFormat(error.localizedDescription)
        }
    }

    @MainActor
    static func refreshFeed(
        _ feed: LibraryFeed,
        modelContext: ModelContext,
        forceReload: Bool = false,
        session: URLSession = .shared
    ) async throws -> RemoteLibraryCatalog {
        let result = try await fetchRemoteCatalog(
            feedURLString: feed.feedURL,
            etag: feed.etag,
            cachedData: feed.cachedCatalogData,
            forceReload: forceReload,
            session: session
        )

        feed.title = result.catalog.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? feed.title
            : result.catalog.title
        if let desc = result.catalog.description, !desc.isEmpty {
            feed.subtitle = desc
        }
        if let cat = result.catalog.category, !cat.isEmpty {
            feed.categoryName = cat
        }
        feed.etag = result.etag
        feed.cachedCatalogData = result.rawData
        feed.lastSyncedAt = Date()
        try? modelContext.save()
        return result.catalog
    }

    @MainActor
    static func downloadAndSyncArticle(
        _ article: RemoteLibraryArticle,
        from feed: LibraryFeed,
        existingBook: Book?,
        modelContext: ModelContext,
        session: URLSession = .shared
    ) async throws -> Book {
        guard let baseURL = feed.catalogBaseURL,
              let epubURL = article.resolvedEPUBURL(relativeTo: baseURL) else {
            throw LibraryFeedError.missingEPUBURL
        }

        var request = URLRequest(url: epubURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        let (tempDownloadedURL, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: tempDownloadedURL) }

        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw LibraryFeedError.badHTTPStatus(httpResponse.statusCode)
        }

        let suggestedName = "\(article.id).epub"
        let category = feed.categoryName.isEmpty ? "订阅文库" : feed.categoryName

        if let existingBook {
            return try await BookImportService.replaceBookFile(
                for: existingBook,
                from: tempDownloadedURL,
                suggestedFileName: suggestedName,
                category: category,
                sourceFeedURL: feed.feedURL,
                sourceArticleID: article.id,
                modelContext: modelContext
            )
        }

        let result = try await BookImportService.importBook(
            from: tempDownloadedURL,
            suggestedFileName: suggestedName,
            category: category,
            sourceFeedURL: feed.feedURL,
            sourceArticleID: article.id,
            modelContext: modelContext
        )

        switch result {
        case .imported(let book, _), .duplicate(let book):
            return book
        }
    }
}
