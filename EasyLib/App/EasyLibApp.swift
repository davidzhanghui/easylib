import SwiftData
import SwiftUI

enum ModelContainerFactory {
    struct Result {
        let container: ModelContainer
        let recoveryNotice: String?
    }

    static var appSchema: Schema {
        Schema([
            Book.self,
            Highlight.self,
            Bookmark.self,
            ReadingSession.self,
            QuickNote.self,
            LibraryFeed.self
        ])
    }

    static func makeContainer(storeURL: URL? = nil) -> Result {
        let appSupport = BookStoragePaths.applicationSupportDirectory
        let schema = appSchema
        let targetConfig: ModelConfiguration = {
            if let storeURL {
                return ModelConfiguration(schema: schema, url: storeURL)
            }
            return ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        }()

        // 1. Primary path: open persistent store normally
        if let container = try? ModelContainer(for: schema, configurations: [targetConfig]) {
            protectStoreFiles(at: targetConfig.url)
            return Result(container: container, recoveryNotice: nil)
        }

        // 2. Fallback: back up incompatible/corrupted store files before rebuilding cleanly
        let backupFolderName = backupStoreFiles(at: targetConfig.url, under: appSupport)
        removeStoreFiles(at: targetConfig.url)

        if let rebuilt = try? ModelContainer(for: schema, configurations: [targetConfig]) {
            protectStoreFiles(at: targetConfig.url)
            let notice = backupFolderName.map {
                "检测到本地数据库版本不兼容或损坏，已自动将旧库备份至 Application Support/StoreBackups/\($0) 并重建数据库。你可通过「设置 → 恢复备份」导入之前的 JSON 备份。"
            } ?? "检测到本地数据库异常，已安全重建数据库。你可通过「设置 → 恢复备份」恢复数据。"
            return Result(container: rebuilt, recoveryNotice: notice)
        }

        // 3. Last resort: in-memory store so the app launches safely instead of crashing
        let memoryConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        do {
            let memContainer = try ModelContainer(for: schema, configurations: [memoryConfig])
            return Result(
                container: memContainer,
                recoveryNotice: "当前存储空间不足或无法写入本地数据库，应用已以临时内存模式启动（退出后变更不会保存），请清理手机空间后重启。"
            )
        } catch {
            preconditionFailure("无法初始化内存兜底存储容器: \(error)")
        }
    }

    private static func storeCompanionURLs(for baseURL: URL) -> [URL] {
        [
            baseURL,
            URL(fileURLWithPath: baseURL.path + "-wal"),
            URL(fileURLWithPath: baseURL.path + "-shm")
        ]
    }

    private static func protectStoreFiles(at baseURL: URL) {
        let fm = FileManager.default
        for url in storeCompanionURLs(for: baseURL) where fm.fileExists(atPath: url.path) {
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        }
    }

    @discardableResult
    static func backupStoreFiles(at baseURL: URL, under appSupport: URL) -> String? {
        let fm = FileManager.default
        let existing = storeCompanionURLs(for: baseURL).filter { fm.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return nil }

        let backupsRoot = appSupport.appendingPathComponent("StoreBackups", isDirectory: true)
        BookStoragePaths.prepareProtectedDirectory(backupsRoot, excludeFromBackup: false)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let folderName = "store-backup-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(6))"
        let backupDir = backupsRoot.appendingPathComponent(folderName, isDirectory: true)
        BookStoragePaths.prepareProtectedDirectory(backupDir, excludeFromBackup: false)

        for src in existing {
            let dst = backupDir.appendingPathComponent(src.lastPathComponent)
            try? fm.copyItem(at: src, to: dst)
        }
        return folderName
    }

    private static func removeStoreFiles(at baseURL: URL) {
        let fm = FileManager.default
        for url in storeCompanionURLs(for: baseURL) where fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: url)
        }
    }
}

@main
struct EasyLibApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = ReaderSettings()
    @State private var incomingURL: URL?
    @State private var storeRecoveryAlertMessage: String?

    private let containerResult: ModelContainerFactory.Result

    init() {
        EasyLibThemeAppearance.configureUIKit()
        let result = ModelContainerFactory.makeContainer()
        self.containerResult = result
        _storeRecoveryAlertMessage = State(initialValue: result.recoveryNotice)
    }

    var body: some Scene {
        WindowGroup {
            MainTabView(incomingURL: $incomingURL)
                .environment(settings)
                .onOpenURL { url in
                    incomingURL = url
                }
                .alert(
                    "存储已自动恢复",
                    isPresented: Binding(
                        get: { storeRecoveryAlertMessage != nil },
                        set: { if !$0 { storeRecoveryAlertMessage = nil } }
                    )
                ) {
                    Button("我知道了", role: .cancel) {
                        storeRecoveryAlertMessage = nil
                    }
                } message: {
                    Text(storeRecoveryAlertMessage ?? "")
                }
        }
        .modelContainer(containerResult.container)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .inactive {
                ChatStore.shared.flushPendingSaves()
            }
        }
    }
}
