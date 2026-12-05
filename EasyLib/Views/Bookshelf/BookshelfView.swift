import SwiftData
import SwiftUI
import UniformTypeIdentifiers

private enum BookshelfSortOrder: String, CaseIterable, Identifiable {
    case recentRead = "最近阅读"
    case recentAdded = "最近导入"
    case progress = "阅读进度"
    case title = "书名排序"

    var id: String { rawValue }
}

struct BookshelfView: View {
    @Binding var toastMessage: String?

    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettings.self) private var settings

    @Query(sort: \Book.addedAt, order: .reverse) private var allBooks: [Book]
    @Query(sort: \ReadingSession.startedAt, order: .reverse) private var sessions: [ReadingSession]

    @State private var searchText = ""
    @State private var selectedFormat: BookFormat?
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

    private var filteredBooks: [Book] {
        shelfBooks
            .filter { book in
                if let format = selectedFormat, book.format != format {
                    return false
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
        GridItem(.adaptive(minimum: 104, maximum: 132), spacing: 18, alignment: .top)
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
            .background(Color(.systemGroupedBackground))
            .navigationTitle(isManaging ? "已选 \(selectedBookIDs.count) 本" : "书架")
            .searchable(text: $searchText, prompt: "搜索书名或作者")
            .toolbar {
                if !shelfBooks.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(isManaging ? "完成" : "管理") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isManaging.toggle()
                                if !isManaging {
                                    selectedBookIDs.removeAll()
                                }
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
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
        }
    }

    private var manageBottomBar: some View {
        HStack {
            Button(role: .destructive) {
                showBatchDeleteConfirm = true
            } label: {
                Label("移出书架 (\(selectedBookIDs.count))", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(selectedBookIDs.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var emptyShelfView: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 80)

                Image(systemName: "book.closed.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color("AccentColor").opacity(0.85))

                VStack(spacing: 8) {
                    Text("书架还是空的")
                        .font(.title3.weight(.semibold))
                    Text("支持导入 EPUB、PDF、TXT 电子书\n可通过系统文件、AirDrop、Wi-Fi 传书或 Mac Finder 添加")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 28)
                }

                HStack(spacing: 12) {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("从文件导入", systemImage: "folder.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        showWiFiTransfer = true
                    } label: {
                        Label("Wi-Fi 传书", systemImage: "wifi")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 4)

                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var shelfContentView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !isManaging, searchText.isEmpty, selectedFormat == nil, let recent = recentBook {
                    recentReadingCard(recent)
                        .padding(.horizontal, 16)
                }

                // Filter pills + sort menu
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterPill(title: "全部 (\(shelfBooks.count))", format: nil)
                            ForEach(BookFormat.allCases) { format in
                                let count = shelfBooks.filter { $0.format == format }.count
                                if count > 0 {
                                    filterPill(title: "\(format.displayName) (\(count))", format: format)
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
                            Text(sortOrder.rawValue)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                    }
                    .padding(.trailing, 16)
                }

                if filteredBooks.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .padding(.top, 40)
                } else if settings.isGridMode {
                    LazyVGrid(columns: gridColumns, spacing: 22) {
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
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    BookCoverView(book: book, cornerRadius: 6)
                        .frame(width: 58)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("继续阅读")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color("AccentColor"))
                            Spacer()
                            if todayReadingSeconds > 0 {
                                Label("今日 \(ReadingStatsHelper.formatShortDuration(todayReadingSeconds))", systemImage: "clock")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text(book.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(book.progressPercentageText)
                            Text("·")
                            Text(book.currentLocationSummary)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                        ProgressView(value: min(max(book.progress, 0), 1))
                            .tint(Color("AccentColor"))
                    }

                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func filterPill(title: String, format: BookFormat?) -> some View {
        let isSelected = selectedFormat == format
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedFormat = format
            }
        } label: {
            Text(title)
                .font(.footnote.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    isSelected ? Color("AccentColor") : Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func gridBookCell(_ book: Book) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        return Button {
            if isManaging {
                toggleSelection(book)
            } else {
                openBook(book)
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    BookCoverView(book: book)
                        .opacity(isManaging && isSelected ? 0.78 : 1.0)

                    if isManaging {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? Color("AccentColor") : .white)
                            .padding(6)
                            .background(Color.black.opacity(0.35), in: Circle())
                            .padding(6)
                    }
                }

                Text(book.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)

                ProgressView(value: min(max(book.progress, 0), 1))
                    .tint(Color("AccentColor"))
                    .scaleEffect(x: 1, y: 0.65, anchor: .center)
                    .opacity(book.progress > 0.0001 ? 1 : 0.25)

                HStack {
                    Text(book.progressPercentageText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !book.highlights.isEmpty {
                        Label("\(book.highlights.count)", systemImage: "highlighter")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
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
                    .foregroundStyle(isSelected ? Color("AccentColor") : .secondary)
            }

            Button {
                if isManaging {
                    toggleSelection(book)
                } else {
                    openBook(book)
                }
            } label: {
                HStack(spacing: 14) {
                    BookCoverView(book: book, cornerRadius: 6)
                        .frame(width: 52)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(book.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("\(book.author) · \(book.formattedFileSize)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            ProgressView(value: min(max(book.progress, 0), 1))
                                .tint(Color("AccentColor"))
                                .frame(maxWidth: 110)
                            Text(book.progressPercentageText)
                                .font(.caption2)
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
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
        if selectedBookIDs.contains(book.id) {
            selectedBookIDs.remove(book.id)
        } else {
            selectedBookIDs.insert(book.id)
        }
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
