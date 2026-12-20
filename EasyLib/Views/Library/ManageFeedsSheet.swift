import SwiftData
import SwiftUI
import UIKit

struct ManageFeedsSheet: View {
    @Binding var selectedFeedID: UUID?
    let onFeedAdded: (LibraryFeed) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \LibraryFeed.createdAt, order: .forward) private var feeds: [LibraryFeed]
    @Query(sort: \Book.addedAt, order: .reverse) private var allBooks: [Book]

    private let deletedStore = LibraryDeletedArticlesStore.shared

    @State private var inputURL = ""
    @State private var isAdding = false
    @State private var errorMessage: String?
    @State private var pendingDeleteOffsets: IndexSet?
    @State private var showDeleteConfirmation = false
    @State private var deleteConfirmationMessage = ""
    @State private var showRestoreAllConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        ScrollableTextField(
                            text: $inputURL,
                            placeholder: "粘贴 catalog.json、AIHOT 或 RSS/Atom 地址",
                            keyboardType: .URL
                        )
                        .frame(height: 22)
                        .fixedSize(horizontal: false, vertical: true)

                        if inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("粘贴") {
                                if let pasted = UIPasteboard.general.string {
                                    inputURL = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WeReadColors.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(WeReadColors.accent.opacity(0.11), in: Capsule())
                            .buttonStyle(.plain)
                        }

                        if isAdding {
                            ProgressView()
                        } else {
                            Button("添加") {
                                Task { await addFeed(rawURL: inputURL) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? Color.secondary.opacity(0.35)
                                    : WeReadColors.accent,
                                in: Capsule()
                            )
                            .buttonStyle(.plain)
                            .disabled(inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(WeReadColors.danger)
                    }
                } header: {
                    Text("添加自定义文库源")
                } footer: {
                    Text("支持 EasyLib catalog.json 静态文库、AIHOT 报刊 API（aihot.news/daily）以及任意标准 RSS / Atom 订阅地址。")
                }

                if !feeds.isEmpty {
                    Section("已订阅源（\(feeds.count)）") {
                        ForEach(feeds) { feed in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(feed.title)
                                            .font(.subheadline.weight(.medium))
                                        if feed.id == selectedFeedID {
                                            Text("当前")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(WeReadColors.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    Text(feed.feedURL)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedFeedID = feed.id
                                dismiss()
                            }
                        }
                        .onDelete(perform: requestDeleteFeeds)
                    }
                }

                Section {
                    ForEach(LibraryFeedService.presets) { preset in
                        let alreadyAdded = feeds.contains(where: { $0.feedURL == preset.url })
                        Button {
                            Task { await applyPreset(preset) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(preset.note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if alreadyAdded {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(WeReadColors.freshGreen)
                                } else {
                                    Text("添加")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(WeReadColors.accent)
                                }
                            }
                        }
                        .disabled(isAdding)
                    }
                } header: {
                    Text("推荐文库与资讯源")
                } footer: {
                    Text("可一键添加常用文库、日报与 RSS 订阅源；AIHOT 源由手机端直接只读拉取并在本地生成离线阅读版，不下载外链大图。")
                }

                if !deletedStore.items.isEmpty {
                    Section {
                        NavigationLink {
                            LibraryDeletedArticlesManagementView()
                        } label: {
                            HStack(spacing: 10) {
                                WeReadIconBadge(systemName: "arrow.uturn.backward", color: WeReadColors.accent, size: 30, cornerRadius: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("管理已删除文章")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("查看并恢复误删的文库长文（共 \(deletedStore.items.count) 篇）")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }

                        Button {
                            showRestoreAllConfirm = true
                        } label: {
                            Label("恢复全部已删除文章（\(deletedStore.items.count) 篇）", systemImage: "arrow.counterclockwise")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(WeReadColors.accent)
                        }
                    } header: {
                        Text("已删除文章")
                    } footer: {
                        Text("已删除的文章不会在文库列表中显示；恢复后将立即重新出现在对应订阅源目录中。")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WeReadColors.pageBackground)
            .navigationTitle("管理订阅源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("删除订阅源？", isPresented: $showDeleteConfirmation) {
                Button("取消", role: .cancel) {
                    pendingDeleteOffsets = nil
                }
                Button("删除", role: .destructive) {
                    if let offsets = pendingDeleteOffsets {
                        performDeleteFeeds(at: offsets)
                    }
                    pendingDeleteOffsets = nil
                }
            } message: {
                Text(deleteConfirmationMessage)
            }
            .alert("恢复全部已删除文章？", isPresented: $showRestoreAllConfirm) {
                Button("取消", role: .cancel) {}
                Button("全部恢复") {
                    deletedStore.restoreAll()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } message: {
                Text("全部 \(deletedStore.items.count) 篇已删除文章将重新出现在文库列表中。")
            }
        }
    }

    @MainActor
    private func addFeed(rawURL: String) async {
        errorMessage = nil
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let normalized = LibraryFeedService.normalizeFeedURL(trimmed) else {
            errorMessage = LibraryFeedError.invalidURL.localizedDescription
            return
        }

        let rawDirectURL: String? = {
            let withScheme = (trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"))
                ? trimmed
                : "https://\(trimmed)"
            return URLComponents(string: withScheme)?.url?.absoluteString
        }()

        if let existing = feeds.first(where: { $0.feedURL == normalized || (rawDirectURL != nil && $0.feedURL == rawDirectURL) }) {
            selectedFeedID = existing.id
            dismiss()
            return
        }

        isAdding = true
        defer { isAdding = false }

        do {
            let finalURL: String
            let fetched: LibraryFeedService.FetchResult
            do {
                fetched = try await LibraryFeedService.fetchRemoteCatalog(feedURLString: normalized)
                finalURL = normalized
            } catch let error as LibraryFeedError {
                let canFallback: Bool
                switch error {
                case .badHTTPStatus, .invalidCatalogFormat:
                    canFallback = rawDirectURL != nil && rawDirectURL != normalized
                default:
                    canFallback = false
                }
                guard canFallback, let directURL = rawDirectURL else {
                    throw error
                }
                fetched = try await LibraryFeedService.fetchRemoteCatalog(feedURLString: directURL)
                finalURL = directURL
            }

            if let existing = feeds.first(where: { $0.feedURL == finalURL }) {
                selectedFeedID = existing.id
                dismiss()
                return
            }

            let feed = LibraryFeed(
                title: fetched.catalog.title,
                feedURL: finalURL,
                subtitle: fetched.catalog.description ?? "",
                categoryName: fetched.catalog.category ?? "订阅文库",
                etag: fetched.etag,
                lastSyncedAt: Date(),
                cachedCatalogData: fetched.rawData
            )
            modelContext.insert(feed)
            try modelContext.save()
            inputURL = ""
            onFeedAdded(feed)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func applyPreset(_ preset: LibraryFeedPreset) async {
        if let existing = feeds.first(where: { $0.feedURL == preset.url }) {
            selectedFeedID = existing.id
            dismiss()
            return
        }
        await addFeed(rawURL: preset.url)
    }

    private func requestDeleteFeeds(at offsets: IndexSet) {
        let targets = offsets.compactMap { index in
            feeds.indices.contains(index) ? feeds[index] : nil
        }
        guard !targets.isEmpty else { return }

        let (bookCount, favoriteCount) = affectedCounts(for: targets)
        if bookCount == 0 && favoriteCount == 0 {
            performDeleteFeeds(at: offsets)
            return
        }

        pendingDeleteOffsets = offsets
        deleteConfirmationMessage = "将同时删除 \(bookCount) 篇已下载文章和 \(favoriteCount) 条收藏记录，且无法撤销。"
        showDeleteConfirmation = true
    }

    private func affectedCounts(for targets: [LibraryFeed]) -> (books: Int, favorites: Int) {
        let urls = Set(targets.map(\.feedURL))
        let bookCount = allBooks.filter { book in
            guard let feedURL = book.sourceFeedURL else { return false }
            return urls.contains(feedURL)
        }.count
        let favoriteCount = LibraryFavoritesStore.shared.items.filter {
            urls.contains($0.feedURL)
        }.count
        return (bookCount, favoriteCount)
    }

    private func performDeleteFeeds(at offsets: IndexSet) {
        let targets = offsets.compactMap { index in
            feeds.indices.contains(index) ? feeds[index] : nil
        }
        guard !targets.isEmpty else { return }

        let targetIDs = Set(targets.map(\.id))
        let targetURLs = Set(targets.map(\.feedURL))
        let remainingFeedID = feeds.first(where: { !targetIDs.contains($0.id) })?.id

        let downloadedBooks = allBooks.filter { book in
            guard let feedURL = book.sourceFeedURL else { return false }
            return targetURLs.contains(feedURL)
        }
        for book in downloadedBooks {
            BookImportService.deleteBook(book, modelContext: modelContext)
        }

        for feedURL in targetURLs {
            LibraryFavoritesStore.shared.removeAll(feedURL: feedURL)
            LibrarySyncedVersionsStore.shared.removeAll(feedURL: feedURL)
            deletedStore.restoreAll(feedURL: feedURL)
        }

        for target in targets {
            if selectedFeedID == target.id {
                selectedFeedID = nil
            }
            modelContext.delete(target)
        }
        try? modelContext.save()

        if selectedFeedID == nil {
            selectedFeedID = remainingFeedID
        }
    }
}

// MARK: - Deleted Articles Management & Recovery View

struct LibraryDeletedArticlesManagementView: View {
    private let deletedStore = LibraryDeletedArticlesStore.shared
    @State private var searchText = ""
    @State private var showRestoreAllConfirm = false

    private var filteredRecords: [LibraryDeletedArticleRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return deletedStore.items }
        return deletedStore.items.filter { record in
            record.title.lowercased().contains(q)
                || record.author.lowercased().contains(q)
                || record.feedTitle.lowercased().contains(q)
                || record.publishedAt.lowercased().contains(q)
        }
    }

    var body: some View {
        Group {
            if deletedStore.items.isEmpty {
                ContentUnavailableView(
                    "暂无已删除文章",
                    systemImage: "checkmark.circle",
                    description: Text("你删除的文库长文会暂存在这里，随时可一键恢复到文库列表。")
                )
            } else if filteredRecords.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                List {
                    ForEach(filteredRecords) { record in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)

                                HStack(spacing: 5) {
                                    if !record.author.isEmpty {
                                        Text(record.author)
                                            .lineLimit(1)
                                    }
                                    if !record.publishedAt.isEmpty {
                                        Text("·")
                                        Text(record.publishedAt)
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                                Text("删除于 \(record.deletedAt.formatted(.dateTime.month().day().hour().minute())) · \(record.feedTitle)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    deletedStore.restore(id: record.id)
                                }
                            } label: {
                                Text("恢复")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(WeReadColors.accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 4)
                        .swipeActions(edge: .trailing) {
                            Button {
                                deletedStore.restore(id: record.id)
                            } label: {
                                Label("恢复", systemImage: "arrow.uturn.backward")
                            }
                            .tint(WeReadColors.accent)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.compactReadingFormMaxWidth)
            }
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("已删除文章 (\(deletedStore.items.count))")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索标题、作者或订阅源")
        .toolbar {
            if !deletedStore.items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("全部恢复") {
                        showRestoreAllConfirm = true
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
        }
        .alert("恢复全部已删除文章？", isPresented: $showRestoreAllConfirm) {
            Button("取消", role: .cancel) {}
            Button("全部恢复") {
                deletedStore.restoreAll()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        } message: {
            Text("全部 \(deletedStore.items.count) 篇已删除文章将重新出现在文库列表中。")
        }
    }
}
