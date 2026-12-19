import Foundation

enum AIHOTFeedAdapter {
    static let userAgent = "aihot-api/2.0.0"
    static let defaultDigestFeedURL = "https://aihot.news/api/v1/dailies?include=weekly,monthly"
    static let fullRSSFeedURL = "https://aihot.news/feed/full.xml"

    static func isAIHOTHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "aihot.news" || host == "www.aihot.news"
    }

    static func isDigestFeedURL(_ urlString: String) -> Bool {
        guard let components = URLComponents(string: urlString),
              isAIHOTHost(components.host) else {
            return false
        }
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return path == "api/v1/dailies" || path == "api/v1/weeklies" || path == "api/v1/monthlies"
    }

    static func isReportDetailURL(_ urlString: String) -> Bool {
        guard let components = URLComponents(string: urlString),
              isAIHOTHost(components.host) else {
            return false
        }
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let parts = path.split(separator: "/")
        guard parts.count == 4, parts[0] == "api", parts[1] == "v1" else { return false }
        return parts[2] == "dailies" || parts[2] == "weeklies" || parts[2] == "monthlies"
    }

    /// Normalizes AIHOT site/API/RSS URLs so pasting `aihot.news/daily` or API endpoints
    /// never gets erroneously rewritten to `/catalog.json`.
    static func normalizeAIHOTURL(_ components: URLComponents) -> String? {
        guard isAIHOTHost(components.host) else { return nil }
        let trimmedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch trimmedPath {
        case "", "daily", "dailies":
            return defaultDigestFeedURL
        case "api/v1/dailies", "api/v1/weeklies", "api/v1/monthlies",
             "feed.xml", "feed/full.xml", "rss.xml":
            return components.url?.absoluteString
        default:
            return nil
        }
    }

    // MARK: - Catalog Aggregation

    static func fetchCatalog(
        feedURLString: String,
        session: URLSession = .shared
    ) async throws -> LibraryFeedService.FetchResult {
        guard let components = URLComponents(string: feedURLString),
              isAIHOTHost(components.host) else {
            throw LibraryFeedError.invalidURL
        }

        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let includeSet: Set<String> = {
            guard let value = components.queryItems?.first(where: { $0.name.lowercased() == "include" })?.value else {
                return []
            }
            return Set(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        }()

        let wantDaily = path == "api/v1/dailies"
        let wantWeekly = path == "api/v1/weeklies" || (wantDaily && includeSet.contains("weekly"))
        let wantMonthly = path == "api/v1/monthlies" || (wantDaily && includeSet.contains("monthly"))

        var collectedArticles: [RemoteLibraryArticle] = []
        var succeededCount = 0
        var lastError: Error?

        async let dailyResult: Result<[RemoteLibraryArticle], Error>? = wantDaily
            ? fetchDailyEntries(limit: 30, session: session)
            : nil
        async let weeklyResult: Result<[RemoteLibraryArticle], Error>? = wantWeekly
            ? fetchWeeklyEntries(limit: wantDaily ? 24 : 12, session: session)
            : nil
        async let monthlyResult: Result<[RemoteLibraryArticle], Error>? = wantMonthly
            ? fetchMonthlyEntries(limit: wantDaily ? 12 : 12, session: session)
            : nil

        for result in [await dailyResult, await weeklyResult, await monthlyResult] {
            guard let result else { continue }
            switch result {
            case .success(let items):
                collectedArticles.append(contentsOf: items)
                succeededCount += 1
            case .failure(let error):
                lastError = error
            }
        }

        guard succeededCount > 0 else {
            throw lastError ?? LibraryFeedError.badHTTPStatus(-1)
        }

        let sortedItems = collectedArticles.sorted { lhs, rhs in
            let lt = lhs.sortTimestamp(for: .addedAt)
            let rt = rhs.sortTimestamp(for: .addedAt)
            if lt != rt {
                return lt > rt
            }
            return lhs.publishedAt > rhs.publishedAt
        }

        let title: String
        let description: String
        let catalogID: String
        if wantDaily && (wantWeekly || wantMonthly) {
            catalogID = "aihot-digest"
            title = "AIHOT 报刊"
            description = "直连 AIHOT 官方 API：每日 AI 日报、周报与月报归档，点击在本地生成离线阅读版（零公开镜像）。"
        } else if wantDaily {
            catalogID = "aihot-dailies"
            title = "AIHOT 日报"
            description = "直连 AIHOT 官方 API：每天 08:00 更新的 AI 行业日报。"
        } else if wantWeekly {
            catalogID = "aihot-weeklies"
            title = "AIHOT 周报"
            description = "直连 AIHOT 官方 API：每周 AI 重点综述与分栏目整理。"
        } else {
            catalogID = "aihot-monthlies"
            title = "AIHOT 月报"
            description = "直连 AIHOT 官方 API：每月 AI 重点回顾与分栏目整理。"
        }

        let catalog = RemoteLibraryCatalog(
            schemaVersion: 1,
            id: catalogID,
            title: title,
            description: description,
            category: "AIHOT",
            homepage: "https://aihot.news/",
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            items: sortedItems
        )

        let rawData = try JSONEncoder().encode(catalog)
        return LibraryFeedService.FetchResult(
            catalog: catalog,
            rawData: rawData,
            etag: nil,
            notModified: false
        )
    }

    private static func fetchDailyEntries(limit: Int, session: URLSession) async -> Result<[RemoteLibraryArticle], Error> {
        do {
            let data = try await getData(from: "https://aihot.news/api/v1/dailies?limit=\(limit)", session: session)
            let decoded = try JSONDecoder().decode(DailiesResponse.self, from: data)
            let articles = decoded.items.map { entry -> RemoteLibraryArticle in
                let summary = nonEmpty(entry.leadParagraph) ?? nonEmpty(entry.leadTitle) ?? "AIHOT 每日 AI 资讯汇总"
                return RemoteLibraryArticle(
                    id: "aihot-daily-\(entry.date)",
                    title: "AIHOT 日报 · \(entry.date)",
                    subtitle: nonEmpty(entry.leadTitle),
                    author: "AIHOT 日报",
                    publishedAt: entry.date,
                    addedAt: entry.generatedAt,
                    summary: summary,
                    estimatedMinutes: 6,
                    imageCount: 0,
                    cover: nil,
                    epub: "https://aihot.news/api/v1/dailies/\(entry.date)",
                    webUrl: entry.links.aihot,
                    sourceUrl: nil,
                    sha256: "v:aihot2:daily:\(entry.date):\(entry.generatedAt)",
                    fileSize: 16_000,
                    inlineHTML: nil,
                    categoryTag: "日报"
                )
            }
            return .success(articles)
        } catch {
            return .failure(error)
        }
    }

    private static func fetchWeeklyEntries(limit: Int, session: URLSession) async -> Result<[RemoteLibraryArticle], Error> {
        do {
            let data = try await getData(from: "https://aihot.news/api/v1/weeklies?limit=\(limit)", session: session)
            let decoded = try JSONDecoder().decode(WeekliesResponse.self, from: data)
            let articles = decoded.items.map { entry -> RemoteLibraryArticle in
                let range = formatPeriodRange(start: entry.periodStart, end: entry.periodEnd)
                return RemoteLibraryArticle(
                    id: "aihot-weekly-\(entry.week)",
                    title: "AIHOT 周报 · \(entry.week)",
                    subtitle: range,
                    author: "AIHOT 周报",
                    publishedAt: entry.periodEnd ?? datePrefix(entry.generatedAt),
                    addedAt: entry.generatedAt,
                    summary: nonEmpty(entry.headline) ?? "AIHOT 每周 AI 重点汇总",
                    estimatedMinutes: 10,
                    imageCount: 0,
                    cover: nil,
                    epub: "https://aihot.news/api/v1/weeklies/\(entry.week)",
                    webUrl: entry.links.aihot,
                    sourceUrl: nil,
                    sha256: "v:aihot2:weekly:\(entry.week):\(entry.generatedAt)",
                    fileSize: 18_000,
                    inlineHTML: nil,
                    categoryTag: "周报"
                )
            }
            return .success(articles)
        } catch {
            return .failure(error)
        }
    }

    private static func fetchMonthlyEntries(limit: Int, session: URLSession) async -> Result<[RemoteLibraryArticle], Error> {
        do {
            let data = try await getData(from: "https://aihot.news/api/v1/monthlies?limit=\(limit)", session: session)
            let decoded = try JSONDecoder().decode(MonthliesResponse.self, from: data)
            let articles = decoded.items.map { entry -> RemoteLibraryArticle in
                let range = formatPeriodRange(start: entry.periodStart, end: entry.periodEnd)
                return RemoteLibraryArticle(
                    id: "aihot-monthly-\(entry.month)",
                    title: "AIHOT 月报 · \(entry.month)",
                    subtitle: range,
                    author: "AIHOT 月报",
                    publishedAt: entry.periodEnd ?? "\(entry.month)-01",
                    addedAt: entry.generatedAt,
                    summary: nonEmpty(entry.headline) ?? "AIHOT 每月 AI 重点汇总",
                    estimatedMinutes: 15,
                    imageCount: 0,
                    cover: nil,
                    epub: "https://aihot.news/api/v1/monthlies/\(entry.month)",
                    webUrl: entry.links.aihot,
                    sourceUrl: nil,
                    sha256: "v:aihot2:monthly:\(entry.month):\(entry.generatedAt)",
                    fileSize: 20_000,
                    inlineHTML: nil,
                    categoryTag: "月报"
                )
            }
            return .success(articles)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Detail Fetch & Local EPUB Rendering

    static func fetchAndBuildEPUB(
        for article: RemoteLibraryArticle,
        session: URLSession = .shared
    ) async throws -> Data {
        guard isReportDetailURL(article.epub) else {
            throw LibraryFeedError.missingEPUBURL
        }

        let data = try await getData(from: article.epub, session: session)
        let lowerURL = article.epub.lowercased()

        let document: LocalEPUBDocument
        if lowerURL.contains("/api/v1/dailies/") {
            let decoded = try JSONDecoder().decode(DailyResponse.self, from: data)
            document = buildDailyDocument(decoded.report, fallbackTitle: article.title)
        } else {
            let decoded = try JSONDecoder().decode(PeriodResponse.self, from: data)
            let kindLabel = lowerURL.contains("/api/v1/weeklies/") ? "AIHOT 周报" : "AIHOT 月报"
            document = buildPeriodDocument(decoded.report, kindLabel: kindLabel, fallbackTitle: article.title)
        }

        return try LocalEPUBBuilder.build(document: document)
    }

    static func buildDailyDocument(_ report: DailyReport, fallbackTitle: String) -> LocalEPUBDocument {
        var chapters: [LocalEPUBChapter] = []

        // Chapter 1: Overview & Lead & Highlights
        var overviewParts: [String] = []
        let windowText = formatBeijingWindow(start: report.windowStart, end: report.windowEnd)
        if let windowText {
            overviewParts.append("<p class=\"el-doc-meta\"><span class=\"el-doc-time\">收录时间窗：\(LocalEPUBBuilder.xmlEscape(windowText))（北京时间）</span></p>")
        }
        if let lead = report.lead {
            overviewParts.append("<h2 class=\"el-doc-section-heading\">今日头条</h2>")
            overviewParts.append("<div class=\"el-doc-card el-doc-lead\">")
            overviewParts.append("<p class=\"el-doc-title\">\(LocalEPUBBuilder.xmlEscape(lead.title))</p>")
            overviewParts.append("<p class=\"el-doc-body\">\(LocalEPUBBuilder.xmlEscape(lead.leadParagraph))</p>")
            overviewParts.append("</div>")
        }
        if let highlights = report.highlights, !highlights.isEmpty {
            overviewParts.append("<h2 class=\"el-doc-section-heading\">今日看点</h2>")
            for item in highlights {
                overviewParts.append(renderReportItemCard(
                    title: item.title,
                    summary: item.summary,
                    sourceName: item.source.name,
                    publishedAt: nil,
                    aihotURL: item.links.aihot,
                    originalURL: item.links.original
                ))
            }
        }
        if overviewParts.isEmpty {
            overviewParts.append("<p class=\"el-doc-body\">本期暂无新增动态。</p>")
        }
        chapters.append(LocalEPUBChapter(
            id: "overview",
            title: "今日导览",
            bodyHTML: overviewParts.joined(separator: "\n")
        ))

        // Section chapters
        for (idx, section) in report.sections.enumerated() where !section.items.isEmpty {
            var htmlParts: [String] = []
            for item in section.items {
                htmlParts.append(renderReportItemCard(
                    title: item.title,
                    summary: item.summary,
                    sourceName: item.source.name,
                    publishedAt: nil,
                    aihotURL: item.links.aihot,
                    originalURL: item.links.original
                ))
            }
            chapters.append(LocalEPUBChapter(
                id: "section-\(idx + 1)",
                title: section.label,
                bodyHTML: htmlParts.joined(separator: "\n")
            ))
        }

        // Flashes chapter
        if !report.flashes.isEmpty {
            var listParts: [String] = ["<ul class=\"el-doc-flash-list\">"]
            for flash in report.flashes {
                let timeLabel = formatBeijingShortTime(flash.publishedAt)
                let linkTarget = LocalEPUBBuilder.sanitizeSafeLinkURL(flash.links.original)
                    ?? LocalEPUBBuilder.sanitizeSafeLinkURL(flash.links.aihot)
                let titleHTML: String
                if let linkTarget {
                    titleHTML = "<a class=\"el-doc-flash-title\" href=\"\(LocalEPUBBuilder.xmlEscape(linkTarget))\">\(LocalEPUBBuilder.xmlEscape(flash.title))</a>"
                } else {
                    titleHTML = "<span class=\"el-doc-flash-title\">\(LocalEPUBBuilder.xmlEscape(flash.title))</span>"
                }
                var metaSpans: [String] = []
                if let timeLabel = nonEmpty(timeLabel) {
                    metaSpans.append("<span class=\"el-doc-time\">\(LocalEPUBBuilder.xmlEscape(timeLabel))</span>")
                }
                if let sourceName = nonEmpty(flash.source.name) {
                    metaSpans.append("<span class=\"el-doc-source\">\(LocalEPUBBuilder.xmlEscape(sourceName))</span>")
                }
                listParts.append("<li class=\"el-doc-flash-item\">\(titleHTML)<div class=\"el-doc-meta\">\(metaSpans.joined(separator: " "))</div></li>")
            }
            listParts.append("</ul>")
            chapters.append(LocalEPUBChapter(
                id: "flashes",
                title: "快讯速览",
                bodyHTML: listParts.joined(separator: "\n")
            ))
        }

        return LocalEPUBDocument(
            identifier: "urn:aihot:daily:\(report.date)",
            title: fallbackTitle,
            subtitle: report.lead?.title,
            author: "AIHOT 日报",
            publishedAt: report.date,
            sourceLabel: "来源：AIHOT（个人本地离线版）",
            webURL: report.links.aihot,
            sourceURL: nil,
            chapters: chapters
        )
    }

    static func buildPeriodDocument(_ report: PeriodReport, kindLabel: String, fallbackTitle: String) -> LocalEPUBDocument {
        var chapters: [LocalEPUBChapter] = []

        var overviewParts: [String] = []
        if let range = formatPeriodRange(start: report.periodStart, end: report.periodEnd) {
            overviewParts.append("<p class=\"el-doc-meta\"><span class=\"el-doc-time\">覆盖周期：\(LocalEPUBBuilder.xmlEscape(range))</span></p>")
        }
        if let headline = nonEmpty(report.headline) {
            overviewParts.append("<div class=\"el-doc-card el-doc-lead\"><p class=\"el-doc-title\">\(LocalEPUBBuilder.xmlEscape(headline))</p>")
            if let overview = nonEmpty(report.overview) {
                overviewParts.append("<p class=\"el-doc-body\">\(LocalEPUBBuilder.xmlEscape(overview))</p>")
            }
            overviewParts.append("</div>")
        } else if let overview = nonEmpty(report.overview) {
            overviewParts.append("<p class=\"el-doc-body\">\(LocalEPUBBuilder.xmlEscape(overview))</p>")
        }
        if overviewParts.isEmpty {
            overviewParts.append("<p class=\"el-doc-body\">本期暂无汇总综述。</p>")
        }
        chapters.append(LocalEPUBChapter(
            id: "overview",
            title: "本期综述",
            bodyHTML: overviewParts.joined(separator: "\n")
        ))

        for (idx, section) in report.sections.enumerated() where !section.items.isEmpty {
            var htmlParts: [String] = []
            if let secSummary = nonEmpty(section.summary) {
                htmlParts.append("<blockquote class=\"el-doc-quote\"><p class=\"el-doc-body\">\(LocalEPUBBuilder.xmlEscape(secSummary))</p></blockquote>")
            }
            for item in section.items {
                htmlParts.append(renderReportItemCard(
                    title: item.title,
                    summary: item.summary,
                    sourceName: item.source.name,
                    publishedAt: item.publishedAt,
                    aihotURL: item.links.aihot,
                    originalURL: item.links.original
                ))
            }
            chapters.append(LocalEPUBChapter(
                id: "section-\(idx + 1)",
                title: section.label,
                bodyHTML: htmlParts.joined(separator: "\n")
            ))
        }

        let periodKey = report.week ?? report.month ?? report.periodEnd ?? datePrefix(report.generatedAt)
        return LocalEPUBDocument(
            identifier: "urn:aihot:period:\(periodKey)",
            title: fallbackTitle,
            subtitle: report.headline,
            author: kindLabel,
            publishedAt: report.periodEnd ?? datePrefix(report.generatedAt),
            sourceLabel: "来源：AIHOT（个人本地离线版）",
            webURL: report.links.aihot,
            sourceURL: nil,
            chapters: chapters
        )
    }

    private static func renderReportItemCard(
        title: String,
        summary: String,
        sourceName: String,
        publishedAt: String?,
        aihotURL: String?,
        originalURL: String?
    ) -> String {
        var metaSpans: [String] = ["<span class=\"el-doc-source\">\(LocalEPUBBuilder.xmlEscape(sourceName))</span>"]
        if let time = publishedAt.flatMap({ formatBeijingShortTime($0) }) {
            metaSpans.append("<span class=\"el-doc-time\">\(LocalEPUBBuilder.xmlEscape(time))</span>")
        }
        var links: [String] = []
        if let aihot = LocalEPUBBuilder.sanitizeSafeLinkURL(aihotURL) {
            links.append("<a class=\"el-doc-link el-doc-link-aihot\" href=\"\(LocalEPUBBuilder.xmlEscape(aihot))\">AIHOT 详情</a>")
        }
        if let orig = LocalEPUBBuilder.sanitizeSafeLinkURL(originalURL), orig != aihotURL {
            links.append("<a class=\"el-doc-link el-doc-link-origin\" href=\"\(LocalEPUBBuilder.xmlEscape(orig))\">查看原文</a>")
        }
        let linksHTML = links.isEmpty ? "" : "<div class=\"el-doc-links\">\(links.joined(separator: " "))</div>"
        return """
        <div class="el-doc-card">
          <p class="el-doc-title">\(LocalEPUBBuilder.xmlEscape(title))</p>
          <div class="el-doc-meta">\(metaSpans.joined(separator: " "))</div>
          <p class="el-doc-body">\(LocalEPUBBuilder.xmlEscape(summary))</p>
          \(linksHTML)
        </div>
        """
    }

    // MARK: - HTTP Client with One Retry on 5xx / Timeout

    private static func getData(from urlString: String, session: URLSession) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw LibraryFeedError.invalidURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        for attempt in 0..<2 {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw LibraryFeedError.badHTTPStatus(-1)
                }
                if (200...299).contains(http.statusCode) {
                    return data
                }
                if http.statusCode == 429 {
                    throw LibraryFeedError.badHTTPStatus(429)
                }
                if attempt == 0 && (500...599).contains(http.statusCode) {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                throw LibraryFeedError.badHTTPStatus(http.statusCode)
            } catch let error as URLError where attempt == 0 && error.code == .timedOut {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
        }
        throw LibraryFeedError.badHTTPStatus(-1)
    }

    // MARK: - Formatting Helpers

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func datePrefix(_ iso: String) -> String {
        String(iso.prefix(10))
    }

    private static func formatPeriodRange(start: String?, end: String?) -> String? {
        switch (nonEmpty(start), nonEmpty(end)) {
        case let (s?, e?): return "\(s) 至 \(e)"
        case let (s?, nil): return s
        case let (nil, e?): return e
        default: return nil
        }
    }

    private static func parseISODate(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) { return d }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: raw)
    }

    private static func formatBeijingWindow(start: String, end: String) -> String? {
        guard let s = parseISODate(start), let e = parseISODate(end) else { return nil }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        fmt.dateFormat = "MM-dd HH:mm"
        return "\(fmt.string(from: s)) ~ \(fmt.string(from: e))"
    }

    private static func formatBeijingShortTime(_ raw: String) -> String? {
        guard let date = parseISODate(raw) else { return nil }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }

    // MARK: - OpenAPI v1 Response Models

    struct AIHOTLinks: Codable {
        let aihot: String?
        let original: String?
    }

    struct AIHOTSource: Codable {
        let id: String?
        let name: String
    }

    struct DailiesResponse: Codable {
        let items: [DailyEntry]
    }

    struct DailyEntry: Codable {
        let date: String
        let generatedAt: String
        let leadTitle: String?
        let leadParagraph: String?
        let links: AIHOTLinks
    }

    struct WeekliesResponse: Codable {
        let items: [WeeklyEntry]
    }

    struct WeeklyEntry: Codable {
        let week: String
        let periodStart: String?
        let periodEnd: String?
        let generatedAt: String
        let headline: String?
        let links: AIHOTLinks
    }

    struct MonthliesResponse: Codable {
        let items: [MonthlyEntry]
    }

    struct MonthlyEntry: Codable {
        let month: String
        let periodStart: String?
        let periodEnd: String?
        let generatedAt: String
        let headline: String?
        let links: AIHOTLinks
    }

    struct DailyResponse: Codable {
        let report: DailyReport
    }

    struct DailyReport: Codable {
        let date: String
        let generatedAt: String
        let windowStart: String
        let windowEnd: String
        let links: AIHOTLinks
        let lead: Lead?
        let highlights: [ReportItem]?
        let sections: [DailySection]
        let flashes: [FlashItem]

        struct Lead: Codable {
            let title: String
            let leadParagraph: String
        }

        struct ReportItem: Codable {
            let id: String?
            let title: String
            let summary: String
            let source: AIHOTSource
            let links: AIHOTLinks
        }

        struct DailySection: Codable {
            let label: String
            let items: [ReportItem]
        }

        struct FlashItem: Codable {
            let id: String?
            let title: String
            let source: AIHOTSource
            let links: AIHOTLinks
            let publishedAt: String
        }
    }

    struct PeriodResponse: Codable {
        let report: PeriodReport
    }

    struct PeriodReport: Codable {
        let week: String?
        let month: String?
        let periodStart: String?
        let periodEnd: String?
        let generatedAt: String
        let windowStart: String
        let windowEnd: String
        let links: AIHOTLinks
        let headline: String?
        let overview: String?
        let sections: [PeriodSection]

        struct PeriodSection: Codable {
            let label: String
            let summary: String?
            let items: [PeriodItem]
        }

        struct PeriodItem: Codable {
            let id: String?
            let title: String
            let summary: String
            let source: AIHOTSource
            let links: AIHOTLinks
            let publishedAt: String?
        }
    }
}
