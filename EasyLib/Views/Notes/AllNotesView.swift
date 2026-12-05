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
        case withThoughts = "有想法"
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

    private var groupedByBook: [(bookTitle: String, items: [Highlight])] {
        let grouped = Dictionary(grouping: filteredHighlights) { $0.book?.title ?? "未知书籍" }
        return grouped
            .map { (bookTitle: $0.key, items: $0.value) }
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

    private var groupedBookmarksByBook: [(bookTitle: String, book: Book?, items: [Bookmark])] {
        let grouped = Dictionary(grouping: filteredBookmarks) { $0.book?.title ?? "未知书籍" }
        return grouped
            .map { (bookTitle: $0.key, book: $0.value.first?.book, items: $0.value) }
            .sorted {
                ($0.items.first?.createdAt ?? .distantPast) > ($1.items.first?.createdAt ?? .distantPast)
            }
    }

    private var markdownExportText: String {
        if contentMode == .bookmarks {
            return BookmarkMarkdownExporter.export(groups: groupedBookmarksByBook)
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
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    summaryPill(value: "\(highlights.count)", label: "划线", isActive: contentMode == .notes) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            contentMode = .notes
                            isManagingBookmarks = false
                            selectedBookmarkIDs.removeAll()
                        }
                    }
                    summaryPill(value: "\(highlights.filter(\.hasNote).count)", label: "想法", isActive: false) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            contentMode = .notes
                            filterMode = .withThoughts
                            isManagingBookmarks = false
                            selectedBookmarkIDs.removeAll()
                        }
                    }
                    summaryPill(value: "\(bookmarks.count)", label: "书签", isActive: contentMode == .bookmarks) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            contentMode = .bookmarks
                        }
                    }
                    summaryPill(value: "\(involvedBookCount)", label: "涉及书籍", isActive: false) {}
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)

                Picker("内容类型", selection: $contentMode) {
                    Text("笔记 (\(highlights.count))").tag(ContentMode.notes)
                    Text("书签 (\(bookmarks.count))").tag(ContentMode.bookmarks)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .onChange(of: contentMode) { _, newMode in
                    if newMode != .bookmarks {
                        isManagingBookmarks = false
                        selectedBookmarkIDs.removeAll()
                    }
                }

                if contentMode == .notes {
                    notesSectionBody
                } else {
                    bookmarksSectionBody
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
                                Label("导出笔记", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                } else {
                    if !bookmarks.isEmpty {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    sortBookmarksByChapter.toggle()
                                }
                            } label: {
                                Image(systemName: sortBookmarksByChapter ? "list.number" : "clock")
                            }
                            .accessibilityLabel(sortBookmarksByChapter ? "按添加时间排序" : "按章节顺序排序")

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

    @ViewBuilder
    private var notesSectionBody: some View {
        if highlights.isEmpty {
            ContentUnavailableView(
                "暂无划线与读书笔记",
                systemImage: "quote.bubble",
                description: Text("在阅读电子书时选中文字即可划线、写想法，所有笔记都会自动汇集在这里")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                Picker("筛选", selection: $filterMode) {
                    ForEach(NoteFilter.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                if filteredHighlights.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(groupedByBook, id: \.bookTitle) { group in
                            Section {
                                ForEach(group.items) { hl in
                                    noteCard(hl)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            editingHighlight = hl
                                        }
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
                            } header: {
                                HStack {
                                    Text("《\(group.bookTitle)》")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text("\(group.items.count) 条")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
    }

    @ViewBuilder
    private var bookmarksSectionBody: some View {
        if bookmarks.isEmpty {
            ContentUnavailableView(
                "暂无书签",
                systemImage: "bookmark",
                description: Text("阅读时向下拉动页面即可快速添加书签，所有书籍的书签都会集中在这里管理")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredBookmarks.isEmpty {
            ContentUnavailableView.search(text: searchText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                List {
                    ForEach(groupedBookmarksByBook, id: \.bookTitle) { group in
                        Section {
                            ForEach(group.items) { bm in
                                let isSelected = selectedBookmarkIDs.contains(bm.id)
                                BookmarkManagementRow(
                                    bookmark: bm,
                                    isManaging: isManagingBookmarks,
                                    isSelected: isSelected
                                )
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
                        } header: {
                            HStack {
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
                                        bookPendingClearBookmarks = targetBook
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .textCase(nil)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)

                if isManagingBookmarks {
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
                    .background(.bar)
                }
            }
        }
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

    private func summaryPill(
        value: String,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(value)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(isActive ? Color("AccentColor") : .primary)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(isActive ? Color("AccentColor") : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                isActive ? Color("AccentColor").opacity(0.12) : Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 12)
            )
        }
        .buttonStyle(.plain)
    }

    private func noteCard(_ hl: Highlight) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(hl.color.swiftUIColor)
                    .frame(width: 3.5)

                Text(hl.selectedText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineSpacing(3)
            }

            if hl.hasNote {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "lightbulb.fill")
                        .font(.caption)
                        .foregroundStyle(Color("AccentColor"))
                        .padding(.top, 2)
                    Text(hl.note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack {
                Text(hl.chapterTitle)
                    .lineLimit(1)
                Spacer()
                Text(hl.createdAt, format: .dateTime.month().day().hour().minute())
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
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

    private var groupedByBook: [(bookTitle: String, book: Book?, items: [Bookmark])] {
        let grouped = Dictionary(grouping: filteredBookmarks) { $0.book?.title ?? "未知书籍" }
        return grouped
            .map { (bookTitle: $0.key, book: $0.value.first?.book, items: $0.value) }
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
                        ForEach(groupedByBook, id: \.bookTitle) { group in
                            Section {
                                ForEach(group.items) { bm in
                                    let isSelected = selectedIDs.contains(bm.id)
                                    BookmarkManagementRow(
                                        bookmark: bm,
                                        isManaging: isManaging,
                                        isSelected: isSelected
                                    )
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
                                HStack {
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
                                        .foregroundStyle(.red)
                                        .textCase(nil)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)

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
                            item: BookmarkMarkdownExporter.export(groups: groupedByBook),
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
                    .foregroundStyle(isSelected ? Color("AccentColor") : .secondary)
                    .padding(.top, 2)
            } else {
                Image(systemName: "bookmark.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color(red: 0.72, green: 0.49, blue: 0.21))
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
                        .foregroundStyle(Color("AccentColor"))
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
                            .foregroundStyle(Color("AccentColor").opacity(0.8))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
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
