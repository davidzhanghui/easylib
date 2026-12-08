import SwiftUI

enum ReaderPanelTab: String, CaseIterable, Identifiable {
    case toc = "目录"
    case notes = "笔记"
    case bookmarks = "书签"

    var id: String { rawValue }
}

struct ReaderTOCSheet: View {
    let book: Book
    let tocItems: [TOCItem]
    let currentChapterIndex: Int
    var currentChapterProgress: Double = 0
    var currentPageInChapter: Int = 1
    var totalPagesInChapter: Int = 1
    var isPaginated: Bool = true
    var isArticleMode: Bool = false
    @State var selectedTab: ReaderPanelTab

    let onSelectTOC: (TOCItem) -> Void
    let onSelectHighlight: (Highlight) -> Void
    let onDeleteHighlight: (Highlight) -> Void
    let onSelectBookmark: (Bookmark) -> Void
    let onDeleteBookmark: (Bookmark) -> Void
    var onDeleteBookmarks: (([Bookmark]) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var tocSearchText = ""
    @State private var isReversedOrder = false
    @State private var bookmarkSearchText = ""
    @State private var sortBookmarksByChapter = false
    @State private var isManagingBookmarks = false
    @State private var selectedBookmarkIDs: Set<UUID> = []
    @State private var showClearAllBookmarksAlert = false

    private var displayedTOCItems: [TOCItem] {
        let base = tocSearchText.isEmpty
            ? tocItems
            : tocItems.filter { $0.title.localizedCaseInsensitiveContains(tocSearchText) }
        return isReversedOrder ? base.reversed() : base
    }

    private var sortedHighlights: [Highlight] {
        book.highlights.sorted { lhs, rhs in
            if lhs.chapterIndex != rhs.chapterIndex {
                return lhs.chapterIndex < rhs.chapterIndex
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private var sortedBookmarks: [Bookmark] {
        let filtered: [Bookmark]
        if bookmarkSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filtered = book.bookmarks
        } else {
            let q = bookmarkSearchText.lowercased()
            filtered = book.bookmarks.filter {
                $0.chapterTitle.lowercased().contains(q)
                    || $0.excerpt.lowercased().contains(q)
            }
        }
        if sortBookmarksByChapter {
            return filtered.sorted { lhs, rhs in
                if lhs.chapterIndex != rhs.chapterIndex {
                    return lhs.chapterIndex < rhs.chapterIndex
                }
                if abs(lhs.chapterProgress - rhs.chapterProgress) > 0.0001 {
                    return lhs.chapterProgress < rhs.chapterProgress
                }
                return lhs.createdAt < rhs.createdAt
            }
        }
        return filtered.sorted { $0.createdAt > $1.createdAt }
    }

    private func isBookmarkAtCurrentSpot(_ bm: Bookmark) -> Bool {
        ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
            bookmarkChapterIndex: bm.chapterIndex,
            bookmarkProgress: bm.chapterProgress,
            currentChapterIndex: currentChapterIndex,
            currentChapterProgress: currentChapterProgress,
            currentPageInChapter: currentPageInChapter,
            totalPagesInChapter: totalPagesInChapter,
            isPDF: book.format == .pdf,
            isPaginated: isPaginated
        )
    }

    private func deleteBookmarkBatch(_ items: [Bookmark]) {
        if let onDeleteBookmarks {
            onDeleteBookmarks(items)
        } else {
            for item in items {
                onDeleteBookmark(item)
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !isArticleMode {
                    bookSummaryHeader
                }

                if isArticleMode {
                    tocListView
                } else {
                    HStack {
                        WeReadUnderlineTabs(
                            tabs: ReaderPanelTab.allCases,
                            selection: $selectedTab,
                            title: { $0.rawValue },
                            badge: { tab in
                                switch tab {
                                case .toc: return "\(tocItems.count)"
                                case .notes: return book.highlights.isEmpty ? nil : "\(book.highlights.count)"
                                case .bookmarks: return book.bookmarks.isEmpty ? nil : "\(book.bookmarks.count)"
                                }
                            },
                            spacing: 28
                        )
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 2)

                    Divider()

                    switch selectedTab {
                    case .toc:
                        tocListView
                    case .notes:
                        notesListView
                    case .bookmarks:
                        bookmarksListView
                    }
                }
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle(isArticleMode ? book.title : "书籍目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var bookSummaryHeader: some View {
        HStack(spacing: 12) {
            BookCoverView(book: book, cornerRadius: 4, showFormatBadge: false)
                .frame(width: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(book.author)
                        .lineLimit(1)
                    Text("·")
                    Text(book.progressPercentageText)
                    if book.readingSeconds >= 60 {
                        Text("·")
                        Text(book.formattedReadingTime)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(WeReadColors.cardBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var tocListView: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                // Search & order bar for long novels
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("搜索章节标题...", text: $tocSearchText)
                            .font(.subheadline)
                            .textInputAutocapitalization(.never)
                        if !tocSearchText.isEmpty {
                            Button {
                                tocSearchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isReversedOrder.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.subheadline)
                            .foregroundStyle(isReversedOrder ? Color("AccentColor") : .secondary)
                            .frame(width: 34, height: 34)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("切换目录正序或倒序")

                    Button {
                        withAnimation {
                            proxy.scrollTo(currentChapterIndex, anchor: .center)
                        }
                    } label: {
                        Image(systemName: "location.fill")
                            .font(.caption)
                            .foregroundStyle(Color("AccentColor"))
                            .frame(width: 34, height: 34)
                            .background(Color("AccentColor").opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("定位到当前章节")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                Divider()

                List(displayedTOCItems) { item in
                    let isCurrent = item.chapterIndex == currentChapterIndex
                    Button {
                        onSelectTOC(item)
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(WeReadColors.accent)
                                    .frame(width: 3, height: 16)
                            }
                            Text(item.title)
                                .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? WeReadColors.accent : (item.level > 0 ? .secondary : .primary))
                                .padding(.leading, CGFloat(min(item.level, 3)) * 16)
                                .lineLimit(2)
                            Spacer()
                            if isCurrent {
                                Text("当前")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(WeReadColors.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .id(item.chapterIndex)
                }
                .listStyle(.plain)
                .onAppear {
                    proxy.scrollTo(currentChapterIndex, anchor: .center)
                }
            }
        }
    }

    private var notesListView: some View {
        Group {
            if sortedHighlights.isEmpty {
                ContentUnavailableView(
                    "还没有划线与想法",
                    systemImage: "highlighter",
                    description: Text("在阅读页长按选中文字，即可划线或写下你的想法")
                )
            } else {
                List {
                    ForEach(sortedHighlights) { highlight in
                        Button {
                            onSelectHighlight(highlight)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(highlight.color.swiftUIColor)
                                        .frame(width: 3.5)

                                    Text(highlight.selectedText)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(4)
                                }

                                if highlight.hasNote {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "quote.bubble.fill")
                                            .font(.caption)
                                            .foregroundStyle(Color("AccentColor"))
                                            .padding(.top, 2)
                                        Text(highlight.note)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                                }

                                HStack {
                                    Text(highlight.chapterTitle)
                                    Spacer()
                                    Text(highlight.createdAt, format: .dateTime.month().day().hour().minute())
                                }
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                onDeleteHighlight(highlight)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var bookmarksListView: some View {
        Group {
            if book.bookmarks.isEmpty {
                ContentUnavailableView(
                    "还没有添加书签",
                    systemImage: "bookmark",
                    description: Text("在阅读页向下拉动即可快速添加或删除书签，也可以点右上角书签按钮")
                )
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("搜索章节或书签摘录...", text: $bookmarkSearchText)
                                .font(.subheadline)
                                .textInputAutocapitalization(.never)
                            if !bookmarkSearchText.isEmpty {
                                Button {
                                    bookmarkSearchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                sortBookmarksByChapter.toggle()
                            }
                        } label: {
                            Image(systemName: sortBookmarksByChapter ? "list.number" : "clock")
                                .font(.subheadline)
                                .foregroundStyle(sortBookmarksByChapter ? Color("AccentColor") : .secondary)
                                .frame(width: 34, height: 34)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .accessibilityLabel(sortBookmarksByChapter ? "按时间排序" : "按章节顺序排序")

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isManagingBookmarks.toggle()
                                if !isManagingBookmarks {
                                    selectedBookmarkIDs.removeAll()
                                }
                            }
                        } label: {
                            Text(isManagingBookmarks ? "完成" : "管理")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isManagingBookmarks ? .white : Color("AccentColor"))
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .background(
                                    isManagingBookmarks ? Color("AccentColor") : Color("AccentColor").opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                    Divider()

                    if sortedBookmarks.isEmpty {
                        ContentUnavailableView.search(text: bookmarkSearchText)
                    } else {
                        List {
                            ForEach(sortedBookmarks) { bookmark in
                                let isSelected = selectedBookmarkIDs.contains(bookmark.id)
                                let isCurrentSpot = isBookmarkAtCurrentSpot(bookmark)
                                Button {
                                    if isManagingBookmarks {
                                        if isSelected {
                                            selectedBookmarkIDs.remove(bookmark.id)
                                        } else {
                                            selectedBookmarkIDs.insert(bookmark.id)
                                        }
                                    } else {
                                        onSelectBookmark(bookmark)
                                        dismiss()
                                    }
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        if isManagingBookmarks {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.title3)
                                                .foregroundStyle(isSelected ? Color("AccentColor") : .secondary)
                                                .padding(.top, 2)
                                        } else {
                                            Image(systemName: "bookmark.fill")
                                                .font(.caption)
                                                .foregroundStyle(Color(red: 0.72, green: 0.49, blue: 0.21))
                                                .padding(.top, 3)
                                        }

                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack(spacing: 6) {
                                                Text(bookmark.chapterTitle)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                if isCurrentSpot {
                                                    Text("当前页")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(Color("AccentColor"))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1.5)
                                                        .background(Color("AccentColor").opacity(0.12), in: Capsule())
                                                }
                                                Spacer()
                                                Text(bookmark.progressText)
                                                    .font(.caption.weight(.medium).monospacedDigit())
                                                    .foregroundStyle(Color("AccentColor"))
                                            }

                                            if !bookmark.excerpt.isEmpty {
                                                Text(bookmark.excerpt)
                                                    .font(.footnote)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(2)
                                            }

                                            Text(bookmark.createdAt, format: .dateTime.year().month().day().hour().minute())
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing) {
                                    if !isManagingBookmarks {
                                        Button(role: .destructive) {
                                            onDeleteBookmark(bookmark)
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                    }

                    if isManagingBookmarks {
                        Divider()
                        HStack(spacing: 12) {
                            Button {
                                if selectedBookmarkIDs.count == sortedBookmarks.count {
                                    selectedBookmarkIDs.removeAll()
                                } else {
                                    selectedBookmarkIDs = Set(sortedBookmarks.map(\.id))
                                }
                            } label: {
                                Text(selectedBookmarkIDs.count == sortedBookmarks.count ? "取消全选" : "全选")
                                    .font(.subheadline)
                            }

                            Spacer()

                            Button(role: .destructive) {
                                showClearAllBookmarksAlert = true
                            } label: {
                                Text("清空本书")
                                    .font(.subheadline)
                            }

                            Button(role: .destructive) {
                                let targets = book.bookmarks.filter { selectedBookmarkIDs.contains($0.id) }
                                deleteBookmarkBatch(targets)
                                selectedBookmarkIDs.removeAll()
                                if book.bookmarks.isEmpty {
                                    isManagingBookmarks = false
                                }
                            } label: {
                                Text("删除所选 (\(selectedBookmarkIDs.count))")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .disabled(selectedBookmarkIDs.isEmpty)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(.bar)
                    }
                }
                .confirmationDialog(
                    "清空《\(book.title)》的全部 \(book.bookmarks.count) 个书签？",
                    isPresented: $showClearAllBookmarksAlert,
                    titleVisibility: .visible
                ) {
                    Button("清空全部书签", role: .destructive) {
                        deleteBookmarkBatch(Array(book.bookmarks))
                        selectedBookmarkIDs.removeAll()
                        isManagingBookmarks = false
                    }
                    Button("取消", role: .cancel) {}
                }
            }
        }
    }
}
