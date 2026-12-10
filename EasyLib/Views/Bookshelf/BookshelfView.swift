import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum BookshelfTab: Hashable, Identifiable {
    case defaultOrder
    case recentAdded
    case progress
    case reading
    case unread
    case title
    case format(BookFormat)

    var id: String {
        switch self {
        case .defaultOrder: return "default"
        case .recentAdded: return "recentAdded"
        case .progress: return "progress"
        case .reading: return "reading"
        case .unread: return "unread"
        case .title: return "title"
        case .format(let format): return "fmt-\(format.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .defaultOrder: return "默认"
        case .recentAdded: return "更新"
        case .progress: return "进度"
        case .reading: return "在读"
        case .unread: return "未读"
        case .title: return "书名"
        case .format(let format): return format.displayName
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

    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    @State private var isKeyboardVisible = false
    @State private var selectedTab: BookshelfTab = .defaultOrder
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

    private func isBookStarted(_ book: Book) -> Bool {
        book.progress > 0.00001 || book.currentChapterIndex > 0 || book.currentChapterProgress > 0.01 || book.readingSeconds >= 5
    }

    private var availableTabs: [BookshelfTab] {
        var tabs: [BookshelfTab] = [.defaultOrder, .recentAdded, .progress, .reading, .unread, .title]
        for format in BookFormat.allCases {
            if shelfBooks.contains(where: { $0.format == format }) {
                tabs.append(.format(format))
            }
        }
        return tabs
    }

    private var displayedBooks: [Book] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = shelfBooks.filter { book in
            switch selectedTab {
            case .defaultOrder, .recentAdded, .progress, .title:
                break
            case .reading:
                if !isBookStarted(book) || book.progress >= 0.999 { return false }
            case .unread:
                if isBookStarted(book) { return false }
            case .format(let format):
                if book.format != format { return false }
            }

            if !query.isEmpty {
                return book.title.lowercased().contains(query) || book.author.lowercased().contains(query)
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            switch selectedTab {
            case .defaultOrder, .reading, .unread, .format:
                return lhs.sortDate > rhs.sortDate
            case .recentAdded:
                return lhs.addedAt > rhs.addedAt
            case .progress:
                if abs(lhs.progress - rhs.progress) > 0.0001 {
                    return lhs.progress > rhs.progress
                }
                return lhs.sortDate > rhs.sortDate
            case .title:
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        }
    }

    private var gridColumns: [GridItem] {
        WeReadAdaptiveLayout.bookshelfGridColumns(isRegular: isRegularWidth)
    }

    private var showsProgressSubtitleInGrid: Bool {
        selectedTab == .progress || selectedTab == .reading
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                weReadHeader

                if shelfBooks.isEmpty {
                    emptyShelfView
                } else {
                    shelfContentView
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

    // MARK: - WeRead-Style Minimalist Header

    private var weReadHeader: some View {
        VStack(spacing: 0) {
            // 1. Unified search capsule (WeRead style: icon + input + vertical divider + quick action)
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.85))

                    TextField("搜索书名或作者", text: $searchText)
                        .font(.system(size: 15))
                        .focused($isSearchFocused)
                        .submitLabel(.search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            dismissKeyboard()
                        }

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空搜索")
                    }

                    if !isSearchFocused && searchText.isEmpty {
                        Rectangle()
                            .fill(Color.primary.opacity(0.10))
                            .frame(width: 0.8, height: 15)
                            .padding(.horizontal, 2)

                        Button {
                            showWiFiTransfer = true
                        } label: {
                            Text("传书")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Wi-Fi 传书")
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(WeReadColors.searchPillBackground, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
                )

                if isSearchFocused || !searchText.isEmpty {
                    Button("取消") {
                        searchText = ""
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
            .animation(.easeOut(duration: 0.18), value: isSearchFocused || !searchText.isEmpty)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 8)
            .padding(.bottom, 14)

            // 2. Title + clean inline icon actions ("书架"  ...  ⊕导入  ⊙选择)
            HStack(alignment: .center, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(isManaging ? "已选 \(selectedBookIDs.count) 本" : "书架")
                        .font(EasyLibTypography.editorialHeading(size: 23, weight: .medium))
                        .foregroundStyle(WeReadColors.ink)

                    if !isManaging && todayReadingSeconds >= 60 {
                        Text("今日 \(ReadingStatsHelper.formatShortDuration(todayReadingSeconds))")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 8)

                if isManaging {
                    let allSelected = !displayedBooks.isEmpty && selectedBookIDs.count == displayedBooks.count
                    Button(allSelected ? "取消全选" : "全选") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if allSelected {
                            selectedBookIDs.removeAll()
                        } else {
                            selectedBookIDs = Set(displayedBooks.map(\.id))
                        }
                    }
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(.primary)

                    Button("完成") {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            isManaging = false
                            selectedBookIDs.removeAll()
                        }
                    }
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(WeReadColors.accent)
                } else {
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
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 15, weight: .regular))
                            Text("导入")
                                .font(.system(size: 14.5, weight: .regular))
                        }
                        .foregroundStyle(.primary.opacity(0.82))
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }

                    if !shelfBooks.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                isManaging = true
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 15, weight: .regular))
                                Text("选择")
                                    .font(.system(size: 14.5, weight: .regular))
                            }
                            .foregroundStyle(.primary.opacity(0.82))
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                settings.isGridMode.toggle()
                            }
                        } label: {
                            Image(systemName: settings.isGridMode ? "list.bullet" : "square.grid.3x3")
                                .font(.system(size: 14.5, weight: .regular))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(settings.isGridMode ? "切换列表视图" : "切换封面网格")
                    }
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                TapGesture().onEnded {
                    if isAnyKeyboardActive {
                        dismissKeyboard()
                    }
                }
            )
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, shelfBooks.isEmpty ? 10 : 12)

            // 3. Pure-text horizontal sort & filter strip (WeRead style: 默认 更新 进度 在读 未读 书名 ...)
            if !shelfBooks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 22) {
                        ForEach(availableTabs) { tab in
                            let isSelected = selectedTab == tab
                            Button {
                                if isAnyKeyboardActive {
                                    dismissKeyboard()
                                }
                                guard selectedTab != tab else { return }
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    selectedTab = tab
                                }
                            } label: {
                                Text(tab.title)
                                    .font(.system(size: 15.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? WeReadColors.accent : .secondary)
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                }
                .padding(.bottom, 10)
            }
        }
        .background(WeReadColors.shelfBackground)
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
                    Text("书架还是空的")
                        .font(EasyLibTypography.displayMedium)
                        .foregroundStyle(WeReadColors.ink)
                    Text("支持 EPUB、PDF、TXT 电子书，全部离线本地存储，\n像翻开纸质书一样安静阅读。")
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

    private var shelfContentView: some View {
        ScrollView {
            Group {
                if displayedBooks.isEmpty {
                    ContentUnavailableView.search(text: searchText.isEmpty ? selectedTab.title : searchText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 56)
                } else if settings.isGridMode {
                    LazyVGrid(columns: gridColumns, spacing: isRegularWidth ? 28 : 22) {
                        ForEach(displayedBooks) { book in
                            gridBookCell(book)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                } else if isRegularWidth {
                    LazyVGrid(columns: WeReadAdaptiveLayout.cardGridColumns(minWidth: 340, spacing: 14), spacing: 14) {
                        ForEach(displayedBooks) { book in
                            listBookRow(book)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(displayedBooks.enumerated()), id: \.element.id) { index, book in
                            listBookRow(book)
                            if index < displayedBooks.count - 1 {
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
                    HStack(alignment: .center, spacing: 4) {
                        if !isFinished {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondary.opacity(colorScheme == .dark ? 0.55 : 0.40))
                        }

                        Text(book.title)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    if showsProgressSubtitleInGrid {
                        Text(isFinished ? "已读完" : (started ? "已读 \(book.progressPercentageText)" : "未读"))
                            .font(.system(size: 11, weight: .regular).monospacedDigit())
                            .foregroundStyle(isFinished ? WeReadColors.bookmarkGold : .secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            bookContextMenu(book)
        }
    }

    private func listBookRow(_ book: Book) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        let started = isBookStarted(book)
        let isFinished = book.progress >= 0.999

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

            if !isManaging {
                Menu {
                    bookContextMenu(book)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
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
            bookContextMenu(book)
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
