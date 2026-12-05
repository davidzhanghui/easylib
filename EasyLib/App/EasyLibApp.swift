import SwiftData
import SwiftUI

@main
struct EasyLibApp: App {
    @State private var settings = ReaderSettings()
    @State private var incomingURL: URL?

    var sharedModelContainer: ModelContainer = {
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        }
        let schema = Schema([
            Book.self,
            Highlight.self,
            Bookmark.self,
            ReadingSession.self,
            QuickNote.self,
            LibraryFeed.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("无法初始化 SwiftData 存储容器: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            MainTabView(incomingURL: $incomingURL)
                .environment(settings)
                .onOpenURL { url in
                    incomingURL = url
                }
        }
        .modelContainer(sharedModelContainer)
    }
}
