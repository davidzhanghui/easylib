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
  - `Common/`：`WeReadTheme.swift`（Claude Warm Editorial 暖纸陶土视觉令牌 `WeReadColors` / `EasyLibColors`、衬线展示排版 `EasyLibTypography`、UIKit 外观 `EasyLibThemeAppearance`、卡片容器、下划线 Tab 栏、筛选胶囊与暖炭提示横幅）、`ScrollableTextField.swift`。
  - `Bookshelf/`：书架、封面组件（`BookCoverView`）、Wi-Fi 传书页（`WiFiTransferView`）。
  - `Reader/`：阅读器壳层（`ReaderContainerView`）、目录/笔记/书签抽屉、设置面板、划线操作栏与想法弹窗。
  - `Chat/`：`AgentChatView.swift` / `+Messages.swift` / `+Composer.swift` / `+Actions.swift`、`AgentChatComponents.swift`、`ChatMarkdownView.swift`（带解析缓存）、`ChatMathRenderer.swift`、`ChatInlineMath.swift`、`LLMSettingsSheet.swift`。
  - `Library/`：在线文库浏览（`OnlineLibraryView`）与订阅源管理（`ManageFeedsSheet`）。
  - `QuickNotes/`：语音/文字速记列表与编辑器（`QuickNotesView`、`QuickNoteEditorSheet`）。
  - `Notes/` 与 `Profile/`：全局笔记汇总（`AllNotesView`）、我的与阅读报告（`ProfileSettingsView`）、阅读历史统计（`ReadingHistoryView`）。

## 视觉与主题规范（Claude Warm Editorial）
所有现有与**后续新增页面、弹窗、卡片及 Web 资源**必须统一遵循本项目的 **Claude Warm Editorial（暖纸陶土）** 主题，并自动跟随系统 Light / Dark 模式，禁止引入独立亮/暗切换或偏离该色系。

- **单一令牌源**：全局样式定义于 `EasyLib/Views/Common/WeReadTheme.swift` 与 `EasyLib/Assets.xcassets/AccentColor.colorset`，所有视图通过 `WeReadColors`（或别名 `EasyLibColors`）与 `EasyLibTypography` 取值，禁止在视图中散落硬编码色值或系统冷灰。
- **核心色板（Light 奶油暖纸 / Dark 暖炭夜色）**：
  - 主品牌色 `accent`：`#CC785C` / `#D98A6C`（按压态 `accentActive` `#A9583E` / `#C47254`），仅用于核心 CTA、Tab 选中、进度条与重点交互。
  - 页面画布 `pageBackground`（`shelfBackground`）：`#FAF9F5` / `#141311`（禁止纯白 `#FFFFFF` 或冷灰画布）。
  - 表层与卡片：`surfaceSoft`（`#F5F0E8` / `#1E1D1A`）、`cardBackground`（`#FDFCF9` / `#211F1C`）、`secondaryCardBackground`（`#EFE9DE` / `#2A2723`）、`surfaceCreamStrong`（`#E8E0D2` / `#332F2A`）。
  - 暖炭展示面：`surfaceDark`（`#181715` / `#100F0E`）、`surfaceDarkSoft`（`#1F1E1B` / `#181715`），用于 AI 代码块、划词操作条与 Toast 悬浮胶囊。
  - 文字与细线：`ink`（`#141413` / `#FAF9F5`）、`bodyText`（`#3D3D3A` / `#D8D4CA`）、`mutedText`（`#6C6A64` / `#9E9A92`）、`hairline`（`#E6DFD8` / `rgba(250,249,245,0.11)`）。
  - 辅助语义色：`accentTeal`（联网/TXT）、`warmAmber` / `bookmarkGold`（书签/灵感/连续阅读）、`freshGreen`（成功/完成）、`danger`（PDF/错误/危险操作/录音）。
- **禁用颜色**：禁止在 `EasyLib/Views/` 中出现系统高饱和彩虹色（`.blue`、`.purple`、`.indigo`、`.cyan`、`.mint`）及系统冷灰背景（`Color(.secondarySystemGroupedBackground)`、`Color(.tertiarySystemGroupedBackground)`、`Color(.tertiarySystemFill)`、`Color(.systemBackground)`）。
- **字体层级**：大标题（含导航栏 LargeTitle）、品牌名称、核心统计大数字、空状态标题与 Markdown H1/H2 使用 `EasyLibTypography` 衬线体（`.serif`，Regular/Medium）；正文、导航项、列表与按钮保持系统无衬线体；代码、百分比与访问码使用等宽字体（`.monospaced`）。
- **卡片与导航栏布局**：
  - 卡片优先采用「色块 + `hairline` 细边 + 极轻投影」，统一复用 `.weReadCard(...)`。
  - 禁止在 `NavigationStack` 与主 `ScrollView` 之间直接包裹 `GeometryReader`（如需测量容器宽度，将其放在 `.background` 中读取），避免破坏原生大标题折叠与滚动边距计算。
  - 导航栏 `scrollEdgeAppearance` 必须保持透明背景且不设置实色 `backgroundColor`，确保 iOS 26+ 原生大标题正常渲染。

## 安全与代码约定
- **隐私与数据安全**：API Key 统一存于 `KeychainStore`（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），禁止明文落盘至 JSON 或 `Documents`；AI 聊天与附件存放于 `Application Support/AgentChat`（不在文件共享目录暴露）；书籍、封面、数据库与聊天数据启用 `completeUntilFirstUserAuthentication` 保护，缓存目录标记 `isExcludedFromBackup`。
- **并发与性能**：UI 与 SwiftData 写入统一在 `@MainActor` 执行，高频状态更新（阅读进度、流式聊天）采用防抖写盘；文件解压、大文本解析与磁盘写入在后台任务完成。
- 不启用需要付费开发者账号的 Capability（如 CloudKit、Push Notifications）。
- 新增或修改核心能力时，需在 `EasyLibTests` 补充对应单元测试并通过 `xcodebuild test` 验证。
