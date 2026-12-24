import SwiftData
import SwiftUI

private struct BookmarkLaunchTarget: Identifiable {
    let id = UUID()
    let book: Book
    let chapterIndex: Int
    let chapterProgress: Double
}

struct AllNotesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Highlight.createdAt, order: .reverse) private var rawHighlights: [Highlight]
    @Query(sort: \Bookmark.createdAt, order: .reverse) private var rawBookmarks: [Bookmark]

    private var highlights: [Highlight] {
        rawHighlights.filter { !($0.book?.isLibraryArticle ?? false) }
    }

    private var bookmarks: [Bookmark] {
        rawBookmarks.filter { !($0.book?.isLibraryArticle ?? false) }
    }

    @State private var contentMode: ContentMode = .notes
    @State private var searchText = ""
    @State private var filterMode: NoteFilter = .all
    @State private var editingHighlight: Highlight?

    // Bookmark management state
    @State private var sortBookmarksByChapter = false
    @State private var isManagingBookmarks = false
    @State private var selectedBookmarkIDs: Set<UUID> = []
    @State private var showClearAllBookmarksAlert = false
    @State private var bookPendingClearBookmarks: Book?
    @State private var launchTarget: BookmarkLaunchTarget?

    enum ContentMode: String, CaseIterable, Identifiable {
        case notes = "笔记"
        case bookmarks = "书签"

        var id: String { rawValue }
    }

    enum NoteFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case withThoughts = "想法"
        case highlightsOnly = "纯划线"

        var id: String { rawValue }
    }

    private var involvedBookCount: Int {
        var ids = Set(highlights.compactMap { $0.book?.id })
        for bm in bookmarks {
            if let id = bm.book?.id {
                ids.insert(id)
            }
        }
        return ids.count
    }

    private var filteredHighlights: [Highlight] {
        highlights.filter { hl in
            switch filterMode {
            case .all: break
            case .withThoughts:
                if !hl.hasNote { return false }
            case .highlightsOnly:
                if hl.hasNote { return false }
            }

            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let bookTitle = hl.book?.title.lowercased() ?? ""
                return hl.selectedText.lowercased().contains(q)
                    || hl.note.lowercased().contains(q)
                    || bookTitle.contains(q)
            }
            return true
        }
    }

    private struct HighlightBookGroup: Identifiable {
        let id: String
        let book: Book?
        let bookTitle: String
        let items: [Highlight]
    }

    private var groupedByBook: [HighlightBookGroup] {
        let grouped = Dictionary(grouping: filteredHighlights) { $0.book?.id.uuidString ?? "unknown" }
        return grouped
            .map { key, items in
                let book = items.first?.book
                return HighlightBookGroup(
                    id: key,
                    book: book,
                    bookTitle: book?.title ?? "未知书籍",
                    items: items
                )
            }
            .sorted {
                ($0.items.first?.createdAt ?? .distantPast) > ($1.items.first?.createdAt ?? .distantPast)
            }
    }

    private var filteredBookmarks: [Bookmark] {
        let base: [Bookmark]
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = bookmarks
        } else {
            let q = searchText.lowercased()
            base = bookmarks.filter { bm in
                let bookTitle = bm.book?.title.lowercased() ?? ""
                return bm.chapterTitle.lowercased().contains(q)
                    || bm.excerpt.lowercased().contains(q)
                    || bookTitle.contains(q)
            }
        }
        if sortBookmarksByChapter {
            return base.sorted { lhs, rhs in
                if lhs.chapterIndex != rhs.chapterIndex {
                    return lhs.chapterIndex < rhs.chapterIndex
                }
                if abs(lhs.chapterProgress - rhs.chapterProgress) > 0.0001 {
                    return lhs.chapterProgress < rhs.chapterProgress
                }
                return lhs.createdAt < rhs.createdAt
            }
        }
        return base.sorted { $0.createdAt > $1.createdAt }
    }

    private struct BookmarkBookGroup: Identifiable {
        let id: String
        let bookTitle: String
        let book: Book?
        let items: [Bookmark]
    }

    private var groupedBookmarksByBook: [BookmarkBookGroup] {
        let grouped = Dictionary(grouping: filteredBookmarks) { $0.book?.id.uuidString ?? "unknown" }
        return grouped
            .map { key, items in
                let book = items.first?.book
                return BookmarkBookGroup(
                    id: key,
                    bookTitle: book?.title ?? "未知书籍",
                    book: book,
                    items: items
                )
            }
            .sorted {
                ($0.items.first?.createdAt ?? .distantPast) > ($1.items.first?.createdAt ?? .distantPast)
            }
    }

    private var markdownExportText: String {
        if contentMode == .bookmarks {
            return BookmarkMarkdownExporter.export(
                groups: groupedBookmarksByBook.map { ($0.bookTitle, $0.book, $0.items) }
            )
        }
        var lines: [String] = ["# 轻阅 EasyLib 读书笔记", ""]
        for group in groupedByBook {
            lines.append("## 《\(group.bookTitle)》")
            lines.append("")
            for hl in group.items {
                lines.append("> \(hl.selectedText)")
                if hl.hasNote {
                    lines.append("")
                    lines.append("**想法**：\(hl.note)")
                }
                lines.append("")
                lines.append("— *\(hl.chapterTitle)*")
                lines.append("")
                lines.append("---")
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            List {
                notesHeaderBlock
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                if contentMode == .notes {
                    notesSectionBody
                } else {
                    bookmarksSectionBody
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(WeReadColors.pageBackground)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if contentMode == .bookmarks && isManagingBookmarks && !filteredBookmarks.isEmpty {
                    bookmarkManageBottomBar
                }
            }
            .onChange(of: contentMode) { _, newMode in
                if newMode != .bookmarks {
                    isManagingBookmarks = false
                    selectedBookmarkIDs.removeAll()
                }
            }
            .navigationTitle(contentMode == .notes ? "笔记" : "书签")
            .searchable(
                text: $searchText,
                prompt: contentMode == .notes ? "搜索划线原文、想法或书名" : "搜索书名、章节或书签摘录"
            )
            .toolbar {
                if contentMode == .notes {
                    if !filteredHighlights.isEmpty {
                        ToolbarItem(placement: .topBarTrailing) {
                            ShareLink(item: markdownExportText, subject: Text("轻阅读书笔记")) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("导出笔记")
                        }
                    }
                } else {
                    if !bookmarks.isEmpty {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            if !isManagingBookmarks && !filteredBookmarks.isEmpty {
                                ShareLink(item: markdownExportText, subject: Text("轻阅书签列表")) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }

                            Button(isManagingBookmarks ? "完成" : "管理") {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isManagingBookmarks.toggle()
                                    if !isManagingBookmarks {
                                        selectedBookmarkIDs.removeAll()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .sheet(item: $editingHighlight) { hl in
                NoteEditorSheet(
                    quotedText: hl.selectedText,
                    chapterTitle: hl.chapterTitle,
                    isEditingExisting: true,
                    selectedColor: hl.color,
                    selectedStyle: hl.style,
                    noteText: hl.note,
                    onSave: { color, style, note in
                        hl.color = color
                        hl.style = style
                        hl.note = note
                        hl.updatedAt = Date()
                        try? modelContext.save()
                    },
                    onDelete: {
                        hl.book?.highlights.removeAll { $0.id == hl.id }
                        modelContext.delete(hl)
                        try? modelContext.save()
                    }
                )
                .presentationDetents([.medium, .large])
            }
            .fullScreenCover(item: $launchTarget) { target in
                ReaderContainerView(
                    book: target.book,
                    initialChapterIndex: target.chapterIndex,
                    initialChapterProgress: target.chapterProgress,
                    preserveReadingProgress: true
                )
            }
            .confirmationDialog(
                "清空全部 \(bookmarks.count) 个书签？",
                isPresented: $showClearAllBookmarksAlert,
                titleVisibility: .visible
            ) {
                Button("清空全部书签", role: .destructive) {
                    deleteBookmarkItems(Array(bookmarks))
                    selectedBookmarkIDs.removeAll()
                    isManagingBookmarks = false
                }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(
                "清空《\(bookPendingClearBookmarks?.title ?? "")》的全部书签？",
                isPresented: Binding(
                    get: { bookPendingClearBookmarks != nil },
                    set: { if !$0 { bookPendingClearBookmarks = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("清空本书书签", role: .destructive) {
                    if let targetBook = bookPendingClearBookmarks {
                        let items = bookmarks.filter { $0.book?.id == targetBook.id }
                        deleteBookmarkItems(items)
                        selectedBookmarkIDs.subtract(items.map(\.id))
                    }
                    bookPendingClearBookmarks = nil
                }
                Button("取消", role: .cancel) {
                    bookPendingClearBookmarks = nil
                }
            }
        }
    }

    private var notesHeaderBlock: some View {
        VStack(spacing: 0) {
            if !highlights.isEmpty || !bookmarks.isEmpty {
                overviewCard
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
            }

            // Underline tabs + inline filter bar (single unified control row)
            HStack(alignment: .bottom, spacing: 10) {
                WeReadUnderlineTabs(
                    tabs: ContentMode.allCases,
                    selection: $contentMode,
                    title: { $0.rawValue },
                    badge: { mode in
                        guard !highlights.isEmpty || !bookmarks.isEmpty else { return nil }
                        switch mode {
                        case .notes: return "\(highlights.count)"
                        case .bookmarks: return "\(bookmarks.count)"
                        }
                    },
                    spacing: 22
                )

                Spacer(minLength: 4)

                if contentMode == .notes {
                    if !highlights.isEmpty {
                        Menu {
                            ForEach(NoteFilter.allCases) { mode in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        filterMode = mode
                                    }
                                } label: {
                                    if filterMode == mode {
                                        Label(mode.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(mode.rawValue)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(filterMode.rawValue)
                                    .font(.caption.weight(filterMode == .all ? .medium : .semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .foregroundStyle(filterMode == .all ? .secondary : WeReadColors.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(
                                filterMode == .all ? WeReadColors.cardBackground : WeReadColors.accent.opacity(0.12),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        filterMode == .all ? WeReadColors.cardBorder(for: colorScheme) : WeReadColors.accent.opacity(0.3),
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .padding(.bottom, 4)
                    }
                } else if !bookmarks.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortBookmarksByChapter.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: sortBookmarksByChapter ? "list.number" : "clock")
                                .font(.system(size: 10, weight: .semibold))
                            Text(sortBookmarksByChapter ? "按章节" : "按时间")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(sortBookmarksByChapter ? WeReadColors.accent : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(
                            sortBookmarksByChapter ? WeReadColors.accent.opacity(0.12) : WeReadColors.cardBackground,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    sortBookmarksByChapter ? WeReadColors.accent.opacity(0.3) : WeReadColors.cardBorder(for: colorScheme),
                                    lineWidth: 0.75
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 4)
                }
            }
            .padding(.horizontal, 16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)

            Divider()
        }
    }

    private var overviewCard: some View {
        HStack(spacing: 0) {
            overviewStatCell(
                value: "\(highlights.count)",
                label: "划线",
                highlighted: contentMode == .notes && filterMode == .all
            ) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    contentMode = .notes
                    filterMode = .all
                    isManagingBookmarks = false
                    selectedBookmarkIDs.removeAll()
                }
            }

            overviewDivider

            overviewStatCell(
                value: "\(highlights.filter(\.hasNote).count)",
                label: "想法",
                highlighted: contentMode == .notes && filterMode == .withThoughts
            ) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    contentMode = .notes
                    filterMode = .withThoughts
                    isManagingBookmarks = false
                    selectedBookmarkIDs.removeAll()
                }
            }

            overviewDivider

            overviewStatCell(
                value: "\(bookmarks.count)",
                label: "书签",
                highlighted: contentMode == .bookmarks
            ) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    contentMode = .bookmarks
                }
            }

            overviewDivider

            overviewStatCell(
                value: "\(involvedBookCount)",
                label: "涉及书籍",
                highlighted: false
            )
        }
        .weReadCard(cornerRadius: 16, padding: 10)
    }

    private var overviewDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(width: 0.5, height: 24)
    }

    @ViewBuilder
    private func overviewStatCell(
        value: String,
        label: String,
        highlighted: Bool,
        action: (() -> Void)? = nil
    ) -> some View {
        let cell = VStack(spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(highlighted ? WeReadColors.accent : .primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(highlighted ? WeReadColors.accent : .secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        if let action {
            Button(action: action) { cell }.buttonStyle(.plain)
        } else {
            cell.accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var notesSectionBody: some View {
        if highlights.isEmpty {
            WeReadEmptyGuide(
                symbol: "text.quote",
                title: "暂无划线与读书笔记",
                detail: "在书中长按选中文字，选择划线或写想法。\n笔记会按书名汇集在这里。"
            )
            .padding(.top, 96)
            .frame(maxWidth: .infinity)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 16, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else if filteredHighlights.isEmpty {
            ContentUnavailableView.search(text: searchText.isEmpty ? filterMode.rawValue : searchText)
                .padding(.top, 56)
                .frame(maxWidth: .infinity)
                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 16, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else {
            ForEach(groupedByBook) { group in
                bookSectionHeader(
                    book: group.book,
                    title: group.bookTitle,
                    trailingText: "\(group.items.count) 条笔记",
                    clearBook: nil
                )
                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
                .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                ForEach(group.items) { hl in
                    noteCard(hl)
                        .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                hl.book?.highlights.removeAll { $0.id == hl.id }
                                modelContext.delete(hl)
                                try? modelContext.save()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                }
            }
        }
    }

    @ViewBuilder
    private var bookmarksSectionBody: some View {
        if bookmarks.isEmpty {
            WeReadEmptyGuide(
                symbol: "bookmark",
                title: "暂无书签",
                detail: "阅读时下拉页面添加书签。\n轻点已保存的书签，就能跳回原文。"
            )
            .padding(.top, 96)
            .frame(maxWidth: .infinity)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 16, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else if filteredBookmarks.isEmpty {
            ContentUnavailableView.search(text: searchText)
                .padding(.top, 56)
                .frame(maxWidth: .infinity)
                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 16, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else {
            ForEach(groupedBookmarksByBook) { group in
                bookSectionHeader(
                    book: group.book,
                    title: group.bookTitle,
                    trailingText: "\(group.items.count) 个书签",
                    clearBook: group.book
                )
                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
                .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                ForEach(group.items) { bm in
                    let isSelected = selectedBookmarkIDs.contains(bm.id)
                    BookmarkManagementRow(
                        bookmark: bm,
                        isManaging: isManagingBookmarks,
                        isSelected: isSelected
                    )
                    .weReadCard(cornerRadius: 14, padding: 12)
                    .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if isManagingBookmarks {
                            if isSelected {
                                selectedBookmarkIDs.remove(bm.id)
                            } else {
                                selectedBookmarkIDs.insert(bm.id)
                            }
                        } else if let book = bm.book {
                            launchTarget = BookmarkLaunchTarget(
                                book: book,
                                chapterIndex: bm.chapterIndex,
                                chapterProgress: bm.chapterProgress
                            )
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if !isManagingBookmarks {
                            Button(role: .destructive) {
                                deleteBookmarkItems([bm])
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var bookmarkManageBottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Button {
                    if selectedBookmarkIDs.count == filteredBookmarks.count {
                        selectedBookmarkIDs.removeAll()
                    } else {
                        selectedBookmarkIDs = Set(filteredBookmarks.map(\.id))
                    }
                } label: {
                    Text(selectedBookmarkIDs.count == filteredBookmarks.count ? "取消全选" : "全选")
                        .font(.subheadline)
                }

                Spacer()

                Button(role: .destructive) {
                    showClearAllBookmarksAlert = true
                } label: {
                    Text("清空全部")
                        .font(.subheadline)
                }

                Button(role: .destructive) {
                    let targets = bookmarks.filter { selectedBookmarkIDs.contains($0.id) }
                    deleteBookmarkItems(targets)
                    selectedBookmarkIDs.removeAll()
                    if bookmarks.isEmpty {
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
        }
        .background(.bar)
    }

    private func bookSectionHeader(
        book: Book?,
        title: String,
        trailingText: String,
        clearBook: Book?
    ) -> some View {
        HStack(spacing: 10) {
            if let book {
                BookCoverView(book: book, cornerRadius: 3, showFormatBadge: false)
                    .frame(width: 28)
            } else {
                Image(systemName: "book.closed.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 38)
                    .background(WeReadColors.secondaryCardBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let author = book?.author, !author.isEmpty {
                    Text("\(author) · \(trailingText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(trailingText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            if let targetBook = clearBook {
                Button("清空") {
                    bookPendingClearBookmarks = targetBook
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(WeReadColors.danger)
                .textCase(nil)
            }
        }
        .padding(.vertical, 4)
        .textCase(nil)
    }

    private func deleteBookmarkItems(_ items: [Bookmark]) {
        guard !items.isEmpty else { return }
        let ids = Set(items.map(\.id))
        for item in items {
            item.book?.bookmarks.removeAll { ids.contains($0.id) }
            modelContext.delete(item)
        }
        try? modelContext.save()
    }

    private func noteCard(_ hl: Highlight) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(hl.color.swiftUIColor)
                    .frame(width: 3.5)

                Text(hl.selectedText)
                    .font(.system(size: 14.5))
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if hl.hasNote {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "quote.bubble.fill")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.accent)
                        .padding(.top, 2)
                    Text(hl.note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeReadColors.secondaryCardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 8) {
                Text(hl.chapterTitle)
                    .lineLimit(1)
                Text("·")
                Text(hl.createdAt, format: .dateTime.month().day().hour().minute())

                Spacer(minLength: 4)

                if let targetBook = hl.book {
                    Button {
                        launchTarget = BookmarkLaunchTarget(
                            book: targetBook,
                            chapterIndex: hl.chapterIndex,
                            chapterProgress: 0
                        )
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "book.pages")
                                .font(.system(size: 10))
                            Text("阅读原文")
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(WeReadColors.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(WeReadColors.accent.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .weReadCard(cornerRadius: 14, padding: 13)
        .contentShape(Rectangle())
        .onTapGesture {
            editingHighlight = hl
        }
    }
}

// MARK: - Standalone Global Bookmark Management View (for Profile Settings NavigationLink)

struct AllBookmarksManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Bookmark.createdAt, order: .reverse) private var rawBookmarks: [Bookmark]

    private var bookmarks: [Bookmark] {
        rawBookmarks.filter { !($0.book?.isLibraryArticle ?? false) }
    }

    @State private var searchText = ""
    @State private var sortByChapter = false
    @State private var isManaging = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showClearAllAlert = false
    @State private var bookPendingClear: Book?
    @State private var launchTarget: BookmarkLaunchTarget?

    private var filteredBookmarks: [Bookmark] {
        let base: [Bookmark]
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = bookmarks
        } else {
            let q = searchText.lowercased()
            base = bookmarks.filter { bm in
                let bookTitle = bm.book?.title.lowercased() ?? ""
                return bm.chapterTitle.lowercased().contains(q)
                    || bm.excerpt.lowercased().contains(q)
                    || bookTitle.contains(q)
            }
        }
        if sortByChapter {
            return base.sorted { lhs, rhs in
                if lhs.chapterIndex != rhs.chapterIndex {
                    return lhs.chapterIndex < rhs.chapterIndex
                }
                if abs(lhs.chapterProgress - rhs.chapterProgress) > 0.0001 {
                    return lhs.chapterProgress < rhs.chapterProgress
                }
                return lhs.createdAt < rhs.createdAt
            }
        }
        return base.sorted { $0.createdAt > $1.createdAt }
    }

    private struct StandaloneBookmarkGroup: Identifiable {
        let id: String
        let bookTitle: String
        let book: Book?
        let items: [Bookmark]
    }

    private var groupedByBook: [StandaloneBookmarkGroup] {
        let grouped = Dictionary(grouping: filteredBookmarks) { $0.book?.id.uuidString ?? "unknown" }
        return grouped
            .map { key, items in
                let book = items.first?.book
                return StandaloneBookmarkGroup(
                    id: key,
                    bookTitle: book?.title ?? "未知书籍",
                    book: book,
                    items: items
                )
            }
            .sorted {
                ($0.items.first?.createdAt ?? .distantPast) > ($1.items.first?.createdAt ?? .distantPast)
            }
    }

    var body: some View {
        Group {
            if bookmarks.isEmpty {
                ContentUnavailableView(
                    "暂无书签",
                    systemImage: "bookmark",
                    description: Text("在阅读电子书时向下拉动页面即可快速添加书签")
                )
            } else if filteredBookmarks.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                VStack(spacing: 0) {
                    List {
                        ForEach(groupedByBook) { group in
                            Section {
                                ForEach(group.items) { bm in
                                    let isSelected = selectedIDs.contains(bm.id)
                                    BookmarkManagementRow(
                                        bookmark: bm,
                                        isManaging: isManaging,
                                        isSelected: isSelected
                                    )
                                    .weReadCard(cornerRadius: 14, padding: 12)
                                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if isManaging {
                                            if isSelected {
                                                selectedIDs.remove(bm.id)
                                            } else {
                                                selectedIDs.insert(bm.id)
                                            }
                                        } else if let book = bm.book {
                                            launchTarget = BookmarkLaunchTarget(
                                                book: book,
                                                chapterIndex: bm.chapterIndex,
                                                chapterProgress: bm.chapterProgress
                                            )
                                        }
                                    }
                                    .swipeActions(edge: .trailing) {
                                        if !isManaging {
                                            Button(role: .destructive) {
                                                deleteItems([bm])
                                            } label: {
                                                Label("删除", systemImage: "trash")
                                            }
                                        }
                                    }
                                }
                            } header: {
                                HStack(spacing: 10) {
                                    if let book = group.book {
                                        BookCoverView(book: book, cornerRadius: 3, showFormatBadge: false)
                                            .frame(width: 26)
                                    }
                                    Text("《\(group.bookTitle)》")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(group.items.count) 个")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let targetBook = group.book {
                                        Button("清空") {
                                            bookPendingClear = targetBook
                                        }
                                        .font(.caption)
                                        .foregroundStyle(WeReadColors.danger)
                                        .textCase(nil)
                                    }
                                }
                                .padding(.vertical, 3)
                                .textCase(nil)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)

                    if isManaging {
                        Divider()
                        HStack(spacing: 12) {
                            Button {
                                if selectedIDs.count == filteredBookmarks.count {
                                    selectedIDs.removeAll()
                                } else {
                                    selectedIDs = Set(filteredBookmarks.map(\.id))
                                }
                            } label: {
                                Text(selectedIDs.count == filteredBookmarks.count ? "取消全选" : "全选")
                                    .font(.subheadline)
                            }

                            Spacer()

                            Button(role: .destructive) {
                                showClearAllAlert = true
                            } label: {
                                Text("清空全部")
                                    .font(.subheadline)
                            }

                            Button(role: .destructive) {
                                let targets = bookmarks.filter { selectedIDs.contains($0.id) }
                                deleteItems(targets)
                                selectedIDs.removeAll()
                                if bookmarks.isEmpty {
                                    isManaging = false
                                }
                            } label: {
                                Text("删除所选 (\(selectedIDs.count))")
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
        .navigationTitle("书签管理 (\(bookmarks.count))")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索书名、章节或书签摘录")
        .toolbar {
            if !bookmarks.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortByChapter.toggle()
                        }
                    } label: {
                        Image(systemName: sortByChapter ? "list.number" : "clock")
                    }
                    .accessibilityLabel(sortByChapter ? "按添加时间排序" : "按章节顺序排序")

                    if !isManaging && !filteredBookmarks.isEmpty {
                        ShareLink(
                            item: BookmarkMarkdownExporter.export(
                                groups: groupedByBook.map { ($0.bookTitle, $0.book, $0.items) }
                            ),
                            subject: Text("轻阅书签列表")
                        ) {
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
        .fullScreenCover(item: $launchTarget) { target in
            ReaderContainerView(
                book: target.book,
                initialChapterIndex: target.chapterIndex,
                initialChapterProgress: target.chapterProgress,
                preserveReadingProgress: true
            )
        }
        .confirmationDialog(
            "清空全部 \(bookmarks.count) 个书签？",
            isPresented: $showClearAllAlert,
            titleVisibility: .visible
        ) {
            Button("清空全部书签", role: .destructive) {
                deleteItems(Array(bookmarks))
                selectedIDs.removeAll()
                isManaging = false
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            "清空《\(bookPendingClear?.title ?? "")》的全部书签？",
            isPresented: Binding(
                get: { bookPendingClear != nil },
                set: { if !$0 { bookPendingClear = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("清空本书书签", role: .destructive) {
                if let targetBook = bookPendingClear {
                    let items = bookmarks.filter { $0.book?.id == targetBook.id }
                    deleteItems(items)
                    selectedIDs.subtract(items.map(\.id))
                }
                bookPendingClear = nil
            }
            Button("取消", role: .cancel) {
                bookPendingClear = nil
            }
        }
    }

    private func deleteItems(_ items: [Bookmark]) {
        guard !items.isEmpty else { return }
        let ids = Set(items.map(\.id))
        for item in items {
            item.book?.bookmarks.removeAll { ids.contains($0.id) }
            modelContext.delete(item)
        }
        try? modelContext.save()
    }
}

private struct BookmarkManagementRow: View {
    let bookmark: Bookmark
    let isManaging: Bool
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if isManaging {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? WeReadColors.accent : .secondary)
                    .padding(.top, 2)
            } else {
                Image(systemName: "bookmark.fill")
                    .font(.subheadline)
                    .foregroundStyle(WeReadColors.bookmarkGold)
                    .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(bookmark.chapterTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Text(bookmark.progressText)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(WeReadColors.accent)
                }

                if !bookmark.excerpt.isEmpty {
                    Text(bookmark.excerpt)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack {
                    Text(bookmark.createdAt, format: .dateTime.year().month().day().hour().minute())
                    Spacer()
                    if !isManaging {
                        Text("点击跳转阅读")
                            .foregroundStyle(WeReadColors.accent.opacity(0.85))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
    }
}

private enum BookmarkMarkdownExporter {
    static func export(groups: [(bookTitle: String, book: Book?, items: [Bookmark])]) -> String {
        var lines: [String] = ["# 轻阅 EasyLib 书签列表", ""]
        for group in groups {
            lines.append("## 《\(group.bookTitle)》")
            lines.append("")
            for bm in group.items {
                lines.append("- **\(bm.chapterTitle)**（\(bm.progressText)）")
                if !bm.excerpt.isEmpty {
                    lines.append("  > \(bm.excerpt)")
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
