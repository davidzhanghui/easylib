# EasyLib 项目开发规范

## 项目定位
EasyLib（轻阅）是一款面向个人使用的 iOS 本地电子书阅读器，参考微信读书的极简交互体验，支持通过 Xcode 直接编译安装到个人 iPhone/iPad（兼容免费 Apple ID，无需付费开发者账号与 App Store 上架）。

## 技术栈与约束
- **最低系统版本**：iOS 17.0+
- **语言与框架**：Swift + SwiftUI + SwiftData + WebKit + PDFKit + Network + Compression + Security + Speech + AVFoundation
- **零外部第三方依赖**：不引入 SPM/CocoaPods 第三方库，确保离线秒级编译与跨 Xcode 版本稳定。
- **工程管理**：使用根目录 `project.yml`（XcodeGen）作为工程结构唯一定义源，修改文件结构后运行 `xcodegen generate` 重新生成 `EasyLib.xcodeproj`。

## 核心模块划分
- `EasyLib/App/`：`EasyLibApp.swift`（应用入口、`ModelContainerFactory` 容错备份与恢复）、`Info.plist`、`LaunchScreen.storyboard`。
- `EasyLib/Models/`：
  - SwiftData 实体：`Book`（含 `BookStoragePaths` 数据保护路径管理）、`Highlight`、`Bookmark`、`ReadingSession`、`QuickNote`、`LibraryFeed`。
  - 领域与配置模型：`ReaderSettings`、`BookContentTypes`、`ChatModels`（含 `ChatContextHelper`）、`LibrarySubscription`（含收藏夹状态）。
- `EasyLib/Services/`：
  - **电子书解析与导入**：`ZipArchive.swift`（原生 ZIP 解压器，含条目/体积/压缩比 zip-bomb 上限与路径边界校验）、`EPUBParser.swift`、`TXTParser.swift`、`PDFParser.swift`、`BookImportService.swift`、`CoverImageCache.swift`（封面降采样与 `NSCache` 缓存）。
  - **局域网 Wi-Fi 传书**：`WiFiTransferServer.swift`（`NWListener` 监听与一次性 6 位 PIN 鉴权）、`WiFiChunkedUploadManager.swift`（分片断点续传状态机）、`WiFiHTTPConnectionSession.swift`（HTTP/1.1 Keep-Alive 路由与前端页面服务，无通配符 CORS）。
  - **AI 对话与语音**：`ChatStore.swift`（对话/配置/附件持久化、防抖后台写盘、`sortedConversations` 缓存、私有目录与 Keychain 密钥迁移）、`KeychainStore.swift`（Apple `Security` 框架本机密钥存储）、`LLMChatService.swift` / `+Streaming.swift` / `+WebTools.swift`（OpenAI Chat/Responses & Anthropic Messages 三协议流式对话与联网工具）、`DeepSeekAudioService.swift`（TTS/ASR）、`SpeechRecognizerService.swift`（系统语音转写）。
  - **在线文库与备份**：`LibraryFeedService.swift`（文库目录订阅抓取与同步状态机）、`BackupService.swift`（阅读进度/笔记/书签/速记 JSON 导出、导入与自动重新挂载）。
- `EasyLib/Readers/`：
  - `ReflowableWebReaderView.swift` / `ReflowableWebReaderCoordinator.swift` / `ReflowableWebReaderNavigation.swift`：EPUB 与 TXT 共用的 `WKWebView` + JS Bridge 沉浸式阅读引擎（4 套护眼主题、字号/行距/字体调节、上下滚动与左右翻页、邻章预加载、多色高亮/波浪线与想法弹窗）。
  - `PDFReaderEngineView.swift`：基于 `PDFKit` 的原生 PDF 阅读引擎（划线/波浪下划线、护眼主题滤镜、目录与书签）。
- `EasyLib/Resources/`：离线前端与媒体资源（`reader_bridge.js`、`wifi_transfer.html`、`mermaid.min.js`、`KaTeX/`、`chat_mascot.gif`）。
- `EasyLib/Views/`：
  - `Common/`：`WeReadTheme.swift`（微信读书风格视觉令牌、卡片容器、下划线 Tab 栏、筛选胶囊与提示横幅）、`ScrollableTextField.swift`。
  - `Bookshelf/`：书架、封面组件（`BookCoverView`）、Wi-Fi 传书页（`WiFiTransferView`）。
  - `Reader/`：阅读器壳层（`ReaderContainerView`）、目录/笔记/书签抽屉、设置面板、划线操作栏与想法弹窗。
  - `Chat/`：`AgentChatView.swift` / `+Messages.swift` / `+Composer.swift` / `+Actions.swift`、`AgentChatComponents.swift`、`ChatMarkdownView.swift`（带解析缓存）、`ChatMathRenderer.swift`、`ChatInlineMath.swift`、`LLMSettingsSheet.swift`。
  - `Library/`：在线文库浏览（`OnlineLibraryView`）与订阅源管理（`ManageFeedsSheet`）。
  - `QuickNotes/`：语音/文字速记列表与编辑器（`QuickNotesView`、`QuickNoteEditorSheet`）。
  - `Notes/` 与 `Profile/`：全局笔记汇总（`AllNotesView`）、我的与阅读报告（`ProfileSettingsView`）、阅读历史统计（`ReadingHistoryView`）。

## 安全与代码约定
- **隐私与数据安全**：API Key 统一存于 `KeychainStore`（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），禁止明文落盘至 JSON 或 `Documents`；AI 聊天与附件存放于 `Application Support/AgentChat`（不在文件共享目录暴露）；书籍、封面、数据库与聊天数据启用 `completeUntilFirstUserAuthentication` 保护，缓存目录标记 `isExcludedFromBackup`。
- **并发与性能**：UI 与 SwiftData 写入统一在 `@MainActor` 执行，高频状态更新（阅读进度、流式聊天）采用防抖写盘；文件解压、大文本解析与磁盘写入在后台任务完成。
- 不启用需要付费开发者账号的 Capability（如 CloudKit、Push Notifications）。
- 新增或修改核心能力时，需在 `EasyLibTests` 补充对应单元测试并通过 `xcodebuild test` 验证。
