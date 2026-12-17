import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ShelfQuery: Hashable {
    enum Status: String, CaseIterable, Identifiable {
        case all = "全部", reading = "在读", unread = "未读", finished = "读完"
        var id: Self { self }
    }

    enum Order: String, CaseIterable {
        case recent = "最近阅读", added = "最近添加", progress = "阅读进度", title = "书名"
    }

    var status = Status.all
    var order = Order.recent
    var format: BookFormat?
    var category: String?
    var text = ""

    static func status(of book: Book) -> Status {
        if book.progress >= 0.999 { return .finished }
        let started = book.progress > 0.00001 || book.currentChapterIndex > 0 ||
            book.currentChapterProgress > 0.01 || book.readingSeconds >= 5
        return started ? .reading : .unread
    }

    func results(in books: [Book]) -> [Book] {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return books.filter { book in
            (status == .all || Self.status(of: book) == status) &&
            (category == nil || category == book.category) &&
            (format == nil || format == book.format) &&
            (term.isEmpty || book.title.localizedStandardContains(term) || book.author.localizedStandardContains(term))
        }.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch order {
            case .recent:
                if lhs.lastOpenedAt != rhs.lastOpenedAt {
                    return (lhs.lastOpenedAt ?? .distantPast) > (rhs.lastOpenedAt ?? .distantPast)
                }
            case .added: return lhs.addedAt > rhs.addedAt
            case .progress:
                if lhs.progress != rhs.progress { return lhs.progress > rhs.progress }
            case .title: return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            return lhs.sortDate > rhs.sortDate
        }
    }
}

struct BookshelfView: View {
    @Binding var toastMessage: String?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(ReaderSettings.self) private var settings

    @Query(sort: \Book.addedAt, order: .reverse) private var allBooks: [Book]
    @Query(sort: \ReadingSession.startedAt, order: .reverse) private var sessions: [ReadingSession]

    @State private var query = ShelfQuery()
    @State private var newCategory = ""
    @State private var categoryTargets: Set<UUID> = []
    @State private var creatingCategory = false
    @AppStorage("shelf.showRecent") private var showRecent = true
    @FocusState private var isSearchFocused: Bool
    @State private var isKeyboardVisible = false
    @State private var showFileImporter = false
    @State private var showWiFiTransfer = false
    @State private var activeBook: Book?
    @State private var editingBook: Book?
    @State private var editTitle = ""
    @State private var editAuthor = ""
    @State private var isImporting = false
    @State private var isDropTargeted = false

    // Batch management & delete confirmation
    @State private var isManaging = false
    @State private var selectedBookIDs: Set<UUID> = []
    @State private var bookPendingDelete: Book?
    @State private var showBatchDeleteConfirm = false

    private var isAnyKeyboardActive: Bool {
        isSearchFocused || isKeyboardVisible
    }

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    private var horizontalPadding: CGFloat {
        isRegularWidth ? 24 : 18
    }

    private var todayReadingSeconds: Int {
        ReadingStatsHelper.todaySeconds(from: sessions)
    }

    private var shelfBooks: [Book] {
        allBooks.filter { !$0.isLibraryArticle }
    }

    private var displayedBooks: [Book] { query.results(in: shelfBooks) }

    private var categories: [String] {
        Set(shelfBooks.map(\.category)).subtracting(["默认", ""]).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private var recentBooks: [Book] {
        guard showRecent, !isManaging, !isSearchFocused, query == ShelfQuery() else { return [] }
        return Array(shelfBooks.filter { $0.lastOpenedAt != nil && ShelfQuery.status(of: $0) == .reading }
            .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }.prefix(6))
    }

    private var gridColumns: [GridItem] {
        WeReadAdaptiveLayout.bookshelfGridColumns(isRegular: isRegularWidth)
    }

    var body: some View {
        let books = displayedBooks
        NavigationStack {
            VStack(spacing: 0) {
                weReadHeader(books: books)

                if shelfBooks.isEmpty {
                    emptyShelfView
                } else {
                    shelfContentView(books: books)
                }
            }
            .background(WeReadColors.shelfBackground)
            .toolbar(.hidden, for: .navigationBar)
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
            .alert("新建分类", isPresented: $creatingCategory) {
                TextField("分类名称", text: $newCategory)
                Button("取消", role: .cancel) { categoryTargets.removeAll() }
                Button("移入") { categorize(categoryTargets, as: newCategory) }
                    .disabled(newCategory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("将 \(categoryTargets.count) 本书移入这个分类，每本书只属于一个分类。")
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
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(WeReadColors.accent, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                        .background(WeReadColors.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay {
                            VStack(spacing: 8) {
                                Image(systemName: "arrow.down.doc.fill")
                                    .font(.system(size: 32, weight: .semibold))
                                    .foregroundStyle(WeReadColors.accent)
                                Text("松开即可导入电子书（EPUB / PDF / TXT）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(WeReadColors.accent)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 14)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .padding(14)
                        .allowsHitTesting(false)
                } else if isImporting {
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
            .dropDestination(for: URL.self) { items, _ in
                let supportedExts: Set<String> = ["epub", "pdf", "txt"]
                let valid = items.filter { supportedExts.contains($0.pathExtension.lowercased()) }
                guard !valid.isEmpty else {
                    showToast("请拖入 EPUB / PDF / TXT 电子书文件")
                    return false
                }
                importBookURLs(valid)
                return true
            } isTargeted: { targeted in
                withAnimation(.easeInOut(duration: 0.15)) {
                    isDropTargeted = targeted
                }
            }
            .onChange(of: books.map(\.id)) { _, visibleIDs in
                if let category = query.category, !shelfBooks.contains(where: { $0.category == category }) {
                    query.category = nil
                }
                guard isManaging else { return }
                selectedBookIDs.formIntersection(visibleIDs)
                if shelfBooks.isEmpty { isManaging = false }
            }
            .onDisappear {
                dismissKeyboard()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
        }
    }

    // MARK: - Shelf controls

    private func weReadHeader(books: [Book]) -> some View {
        VStack(spacing: 0) {
            if !isSearchFocused || isRegularWidth {
                shelfToolbar(books: books)
            } else {
                Color.clear.frame(height: 8)
            }

            if !shelfBooks.isEmpty {
                searchBar
                HStack(spacing: 8) {
                    WeReadUnderlineTabs(tabs: ShelfQuery.Status.allCases, selection: $query.status,
                                        title: { $0.rawValue }, spacing: 16)
                    Spacer(minLength: 0)
                    Menu {
                        Picker("排序", selection: $query.order) {
                            ForEach(ShelfQuery.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Picker("分类", selection: $query.category) {
                            Text("所有分类").tag(nil as String?)
                            Text("未分类").tag(Optional("默认"))
                            ForEach(categories, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                        Picker("格式", selection: $query.format) {
                            Text("不限格式").tag(nil as BookFormat?)
                            ForEach(BookFormat.allCases) { Text($0.displayName).tag(Optional($0)) }
                        }
                        Toggle("显示继续阅读", isOn: $showRecent)
                    } label: {
                        HStack(spacing: 5) {
                            Text(query.format?.displayName ?? query.order.rawValue)
                                .font(.caption.weight(.medium)).lineLimit(1)
                            Image(systemName: "slider.horizontal.3")
                        }
                        .foregroundStyle(query.category == nil && query.format == nil && query.order == .recent ? WeReadColors.mutedText : WeReadColors.accent)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("排序、分类和格式")
                    .accessibilityValue("\(query.order.rawValue)，\(query.format?.displayName ?? "不限格式")")
                }
                .padding(.horizontal, horizontalPadding)
                .onChange(of: query.status) { _, _ in dismissKeyboard() }
                if let category = query.category {
                    Button { query.category = nil } label: {
                        HStack {
                            Image(systemName: "folder")
                            Text(category == "默认" ? "未分类" : category).lineLimit(1)
                            Image(systemName: "xmark.circle.fill")
                        }
                        .font(.subheadline.weight(.medium)).foregroundStyle(WeReadColors.accentActive)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(WeReadColors.secondaryCardBackground, in: Capsule())
                    }
                    .accessibilityHint("清除分类筛选")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, horizontalPadding)
                }
            }
        }
        .background(WeReadColors.shelfBackground)
    }

    private func shelfToolbar(books: [Book]) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isManaging ? "已选 \(selectedBookIDs.count) 本" : "书架")
                    .font(isManaging ? EasyLibTypography.displayMedium : EasyLibTypography.displayLarge)
                    .foregroundStyle(WeReadColors.ink)
                if !isManaging && !shelfBooks.isEmpty {
                    let today = todayReadingSeconds
                    Text("\(books.count) 本" + (today >= 60 ? " · 今日 \(ReadingStatsHelper.formatShortDuration(today))" : ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(WeReadColors.mutedText)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            Spacer(minLength: 0)
            if isManaging {
                let visible = Set(books.map(\.id))
                let allSelected = !visible.isEmpty && selectedBookIDs == visible
                Button(allSelected ? "取消全选" : "全选") {
                    selectedBookIDs = allSelected ? [] : visible
                }
                .disabled(visible.isEmpty)
                .frame(minWidth: 54, minHeight: 44)
                Button("完成") {
                    isManaging = false
                    selectedBookIDs.removeAll()
                }
                .fontWeight(.semibold)
                .frame(minWidth: 44, minHeight: 44)
            } else {
                if !shelfBooks.isEmpty {
                    Button {
                        settings.isGridMode.toggle()
                    } label: {
                        Image(systemName: settings.isGridMode ? "list.bullet" : "square.grid.2x2")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(settings.isGridMode ? "切换列表视图" : "切换封面网格")
                    Button {
                        dismissKeyboard()
                        isManaging = true
                    } label: {
                        Image(systemName: "checkmark.circle")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("批量选择")
                }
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
                    Label("导入", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WeReadColors.ink)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(WeReadColors.secondaryCardBackground, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
            }
        }
        .tint(WeReadColors.bodyText)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 10)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(WeReadColors.mutedText)

                TextField("搜索书名或作者", text: $query.text)
                    .font(.system(size: 15))
                    .focused($isSearchFocused)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        dismissKeyboard()
                    }

                if !query.text.isEmpty {
                    Button {
                        query.text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(WeReadColors.mutedText)
                            .frame(width: 32, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }

                if !isSearchFocused && query.text.isEmpty {
                    Rectangle()
                        .fill(WeReadColors.hairline)
                        .frame(width: 0.8, height: 15)
                        .padding(.horizontal, 2)

                    Button {
                        showWiFiTransfer = true
                    } label: {
                        Label("传书", systemImage: "wifi")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Wi-Fi 传书")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(WeReadColors.searchPillBackground, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
            )

            if isSearchFocused || !query.text.isEmpty {
                Button("取消") {
                    query.text = ""
                    dismissKeyboard()
                }
                .buttonStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(WeReadColors.accent)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: isSearchFocused || !query.text.isEmpty)
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, 8)
    }

    // MARK: - Batch Manage Bottom Bar

    private var manageBottomBar: some View {
        let disabled = selectedBookIDs.isEmpty
        return HStack(spacing: 12) {
            Button {
                batchTogglePin(pin: true)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "pin")
                        .font(.subheadline)
                    Text("置顶")
                        .font(.caption2)
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(disabled)

            Button {
                batchTogglePin(pin: false)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "pin.slash")
                        .font(.subheadline)
                    Text("取消置顶")
                        .font(.caption2)
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(disabled)

            Menu {
                categoryActions(selectedBookIDs)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "folder").font(.subheadline)
                    Text("分类").font(.caption2)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(disabled)
            Button(role: .destructive) {
                showBatchDeleteConfirm = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "trash")
                        .font(.subheadline)
                    Text("删除(\(selectedBookIDs.count))")
                        .font(.caption2.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(disabled)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    // MARK: - Empty Shelf View

    private var emptyShelfView: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 40)

                ZStack {
                    Circle()
                        .fill(WeReadColors.accent.opacity(0.09))
                        .frame(width: 96, height: 96)
                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(WeReadColors.accent)
                }

                VStack(spacing: 8) {
                    Text("导入第一本书")
                        .font(EasyLibTypography.displayMedium)
                        .foregroundStyle(WeReadColors.ink)
                    Text("支持 EPUB、PDF 和 TXT，书籍保存在本机。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                .padding(.horizontal, 28)

                VStack(spacing: 10) {
                    emptyImportOptionCard(
                        icon: "folder.fill",
                        color: WeReadColors.accent,
                        title: "从「文件」/ iCloud 导入",
                        subtitle: "支持一次多选本地或网盘电子书"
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
                .padding(.horizontal, horizontalPadding)
                .weReadReadableWidth(maxWidth: 560)

                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture().onEnded {
                if isAnyKeyboardActive {
                    dismissKeyboard()
                }
            }
        )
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
            .padding(14)
            .background(WeReadColors.searchPillBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Main Bookshelf Grid & List

    private func resumeCard(_ book: Book) -> some View {
        Button { openBook(book) } label: {
            HStack(spacing: 16) {
                BookCoverView(book: book).frame(width: 62)
                VStack(alignment: .leading, spacing: 8) {
                    Label("继续阅读", systemImage: "book.pages")
                        .font(.caption.weight(.semibold)).foregroundStyle(WeReadColors.accentActive)
                    Text(book.title).font(EasyLibTypography.displaySmall)
                        .foregroundStyle(WeReadColors.ink).lineLimit(2)
                    HStack(spacing: 10) {
                        ProgressView(value: min(max(book.progress, 0), 1)).tint(WeReadColors.accent)
                        Text(book.progressPercentageText).font(.caption.monospacedDigit())
                            .foregroundStyle(WeReadColors.mutedText)
                    }
                }
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(WeReadColors.mutedText)
            }
            .weReadCard(cornerRadius: 18, padding: 14)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var recentShelf: some View {
        let recent = recentBooks
        if !recent.isEmpty {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(recent) { book in
                        resumeCard(book)
                            .containerRelativeFrame(.horizontal) { length, _ in
                                if recent.count == 1 { return length }
                                return length >= 540 ? (length - 12) / 2 : length - 28
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, horizontalPadding, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .padding(.vertical, 4)
            .padding(.bottom, 8)
        }
    }

    private func shelfContentView(books: [Book]) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                recentShelf
                if books.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "magnifyingglass").font(.title).foregroundStyle(WeReadColors.mutedText)
                        Text("没有符合条件的书").font(EasyLibTypography.displaySmall)
                            .foregroundStyle(WeReadColors.ink)
                        Button("显示全部书籍") {
                            dismissKeyboard()
                            query = ShelfQuery(order: query.order)
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 44)
                } else if settings.isGridMode {
                    LazyVGrid(columns: gridColumns, spacing: isRegularWidth ? 28 : 22) {
                        ForEach(books) { book in
                            gridBookCell(book)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                } else if isRegularWidth {
                    LazyVGrid(columns: WeReadAdaptiveLayout.cardGridColumns(minWidth: 340, spacing: 14), spacing: 14) {
                        ForEach(books) { book in
                            listBookRow(book)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(books.enumerated()), id: \.element.id) { index, book in
                            listBookRow(book)
                            if index < books.count - 1 {
                                Divider()
                                    .padding(.leading, 84)
                            }
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.immediately)
        .id(query)
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture().onEnded {
                if isAnyKeyboardActive {
                    dismissKeyboard()
                }
            }
        )
    }

    private func gridBookCell(_ book: Book) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        let isFinished = book.progress >= 0.999
        let started = ShelfQuery.status(of: book) != .unread

        return Button {
            if isManaging {
                toggleSelection(book)
            } else {
                openBook(book)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    BookCoverView(
                        book: book,
                        cornerRadius: 4,
                        showFormatBadge: false,
                        showFinishedBadge: true
                    )
                    .scaleEffect(isManaging && isSelected ? 0.97 : 1.0)
                    .opacity(isManaging && isSelected ? 0.80 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isSelected)

                    if isManaging {
                        ZStack {
                            Circle()
                                .fill(isSelected ? WeReadColors.accent : Color.black.opacity(0.32))
                                .frame(width: 24, height: 24)
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(.white)
                            } else {
                                Circle()
                                    .strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
                                    .frame(width: 22, height: 22)
                            }
                        }
                        .padding(7)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(WeReadColors.ink).lineLimit(1)
                    Text(isFinished ? "已读完" : (started ? "已读 \(book.progressPercentageText)" : "\(book.format.displayName) · 未读"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isFinished ? WeReadColors.bookmarkGold : WeReadColors.mutedText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isManaging && isSelected ? .isSelected : [])
        .contextMenu {
            if !isManaging { bookContextMenu(book) }
        }
    }

    private func listBookRow(_ book: Book) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        let started = ShelfQuery.status(of: book) != .unread
        let isFinished = book.progress >= 0.999

        return HStack(spacing: 12) {
            Button {
                if isManaging {
                    toggleSelection(book)
                } else {
                    openBook(book)
                }
            } label: {
                HStack(spacing: 14) {
                    if isManaging {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? WeReadColors.accent : WeReadColors.mutedText)
                    }
                    BookCoverView(
                        book: book,
                        cornerRadius: 4,
                        showFormatBadge: false,
                        showFinishedBadge: false
                    )
                    .frame(width: 54)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(book.title)
                                .font(.system(size: 15.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if isFinished {
                                Text("读完")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(WeReadColors.warmAmber, in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                            }
                        }

                        Text("\(book.author) · \(book.format.displayName) · \(book.formattedFileSize)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            ProgressView(value: min(max(book.progress, 0), 1))
                                .tint(WeReadColors.accent)
                                .scaleEffect(x: 1, y: 0.72, anchor: .center)
                                .frame(maxWidth: 112)
                            Text(isFinished ? "已读完" : (started ? book.progressPercentageText : "未读"))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isManaging && isSelected ? .isSelected : [])

            if !isManaging {
                Menu {
                    bookContextMenu(book)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .accessibilityLabel("书籍操作")
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.vertical, isRegularWidth ? 12 : 13)
        .padding(.horizontal, isRegularWidth ? 12 : 0)
        .background(
            isRegularWidth
                ? AnyShapeStyle(WeReadColors.searchPillBackground.opacity(colorScheme == .dark ? 0.6 : 0.75))
                : AnyShapeStyle(Color.clear),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .contextMenu {
            if !isManaging { bookContextMenu(book) }
        }
    }

    @ViewBuilder
    private func bookContextMenu(_ book: Book) -> some View {
        Button {
            openBook(book)
        } label: {
            Label("打开阅读", systemImage: "book")
        }

        Button {
            book.isPinned.toggle()
            try? modelContext.save()
        } label: {
            Label(book.isPinned ? "取消置顶" : "置顶到书架", systemImage: book.isPinned ? "pin.slash" : "pin")
        }

        Menu {
            categoryActions([book.id])
        } label: {
            Label(book.category == "默认" ? "移入分类" : "分类 · \(book.category)", systemImage: "folder")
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

    // MARK: - Actions

    @ViewBuilder private func categoryActions(_ ids: Set<UUID>) -> some View {
        Button {
            categoryTargets = ids
            newCategory = ""
            creatingCategory = true
        } label: { Label("新建分类", systemImage: "folder.badge.plus") }
        ForEach(categories, id: \.self) { name in
            Button(name) { categorize(ids, as: name) }
        }
        Divider()
        Button("移出分类") { categorize(ids, as: "默认") }
    }

    private func categorize(_ ids: Set<UUID>, as input: String) {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let targets = displayedBooks.filter { ids.contains($0.id) }
        guard !name.isEmpty, !targets.isEmpty else { return }
        let previous = targets.map(\.category)
        for book in targets { book.category = name }
        do {
            try modelContext.save()
            isManaging = false
            selectedBookIDs.removeAll()
            categoryTargets.removeAll()
            showToast(name == "默认" ? "已移出分类" : "已将 \(targets.count) 本书移入「\(name)」")
        } catch {
            for (book, category) in zip(targets, previous) { book.category = category }
            showToast("分类保存失败，请重试")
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
        let targets = displayedBooks.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            book.isPinned = pin
        }
        try? modelContext.save()
        selectedBookIDs.removeAll()
        isManaging = false
        showToast(pin ? "已置顶 \(targets.count) 本书" : "已取消置顶")
    }

    private func deleteSelectedBooks() {
        let targets = displayedBooks.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            BookImportService.deleteBook(book, modelContext: modelContext)
        }
        let count = targets.count
        selectedBookIDs.removeAll()
        isManaging = false
        showToast("已删除 \(count) 本书籍")
    }

    private func openBook(_ book: Book) {
        dismissKeyboard()
        book.lastOpenedAt = Date()
        try? modelContext.save()
        activeBook = book
    }

    private func dismissKeyboard() {
        isSearchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            importBookURLs(urls)
        case .failure(let error):
            showToast("选择文件失败：\(error.localizedDescription)")
        }
    }

    private func importBookURLs(_ urls: [URL]) {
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
