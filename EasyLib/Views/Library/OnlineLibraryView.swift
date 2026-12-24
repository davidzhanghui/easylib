import SwiftData
import SwiftUI
import UIKit

enum LibraryDigestPeriodTab: String, CaseIterable, Identifiable {
    case daily = "日报"
    case weekly = "周报"
    case monthly = "月报"

    var id: String { rawValue }
}

struct LibraryDigestBadge: Equatable {
    let primary: String
    let secondary: String

    static func make(for article: RemoteLibraryArticle, period: LibraryDigestPeriodTab) -> LibraryDigestBadge {
        switch period {
        case .daily:
            let parts = article.publishedAt.split(separator: "-")
            if parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) {
                return LibraryDigestBadge(primary: "\(day)", secondary: "\(month).\(day)")
            }
            return LibraryDigestBadge(primary: "日", secondary: article.publishedAt)

        case .weekly:
            let weekNumber: String = {
                for candidate in [article.id, article.title] {
                    if let range = candidate.range(of: #"[Ww](\d{1,2})"#, options: .regularExpression) {
                        let digits = candidate[range].dropFirst()
                        if let n = Int(digits) {
                            return "\(n)"
                        }
                    }
                }
                return "周"
            }()
            let startDateLabel: String = {
                if let subtitle = article.subtitle,
                   let range = subtitle.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
                    let parts = subtitle[range].split(separator: "-")
                    if parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) {
                        return "\(month).\(day) 起"
                    }
                }
                let parts = article.publishedAt.split(separator: "-")
                if parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) {
                    return "\(month).\(day)"
                }
                return article.publishedAt
            }()
            return LibraryDigestBadge(primary: weekNumber, secondary: startDateLabel)

        case .monthly:
            for candidate in [article.id, article.title, article.publishedAt] {
                if let range = candidate.range(of: #"(\d{4})-(\d{2})"#, options: .regularExpression) {
                    let parts = candidate[range].split(separator: "-")
                    if parts.count == 2, let month = Int(parts[1]) {
                        return LibraryDigestBadge(primary: "\(month)月", secondary: String(parts[0]))
                    }
                }
            }
            return LibraryDigestBadge(primary: "月", secondary: article.publishedAt)
        }
    }
}

private enum LibraryFilterMode: String, CaseIterable, Identifiable {
    case all = "全部"
    case pending = "未下载"
    case downloaded = "已下载"
    case favorited = "已收藏"

    var id: String { rawValue }
}

private struct ArticleReaderSession: Identifiable {
    let id = UUID()
    let book: Book
    let feed: LibraryFeed?
}

private struct PendingArticleDeletion: Identifiable {
    let id = UUID()
    let article: RemoteLibraryArticle
    let feed: LibraryFeed
    let localBook: Book?
}

struct OnlineLibraryView: View {
    @Binding var toastMessage: String?
    var isActiveTab: Bool = true

    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    @Query(sort: \LibraryFeed.createdAt, order: .forward) private var feeds: [LibraryFeed]
    @Query(sort: \Book.addedAt, order: .reverse) private var allBooks: [Book]

    private let favoritesStore = LibraryFavoritesStore.shared
    private let deletedStore = LibraryDeletedArticlesStore.shared

    @AppStorage("easylib.library.sortOrder") private var sortOrderRaw = LibraryArticleSortOrder.addedAt.rawValue
    @State private var selectedFeedID: UUID?
    @State private var searchText = ""
    @State private var filterMode: LibraryFilterMode = .all
    @State private var selectedMonthKey: String?
    @State private var collapsedMonths: Set<String> = []
    @State private var selectedDigestTab: LibraryDigestPeriodTab = .daily

    private var sortOrder: LibraryArticleSortOrder {
        LibraryArticleSortOrder(rawValue: sortOrderRaw) ?? .addedAt
    }

    @State private var refreshingFeedIDs: Set<UUID> = []
    @State private var feedRefreshErrors: [UUID: String] = [:]
    @State private var lastAutoRefreshAttemptAt: [UUID: Date] = [:]
    @State private var downloadingArticleIDs: Set<String> = []
    @State private var batchSyncProgress: (current: Int, total: Int)?

    @State private var showManageFeeds = false
    @State private var activeReaderSession: ArticleReaderSession?
    @State private var pendingDeletion: PendingArticleDeletion?
    @State private var hasPerformedInitialLoad = false

    private var isActiveFeedRefreshing: Bool {
        activeFeed.map { refreshingFeedIDs.contains($0.id) } ?? false
    }

    private var activeRefreshError: String? {
        activeFeed.flatMap { feedRefreshErrors[$0.id] }
    }

    private var activeFeed: LibraryFeed? {
        if let selectedFeedID, let found = feeds.first(where: { $0.id == selectedFeedID }) {
            return found
        }
        return feeds.first
    }

    private var activeCatalog: RemoteLibraryCatalog? {
        activeFeed?.cachedCatalog
    }

    private var rawCatalogItems: [RemoteLibraryArticle] {
        activeCatalog?.items ?? []
    }

    private var catalogItems: [RemoteLibraryArticle] {
        guard let feed = activeFeed else { return [] }
        return rawCatalogItems.filter { article in
            !deletedStore.isDeleted(articleID: article.id, feedURL: feed.feedURL)
        }
    }

    private var deletedCountInActiveFeed: Int {
        max(rawCatalogItems.count - catalogItems.count, 0)
    }

    private var availableDigestTabs: [LibraryDigestPeriodTab] {
        let tags = Set(catalogItems.compactMap(\.categoryTag))
        let matched = LibraryDigestPeriodTab.allCases.filter { tags.contains($0.rawValue) }
        return matched.count >= 2 ? matched : []
    }

    private var activeDigestTab: LibraryDigestPeriodTab? {
        guard !availableDigestTabs.isEmpty else { return nil }
        if availableDigestTabs.contains(selectedDigestTab) {
            return selectedDigestTab
        }
        return availableDigestTabs.first
    }

    private var scopedCatalogItems: [RemoteLibraryArticle] {
        guard let tab = activeDigestTab else { return catalogItems }
        return catalogItems.filter { $0.categoryTag == tab.rawValue }
    }

    private var latestArticleIDInActiveTab: String? {
        guard activeDigestTab != nil else { return nil }
        return scopedCatalogItems.max { lhs, rhs in
            let lt = lhs.sortTimestamp(for: .addedAt)
            let rt = rhs.sortTimestamp(for: .addedAt)
            if lt != rt { return lt < rt }
            return lhs.publishedAt < rhs.publishedAt
        }?.id
    }

    private var favoritedCountInActiveFeed: Int {
        guard let feed = activeFeed else { return 0 }
        return scopedCatalogItems.filter { favoritesStore.isFavorited(articleID: $0.id, feedURL: feed.feedURL) }.count
    }

    private var baseFilteredItems: [RemoteLibraryArticle] {
        guard let feed = activeFeed else { return [] }
        return scopedCatalogItems.filter { article in
            let state = LibraryFeedService.syncState(
                for: article,
                feedURL: feed.feedURL,
                localBooks: allBooks
            )
            switch filterMode {
            case .all:
                break
            case .pending:
                if !state.needsSync { return false }
            case .downloaded:
                if state.localBook == nil { return false }
            case .favorited:
                if !favoritesStore.isFavorited(articleID: article.id, feedURL: feed.feedURL) {
                    return false
                }
            }

            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let matchTitle = article.title.lowercased().contains(q)
                let matchSub = (article.subtitle ?? "").lowercased().contains(q)
                let matchAuthor = article.author.lowercased().contains(q)
                let matchSummary = article.summary.lowercased().contains(q)
                let matchDate = article.publishedAt.lowercased().contains(q)
                return matchTitle || matchSub || matchAuthor || matchSummary || matchDate
            }
            return true
        }
    }

    private var availableMonthGroups: [LibraryArticleMonthGroup] {
        if activeDigestTab == .monthly {
            var buckets: [String: [RemoteLibraryArticle]] = [:]
            for article in baseFilteredItems {
                let year = String(article.publishedAt.prefix(4))
                let key = year.count == 4 && Int(year) != nil ? year : "unknown"
                buckets[key, default: []].append(article)
            }
            return buckets.keys.sorted { lhs, rhs in
                if lhs == "unknown" { return false }
                if rhs == "unknown" { return true }
                return lhs > rhs
            }.map { key in
                let sorted = (buckets[key] ?? []).sorted { lhs, rhs in
                    let lt = lhs.sortTimestamp(for: sortOrder)
                    let rt = rhs.sortTimestamp(for: sortOrder)
                    if lt != rt { return lt > rt }
                    return lhs.publishedAt > rhs.publishedAt
                }
                return LibraryArticleMonthGroup(
                    id: key,
                    title: key == "unknown" ? "其他时间" : "\(key)年",
                    articles: sorted
                )
            }
        }
        return LibraryFeedService.groupArticlesByYearMonth(baseFilteredItems, sortOrder: sortOrder)
    }

    private var displayedMonthGroups: [LibraryArticleMonthGroup] {
        guard let selectedMonthKey else { return availableMonthGroups }
        let matched = availableMonthGroups.filter { $0.id == selectedMonthKey }
        return matched.isEmpty ? availableMonthGroups : matched
    }

    private var filteredItems: [RemoteLibraryArticle] {
        displayedMonthGroups.flatMap(\.articles)
    }

    private var pendingSyncItems: [(RemoteLibraryArticle, Book?)] {
        guard let feed = activeFeed else { return [] }
        return scopedCatalogItems.compactMap { article in
            let state = LibraryFeedService.syncState(
                for: article,
                feedURL: feed.feedURL,
                localBooks: allBooks
            )
            switch state {
            case .notDownloaded:
                return (article, nil)
            case .updateAvailable(let book):
                return (article, book)
            case .downloaded:
                return nil
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if feeds.isEmpty {
                    emptyFeedsView
                } else {
                    feedContentView
                }
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle("文库")
            .searchable(text: $searchText, prompt: "搜索标题、作者或摘要")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        LibraryFavoritesManagementView(toastMessage: $toastMessage)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: favoritesStore.items.isEmpty ? "star" : "star.fill")
                                .foregroundStyle(favoritesStore.items.isEmpty ? WeReadColors.ink : WeReadColors.warmAmber)
                            Text(favoritesStore.items.isEmpty ? "收藏" : "收藏(\(favoritesStore.items.count))")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .accessibilityLabel("文章收藏管理")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if let feed = activeFeed {
                        Button {
                            Task { await refresh(feed: feed, showFeedback: true, forceReload: true) }
                        } label: {
                            if isActiveFeedRefreshing {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(isActiveFeedRefreshing)
                        .accessibilityLabel("刷新订阅源")
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showManageFeeds = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("管理订阅源")
                }
            }
            .sheet(isPresented: $showManageFeeds) {
                ManageFeedsSheet(
                    selectedFeedID: $selectedFeedID,
                    onFeedAdded: { newFeed in
                        selectedFeedID = newFeed.id
                        if let catalog = newFeed.cachedCatalog {
                            favoritesStore.refreshMetadata(from: catalog, feed: newFeed)
                            showToast("已添加《\(newFeed.title)》（共 \(catalog.items.count) 篇）")
                        } else {
                            showToast("已添加《\(newFeed.title)》")
                        }
                    }
                )
            }
            .fullScreenCover(item: $activeReaderSession) { session in
                ReaderContainerView(
                    book: session.book,
                    isArticleMode: true,
                    sourceFeed: session.feed
                )
            }
            .confirmationDialog(
                "从文库删除《\(pendingDeletion?.article.title ?? "")》？",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除文章", role: .destructive) {
                    if let target = pendingDeletion {
                        deleteArticleFromLibrary(target)
                    }
                    pendingDeletion = nil
                }
                Button("取消", role: .cancel) {
                    pendingDeletion = nil
                }
            } message: {
                if pendingDeletion?.localBook != nil {
                    Text("将从文库列表移除该文章，并同时清理本地离线缓存与收藏记录。之后可在右上角「管理订阅源」中恢复误删文章。")
                } else {
                    Text("将从文库列表移除该文章（刷新订阅源后不会再次出现）。之后可在右上角「管理订阅源」中恢复误删文章。")
                }
            }
            .task {
                guard !hasPerformedInitialLoad else { return }
                hasPerformedInitialLoad = true
                if let seeded = LibraryFeedService.ensureDefaultFeedIfNeeded(modelContext: modelContext) {
                    selectedFeedID = seeded.id
                }
                if let feed = activeFeed {
                    lastAutoRefreshAttemptAt[feed.id] = Date()
                    selectedFeedID = feed.id
                    await refresh(feed: feed, showFeedback: false, forceReload: false)
                }
            }
            .onChange(of: selectedFeedID) { oldValue, newValue in
                guard oldValue != newValue else { return }
                selectedMonthKey = nil
                collapsedMonths.removeAll()
                selectedDigestTab = .daily
                if hasPerformedInitialLoad, let feed = activeFeed {
                    Task { await refreshIfNeeded(feed: feed) }
                }
            }
            .onChange(of: selectedDigestTab) { _, _ in
                selectedMonthKey = nil
                applyDefaultCollapsedGroupsForActiveTab()
            }
            .onChange(of: isActiveTab) { oldValue, newValue in
                guard !oldValue && newValue, let feed = activeFeed else { return }
                Task { await refreshIfNeeded(feed: feed) }
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active, isActiveTab, let feed = activeFeed else { return }
                Task { await refreshIfNeeded(feed: feed) }
            }
        }
    }

    // MARK: - Subviews

    private var emptyFeedsView: some View {
        ContentUnavailableView {
            Label("还没有文库订阅源", systemImage: "magazine")
        } description: {
            Text("添加一个支持 catalog.json 协议的静态文库地址，即可在文库中自动发现、离线同步并收藏好文章。")
        } actions: {
            Button("添加或恢复默认订阅源") {
                showManageFeeds = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var feedContentView: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if feeds.count > 1 {
                    feedPickerStrip
                }

                if let feed = activeFeed {
                    feedHeaderCard(feed)
                }

                if !availableDigestTabs.isEmpty {
                    digestPeriodSegmentedControl
                }

                if let activeRefreshError {
                    errorBanner(activeRefreshError)
                }

                filterBar

                if catalogItems.isEmpty {
                    if isActiveFeedRefreshing {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在拉取最新文库目录…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 64)
                    } else if deletedCountInActiveFeed > 0 {
                        ContentUnavailableView {
                            Label("当前文库文章已全部删除", systemImage: "trash")
                        } description: {
                            Text("已隐藏 \(deletedCountInActiveFeed) 篇文章，如需找回可在订阅源管理中恢复。")
                        } actions: {
                            Button("管理已删除文章") {
                                showManageFeeds = true
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 36)
                    } else {
                        ContentUnavailableView(
                            "暂无文章目录",
                            systemImage: "tray",
                            description: Text("下拉刷新或点击右上角刷新按钮同步远端清单。")
                        )
                        .padding(.top, 36)
                    }
                } else if displayedMonthGroups.isEmpty {
                    if filterMode == .favorited && searchText.isEmpty {
                        ContentUnavailableView(
                            "当前文库还没有收藏文章",
                            systemImage: "star",
                            description: Text("点击文章卡片的星标，即可收藏喜欢的文章。")
                        )
                        .padding(.top, 36)
                    } else {
                        ContentUnavailableView(
                            "没有匹配的文章",
                            systemImage: "magnifyingglass",
                            description: Text("尝试切换筛选条件或更换搜索关键词。")
                        )
                        .padding(.top, 36)
                    }
                } else if let feed = activeFeed {
                    ForEach(displayedMonthGroups) { group in
                        monthSectionHeader(group)
                        if !collapsedMonths.contains(group.id) {
                            let digestTab = activeDigestTab
                            let latestID = latestArticleIDInActiveTab
                            if isRegularWidth {
                                LazyVGrid(
                                    columns: WeReadAdaptiveLayout.cardGridColumns(minWidth: 340, spacing: 12),
                                    spacing: 12
                                ) {
                                    ForEach(group.articles) { article in
                                        if let digestTab {
                                            digestIssueCard(
                                                article,
                                                feed: feed,
                                                period: digestTab,
                                                isLatestInTab: article.id == latestID
                                            )
                                        } else {
                                            articleCard(article, feed: feed)
                                        }
                                    }
                                }
                            } else {
                                ForEach(group.articles) { article in
                                    if let digestTab {
                                        digestIssueCard(
                                            article,
                                            feed: feed,
                                            period: digestTab,
                                            isLatestInTab: article.id == latestID
                                        )
                                    } else {
                                        articleCard(article, feed: feed)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, WeReadAdaptiveLayout.horizontalPadding(isRegular: isRegularWidth))
            .padding(.top, 8)
            .padding(.bottom, 28)
            .weReadReadableWidth(maxWidth: 1120)
        }
        .refreshable {
            if let feed = activeFeed {
                await refresh(feed: feed, showFeedback: true, forceReload: true)
            }
        }
    }

    private var feedPickerStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(feeds) { feed in
                    let isSelected = feed.id == activeFeed?.id
                    WeReadFilterChip(title: feed.title, isSelected: isSelected) {
                        selectedFeedID = feed.id
                    }
                }
            }
        }
    }

    private func feedHeaderCard(_ feed: LibraryFeed) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(feed.title)
                            .font(.headline)
                            .lineLimit(2)

                        Text("\(scopedCatalogItems.count) \(activeDigestTab != nil ? "期" : "篇")")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(WeReadColors.mutedText)

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 5) {
                        Text(feedSyncTimeText(feed.lastSyncedAt))
                            .layoutPriority(1)
                        if !feed.subtitle.isEmpty {
                            Text("·")
                            Text(feed.subtitle).lineLimit(1)
                        } else if let host = feed.catalogBaseURL?.host {
                            Text("·")
                            Text(host).lineLimit(1)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.mutedText)
                }

                if let progress = batchSyncProgress {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("\(progress.current)/\(progress.total)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(WeReadColors.accent)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(WeReadColors.accent.opacity(0.11), in: Capsule())
                } else if !pendingSyncItems.isEmpty {
                    Button {
                        Task { await syncAllPending() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 11))
                            Text("同步 \(pendingSyncItems.count) 篇")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WeReadColors.accentActive, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(WeReadColors.warmAmber)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("切换镜像") {
                showManageFeeds = true
            }
            .font(.caption.weight(.semibold))
        }
        .padding(12)
        .background(WeReadColors.warmAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LibraryFilterMode.allCases) { mode in
                        let isSelected = filterMode == mode
                        let title: String = {
                            if mode == .favorited && favoritedCountInActiveFeed > 0 {
                                return "已收藏 \(favoritedCountInActiveFeed)"
                            }
                            return mode.rawValue
                        }()
                        WeReadFilterChip(
                            title: title,
                            systemImage: mode == .favorited ? (isSelected ? "star.fill" : "star") : nil,
                            tint: mode == .favorited ? WeReadColors.warmOrange : WeReadColors.accent,
                            isSelected: isSelected
                        ) {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                filterMode = mode
                            }
                        }
                    }
                }
            }

            sortCompactMenu

            if availableMonthGroups.count > 1 {
                monthCompactMenu
            }
        }
    }

    private var sortCompactMenu: some View {
        let isCustom = sortOrder != .addedAt
        return Menu {
            ForEach(LibraryArticleSortOrder.allCases) { order in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        sortOrderRaw = order.rawValue
                        selectedMonthKey = nil
                    }
                } label: {
                    if sortOrder == order {
                        Label(order.rawValue, systemImage: "checkmark")
                    } else {
                        Text(order.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(sortOrder.rawValue)
                    .font(.caption.weight(isCustom ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(isCustom ? WeReadColors.accent : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                isCustom ? WeReadColors.accent.opacity(0.13) : WeReadColors.cardBackground,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(WeReadColors.hairline.opacity(isCustom ? 0 : 0.8), lineWidth: 0.5)
            )
        }
        .fixedSize()
        .accessibilityLabel("切换文章排序方式")
    }

    /// 月份筛选收敛为右侧紧凑菜单，避免另起一排胶囊堆叠顶部层级
    private var monthCompactMenu: some View {
        let selectedTitle: String = {
            guard let key = selectedMonthKey,
                  let group = availableMonthGroups.first(where: { $0.id == key }) else {
                return "全部月份"
            }
            return group.title
        }()
        let isFiltering = selectedMonthKey != nil

        return Menu {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { selectedMonthKey = nil }
            } label: {
                if !isFiltering {
                    Label("全部月份", systemImage: "checkmark")
                } else {
                    Text("全部月份")
                }
            }

            ForEach(availableMonthGroups) { group in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selectedMonthKey = group.id
                        collapsedMonths.remove(group.id)
                    }
                } label: {
                    if selectedMonthKey == group.id {
                        Label("\(group.title) (\(group.articles.count))", systemImage: "checkmark")
                    } else {
                        Text("\(group.title) (\(group.articles.count))")
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "calendar")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(selectedTitle)
                    .font(.caption.weight(isFiltering ? .semibold : .regular))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(isFiltering ? WeReadColors.accent : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                isFiltering ? WeReadColors.accent.opacity(0.13) : WeReadColors.cardBackground,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isFiltering ? WeReadColors.accent.opacity(0.32) : WeReadColors.cardBorder(for: colorScheme),
                        lineWidth: 0.75
                    )
            )
            .fixedSize()
        }
    }

    private func monthSectionHeader(_ group: LibraryArticleMonthGroup) -> some View {
        let isCollapsed = collapsedMonths.contains(group.id)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if isCollapsed {
                    collapsedMonths.remove(group.id)
                } else {
                    collapsedMonths.insert(group.id)
                }
            }
        } label: {
            HStack(spacing: 7) {
                Text(group.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text("\(group.articles.count)")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.tertiary)

                Spacer()

                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 8)
            .padding(.bottom, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var digestPeriodSegmentedControl: some View {
        let current = activeDigestTab ?? availableDigestTabs.first
        return HStack(spacing: 4) {
            ForEach(availableDigestTabs) { tab in
                let isSelected = tab == current
                let count = catalogItems.filter { $0.categoryTag == tab.rawValue }.count
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        selectedDigestTab = tab
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        Text("\(count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(isSelected ? WeReadColors.accent.opacity(0.85) : WeReadColors.mutedText.opacity(0.75))
                    }
                    .foregroundStyle(isSelected ? WeReadColors.accent : WeReadColors.mutedText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(WeReadColors.cardBackground)
                                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 4, x: 0, y: 1.5)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(WeReadColors.secondaryCardBackground, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(WeReadColors.hairline, lineWidth: 0.6)
        )
    }

    private func applyDefaultCollapsedGroupsForActiveTab() {
        guard activeDigestTab != nil else {
            collapsedMonths.removeAll()
            return
        }
        let groups = availableMonthGroups
        if groups.count > 2 {
            collapsedMonths = Set(groups.dropFirst(2).map(\.id))
        } else {
            collapsedMonths.removeAll()
        }
    }

    private func digestIssueCard(
        _ article: RemoteLibraryArticle,
        feed: LibraryFeed,
        period: LibraryDigestPeriodTab,
        isLatestInTab: Bool
    ) -> some View {
        let state = LibraryFeedService.syncState(
            for: article,
            feedURL: feed.feedURL,
            localBooks: allBooks
        )
        let isDownloading = downloadingArticleIDs.contains(article.id)
        let isFavorited = favoritesStore.isFavorited(articleID: article.id, feedURL: feed.feedURL)
        let badge = LibraryDigestBadge.make(for: article, period: period)
        let headline: String = {
            if period == .daily, let sub = article.subtitle, !sub.isEmpty {
                return sub
            }
            if !article.summary.isEmpty {
                return article.summary
            }
            return article.title
        }()
        let secondaryLine: String? = {
            if period == .daily {
                let s = article.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != article.subtitle { return s }
                return nil
            }
            if let range = article.subtitle, !range.isEmpty {
                return range
            }
            return nil
        }()

        return HStack(alignment: .top, spacing: 12) {
            // Issue number badge (mirrors aihot.news daily/weekly/monthly archive aesthetic in warm editorial palette)
            VStack(spacing: 2) {
                Text(badge.primary)
                    .font(.system(size: period == .monthly ? 15.5 : 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isLatestInTab ? WeReadColors.accent : WeReadColors.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(badge.secondary)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(isLatestInTab ? WeReadColors.accent.opacity(0.85) : WeReadColors.mutedText)
                    .lineLimit(1)
            }
            .frame(width: 58, height: 58)
            .background(
                isLatestInTab ? WeReadColors.accent.opacity(0.11) : WeReadColors.surfaceSoft,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isLatestInTab ? WeReadColors.accent.opacity(0.28) : WeReadColors.hairline,
                        lineWidth: 0.7
                    )
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(headline)
                    .font(.system(size: 15.2, weight: .semibold))
                    .foregroundStyle(WeReadColors.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let secondaryLine {
                    Text(secondaryLine)
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedText)
                        .lineSpacing(2)
                        .lineLimit(period == .daily ? 2 : 1)
                }

                HStack(spacing: 8) {
                    if let book = state.localBook {
                        Label(book.progressPercentageText, systemImage: "checkmark.circle.fill")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(book.progress >= 0.999 ? WeReadColors.freshGreen : WeReadColors.mutedText)
                    } else {
                        Text(article.formattedFileSize)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    if case .updateAvailable = state {
                        Text("有更新")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(WeReadColors.warmOrange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(WeReadColors.warmOrange.opacity(0.14), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    articleActionControls(
                        article: article,
                        feed: feed,
                        state: state,
                        isDownloading: isDownloading,
                        isFavorited: isFavorited
                    )
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .weReadCard(cornerRadius: 16, padding: 13)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isDownloading else { return }
            if let book = state.localBook {
                activeReaderSession = ArticleReaderSession(book: book, feed: feed)
            } else {
                Task { await download(article, from: feed, existingBook: nil, openAfter: true) }
            }
        }
        .contextMenu {
            articleContextMenuItems(article: article, feed: feed, state: state, isFavorited: isFavorited)
        }
    }

    @ViewBuilder
    private func articleActionControls(
        article: RemoteLibraryArticle,
        feed: LibraryFeed,
        state: LibraryArticleSyncState,
        isDownloading: Bool,
        isFavorited: Bool
    ) -> some View {
        Button {
            let nowFav = favoritesStore.toggle(article: article, feed: feed)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showToast(nowFav ? "已收藏文章" : "已取消收藏")
        } label: {
            Image(systemName: isFavorited ? "star.fill" : "star")
                .font(.system(size: 13.5))
                .foregroundStyle(isFavorited ? WeReadColors.warmOrange : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    isFavorited ? WeReadColors.warmOrange.opacity(0.12) : WeReadColors.secondaryCardBackground,
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorited ? "取消收藏" : "收藏文章")

        if isDownloading {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("下载中")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        } else {
            switch state {
            case .notDownloaded:
                Button {
                    Task { await download(article, from: feed, existingBook: nil, openAfter: false) }
                } label: {
                    Label("获取", systemImage: "arrow.down.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(WeReadColors.accent, in: Capsule())
                }
                .buttonStyle(.plain)

            case .downloaded(let book):
                Button {
                    activeReaderSession = ArticleReaderSession(book: book, feed: feed)
                } label: {
                    Label("阅读", systemImage: "book.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WeReadColors.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)

            case .updateAvailable(let book):
                Button("阅读") {
                    activeReaderSession = ArticleReaderSession(book: book, feed: feed)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(WeReadColors.accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                .buttonStyle(.plain)

                Button {
                    Task { await download(article, from: feed, existingBook: book, openAfter: false) }
                } label: {
                    Label("更新", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(WeReadColors.warmOrange, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func articleContextMenuItems(
        article: RemoteLibraryArticle,
        feed: LibraryFeed,
        state: LibraryArticleSyncState,
        isFavorited: Bool
    ) -> some View {
        Button {
            let nowFav = favoritesStore.toggle(article: article, feed: feed)
            showToast(nowFav ? "已收藏文章" : "已取消收藏")
        } label: {
            Label(isFavorited ? "取消收藏" : "收藏文章", systemImage: isFavorited ? "star.slash" : "star")
        }

        if let book = state.localBook {
            Button {
                activeReaderSession = ArticleReaderSession(book: book, feed: feed)
            } label: {
                Label("打开阅读", systemImage: "book")
            }

            Button {
                Task { await download(article, from: feed, existingBook: book, openAfter: false) }
            } label: {
                Label("重新下载最新文章", systemImage: "arrow.clockwise")
            }

            Button(role: .destructive) {
                BookImportService.deleteBook(book, modelContext: modelContext)
                LibrarySyncedVersionsStore.shared.remove(articleID: article.id, feedURL: feed.feedURL)
                showToast("已删除本地离线缓存")
            } label: {
                Label("删除本地离线缓存", systemImage: "trash")
            }
        } else {
            Button {
                Task { await download(article, from: feed, existingBook: nil, openAfter: true) }
            } label: {
                Label("下载并立即阅读", systemImage: "arrow.down.doc")
            }
        }

        if let base = feed.catalogBaseURL, let webURL = article.resolvedWebURL(relativeTo: base) {
            Button {
                openURL(webURL)
            } label: {
                Label("在浏览器打开网页版", systemImage: "safari")
            }
        }

        if let sourceStr = article.sourceUrl, let sourceURL = URL(string: sourceStr) {
            let host = sourceURL.host?.lowercased() ?? ""
            let isXPost = host.contains("x.com") || host.contains("twitter.com")
            Button {
                openURL(sourceURL)
            } label: {
                Label(isXPost ? "查看 X 原帖" : "查看原文", systemImage: "link")
            }
        }

        Divider()

        Button(role: .destructive) {
            pendingDeletion = PendingArticleDeletion(
                article: article,
                feed: feed,
                localBook: state.localBook
            )
        } label: {
            Label("从文库删除文章", systemImage: "trash.fill")
        }
    }

    private func articleCard(_ article: RemoteLibraryArticle, feed: LibraryFeed) -> some View {
        let state = LibraryFeedService.syncState(
            for: article,
            feedURL: feed.feedURL,
            localBooks: allBooks
        )
        let isDownloading = downloadingArticleIDs.contains(article.id)
        let isFavorited = favoritesStore.isFavorited(articleID: article.id, feedURL: feed.feedURL)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text(article.publishedAt)
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(.secondary)

                        if let mins = article.estimatedMinutes {
                            Text("·")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.mutedText)
                            Text("\(mins) 分钟阅读")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.mutedText)
                        }

                        if case .updateAvailable = state {
                            Text("有更新")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(WeReadColors.warmOrange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(WeReadColors.warmOrange.opacity(0.14), in: Capsule())
                        }
                    }

                    Text(article.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(WeReadColors.ink)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(article.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !article.summary.isEmpty {
                        Text(article.summary)
                            .font(.caption)
                            .foregroundStyle(WeReadColors.mutedText)
                            .lineSpacing(2.5)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 1)
                    } else if let subtitle = article.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                LibraryArticleCoverThumbnail(
                    title: article.title,
                    remoteCoverURL: feed.catalogBaseURL.flatMap { article.resolvedCoverURL(relativeTo: $0) },
                    localCoverURL: state.localBook?.coverURL
                )
            }

            HStack(spacing: 10) {
                if let book = state.localBook {
                    Label(book.progressPercentageText, systemImage: "checkmark.circle.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(book.progress >= 0.999 ? WeReadColors.freshGreen : .secondary)
                } else {
                    Text(article.formattedFileSize)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(WeReadColors.mutedText)
                }

                Spacer()

                Button {
                    let nowFav = favoritesStore.toggle(article: article, feed: feed)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showToast(nowFav ? "已收藏文章" : "已取消收藏")
                } label: {
                    Image(systemName: isFavorited ? "star.fill" : "star")
                        .font(.system(size: 14))
                        .foregroundStyle(isFavorited ? WeReadColors.warmOrange : .secondary)
                        .frame(width: 34, height: 34)
                        .background(
                            isFavorited ? WeReadColors.warmOrange.opacity(0.12) : WeReadColors.secondaryCardBackground,
                            in: Circle()
                        )
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavorited ? "取消收藏" : "收藏文章")

                if isDownloading {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("下载中")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                } else {
                    switch state {
                    case .notDownloaded:
                        Button {
                            Task { await download(article, from: feed, existingBook: nil, openAfter: false) }
                        } label: {
                            Label("获取", systemImage: "arrow.down.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(WeReadColors.accentActive, in: Capsule())
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                    case .downloaded(let book):
                        Button {
                            activeReaderSession = ArticleReaderSession(book: book, feed: feed)
                        } label: {
                            Label("阅读", systemImage: "book.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(WeReadColors.accent)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                    case .updateAvailable(let book):
                        Button("阅读") {
                            activeReaderSession = ArticleReaderSession(book: book, feed: feed)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WeReadColors.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)

                        Button {
                            Task { await download(article, from: feed, existingBook: book, openAfter: false) }
                        } label: {
                            Label("更新", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(WeReadColors.warmOrange, in: Capsule())
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isDownloading else { return }
            if let book = state.localBook {
                activeReaderSession = ArticleReaderSession(book: book, feed: feed)
            } else {
                Task { await download(article, from: feed, existingBook: nil, openAfter: true) }
            }
        }
        .contextMenu {
            Button {
                let nowFav = favoritesStore.toggle(article: article, feed: feed)
                showToast(nowFav ? "已收藏文章" : "已取消收藏")
            } label: {
                Label(isFavorited ? "取消收藏" : "收藏文章", systemImage: isFavorited ? "star.slash" : "star")
            }

            if let book = state.localBook {
                Button {
                    activeReaderSession = ArticleReaderSession(book: book, feed: feed)
                } label: {
                    Label("打开阅读", systemImage: "book")
                }

                Button {
                    Task { await download(article, from: feed, existingBook: book, openAfter: false) }
                } label: {
                    Label("重新下载最新文章", systemImage: "arrow.clockwise")
                }

                Button(role: .destructive) {
                    BookImportService.deleteBook(book, modelContext: modelContext)
                    LibrarySyncedVersionsStore.shared.remove(articleID: article.id, feedURL: feed.feedURL)
                    showToast("已删除本地离线缓存")
                } label: {
                    Label("删除本地离线缓存", systemImage: "trash")
                }
            } else {
                Button {
                    Task { await download(article, from: feed, existingBook: nil, openAfter: true) }
                } label: {
                    Label("下载并立即阅读", systemImage: "arrow.down.doc")
                }
            }

            if let base = feed.catalogBaseURL, let webURL = article.resolvedWebURL(relativeTo: base) {
                Button {
                    openURL(webURL)
                } label: {
                    Label("在浏览器打开网页版", systemImage: "safari")
                }
            }

            if let sourceStr = article.sourceUrl, let sourceURL = URL(string: sourceStr) {
                let host = sourceURL.host?.lowercased() ?? ""
                let isXPost = host.contains("x.com") || host.contains("twitter.com")
                Button {
                    openURL(sourceURL)
                } label: {
                    Label(isXPost ? "查看 X 原帖" : "查看原文", systemImage: "link")
                }
            }

            Divider()

            Button(role: .destructive) {
                pendingDeletion = PendingArticleDeletion(
                    article: article,
                    feed: feed,
                    localBook: state.localBook
                )
            } label: {
                Label("从文库删除文章", systemImage: "trash.fill")
            }
        }
    }

    private func deleteArticleFromLibrary(_ target: PendingArticleDeletion) {
        if let book = target.localBook {
            BookImportService.deleteBook(book, modelContext: modelContext)
        }
        favoritesStore.remove(articleID: target.article.id, feedURL: target.feed.feedURL)
        LibrarySyncedVersionsStore.shared.remove(articleID: target.article.id, feedURL: target.feed.feedURL)
        deletedStore.markDeleted(article: target.article, feed: target.feed)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showToast("已删除《\(target.article.title)》，可在订阅源管理中恢复")
    }

    // MARK: - Actions

    @MainActor
    private func refreshIfNeeded(feed: LibraryFeed) async {
        guard !refreshingFeedIDs.contains(feed.id) else { return }
        let now = Date()
        guard LibraryFeedService.shouldAutoRefresh(
            cachedCatalogData: feed.cachedCatalogData,
            lastSyncedAt: feed.lastSyncedAt,
            lastAttemptAt: lastAutoRefreshAttemptAt[feed.id],
            now: now
        ) else { return }
        lastAutoRefreshAttemptAt[feed.id] = now
        await refresh(feed: feed, showFeedback: false, forceReload: false)
    }

    @MainActor
    private func refresh(feed: LibraryFeed, showFeedback: Bool, forceReload: Bool = false) async {
        guard !refreshingFeedIDs.contains(feed.id) else { return }
        refreshingFeedIDs.insert(feed.id)
        feedRefreshErrors[feed.id] = nil
        defer { refreshingFeedIDs.remove(feed.id) }

        do {
            let catalog = try await LibraryFeedService.refreshFeed(
                feed,
                modelContext: modelContext,
                forceReload: forceReload
            )
            feedRefreshErrors[feed.id] = nil
            favoritesStore.refreshMetadata(from: catalog, feed: feed)
            if showFeedback {
                let visibleItems = catalog.items.filter { article in
                    !deletedStore.isDeleted(articleID: article.id, feedURL: feed.feedURL)
                }
                let pending = visibleItems.filter { article in
                    LibraryFeedService.syncState(for: article, feedURL: feed.feedURL, localBooks: allBooks).needsSync
                }.count
                if pending > 0 {
                    showToast("已刷新：发现 \(pending) 篇可同步文章")
                } else {
                    showToast("文库已是最新（共 \(visibleItems.count) 篇）")
                }
            }
        } catch {
            if showFeedback || feed.cachedCatalogData == nil {
                feedRefreshErrors[feed.id] = error.localizedDescription
            }
            if showFeedback {
                showToast("刷新失败，已显示本地缓存")
            }
        }
    }

    @MainActor
    private func download(
        _ article: RemoteLibraryArticle,
        from feed: LibraryFeed,
        existingBook: Book?,
        openAfter: Bool
    ) async {
        guard !downloadingArticleIDs.contains(article.id) else { return }
        downloadingArticleIDs.insert(article.id)
        defer { downloadingArticleIDs.remove(article.id) }

        do {
            let book = try await LibraryFeedService.downloadAndSyncArticle(
                article,
                from: feed,
                existingBook: existingBook,
                modelContext: modelContext
            )
            if openAfter {
                activeReaderSession = ArticleReaderSession(book: book, feed: feed)
            } else {
                showToast(existingBook == nil ? "已缓存《\(book.title)》" : "已更新《\(book.title)》")
            }
        } catch {
            showToast("下载失败：\(error.localizedDescription)")
        }
    }

    @MainActor
    private func syncAllPending() async {
        guard let feed = activeFeed, batchSyncProgress == nil else { return }
        let queue = pendingSyncItems
        guard !queue.isEmpty else { return }

        var successCount = 0
        var failCount = 0

        for (index, item) in queue.enumerated() {
            batchSyncProgress = (index + 1, queue.count)
            downloadingArticleIDs.insert(item.0.id)
            do {
                _ = try await LibraryFeedService.downloadAndSyncArticle(
                    item.0,
                    from: feed,
                    existingBook: item.1,
                    modelContext: modelContext
                )
                successCount += 1
            } catch {
                failCount += 1
            }
            downloadingArticleIDs.remove(item.0.id)
        }

        batchSyncProgress = nil
        if failCount == 0 {
            showToast("同步完成：已更新 \(successCount) 篇文章")
        } else {
            showToast("已同步 \(successCount) 篇，\(failCount) 篇失败")
        }
    }

    private func feedSyncTimeText(_ date: Date?) -> String {
        guard let date else { return "尚未同步" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return "更新于 \(formatter.localizedString(for: date, relativeTo: Date()))"
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

// MARK: - Library Favorites Management View (Lives inside 文库 Tab)

struct LibraryFavoritesManagementView: View {
    @Binding var toastMessage: String?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    @Query(sort: \LibraryFeed.createdAt, order: .forward) private var feeds: [LibraryFeed]
    @Query(sort: \Book.addedAt, order: .reverse) private var allBooks: [Book]

    private let favoritesStore = LibraryFavoritesStore.shared

    @State private var searchText = ""
    @State private var sortByPublishDate = false
    @State private var isManaging = false
    @State private var selectedIDs: Set<String> = []
    @State private var showClearAllConfirm = false
    @State private var downloadingIDs: Set<String> = []
    @State private var activeReaderSession: ArticleReaderSession?

    private var filteredFavorites: [LibraryFavoriteRecord] {
        let base: [LibraryFavoriteRecord]
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = favoritesStore.items
        } else {
            let q = searchText.lowercased()
            base = favoritesStore.items.filter { item in
                item.title.lowercased().contains(q)
                    || (item.subtitle ?? "").lowercased().contains(q)
                    || item.author.lowercased().contains(q)
                    || item.summary.lowercased().contains(q)
                    || item.feedTitle.lowercased().contains(q)
            }
        }
        if sortByPublishDate {
            return base.sorted { $0.publishedAt > $1.publishedAt }
        }
        return base.sorted { $0.favoritedAt > $1.favoritedAt }
    }

    private var markdownExportText: String {
        var lines: [String] = ["# 轻阅 EasyLib 文库收藏", ""]
        for item in filteredFavorites {
            lines.append("- **\(item.title)** · \(item.author)")
            if !item.summary.isEmpty {
                lines.append("  > \(item.summary)")
            }
            if let source = item.sourceUrl, !source.isEmpty {
                lines.append("  - 原文：\(source)")
            }
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Group {
            if favoritesStore.items.isEmpty {
                ContentUnavailableView(
                    "暂无收藏文章",
                    systemImage: "star",
                    description: Text("在文库列表或文章阅读页点击星标，即可把喜欢的文章收进这里集中管理。")
                )
            } else if filteredFavorites.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                VStack(spacing: 0) {
                    List {
                        ForEach(filteredFavorites) { record in
                            favoriteRow(record)
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .swipeActions(edge: .trailing) {
                                    if !isManaging {
                                        Button(role: .destructive) {
                                            favoritesStore.remove(ids: [record.id])
                                            showToast("已取消收藏")
                                        } label: {
                                            Label("取消收藏", systemImage: "star.slash")
                                        }
                                    }
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)

                    if isManaging {
                        Divider()
                        HStack(spacing: 12) {
                            let allSelected = !filteredFavorites.isEmpty && selectedIDs.count == filteredFavorites.count
                            Button(allSelected ? "取消全选" : "全选") {
                                if allSelected {
                                    selectedIDs.removeAll()
                                } else {
                                    selectedIDs = Set(filteredFavorites.map(\.id))
                                }
                            }
                            .font(.subheadline)

                            Spacer()

                            Button("清空全部", role: .destructive) {
                                showClearAllConfirm = true
                            }
                            .font(.subheadline)

                            Button(role: .destructive) {
                                let count = selectedIDs.count
                                favoritesStore.remove(ids: selectedIDs)
                                selectedIDs.removeAll()
                                if favoritesStore.items.isEmpty {
                                    isManaging = false
                                }
                                showToast("已取消收藏 \(count) 篇文章")
                            } label: {
                                Text("取消收藏 (\(selectedIDs.count))")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .disabled(selectedIDs.isEmpty)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(.bar)
                    }
                }
            }
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("收藏管理 (\(favoritesStore.items.count))")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索标题、作者、摘要或来源")
        .toolbar {
            if !favoritesStore.items.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortByPublishDate.toggle()
                        }
                    } label: {
                        Image(systemName: sortByPublishDate ? "calendar" : "clock")
                    }
                    .accessibilityLabel(sortByPublishDate ? "按收藏时间排序" : "按发布日期排序")

                    if !isManaging && !filteredFavorites.isEmpty {
                        ShareLink(item: markdownExportText, subject: Text("轻阅文库收藏")) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }

                    Button(isManaging ? "完成" : "管理") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isManaging.toggle()
                            if !isManaging {
                                selectedIDs.removeAll()
                            }
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: $activeReaderSession) { session in
            ReaderContainerView(
                book: session.book,
                isArticleMode: true,
                sourceFeed: session.feed
            )
        }
        .confirmationDialog(
            "清空全部 \(favoritesStore.items.count) 篇收藏文章？",
            isPresented: $showClearAllConfirm,
            titleVisibility: .visible
        ) {
            Button("清空全部收藏", role: .destructive) {
                favoritesStore.removeAll()
                selectedIDs.removeAll()
                isManaging = false
                showToast("已清空全部收藏")
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func matchingFeed(for record: LibraryFavoriteRecord) -> LibraryFeed? {
        feeds.first(where: { $0.feedURL == record.feedURL }) ?? feeds.first
    }

    private func matchingLocalBook(for record: LibraryFavoriteRecord) -> Book? {
        let state = LibraryFeedService.syncState(
            for: record.asRemoteArticle,
            feedURL: record.feedURL,
            localBooks: allBooks
        )
        return state.localBook
    }

    private func favoriteRow(_ record: LibraryFavoriteRecord) -> some View {
        let localBook = matchingLocalBook(for: record)
        let feed = matchingFeed(for: record)
        let isSelected = selectedIDs.contains(record.id)
        let isDownloading = downloadingIDs.contains(record.id)
        let remoteCover = URL(string: record.feedURL).flatMap { record.asRemoteArticle.resolvedCoverURL(relativeTo: $0) }

        return HStack(alignment: .top, spacing: 12) {
            if isManaging {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? WeReadColors.accent : .secondary)
                    .padding(.top, 36)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    LibraryArticleCoverThumbnail(
                        title: record.title,
                        remoteCoverURL: remoteCover,
                        localCoverURL: localBook?.coverURL
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            if !record.publishedAt.isEmpty {
                                Text(record.publishedAt)
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(WeReadColors.surfaceSoft, in: Capsule())
                            }
                            if !record.feedTitle.isEmpty {
                                Text(record.feedTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if !isManaging {
                                Button {
                                    favoritesStore.remove(ids: [record.id])
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    showToast("已取消收藏")
                                } label: {
                                    Image(systemName: "star.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(WeReadColors.warmAmber)
                                        .frame(width: 28, height: 28)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("取消收藏")
                            }
                        }

                        Text(record.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)

                        Text(record.author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text("收藏于 \(record.favoritedAt.formatted(.dateTime.year().month().day()))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                if !record.summary.isEmpty {
                    Text(record.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if !isManaging {
                    HStack {
                        if let localBook {
                            Label(localBook.progressPercentageText, systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(localBook.progress >= 0.999 ? WeReadColors.freshGreen : .secondary)
                        } else {
                            Text("点击在线下载并阅读")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        if isDownloading {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("下载中")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Button {
                                openOrDownloadFavorite(record, localBook: localBook, feed: feed)
                            } label: {
                                Label(localBook != nil ? "阅读" : "获取并阅读", systemImage: localBook != nil ? "book.fill" : "arrow.down.circle")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .weReadCard(cornerRadius: 16, padding: 14)
        .contentShape(Rectangle())
        .onTapGesture {
            if isManaging {
                if isSelected {
                    selectedIDs.remove(record.id)
                } else {
                    selectedIDs.insert(record.id)
                }
            } else if !isDownloading {
                openOrDownloadFavorite(record, localBook: localBook, feed: feed)
            }
        }
        .contextMenu {
            Button {
                openOrDownloadFavorite(record, localBook: localBook, feed: feed)
            } label: {
                Label(localBook != nil ? "打开阅读" : "下载并阅读", systemImage: "book")
            }

            if let base = URL(string: record.feedURL), let webURL = record.asRemoteArticle.resolvedWebURL(relativeTo: base) {
                Button {
                    openURL(webURL)
                } label: {
                    Label("在浏览器打开网页版", systemImage: "safari")
                }
            }

            if let sourceStr = record.sourceUrl, let sourceURL = URL(string: sourceStr) {
                Button {
                    openURL(sourceURL)
                } label: {
                    Label("查看 X 原帖", systemImage: "link")
                }
            }

            Button(role: .destructive) {
                favoritesStore.remove(ids: [record.id])
                showToast("已取消收藏")
            } label: {
                Label("取消收藏", systemImage: "star.slash")
            }
        }
    }

    private func openOrDownloadFavorite(_ record: LibraryFavoriteRecord, localBook: Book?, feed: LibraryFeed?) {
        if let localBook {
            activeReaderSession = ArticleReaderSession(book: localBook, feed: feed)
            return
        }
        guard !downloadingIDs.contains(record.id) else { return }
        let targetFeed = feed ?? LibraryFeed(title: record.feedTitle, feedURL: record.feedURL)
        downloadingIDs.insert(record.id)
        Task {
            defer { downloadingIDs.remove(record.id) }
            do {
                let book = try await LibraryFeedService.downloadAndSyncArticle(
                    record.asRemoteArticle,
                    from: targetFeed,
                    existingBook: nil,
                    modelContext: modelContext
                )
                activeReaderSession = ArticleReaderSession(book: book, feed: feed)
            } catch {
                showToast("下载失败：\(error.localizedDescription)")
            }
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

// MARK: - Shared Article Cover Thumbnail

private struct LibraryArticleCoverThumbnail: View {
    let title: String
    let remoteCoverURL: URL?
    let localCoverURL: URL?

    private let size = CGSize(width: 68, height: 90)

    var body: some View {
        Group {
            if let coverURL = localCoverURL,
               let uiImage = CoverImageCache.shared.image(for: coverURL) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let remoteCoverURL {
                AsyncImage(url: remoteCoverURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        fallbackCover
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                fallbackCover
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private var fallbackCover: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [
                    Color(red: 0.49, green: 0.31, blue: 0.25),
                    Color(red: 0.32, green: 0.19, blue: 0.15)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .serif))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(3)
                .padding(7)
        }
    }
}
