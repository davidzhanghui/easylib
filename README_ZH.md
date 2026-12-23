<div align="center">
  <img src="docs/assets/app-icon.svg" width="112" height="112" alt="轻阅 EasyLib 图标" />
  <h1>轻阅 · EasyLib</h1>
  <p><strong>零外部 Swift 第三方依赖、纯本地隐私优先的原生 iOS / iPadOS 阅读与 AI 伴读工作台（SwiftUI + SwiftData）</strong></p>

  <p>
    <a href="README.md">English</a> &nbsp;·&nbsp;
    <a href="README_ZH.md"><strong>简体中文</strong></a> &nbsp;·&nbsp;
    <a href="https://davidzhanghui.github.io/easylib/">项目落地页（含 48 秒宣传片）</a> &nbsp;·&nbsp;
    <a href="https://easylib.zkf15138.workers.dev/">Cloudflare 镜像</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/Platform-iOS%20%26%20iPadOS%2017%2B-CC785C?style=flat-square&logo=apple" alt="iOS & iPadOS 17+" />
    <img src="https://img.shields.io/badge/Swift-5%20%7C%20SwiftUI%20%7C%20SwiftData-A9583E?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/badge/Design-Claude%20Warm%20Editorial-FAF9F5?style=flat-square" alt="Claude Warm Editorial" />
    <img src="https://img.shields.io/badge/Dependencies-零第三方%20Swift%20依赖-2E8B57?style=flat-square" alt="零第三方 Swift 依赖" />
    <img src="https://img.shields.io/badge/Tests-91%20项单元测试-CC785C?style=flat-square" alt="91 项单元测试" />
    <img src="https://img.shields.io/badge/License-MIT-555555?style=flat-square" alt="MIT License" />
  </p>
</div>

---

## 为什么做「轻阅」？

市面上大多数电子书阅读器要么充斥开屏广告与社交干扰，要么把书籍、划线与笔记锁在云账号与会员体系里。**轻阅（EasyLib）** 以 **Claude Warm Editorial（暖纸陶土 `#FAF9F5` / `#141311` + `#CC785C`）** 为设计语言，在 iPhone 与 iPad 上打造安静、克制、纯本地的个人阅读与知识工作台：

- **100% 本地存储与隐私掌控**：所有电子书、订阅缓存、划线、想法、书签、LZFSE 压缩对话历史、语音速记、命理档案与阅读记录均保存在本机沙盒（SwiftData + Application Support），API Key 统一存于 Apple `Keychain`；AI 对话直接从设备请求你自己的模型服务商。
- **零外部 Swift 第三方依赖**：基于 Apple 原生框架（`SwiftUI`、`SwiftData`、`WebKit`、`PDFKit`、`Compression`、`Network`、`Security`、`CryptoKit`、`Speech`、`AVFoundation`）构建，仅内置离线前端资源（KaTeX MIT、Mermaid）。通过 XcodeGen 秒级生成工程与编译。
- **免费 Apple ID 友好**：不使用 CloudKit / 推送等付费开发者专属权限，普通免费个人 Apple ID 通过 Xcode 即可直接编译装进自己的 iPhone / iPad。

---

## 界面预览与 48 秒宣传片

<div align="center">
  <table>
    <tr>
      <td align="center" width="33%">
        <img src="docs/screenshots/shelf.png" width="240" alt="轻阅暖纸书架" /><br />
        <sub><strong>暖纸陶土书架</strong> — 微信读书式排版、多维筛选与实时进度</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/library.png" width="240" alt="轻阅在线文库与 AIHOT" /><br />
        <sub><strong>在线文库 &amp; RSS</strong> — AIHOT 日/周/月报与端侧编译 EPUB</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/chat.png" width="240" alt="轻阅四协议 AI 伴读" /><br />
        <sub><strong>四协议 AI 伴读</strong> — 悬浮切换模型、KaTeX 与 Mermaid</sub>
      </td>
    </tr>
    <tr>
      <td align="center" width="33%">
        <img src="docs/screenshots/notes.png" width="240" alt="轻阅速记" /><br />
        <sub><strong>语音速记</strong> — #标签提取、灵感与待办管理</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/stats.png" width="240" alt="轻阅阅读统计与我的" /><br />
        <sub><strong>我的与阅读统计</strong> — 7 日趋势、备份与命理入口</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/metaphysics.png" width="240" alt="轻阅私人命理空间" /><br />
        <sub><strong>私人命理空间</strong> — 六大术数本地排盘与 AI 解盘</sub>
      </td>
    </tr>
  </table>
</div>

> **48 秒产品宣传片与交互沙盒**：访问 [项目落地页](https://davidzhanghui.github.io/easylib/)（或在本地直接打开 [`docs/index.html`](docs/index.html)），可观看新版暖纸陶土 1080p 产品介绍视频（[`docs/assets/easylib-promo.mp4`](docs/assets/easylib-promo.mp4)）并在线体验 7 套语义化护眼主题、AIHOT/RSS 本地编 EPUB、四协议 AI 悬浮切模型与私人命理六大体系预览。

---

## 核心功能

### 1. WeRead 风格书架与 iPhone / iPad 双端阅读引擎
- **Claude Warm Editorial 暖纸陶土视觉体系**：全局统一 `WeReadTheme.swift` 令牌源与全新重绘的应用图标，自动跟随系统 Light / Dark（`#FAF9F5` / `#141311` + `#CC785C`），搭配衬线展示字体与极简卡片层级。
- **全量 iPad 大屏布局适配**：在 Regular 宽度下自动切换可折叠侧栏导轨（`WeReadSidebarRail`），书架、阅读器、文库与 AI 聊天全面适配分栏大屏。
- **多格式阅读引擎（EPUB / PDF / TXT）**：
  - **EPUB（2 & 3）**：纯 Swift ZIP 解析（含条目/体积/压缩比 Zip-bomb 防护）+ `Compression` 流式解压、OPF 元数据/封面提取与中文编码自动规范化。
  - **PDF**：原生 `PDFKit` 渲染、大纲目录、护眼滤镜与原生高亮/波浪下划线。
  - **TXT 长篇小说优化**：自动识别 `UTF-8`/`UTF-16`/`UTF-32`/`GB18030`/`GBK`/`Big5`，64 KB 分块容错解码、智能分章与超长章节细分。
- **阅读器交互升级**：平滑跨章滚动与底部进度条（Scrubber）、图片灯箱预览、邻章延迟预加载与进度防抖落盘、下拉丝带书签及 4 色暖调荧光笔/波浪线标注。
- **7 套语义化护眼底色**：纯净白（`#FFFFFF`）、奶油纸（`#FAF9F5`）、羊皮纸（`#F5EEDB`）、松烟绿（`#E1EDE2`）、海天青（`#E7F0F7`）、暖夜灰（`#252320`）、深夜黑（`#181715`）。

### 2. 在线文库、AIHOT 简报与通用 RSS / Atom（「文库」Tab）
- **AIHOT Digest API 适配器**：原生适配 AIHOT **日报 / 周报 / 月报** Tab 切换与期数徽章卡片（`AIHOTFeedAdapter.swift`）。
- **通用 RSS / Atom & RSSHub 订阅**：自动识别查询参数型 Feed 与 RSSHub 链接（无需手动补 `catalog.json`），兼容静态 `catalog.json` 源。
- **端侧本地 EPUB 编译引擎（`LocalEPUBBuilder`）**：把任意 RSS / AIHOT 文章实时在手机本地打包成标准 EPUB 电子书，直入书架享受原生排版、划线与书签。
- **智能刷新与排序**：按源过期自动刷新 + 下拉强制重载，支持按「最新入库 / 原文发布」排序，已删文章软删除与恢复，并通过文件 `SHA-256` 与本地书架状态同步。

### 3. 四协议多模态 AI 伴读助手（「聊天」Tab）
- **四协议直连 & Provider 多模型管理**：原生支持 **OpenAI Chat Completions**、**OpenAI Responses**、**Anthropic Messages** 与 **Google Gemini** 四种接口协议；支持单个 Provider 下配置多个模型、MiniMax 中国大陆/海外端点、分栏式 LLM 设置页与聊天内**悬浮模型选择器**。
- **安全密钥与高效本地存储**：API Key 统一加密存放于 Apple **`KeychainStore`**（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`）；聊天记录采用**按会话 LZFSE 压缩懒加载**、外部附件 Blob 存储、空草稿延迟落盘与保留策略清理（`ChatStorageEngine` / `ChatStorageManagementView`）。
- **离线 KaTeX 公式与 Mermaid 图表**：离线渲染行内/块级 LaTeX 数学公式与 Mermaid 流程图（支持全屏双指缩放预览）。
- **附件上下文、200k 压缩、联网工具与语音**：支持图片及 `.pdf`/`.txt`/`.md` 附件文本抽取、200k 上下文估算压缩、DeepSeek 原生联网搜索与通用 ReAct 工具循环（保留 `reasoning_content`）、斜杠命令（`/clear`、`/fork`、`/compact`）、Apple 听写与 DeepSeek ASR/TTS，以及一键转存「速记」。

### 4. 灵感与待办语音速记（「速记」Tab）
- 底部常驻快捷输入栏，支持文字或实时声波语音听写（`SpeechRecognizerService`），一键区分「灵感」与「任务」，自动提取 `#标签` 筛选并导出整洁 Markdown。

### 5. 私人命理空间（「我的」→ 私人命理分析，可钉入底栏 Tab）
- **纯本地精准排盘引擎与隐私隔离档案**：无需联网即可排盘，支持开关 `easylib.metaphysics.pinnedTab` 将「命理」钉入主导航栏。
- **六大传统术数体系 + 黄历**：内置 **八字命理**（四柱干支、十神神煞、大运流年）、**紫微斗数**（十二宫星曜、四化飞星、三方四正）、**周易六十四卦**（大衍蓍草、本变互错综、卦辞象传）、**梅花易数**（体用生克、先天起卦）、**六爻纳甲**（京房八宫、六亲六神伏神）、**奇门遁甲**（时家转盘、三奇八门九星八神）以及中国传统黄历。
- **AI 深度解盘**：可直接调用已配置的四协议大模型对当前盘面进行结构化深度解读（`MetaphysicsAIAnalysisSheet`）。

### 6. 局域网 Wi-Fi 传书（`:8089`）与 JSON v2 备份挂回
- **分块断点续传 + 一次性 PIN 鉴权**：内置 `NWListener` HTTP + Bonjour 服务，支持一次性 6 位 PIN 鉴权、分片断点续传、取消/重试及网页端一键备份下载与恢复；同时支持「文件」/ iCloud Drive、AirDrop 与 Mac 访达 USB 共享。
- **JSON v2 备份与 SHA-256 智能挂回**：覆盖阅读进度、划线、想法、书签、阅读历史与速记；新设备先恢复 JSON 后导原书时依托 `PendingRestore` 按文件 `SHA-256` 自动精准挂回。

---

## 技术架构

```mermaid
flowchart TB
    subgraph UI["SwiftUI 界面层（MainTabView · iPhone / iPad 自适应）"]
        Shelf["BookshelfView<br/>暖纸书架 · 多维筛选 · 批量管理"]
        Lib["OnlineLibraryView<br/>AIHOT 日周月报 · RSS/Atom · 收藏"]
        Chat["AgentChatView<br/>四协议 AI · 悬浮切模型 · 公式/Mermaid"]
        QN["QuickNotesView<br/>语音速记 · #标签 · 待办"]
        Meta["MetaphysicsHomeView<br/>八字 / 紫微 / 周易 / 梅花 / 六爻 / 奇门"]
        More["Notes & Profile<br/>全局笔记 · 7日趋势 · 存储与备份"]
    end

    subgraph Engine["原生引擎与离线渲染层"]
        Web["ReflowableWebReaderView<br/>WKWebView + JS Bridge · 7套语义主题"]
        PDF["PDFReaderEngineView<br/>Apple PDFKit + 原生标注"]
        Rich["ChatMathRenderer · ChatMarkdownView<br/>离线 KaTeX + Mermaid"]
        EpubB["LocalEPUBBuilder<br/>端侧 RSS / AIHOT → EPUB"]
    end

    subgraph Services["零第三方 Swift 服务层"]
        Import["BookImportService · ZipArchive<br/>EPUB / TXT / PDF 解析 · Zip-bomb 防护"]
        Feed["LibraryFeedService<br/>AIHOTFeedAdapter · RSSFeedParser"]
        LLM["LLMChatService (4 Protocols)<br/>DeepSeekAudio · SpeechRecognizer"]
        MetaE["Metaphysics 引擎群<br/>BaZi · ZiWei · IChing · LiuYao · QiMen · Almanac"]
        WiFi["WiFiTransferServer :8089<br/>6 位 PIN · 分块断点续传"]
        Backup["BackupService · KeychainStore<br/>JSON v2 · PendingRestore"]
    end

    subgraph Storage["本地安全持久化层"]
        SD[("SwiftData<br/>Book · Highlight · Bookmark · ReadingSession · QuickNote · LibraryFeed")]
        CS[("ChatStorageEngine<br/>Application Support/AgentChat · LZFSE 压缩")]
        KC[("Apple Keychain<br/>API Keys")]
        FS[("App 沙盒<br/>Books/ · Covers/ · PendingRestore/")]
    end

    Shelf --> Web & PDF
    Lib --> Feed & EpubB & Import & Web
    Chat --> LLM & Rich & CS & KC & QN
    Meta --> MetaE & LLM
    More --> Backup & CS & SD
    Shelf --> WiFi & Import
    WiFi --> Import & Backup
    Import --> Backup & SD & FS
```

---

## 目录结构

```text
easylib/
├── EasyLib/
│   ├── App/
│   │   ├── EasyLibApp.swift            # App 入口、ModelContainerFactory 容错恢复
│   │   ├── Info.plist                  # 文件关联、局域网与麦克风/语音识别声明
│   │   └── LaunchScreen.storyboard     # 原生启动页
│   ├── Models/
│   │   ├── Book.swift / Highlight.swift / Bookmark.swift / ReadingSession.swift
│   │   ├── ReaderSettings.swift / BookContentTypes.swift / QuickNote.swift
│   │   ├── LibrarySubscription.swift   # 订阅源、排序与收藏模型
│   │   ├── ChatModels.swift            # 四协议 Provider、多模型与会话配置
│   │   └── Metaphysics/                # 六大术数与档案模型
│   ├── Services/
│   │   ├── ZipArchive.swift / EPUBParser.swift / TXTParser.swift / PDFParser.swift
│   │   ├── BookImportService.swift / CoverImageCache.swift
│   │   ├── LibraryFeedService.swift / AIHOTFeedAdapter.swift / RSSFeedParser.swift
│   │   ├── LocalEPUBBuilder.swift      # 端侧文章自动编译标准 EPUB
│   │   ├── KeychainStore.swift         # Apple Keychain 密钥安全存储
│   │   ├── ChatStore.swift / ChatStorageEngine.swift / ChatArtifactExportService.swift
│   │   ├── LLMChatService*.swift / LLMModelCatalogService.swift
│   │   ├── DeepSeekAudioService.swift / SpeechRecognizerService.swift
│   │   ├── WiFiTransferServer.swift / WiFiChunkedUploadManager.swift / WiFiHTTPConnectionSession.swift
│   │   ├── BackupService.swift
│   │   └── Metaphysics/                # 八字、紫微、周易/梅花、六爻、奇门与黄历引擎
│   ├── Readers/                        # WKWebView 重排阅读器 + PDFKit 原生阅读器
│   ├── Views/
│   │   ├── MainTabView.swift           # iPhone 底栏 / iPad 侧栏自适应导航
│   │   ├── Common/WeReadTheme.swift    # Claude Warm Editorial 单一设计令牌源
│   │   ├── Bookshelf/                  # 书架、封面、Wi-Fi 传书页
│   │   ├── Library/                    # 在线文库、AIHOT 日周月报、RSS 订阅管理
│   │   ├── Chat/                       # 四协议 AI 对话、悬浮切模型、公式/Mermaid 与分栏设置
│   │   ├── Metaphysics/                # 六大体系排盘视图与 AI 解盘弹窗
│   │   ├── QuickNotes/ / Notes/ / Profile/ / Reader/
│   ├── Resources/                      # 离线 KaTeX、mermaid.min.js、reader_bridge.js、wifi_transfer.html
│   └── Assets.xcassets/                # 全新暖纸陶土应用图标与主题强调色
├── EasyLibTests/
│   ├── EasyLibTests.swift              # 79 项阅读/订阅/AI/备份/安全单元测试
│   └── MetaphysicsTests.swift          # 12 项术数排盘单元测试
├── Design/AppIcon.svg                  # 矢量应用图标源文件
├── docs/                               # 暖纸陶土双语落地页、实机截图、48s 宣传片与三比例封面
├── wrangler.jsonc / vercel.json        # Cloudflare Workers & Vercel 静态部署配置
└── project.yml                         # XcodeGen 工程唯一定义源（EasyLib.xcodeproj 不纳入 Git）
```

---

## 快速开始（XcodeGen + Xcode 真机安装）

### 环境要求
- macOS + **Xcode 16+**（iOS 17.0+ SDK）
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**（`brew install xcodegen`）—— 仓库不再跟踪生成的 `EasyLib.xcodeproj`
- iPhone / iPad（**iOS 17.0+**）或 iOS 模拟器

### 安装步骤
1. **克隆仓库并生成 Xcode 工程**：
   ```bash
   git clone https://github.com/davidzhanghui/easylib.git
   cd easylib
   brew install xcodegen   # 若未安装
   xcodegen generate
   open EasyLib.xcodeproj
   ```
2. **配置个人签名（支持免费 Apple ID）**：
   - 在 Xcode 左侧选择 **EasyLib** → **Targets → EasyLib → Signing & Capabilities**。
   - 勾选 **Automatically manage signing**，**Team** 选择你的免费个人 Apple ID。
   - 如提示 Bundle Identifier 冲突，将 `com.easylib.reader` 改为任意唯一标识。
3. **编译安装到手机**：
   - 连接 iPhone/iPad 按 **`⌘ + R`** 编译安装；免费账号首次运行请在手机 **设置 → 通用 → VPN 与设备管理** 信任开发者证书。

> **关于免费 Apple ID 7 天有效期**：过期后**切勿卸载 App**，直接连上 Mac 在 Xcode 按 **`⌘ + R`** 覆盖安装即可续期，所有本地书籍、订阅、划线、笔记、对话与命理档案无损保留。

---

## 运行单元测试

项目包含 **91 项**自动化单元测试（79 项 `EasyLibTests` + 12 项 `MetaphysicsTests`，含 1 项环境跳过，实测 0 失败）：

```bash
xcodegen generate
xcodebuild test \
  -project EasyLib.xcodeproj \
  -scheme EasyLib \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

---

## 「轻」系列效率家族 · [Easy Series](https://easy-series.zkf15138.workers.dev/)

| 产品 | 中文名 | 定位说明 | 仓库地址 |
|---|---|---|---|
| **EasyLib** | **轻阅** | **零第三方 Swift 依赖的 iOS/iPadOS 电子书阅读、RSS/AIHOT 与 AI 伴读工作台（本仓库）** | **[davidzhanghui/easylib](https://github.com/davidzhanghui/easylib)** |
| **EasyBook** | 轻书 | 42 本经典、777 篇问题导向深度拆书静态文库 | [davidzhanghui/easybook](https://github.com/davidzhanghui/easybook) |
| **EasyGame** | 轻游 | 31 款零依赖经典小游戏合集（Web & Tauri v2 桌面端） | [davidzhanghui/easygame](https://github.com/davidzhanghui/easygame) |
| **EasyMail** | 轻邮 | 本地优先的多账号原生桌面邮件客户端（Rust + GPUI） | [davidzhanghui/easymail](https://github.com/davidzhanghui/easymail) |
| **EasyBar** | 轻吧 | macOS 划词工具条与十二合一桌面工作台（Pure Swift） | [davidzhanghui/easybar](https://github.com/davidzhanghui/easybar) |
| **EasyLark** | 轻雀 | 纯本地块级文档编辑器，集成画板、草图、电子表格与多维表 | [davidzhanghui/easylark](https://github.com/davidzhanghui/easylark) |

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
