import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum BookshelfSortOrder: String, CaseIterable, Identifiable {
    case recentRead = "最近阅读"
    case recentAdded = "最近导入"
    case progress = "阅读进度"
    case title = "书名排序"

    var id: String { rawValue }
}

private enum BookshelfFilterOption: Hashable, Identifiable {
    case all
    case reading
    case unread
    case format(BookFormat)

    var id: String {
        switch self {
        case .all: return "all"
        case .reading: return "reading"
        case .unread: return "unread"
        case .format(let format): return "fmt-\(format.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .all: return "全部"
        case .reading: return "在读"
        case .unread: return "未读"
        case .format(let format): return format.displayName
        }
    }
}

struct BookshelfView: View {
    @Binding var toastMessage: String?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettings.self) private var settings

    @Query(sort: \Book.addedAt, order: .reverse) private var allBooks: [Book]
    @Query(sort: \ReadingSession.startedAt, order: .reverse) private var sessions: [ReadingSession]

    @State private var searchText = ""
    @State private var selectedFilter: BookshelfFilterOption = .all
    @State private var sortOrder: BookshelfSortOrder = .recentRead
    @State private var showFileImporter = false
    @State private var showWiFiTransfer = false
    @State private var activeBook: Book?
    @State private var editingBook: Book?
    @State private var editTitle = ""
    @State private var editAuthor = ""
    @State private var isImporting = false

    // Batch management & delete confirmation
    @State private var isManaging = false
    @State private var selectedBookIDs: Set<UUID> = []
    @State private var bookPendingDelete: Book?
    @State private var showBatchDeleteConfirm = false

    private var todayReadingSeconds: Int {
        ReadingStatsHelper.todaySeconds(from: sessions)
    }

    private var shelfBooks: [Book] {
        allBooks.filter { !$0.isLibraryArticle }
    }

    private func isBookStarted(_ book: Book) -> Bool {
        book.progress > 0.00001 || book.currentChapterIndex > 0 || book.currentChapterProgress > 0.01 || book.readingSeconds >= 5
    }

    private var filterOptions: [BookshelfFilterOption] {
        var options: [BookshelfFilterOption] = [.all, .reading, .unread]
        for format in BookFormat.allCases {
            if shelfBooks.contains(where: { $0.format == format }) {
                options.append(.format(format))
            }
        }
        return options
    }

    private func filterBadgeCount(for option: BookshelfFilterOption) -> Int {
        switch option {
        case .all:
            return shelfBooks.count
        case .reading:
            return shelfBooks.filter { isBookStarted($0) && $0.progress < 0.999 }.count
        case .unread:
            return shelfBooks.filter { !isBookStarted($0) }.count
        case .format(let fmt):
            return shelfBooks.filter { $0.format == fmt }.count
        }
    }

    private var filteredBooks: [Book] {
        shelfBooks
            .filter { book in
                switch selectedFilter {
                case .all:
                    break
                case .reading:
                    if !isBookStarted(book) || book.progress >= 0.999 { return false }
                case .unread:
                    if isBookStarted(book) { return false }
                case .format(let format):
                    if book.format != format { return false }
                }

                if !searchText.isEmpty {
                    let q = searchText.lowercased()
                    return book.title.lowercased().contains(q) || book.author.lowercased().contains(q)
                }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned && !rhs.isPinned
                }
                switch sortOrder {
                case .recentRead:
                    return lhs.sortDate > rhs.sortDate
                case .recentAdded:
                    return lhs.addedAt > rhs.addedAt
                case .progress:
                    return lhs.progress > rhs.progress
                case .title:
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
            }
    }

    private var recentBook: Book? {
        shelfBooks
            .filter { $0.lastOpenedAt != nil }
            .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
            .first
    }

    private let gridColumns = [
        GridItem(.adaptive(minimum: 98, maximum: 132), spacing: 18, alignment: .top)
    ]

    var body: some View {
        NavigationStack {
            Group {
                if shelfBooks.isEmpty {
                    emptyShelfView
                } else {
                    shelfContentView
                }
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle(isManaging ? "已选 \(selectedBookIDs.count) 本" : "书架")
            .searchable(text: $searchText, prompt: "搜索书名或作者")
            .toolbar {
                if !shelfBooks.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        HStack(spacing: 10) {
                            Button(isManaging ? "完成" : "管理") {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                    isManaging.toggle()
                                    if !isManaging {
                                        selectedBookIDs.removeAll()
                                    }
                                }
                            }
                            .fontWeight(isManaging ? .semibold : .regular)

                            if !isManaging {
                                todayReadingPill
                            }
                        }
                    }
                }

                if isManaging {
                    ToolbarItem(placement: .topBarTrailing) {
                        let allSelected = !filteredBooks.isEmpty && selectedBookIDs.count == filteredBooks.count
                        Button(allSelected ? "取消全选" : "全选") {
                            if allSelected {
                                selectedBookIDs.removeAll()
                            } else {
                                selectedBookIDs = Set(filteredBooks.map(\.id))
                            }
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.isGridMode.toggle()
                            }
                        } label: {
                            Image(systemName: settings.isGridMode ? "list.bullet" : "square.grid.3x3")
                        }
                        .accessibilityLabel("切换书架视图")
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                showFileImporter = true
                            } label: {
                                Label("从「文件」/ iCloud 导入", systemImage: "folder")
                            }

                            Button {
                                showWiFiTransfer = true
                            } label: {
                                Label("Wi-Fi 电脑网页传书", systemImage: "wifi")
                            }

                            Button {
                                Task {
                                    let count = await BookImportService.scanSharedFolders(modelContext: modelContext)
                                    showToast(count > 0 ? "已导入 \(count) 本新书" : "共享目录暂无新文件")
                                }
                            } label: {
                                Label("扫描 Finder / AirDrop 文件", systemImage: "arrow.triangle.2.circlepath")
                            }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isManaging {
                    manageBottomBar
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: BookFormat.supportedUTTypes,
                allowsMultipleSelection: true
            ) { result in
                handleFileImport(result)
            }
            .sheet(isPresented: $showWiFiTransfer) {
                WiFiTransferView()
            }
            .fullScreenCover(item: $activeBook) { book in
                ReaderContainerView(book: book)
            }
            .alert("编辑书籍信息", isPresented: Binding(
                get: { editingBook != nil },
                set: { if !$0 { editingBook = nil } }
            )) {
                TextField("书名", text: $editTitle)
                TextField("作者", text: $editAuthor)
                Button("取消", role: .cancel) { editingBook = nil }
                Button("保存") {
                    if let book = editingBook {
                        let t = editTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        let a = editAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { book.title = t }
                        book.author = a.isEmpty ? "未知作者" : a
                        try? modelContext.save()
                    }
                    editingBook = nil
                }
            }
            .confirmationDialog(
                "确定要删除《\(bookPendingDelete?.title ?? "")》吗？",
                isPresented: Binding(
                    get: { bookPendingDelete != nil },
                    set: { if !$0 { bookPendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除书籍与笔记", role: .destructive) {
                    if let target = bookPendingDelete {
                        BookImportService.deleteBook(target, modelContext: modelContext)
                        showToast("已移出书架")
                    }
                    bookPendingDelete = nil
                }
                Button("取消", role: .cancel) {
                    bookPendingDelete = nil
                }
            } message: {
                Text("删除后将同时清理本地电子书文件以及该书下的划线、想法和书签，不可恢复。")
            }
            .confirmationDialog(
                "确定要删除选中的 \(selectedBookIDs.count) 本书吗？",
                isPresented: $showBatchDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除选中书籍与笔记", role: .destructive) {
                    deleteSelectedBooks()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后将同时清理本地电子书文件以及对应的划线、想法和书签。")
            }
            .overlay {
                if isImporting {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.2)
                            Text("正在解析电子书...")
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
    }

    private var todayReadingPill: some View {
        let hasReadToday = todayReadingSeconds > 0
        return HStack(spacing: 4) {
            Image(systemName: hasReadToday ? "flame.fill" : "book.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(hasReadToday ? WeReadColors.accent : .secondary)
            Text(hasReadToday ? "今日 \(ReadingStatsHelper.formatShortDuration(todayReadingSeconds))" : "今日未读")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(hasReadToday ? WeReadColors.accent : .secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            hasReadToday ? WeReadColors.accent.opacity(0.11) : WeReadColors.secondaryCardBackground,
            in: Capsule()
        )
    }

    private var manageBottomBar: some View {
        let selectedTargets = shelfBooks.filter { selectedBookIDs.contains($0.id) }
        let allSelectedPinned = !selectedTargets.isEmpty && selectedTargets.allSatisfy(\.isPinned)

        return HStack(spacing: 12) {
            Button {
                batchTogglePin(pin: !allSelectedPinned)
            } label: {
                Label(
                    allSelectedPinned ? "取消置顶" : "置顶 (\(selectedBookIDs.count))",
                    systemImage: allSelectedPinned ? "pin.slash" : "pin.fill"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(WeReadColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(WeReadColors.accent)
            }
            .buttonStyle(.plain)
            .disabled(selectedBookIDs.isEmpty)

            Button(role: .destructive) {
                showBatchDeleteConfirm = true
            } label: {
                Label("移出书架 (\(selectedBookIDs.count))", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        selectedBookIDs.isEmpty ? Color.red.opacity(0.35) : Color.red,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(selectedBookIDs.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private var emptyShelfView: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 48)

                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(WeReadColors.accent.opacity(0.11))
                            .frame(width: 82, height: 82)
                        Image(systemName: "books.vertical.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(WeReadColors.accent)
                    }

                    Text("书架还是空的")
                        .font(.title3.weight(.semibold))

                    Text("支持 EPUB、PDF、TXT 电子书\n可通过系统文件、Wi-Fi 传书或 Mac Finder 添加")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                .padding(.horizontal, 24)

                VStack(spacing: 10) {
                    emptyImportOptionCard(
                        icon: "folder.badge.plus",
                        color: WeReadColors.accent,
                        title: "从「文件」/ iCloud 导入",
                        subtitle: "选择手机本地或 iCloud Drive 中的电子书"
                    ) {
                        showFileImporter = true
                    }

                    emptyImportOptionCard(
                        icon: "wifi",
                        color: WeReadColors.freshGreen,
                        title: "Wi-Fi 电脑网页传书",
                        subtitle: "同一局域网拖拽上传，支持大文件断点续传"
                    ) {
                        showWiFiTransfer = true
                    }

                    emptyImportOptionCard(
                        icon: "arrow.triangle.2.circlepath",
                        color: WeReadColors.warmOrange,
                        title: "扫描 Finder / AirDrop 文件",
                        subtitle: "自动扫描应用文档共享目录中的新书"
                    ) {
                        Task {
                            let count = await BookImportService.scanSharedFolders(modelContext: modelContext)
                            showToast(count > 0 ? "已导入 \(count) 本新书" : "共享目录暂无新文件")
                        }
                    }
                }
                .padding(.horizontal, 16)

                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func emptyImportOptionCard(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                WeReadIconBadge(systemName: icon, color: color, size: 38, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .weReadCard(cornerRadius: 16, padding: 14)
        }
        .buttonStyle(.plain)
    }

    private var shelfContentView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !isManaging, searchText.isEmpty, selectedFilter == .all, let recent = recentBook {
                    recentReadingCard(recent)
                        .padding(.horizontal, 16)
                }

                // Filter pills + sort menu
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(filterOptions) { option in
                                let count = filterBadgeCount(for: option)
                                if option == .all || count > 0 {
                                    WeReadFilterChip(
                                        title: "\(option.title) \(count)",
                                        isSelected: selectedFilter == option
                                    ) {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            selectedFilter = option
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.leading, 16)
                    }

                    Menu {
                        ForEach(BookshelfSortOrder.allCases) { order in
                            Button {
                                sortOrder = order
                            } label: {
                                if sortOrder == order {
                                    Label(order.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(order.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 10, weight: .semibold))
                            Text(sortOrder.rawValue)
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(WeReadColors.cardBackground, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
                        )
                    }
                    .padding(.trailing, 16)
                }

                if filteredBooks.isEmpty {
                    ContentUnavailableView.search(text: searchText.isEmpty ? selectedFilter.title : searchText)
                        .padding(.top, 40)
                } else if settings.isGridMode {
                    LazyVGrid(columns: gridColumns, spacing: 24) {
                        ForEach(filteredBooks) { book in
                            gridBookCell(book)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredBooks) { book in
                            listBookRow(book)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
    }

    private func recentReadingCard(_ book: Book) -> some View {
        Button {
            openBook(book)
        } label: {
            HStack(spacing: 14) {
                BookCoverView(book: book, cornerRadius: 5, showFormatBadge: false)
                    .frame(width: 60)

                VStack(alignment: .leading, spacing: 6) {
                    Text(book.title)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(book.author)
                            .lineLimit(1)
                        Text("·")
                        Text(book.currentLocationSummary)
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        ProgressView(value: min(max(book.progress, 0), 1))
                            .tint(WeReadColors.accent)
                            .scaleEffect(x: 1, y: 0.72, anchor: .center)

                        Text(book.progressPercentageText)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }

                Text("继续阅读")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(WeReadColors.accent, in: Capsule())
                    .fixedSize()
            }
            .weReadCard(cornerRadius: 18, padding: 14, shadowOpacity: 0.045)
        }
        .buttonStyle(.plain)
    }

    private func gridBookCell(_ book: Book) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        let started = isBookStarted(book)

        return Button {
            if isManaging {
                toggleSelection(book)
            } else {
                openBook(book)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    BookCoverView(book: book)
                        .opacity(isManaging && isSelected ? 0.75 : 1.0)

                    if isManaging {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? WeReadColors.accent : .white)
                            .padding(5)
                            .background(Color.black.opacity(0.38), in: Circle())
                            .padding(6)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 4) {
                        if !started {
                            Circle()
                                .fill(WeReadColors.accent)
                                .frame(width: 5, height: 5)
                            Text("未读")
                                .foregroundStyle(WeReadColors.accent)
                        } else if book.progress >= 0.999 {
                            Text("读完")
                                .foregroundStyle(WeReadColors.freshGreen)
                        } else {
                            Text(book.progressPercentageText)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 2)

                        if !book.highlights.isEmpty {
                            HStack(spacing: 2) {
                                Image(systemName: "highlighter")
                                    .font(.system(size: 9))
                                Text("\(book.highlights.count)")
                            }
                            .foregroundStyle(.tertiary)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .buttonStyle(.plain)
        .contextMenu {
            bookContextMenu(book)
        }
    }

    private func listBookRow(_ book: Book) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        return HStack(spacing: 12) {
            if isManaging {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? WeReadColors.accent : .secondary)
            }

            Button {
                if isManaging {
                    toggleSelection(book)
                } else {
                    openBook(book)
                }
            } label: {
                HStack(spacing: 14) {
                    BookCoverView(book: book, cornerRadius: 5)
                        .frame(width: 52)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(book.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("\(book.author) · \(book.formattedFileSize)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            ProgressView(value: min(max(book.progress, 0), 1))
                                .tint(WeReadColors.accent)
                                .frame(maxWidth: 110)
                            Text(book.progressPercentageText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            if !isManaging {
                Menu {
                    bookContextMenu(book)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
            }
        }
        .weReadCard(cornerRadius: 16, padding: 12)
        .contextMenu {
            bookContextMenu(book)
        }
    }

    @ViewBuilder
    private func bookContextMenu(_ book: Book) -> some View {
        Button {
            book.isPinned.toggle()
            try? modelContext.save()
        } label: {
            Label(book.isPinned ? "取消置顶" : "置顶到书架", systemImage: book.isPinned ? "pin.slash" : "pin")
        }

        Button {
            editTitle = book.title
            editAuthor = book.author
            editingBook = book
        } label: {
            Label("编辑书名与作者", systemImage: "pencil")
        }

        Divider()

        Button(role: .destructive) {
            bookPendingDelete = book
        } label: {
            Label("删除书籍与笔记", systemImage: "trash")
        }
    }

    private func toggleSelection(_ book: Book) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if selectedBookIDs.contains(book.id) {
            selectedBookIDs.remove(book.id)
        } else {
            selectedBookIDs.insert(book.id)
        }
    }

    private func batchTogglePin(pin: Bool) {
        let targets = shelfBooks.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            book.isPinned = pin
        }
        try? modelContext.save()
        selectedBookIDs.removeAll()
        isManaging = false
        showToast(pin ? "已置顶 \(targets.count) 本书" : "已取消置顶")
    }

    private func deleteSelectedBooks() {
        let targets = shelfBooks.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            BookImportService.deleteBook(book, modelContext: modelContext)
        }
        let count = targets.count
        selectedBookIDs.removeAll()
        isManaging = false
        showToast("已删除 \(count) 本书籍")
    }

    private func openBook(_ book: Book) {
        book.lastOpenedAt = Date()
        try? modelContext.save()
        activeBook = book
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isImporting = true
            Task {
                var importedCount = 0
                var duplicateCount = 0
                var failedCount = 0
                var lastRestoredNote: String?
                for url in urls {
                    do {
                        let outcome = try await BookImportService.importBook(from: url, modelContext: modelContext)
                        switch outcome {
                        case .imported(_, let restoredNote):
                            importedCount += 1
                            if let restoredNote { lastRestoredNote = restoredNote }
                        case .duplicate:
                            duplicateCount += 1
                        }
                    } catch {
                        failedCount += 1
                    }
                }
                isImporting = false
                if importedCount > 0 {
                    var msg = "成功导入 \(importedCount) 本电子书"
                    if let note = lastRestoredNote {
                        msg += "（\(note)）"
                    } else if duplicateCount > 0 {
                        msg += "（\(duplicateCount) 本已存在）"
                    }
                    showToast(msg)
                } else if duplicateCount > 0 {
                    showToast("所选书籍已在书架中")
                } else if failedCount > 0 {
                    showToast("导入失败，请确认文件为 EPUB/PDF/TXT")
                }
            }
        case .failure(let error):
            showToast("选择文件失败：\(error.localizedDescription)")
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
