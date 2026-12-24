import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ProfileSettingsView: View {
    @Binding var toastMessage: String?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(ReaderSettings.self) private var settings

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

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
    @State private var chatStorageTotalBytes: Int64 = ChatStore.shared.storageBreakdown().totalDiskBytes
    @State private var containerWidth: CGFloat = 0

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
        let useTwoColumnDashboard = isRegularWidth && containerWidth >= 820
        NavigationStack {
            ScrollView {
                Group {
                    if useTwoColumnDashboard {
                        VStack(spacing: 18) {
                            profileHeader

                            HStack(alignment: .top, spacing: 20) {
                                readingReportHeroCard
                                    .frame(maxWidth: 420)

                                VStack(spacing: 16) {
                                    metaphysicsEntrySection
                                    syncAndBackupSection
                                    readingPreferencesSection
                                    notesAndMaintenanceSection
                                }
                                .frame(maxWidth: .infinity)
                            }

                            footerInfo
                        }
                        .weReadReadableWidth(maxWidth: 1080)
                    } else {
                        VStack(spacing: 16) {
                            profileHeader
                            readingReportHeroCard
                            metaphysicsEntrySection
                            syncAndBackupSection
                            readingPreferencesSection
                            notesAndMaintenanceSection
                            footerInfo
                        }
                        .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.compactReadingFormMaxWidth)
                    }
                }
                .padding(.horizontal, WeReadAdaptiveLayout.horizontalPadding(isRegular: isRegularWidth))
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(
                WeReadColors.pageBackground
                    .overlay {
                        GeometryReader { geo in
                            Color.clear
                                .onAppear {
                                    containerWidth = geo.size.width
                                }
                                .onChange(of: geo.size.width) { _, newWidth in
                                    containerWidth = newWidth
                                }
                        }
                    }
            )
            .navigationTitle("我的")
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                pendingCount = BackupService.pendingRestoreCount()
                chatStorageTotalBytes = ChatStore.shared.storageBreakdown().totalDiskBytes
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

    // MARK: - Editorial Header & Reading Report Hero Card

    private var profileHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("我的")
                .font(EasyLibTypography.editorialHeading(size: 26, weight: .medium))
                .foregroundStyle(WeReadColors.ink)
            Spacer()
        }
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    private var readingReportHeroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("今日阅读")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Text(ReadingStatsHelper.formatShortDuration(todayReadingSeconds))
                        .font(EasyLibTypography.displayLarge.monospacedDigit())
                        .foregroundStyle(WeReadColors.ink)

                    if todayReadingSeconds == 0 {
                        Text("今天还没有阅读记录")
                            .font(.caption)
                            .foregroundStyle(WeReadColors.mutedText)
                    }
                }

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: streakDays > 0 ? "flame.fill" : "flame")
                        .font(.caption)
                        .foregroundStyle(streakDays > 0 ? WeReadColors.warmOrange : .secondary)
                    Text("连续阅读 \(streakDays) 天")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(streakDays > 0 ? WeReadColors.warmOrange : .secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    (streakDays > 0 ? WeReadColors.warmOrange : Color.secondary).opacity(0.12),
                    in: Capsule()
                )
            }

            let week = ReadingStatsHelper.last7DaysStats(from: sessions)
            if week.contains(where: { $0.minutes > 0 }) {
                WeeklyReadingChartView(stats: week)
            }

            Divider()

            HStack(spacing: 0) {
                statGridCell(value: "\(books.count)", label: "书架藏书")
                gridVerticalDivider
                statGridCell(value: ReadingStatsHelper.formatShortDuration(totalReadingSeconds), label: "累计阅读")
                gridVerticalDivider
                statGridCell(value: "\(highlights.count)", label: "划线")
                gridVerticalDivider
                statGridCell(value: "\(totalThoughtsCount)", label: "想法")
            }

            if !sessions.isEmpty {
                Divider()

                VStack(spacing: 10) {
                    ForEach(sessions.prefix(2)) { session in
                        ReadingSessionRow(session: session)
                    }

                    NavigationLink {
                        ReadingHistoryView()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption.weight(.semibold))
                            Text("查看全部 \(sessions.count) 次阅读记录")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(WeReadColors.accent)
                        .padding(.top, 2)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                NavigationLink {
                    ReadingHistoryView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("查看阅读记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .weReadCard(cornerRadius: 18, padding: 16)
    }

    private var gridVerticalDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 0.5, height: 28)
    }

    private func statGridCell(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Personal Metaphysics Entry

    private var metaphysicsEntrySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("私人命理空间")

            NavigationLink {
                MetaphysicsHomeView(toastMessage: $toastMessage)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        WeReadIconBadge(systemName: "circle.hexagongrid.fill", color: WeReadColors.accent, size: 36, cornerRadius: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("私人命理分析")
                                .font(EasyLibTypography.editorialHeading(size: 17, weight: .medium))
                                .foregroundStyle(WeReadColors.ink)
                            Text("本机管理档案，支持 AI 解读")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.mutedText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 6) {
                        ForEach(MetaphysicsSystem.allCases) { sys in
                            Text(sys.shortTitle)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(sys.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(sys.accentColor.opacity(0.11), in: Capsule())
                        }
                    }
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .weReadCard(cornerRadius: 16)
        }
    }

    // MARK: - Sync & Backup Section

    private var syncAndBackupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("传书与数据备份")

            VStack(spacing: 0) {
                Button {
                    showWiFiSheet = true
                } label: {
                    actionRow(
                        icon: "wifi",
                        color: WeReadColors.accent,
                        title: "Wi-Fi 电脑网页传书 / 备份",
                        subtitle: "局域网高速分片上传电子书或下载备份"
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                Button {
                    Task {
                        let count = await BookImportService.scanSharedFolders(modelContext: modelContext)
                        pendingCount = BackupService.pendingRestoreCount()
                        showToast(count > 0 ? "已导入 \(count) 本新书" : "共享目录暂无新电子书")
                    }
                } label: {
                    actionRow(
                        icon: "folder.badge.plus",
                        color: WeReadColors.freshGreen,
                        title: "扫描 Finder / USB 共享文件"
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                Button {
                    prepareExportToFiles()
                } label: {
                    actionRow(
                        icon: "square.and.arrow.up.on.square",
                        color: WeReadColors.accent,
                        title: "导出备份到「文件」/ iCloud (.json)"
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                Button {
                    prepareShareBackup()
                } label: {
                    actionRow(
                        icon: "paperplane.fill",
                        color: WeReadColors.accentTeal,
                        title: "隔空投送 / 微信分享备份"
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                Button {
                    showBackupImporter = true
                } label: {
                    actionRow(
                        icon: "arrow.counterclockwise.circle.fill",
                        color: WeReadColors.warmOrange,
                        title: "从备份文件恢复 (.json)"
                    )
                }
                .buttonStyle(.plain)

                if pendingCount > 0 {
                    rowDivider
                    HStack(spacing: 10) {
                        Image(systemName: "clock.badge.checkmark")
                            .font(.subheadline)
                            .foregroundStyle(WeReadColors.warmOrange)
                        Text("已有 \(pendingCount) 本书的历史进度与笔记暂存，重新导入原书后将自动挂回")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WeReadColors.warmOrange.opacity(0.08))
                }
            }
            .weReadCard(cornerRadius: 16)

            Text("备份包含阅读进度、划线想法、书签、每次阅读时长与速记（几十 KB，不含原书）。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }

    // MARK: - Reading Preferences Section

    private var readingPreferencesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("默认阅读偏好")

            VStack(spacing: 0) {
                preferenceMenuRow(
                    icon: "circle.lefthalf.filled",
                    color: WeReadColors.accentTeal,
                    title: "护眼底色",
                    currentText: settings.theme.displayName
                ) {
                    ForEach(ReaderTheme.allCases) { theme in
                        Button {
                            settings.theme = theme
                        } label: {
                            if settings.theme == theme {
                                Label(theme.displayName, systemImage: "checkmark")
                            } else {
                                Text(theme.displayName)
                            }
                        }
                    }
                }

                rowDivider

                preferenceMenuRow(
                    icon: "book.pages",
                    color: WeReadColors.accent,
                    title: "翻页方式",
                    currentText: settings.pageTurnMode.displayName
                ) {
                    ForEach(PageTurnMode.allCases) { mode in
                        Button {
                            settings.pageTurnMode = mode
                        } label: {
                            if settings.pageTurnMode == mode {
                                Label(mode.displayName, systemImage: "checkmark")
                            } else {
                                Text(mode.displayName)
                            }
                        }
                    }
                }

                rowDivider

                preferenceMenuRow(
                    icon: "highlighter",
                    color: WeReadColors.warmOrange,
                    title: "默认划线样式",
                    currentText: settings.defaultHighlightStyle.displayName
                ) {
                    ForEach(HighlightStyle.allCases) { style in
                        Button {
                            settings.defaultHighlightStyle = style
                        } label: {
                            if settings.defaultHighlightStyle == style {
                                Label(style.displayName, systemImage: "checkmark")
                            } else {
                                Text(style.displayName)
                            }
                        }
                    }
                }

                rowDivider

                preferenceMenuRow(
                    icon: "character",
                    color: WeReadColors.freshGreen,
                    title: "正文字体",
                    currentText: settings.fontFamily.displayName
                ) {
                    ForEach(ReaderFontFamily.allCases) { font in
                        Button {
                            settings.fontFamily = font
                        } label: {
                            if settings.fontFamily == font {
                                Label(font.displayName, systemImage: "checkmark")
                            } else {
                                Text(font.displayName)
                            }
                        }
                    }
                }
            }
            .weReadCard(cornerRadius: 16)
        }
    }

    // MARK: - Notes & Storage Maintenance Section

    private var notesAndMaintenanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("存储与维护")

            VStack(spacing: 0) {
                NavigationLink {
                    AllBookmarksManagementView()
                        .toolbar(.visible, for: .navigationBar)
                } label: {
                    HStack(spacing: 12) {
                        WeReadIconBadge(systemName: "bookmark.fill", color: WeReadColors.bookmarkGold)
                        Text("书签管理")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(bookmarks.count) 个")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                rowDivider

                HStack(spacing: 12) {
                    WeReadIconBadge(systemName: "lightbulb.fill", color: WeReadColors.warmOrange)
                    Text("已保存速记")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(quickNotes.count) 条")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                rowDivider

                NavigationLink {
                    ChatStorageManagementView(toastMessage: $toastMessage)
                } label: {
                    HStack(spacing: 12) {
                        WeReadIconBadge(systemName: "internaldrive.fill", color: WeReadColors.accentTeal)
                        Text("聊天存储与瘦身")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(chatStorageTotalBytes > 0 ? ByteCountFormatter.string(fromByteCount: chatStorageTotalBytes, countStyle: .file) : "0 KB")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                rowDivider

                Button(role: .destructive) {
                    try? FileManager.default.removeItem(at: BookStoragePaths.epubCacheDirectory)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    showToast("已清理 EPUB 解压缓存")
                } label: {
                    HStack(spacing: 12) {
                        WeReadIconBadge(systemName: "trash.fill", color: WeReadColors.danger)
                        Text("清理 EPUB 解压缓存")
                            .font(.subheadline)
                            .foregroundStyle(WeReadColors.danger)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .weReadCard(cornerRadius: 16)
        }
    }

    private var footerInfo: some View {
        VStack(spacing: 4) {
            Text("轻阅 EasyLib · 纯本地沙盒阅读（零云端依赖）")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text("支持格式：EPUB · PDF · TXT")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    // MARK: - Row Builders

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 56)
    }

    private func actionRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String? = nil
    ) -> some View {
        HStack(spacing: 12) {
            WeReadIconBadge(systemName: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func preferenceMenuRow<MenuContent: View>(
        icon: String,
        color: Color,
        title: String,
        currentText: String,
        @ViewBuilder menuContent: () -> MenuContent
    ) -> some View {
        HStack(spacing: 12) {
            WeReadIconBadge(systemName: icon, color: color)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer()
            Menu {
                menuContent()
            } label: {
                HStack(spacing: 4) {
                    Text(currentText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Backup Actions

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
