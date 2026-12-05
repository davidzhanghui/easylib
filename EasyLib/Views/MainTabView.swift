import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct MainTabView: View {
    @Binding var incomingURL: URL?
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettings.self) private var settings

    @State private var selectedTab = 0
    @State private var toastMessage: String?

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                BookshelfView(toastMessage: $toastMessage)
                    .tabItem {
                        Label("书架", systemImage: "books.vertical")
                    }
                    .tag(0)

                OnlineLibraryView(toastMessage: $toastMessage)
                    .tabItem {
                        Label("文库", systemImage: "magazine")
                    }
                    .tag(1)

                AgentChatView(toastMessage: $toastMessage)
                    .tabItem {
                        Label("聊天", systemImage: "sparkles")
                    }
                    .tag(2)

                QuickNotesView(toastMessage: $toastMessage)
                    .tabItem {
                        Label("速记", systemImage: "square.and.pencil")
                    }
                    .tag(3)

                AllNotesView()
                    .tabItem {
                        Label("笔记", systemImage: "quote.bubble")
                    }
                    .tag(4)

                ProfileSettingsView(toastMessage: $toastMessage)
                    .tabItem {
                        Label("我的", systemImage: "person.crop.circle")
                    }
                    .tag(5)
            }
            .tint(Color("AccentColor"))

            if let message = toastMessage {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.84), in: Capsule())
                    .padding(.top, 64)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(99)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: toastMessage)
        .onChange(of: incomingURL) { _, newURL in
            guard let url = newURL else { return }
            incomingURL = nil
            Task {
                await handleExternalFile(url)
            }
        }
        .task {
            let count = await BookImportService.scanSharedFolders(modelContext: modelContext)
            if count > 0 {
                showToast("已从共享目录自动导入 \(count) 本电子书")
            }
        }
    }

    @MainActor
    private func handleExternalFile(_ url: URL) async {
        if url.pathExtension.lowercased() == "json" {
            do {
                let summary = try BackupService.restoreBackup(from: url, modelContext: modelContext)
                selectedTab = 5
                showToast(summary.summaryText)
            } catch {
                showToast("恢复备份失败：\(error.localizedDescription)")
            }
            return
        }

        do {
            let result = try await BookImportService.importBook(from: url, modelContext: modelContext)
            selectedTab = 0
            switch result {
            case .imported(let book, let restoredNote):
                if let restoredNote {
                    showToast("已导入《\(book.title)》（\(restoredNote)）")
                } else {
                    showToast("已导入《\(book.title)》")
                }
            case .duplicate(let book):
                showToast("《\(book.title)》已在书架中")
            }
        } catch {
            showToast("导入失败：\(error.localizedDescription)")
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(3.0))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

struct ProfileSettingsView: View {
    @Binding var toastMessage: String?
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettings.self) private var settings

    @Query private var rawBooks: [Book]
    @Query private var rawHighlights: [Highlight]
    @Query private var rawBookmarks: [Bookmark]
    @Query private var quickNotes: [QuickNote]
    @Query(sort: \ReadingSession.startedAt, order: .reverse) private var sessions: [ReadingSession]

    private var books: [Book] {
        rawBooks.filter { !$0.isLibraryArticle }
    }

    private var highlights: [Highlight] {
        rawHighlights.filter { !($0.book?.isLibraryArticle ?? false) }
    }

    private var bookmarks: [Bookmark] {
        rawBookmarks.filter { !($0.book?.isLibraryArticle ?? false) }
    }

    @State private var showWiFiSheet = false

    // Backup & Restore state
    @State private var exportDocument: BackupJSONDocument?
    @State private var exportFileName = BackupService.defaultBackupFileName()
    @State private var showBackupExporter = false
    @State private var showBackupImporter = false
    @State private var shareBackupURL: URL?
    @State private var restoreResultMessage: String?
    @State private var pendingCount = BackupService.pendingRestoreCount()

    private var totalReadingSeconds: Int {
        let fromSessions = sessions.reduce(0) { $0 + $1.durationSeconds }
        let fromBooks = books.reduce(0) { $0 + $1.readingSeconds }
        return max(fromSessions, fromBooks)
    }

    private var todayReadingSeconds: Int {
        ReadingStatsHelper.todaySeconds(from: sessions)
    }

    private var streakDays: Int {
        ReadingStatsHelper.streakDays(from: sessions)
    }

    private var totalThoughtsCount: Int {
        highlights.filter(\.hasNote).count
    }

    var body: some View {
        NavigationStack {
            List {
                // Hero Reading Stats & 7-Day Trend Card
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("今日阅读")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(ReadingStatsHelper.formatShortDuration(todayReadingSeconds))
                                    .font(.title2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary)
                            }

                            Spacer()

                            HStack(spacing: 4) {
                                Image(systemName: "flame.fill")
                                    .foregroundStyle(.orange)
                                Text("连续 \(streakDays) 天")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                        }

                        WeeklyReadingChartView(stats: ReadingStatsHelper.last7DaysStats(from: sessions))

                        Divider()

                        HStack(spacing: 12) {
                            statCard(value: "\(books.count)", label: "书架藏书")
                            statCard(value: ReadingStatsHelper.formatShortDuration(totalReadingSeconds), label: "累计阅读")
                            statCard(value: "\(highlights.count)", label: "划线")
                            statCard(value: "\(totalThoughtsCount)", label: "想法")
                        }
                    }
                    .padding(.vertical, 6)
                }

                // Recent Reading Sessions
                Section {
                    if sessions.isEmpty {
                        HStack {
                            Image(systemName: "clock")
                                .foregroundStyle(.secondary)
                            Text("开始阅读后，这里会自动记录每次阅读时长")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(sessions.prefix(4)) { session in
                            ReadingSessionRow(session: session)
                        }
                        NavigationLink {
                            ReadingHistoryView()
                        } label: {
                            HStack {
                                Text("查看全部 \(sessions.count) 次阅读记录")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color("AccentColor"))
                                Spacer()
                            }
                        }
                    }
                } header: {
                    Text("每次阅读记录")
                }

                // Backup & Restore (Reading Data Only)
                Section {
                    Button {
                        prepareExportToFiles()
                    } label: {
                        Label("导出备份到「文件」/ iCloud (.json)", systemImage: "square.and.arrow.up.on.square")
                    }

                    Button {
                        prepareShareBackup()
                    } label: {
                        Label("隔空投送 / 微信分享备份", systemImage: "paperplane")
                    }

                    Button {
                        showBackupImporter = true
                    } label: {
                        Label("从备份文件恢复 (.json)", systemImage: "arrow.counterclockwise.circle")
                    }

                    if pendingCount > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "clock.badge.checkmark")
                                .foregroundStyle(.orange)
                            Text("已有 \(pendingCount) 本书的历史进度与笔记暂存，重新导入原书后将自动挂回")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("数据备份与恢复")
                } footer: {
                    Text("备份阅读进度、划线想法、书签、每次阅读时长与速记（几十 KB，不含原书）。也可在电脑打开「Wi-Fi 传书」页面直接下载或拖入 .json 备份文件恢复。")
                }

                Section("导入与同步") {
                    Button {
                        showWiFiSheet = true
                    } label: {
                        Label("Wi-Fi 电脑网页传书 / 备份", systemImage: "wifi")
                    }

                    Button {
                        Task {
                            let count = await BookImportService.scanSharedFolders(modelContext: modelContext)
                            pendingCount = BackupService.pendingRestoreCount()
                            showToast(count > 0 ? "已导入 \(count) 本新书" : "共享目录暂无新电子书")
                        }
                    } label: {
                        Label("扫描 Finder / USB 共享文件", systemImage: "folder.badge.plus")
                    }
                }

                Section("默认阅读偏好") {
                    Picker("护眼底色", selection: Bindable(settings).theme) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }

                    Picker("翻页方式", selection: Bindable(settings).pageTurnMode) {
                        ForEach(PageTurnMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker("默认划线样式", selection: Bindable(settings).defaultHighlightStyle) {
                        ForEach(HighlightStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Picker("正文字体", selection: Bindable(settings).fontFamily) {
                        ForEach(ReaderFontFamily.allCases) { font in
                            Text(font.displayName).tag(font)
                        }
                    }
                }

                Section("存储与维护") {
                    NavigationLink {
                        AllBookmarksManagementView()
                    } label: {
                        HStack {
                            Label("书签管理", systemImage: "bookmark")
                            Spacer()
                            Text("\(bookmarks.count) 个")
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Text("已保存速记")
                        Spacer()
                        Text("\(quickNotes.count) 条")
                            .foregroundStyle(.secondary)
                    }

                    Button(role: .destructive) {
                        try? FileManager.default.removeItem(at: BookStoragePaths.epubCacheDirectory)
                        showToast("已清理 EPUB 解压缓存")
                    } label: {
                        Label("清理 EPUB 解压缓存", systemImage: "trash")
                    }
                }

                Section("关于轻阅 EasyLib") {
                    HStack {
                        Text("支持格式")
                        Spacer()
                        Text("EPUB · PDF · TXT")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("存储模式")
                        Spacer()
                        Text("纯本地沙盒（零云端依赖）")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("我的")
            .onAppear {
                pendingCount = BackupService.pendingRestoreCount()
            }
            .sheet(isPresented: $showWiFiSheet, onDismiss: {
                pendingCount = BackupService.pendingRestoreCount()
            }) {
                WiFiTransferView()
            }
            .sheet(item: Binding(
                get: { shareBackupURL.map { ShareFileItem(url: $0) } },
                set: { if $0 == nil { shareBackupURL = nil } }
            )) { item in
                ActivityShareSheet(items: [item.url])
            }
            .fileExporter(
                isPresented: $showBackupExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: exportFileName
            ) { result in
                switch result {
                case .success:
                    showToast("备份文件已保存")
                case .failure(let error):
                    showToast("导出失败：\(error.localizedDescription)")
                }
            }
            .fileImporter(
                isPresented: $showBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleRestoreImport(result)
            }
            .alert("备份恢复结果", isPresented: Binding(
                get: { restoreResultMessage != nil },
                set: { if !$0 { restoreResultMessage = nil } }
            )) {
                Button("好的", role: .cancel) { restoreResultMessage = nil }
            } message: {
                Text(restoreResultMessage ?? "")
            }
        }
    }

    private func prepareExportToFiles() {
        do {
            let data = try BackupService.exportBackupData(modelContext: modelContext)
            exportDocument = BackupJSONDocument(data: data)
            exportFileName = BackupService.defaultBackupFileName()
            showBackupExporter = true
        } catch {
            showToast("生成备份失败：\(error.localizedDescription)")
        }
    }

    private func prepareShareBackup() {
        do {
            shareBackupURL = try BackupService.createTemporaryBackupFile(modelContext: modelContext)
        } catch {
            showToast("生成备份失败：\(error.localizedDescription)")
        }
    }

    private func handleRestoreImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let summary = try BackupService.restoreBackup(from: url, modelContext: modelContext)
                pendingCount = BackupService.pendingRestoreCount()
                restoreResultMessage = summary.summaryText
            } catch {
                restoreResultMessage = "恢复失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            showToast("选择文件失败：\(error.localizedDescription)")
        }
    }

    private func statCard(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

private struct ShareFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
