<div align="center">
  <img src="docs/assets/app-icon.svg" width="112" height="112" alt="轻阅 EasyLib 图标" />
  <h1>轻阅 · EasyLib</h1>
  <p><strong>零外部 Swift 第三方依赖、纯本地隐私优先的原生 iOS 阅读与 AI 伴读工作台（SwiftUI + SwiftData）</strong></p>

  <p>
    <a href="README.md">English</a> &nbsp;·&nbsp;
    <a href="README_ZH.md"><strong>简体中文</strong></a> &nbsp;·&nbsp;
    <a href="https://davidzhanghui.github.io/easylib/">项目落地页（含 48 秒宣传片）</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/Platform-iOS%2017.0%2B-1978F0?style=flat-square&logo=apple" alt="iOS 17.0+" />
    <img src="https://img.shields.io/badge/Swift-5%20%7C%20SwiftUI%20%7C%20SwiftData-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/badge/Dependencies-零第三方%20Swift%20依赖-2EA866?style=flat-square" alt="零第三方 Swift 依赖" />
    <img src="https://img.shields.io/badge/Signing-支持免费%20Apple%20ID-F59E2D?style=flat-square" alt="支持免费 Apple ID" />
    <img src="https://img.shields.io/badge/Tests-34%20项单元测试-1978F0?style=flat-square" alt="34 项单元测试" />
    <img src="https://img.shields.io/badge/License-MIT-555555?style=flat-square" alt="MIT License" />
  </p>
</div>

---

## 为什么做「轻阅」？

市面上大多数电子书阅读器要么充斥开屏广告与社交干扰，要么把书籍、划线与笔记锁在云账号与会员体系里。**轻阅（EasyLib）** 围绕「在个人 iPhone / iPad 上安静读书、订阅文库、AI 伴读与随时记灵感」打造：

- **100% 本地存储与隐私掌控**：所有电子书、订阅缓存、划线、想法、书签、对话历史、语音速记与阅读记录均保存在本机沙盒（SwiftData + Documents），无需账号、无数据上报；AI 对话直接从设备请求你自己的模型服务商，不经过任何第三方中转服务器。
- **零外部 Swift 第三方依赖**：基于 Apple 原生框架（`SwiftUI`、`SwiftData`、`WebKit`、`PDFKit`、`Compression`、`Network`、`CryptoKit`、`Speech`、`AVFoundation`）构建，离线渲染公式与图表仅内置静态前端资源（KaTeX MIT、Mermaid）。拉下代码即可秒级编译，无需 CocoaPods 或 SPM 下载。
- **免费 Apple ID 友好**：不使用 CloudKit / 推送等付费开发者专属权限，普通免费个人 Apple ID 通过 Xcode 即可直接编译装进自己的 iPhone / iPad。

---

## 界面预览与 48 秒宣传片

<div align="center">
  <table>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/shelf.png" width="300" alt="轻阅书架" /><br />
        <sub><strong>书架与继续阅读</strong> — 格式筛选、搜索、实时进度与今日阅读时长</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/stats.png" width="300" alt="轻阅阅读统计" /><br />
        <sub><strong>阅读时长与趋势统计</strong> — 连续阅读天数、近 7 日柱状图与每次阅读记录</sub>
      </td>
    </tr>
  </table>
</div>

> **48 秒产品宣传片与交互沙盒**：访问 [项目落地页](https://davidzhanghui.github.io/easylib/)（或在本地直接打开 [`docs/index.html`](docs/index.html)），可观看最新 1080p 产品介绍视频（[`docs/assets/easylib-promo.mp4`](docs/assets/easylib-promo.mp4)）并在线试玩 7 套护眼底色、下拉书签、AI 公式/Mermaid 卡片与语音速记界面。

---

## 核心功能

### 1. 原生多格式阅读引擎
- **EPUB（2 & 3）**：纯 Swift 实现 ZIP 容器解析 + Apple `Compression` 原生 DEFLATE 流式解压，自动提取 OPF 元数据、封面图与 NCX/Nav 多级目录；内置**字符集自动规范化**（自动补齐缺失 meta 的 UTF-8 声明并将 GB18030/GBK 章节转码，彻底消除中文 EPUB 乱码）。
- **PDF**：基于 Apple `PDFKit` 原生渲染，支持大纲目录跳转、单页/连续滚动、护眼色调适配与页内原生高亮/下划线标注。
- **TXT 长篇小说深度优化**：自动识别 `UTF-8`、`UTF-16`、`UTF-32`、`GB18030`、`GBK`、`Big5` 编码，内置 64 KB 分块容错 GBK 解码，智能识别中英文卷/章/回标题，并对超长章节自动细分，翻页精准不偏移。
- **横竖屏精确对齐与无缝跨章**：支持左右分页（章末继续左滑自动无缝进入下一章，章首右滑返回上一章）与上下连续滚动，横竖屏旋转自动重算对齐当前页。

### 2. 在线文库订阅（「文库」Tab）
- **静态文库订阅与增量同步**：支持添加任意托管的 `catalog.json` 远程 EPUB 文库源，使用 HTTP `ETag` 增量拉取并支持多源切换与管理。
- **按年月分组与状态联动**：自动按发布年月折叠分组展示文章标题、作者、摘要与阅读预估时长，支持关键字搜索、未下载/已下载/已收藏筛选，并通过文件 `SHA-256` 与本地书架精准同步状态，一键下载即刻进入沉浸阅读。

### 3. 多模态 AI 伴读助手（「聊天」Tab）
- **三协议直连与多 Provider 管理**：原生支持 **OpenAI Chat Completions**、**OpenAI Responses** 与 **Anthropic Messages** 三种接口协议，可配置多个模型服务商、一键连通性测速与切换。
- **离线 KaTeX 数学公式与 Mermaid 图表**：基于仓库内置静态资源（`KaTeX` + `mermaid.min.js`）完全离线渲染行内公式（`$...$` / `\( ... \)`）、块级公式卡片（支持源码切换与复制）以及 Mermaid 流程图（支持全屏双指缩放预览）。
- **附件上下文注入与 200k 压缩**：支持发送图片（自动压缩编码）及 `.pdf` / `.txt` / `.md` 文件附件自动抽取文本注入对话；内置 200k Token 上下文估算与自动/手动压缩。
- **双模式联网检索与工具调用**：支持 **DeepSeek 原生联网搜索** 与 **通用 ReAct 工具循环**（`web_search` 最多 10 次 / `web_fetch` 最多 4 次预算控制，兼容思考模型 `reasoning_content` 保留）。
- **斜杠命令、侧滑多会话与语音交互**：支持 `/clear`、`/fork`（分叉当前对话）、`/compact` 快捷指令与侧滑多会话抽屉；支持 Apple 语音听写输入及 DeepSeek ASR / TTS 语音朗读；任意 AI 回复支持一键转存至「速记」。

### 4. 灵感与待办语音速记（「速记」Tab）
- **即时文字与声波语音听写**：底部常驻快捷输入栏，支持文字或实时声波语音转文字（`SpeechRecognizerService`），一键区分「灵感」与「待办任务」。
- **`#标签` 自动提取与导出**：自动解析文本中的 `#标签` 用于顶部筛选，支持待办完成打卡、编辑与批量导出为整洁 Markdown。

### 5. 7 套护眼底色、下拉丝带书签与全局笔记中心
- **7 套精选护眼底色**：纯净白（`#FFFFFF`）、象牙纸（`#FAF8F3`）、羊皮纸（`#F5EEDB`）、松烟绿（`#E1EDE2`）、海天青（`#E7F0F7`）、暖夜灰（`#272A2E`）、深夜黑（`#121315`），配合系统黑体 / 宋体 / 楷体与字号/行距/页边距/亮度调节。
- **下拉丝带书签与 4 色划线想法**：阅读时下拉页面即可添加或移除当前页琥珀书签丝带（下拉手势不触发重排或正文偏移，长章节精确按页匹配）；选中正文支持 4 色高亮 / 虚线下划线与想法批注。
- **全局笔记与书签管理中心**：在「笔记」Tab 与「更多 → 笔记 / 书签管理」中可跨书检索全部划线、想法与书签，支持点击直达原文及一键导出 Markdown。

### 6. 四种无痛传书（`:8089` 分块断点续传）与 JSON v2 备份挂回
- **局域网 Wi-Fi 电脑网页传书（端口 `8089`）**：内置 `NWListener` HTTP + Bonjour 服务，支持大文件多片分块断点续传（`POST /api/uploads/init` → 分片上传 → `complete` 校验）、实时进度条、取消与重试，并可在网页端一键下载或恢复备份。
- **更多导书渠道**：同时支持系统「文件」/ iCloud Drive 多选导入、AirDrop / 微信「用轻阅打开」、Mac 访达 USB 文件共享自动扫描入库。
- **本地 JSON v2 备份与 SHA-256 智能挂回**：导出/恢复涵盖全书阅读进度、划线、想法、书签、阅读时长历史及速记（向后兼容 v1 备份）；新设备先恢复 JSON、后导原书时，依托 `PendingRestore` 按文件 `SHA-256` 自动精准挂回所有数据。

---

## 技术架构

```mermaid
flowchart TB
    subgraph UI["SwiftUI 界面层（MainTabView）"]
        Shelf["BookshelfView<br/>书架 · 格式筛选 · 批量管理"]
        Lib["OnlineLibraryView<br/>文库订阅 · 年月折叠 · 收藏"]
        Chat["AgentChatView<br/>三协议 AI · 公式/Mermaid · 语音"]
        QN["QuickNotesView<br/>语音速记 · #标签 · 待办"]
        More["更多（Notes · Profile）<br/>全局笔记/书签 · 7日趋势 · 备份"]
    end

    subgraph Engine["原生引擎与离线渲染层"]
        Web["ReflowableWebReaderView<br/>WKWebView + JS Bridge<br/>EPUB / TXT 多栏分页与滚动"]
        PDF["PDFReaderEngineView<br/>Apple PDFKit + 原生标注"]
        Rich["ChatMathRenderer · ChatMarkdownView<br/>离线 KaTeX + Mermaid 渲染"]
    end

    subgraph Services["零第三方 Swift 服务层"]
        Import["BookImportService<br/>流式 SHA-256 · 去重入库"]
        Parsers["ZipArchive · EPUBParser<br/>TXTParser · PDFParser"]
        Feed["LibraryFeedService<br/>catalog.json · ETag 同步"]
        LLM["LLMChatService · DeepSeekAudioService<br/>SpeechRecognizerService"]
        WiFi["WiFiTransferServer<br/>NWListener :8089 分块断点续传"]
        Backup["BackupService<br/>JSON v2 导出 · PendingRestore"]
    end

    subgraph Storage["本地持久化层"]
        SD[("SwiftData<br/>Book · Highlight · Bookmark · ReadingSession · QuickNote · LibraryFeed")]
        FS[("App 沙盒 Documents<br/>Books/ · Covers/ · Chats/ · PendingRestore/")]
    end

    Shelf --> Web & PDF
    Lib --> Feed & Import & Web
    Chat --> LLM & Rich & QN
    More --> Backup & SD
    Shelf --> WiFi & Import
    WiFi --> Import & Backup
    Import --> Parsers & Backup & SD & FS
    Backup --> SD & FS
    Web & PDF --> SD
    QN --> SD
```

---

## 目录结构

```text
easylib/
├── EasyLib/
│   ├── App/
│   │   ├── EasyLibApp.swift            # App 入口、SwiftData 容器初始化、外部文件打开
│   │   ├── Info.plist                  # 文件关联（EPUB/PDF/TXT/JSON）、局域网与麦克风/语音识别声明
│   │   └── LaunchScreen.storyboard     # 全屏原生启动页
│   ├── Models/
│   │   ├── Book.swift                  # 书籍与订阅文章模型、沙盒路径管理
│   │   ├── Highlight.swift             # 划线与想法模型
│   │   ├── Bookmark.swift              # 书签模型
│   │   ├── ReadingSession.swift        # 单次阅读时长与进度记录模型
│   │   ├── ReaderSettings.swift        # 排版与主题设置持久化
│   │   ├── BookContentTypes.swift      # 7 套主题、4 色高亮、字体与公共枚举
│   │   ├── LibrarySubscription.swift   # 远程文库订阅 Feed 与收藏存储
│   │   ├── ChatModels.swift            # 三协议 Provider、会话、附件与配置存储
│   │   └── QuickNote.swift             # 速记灵感/待办模型
│   ├── Services/
│   │   ├── ZipArchive.swift            # 纯 Swift ZIP 解析 + Apple Compression 解压
│   │   ├── EPUBParser.swift            # EPUB 2/3 解析与中文编码自动规范化
│   │   ├── TXTParser.swift             # 多编码识别、GBK 容错解码与智能分章
│   │   ├── PDFParser.swift             # PDFKit 元数据、封面缩略图与大纲提取
│   │   ├── BookImportService.swift     # 流式 SHA-256 去重导入与共享目录扫描
│   │   ├── LibraryFeedService.swift    # 在线文库 catalog.json 拉取与状态机同步
│   │   ├── LLMChatService.swift        # 三协议流式 SSE、联网 ReAct、上下文压缩
│   │   ├── DeepSeekAudioService.swift  # DeepSeek ASR 录音转写与 TTS 朗读
│   │   ├── SpeechRecognizerService.swift # Apple 原生语音听写服务
│   │   ├── WiFiTransferServer.swift    # 内置 HTTP 服务（分块断点续传 + 备份网页）
│   │   └── BackupService.swift         # 版本化 JSON v2 备份、合并去重与智能挂回
│   ├── Readers/
│   │   ├── ReflowableWebReaderView.swift # WKWebView 重排阅读器、JS 划线与下拉书签
│   │   └── PDFReaderEngineView.swift     # PDFKit 阅读器、原生高亮与护眼滤镜
│   ├── Views/
│   │   ├── MainTabView.swift           # 主 Tab 框架与「我的」统计/备份页
│   │   ├── Bookshelf/                  # 书架、动态封面、Wi-Fi 传书页
│   │   ├── Library/                    # 在线文库浏览与订阅源管理
│   │   ├── Chat/                       # 多模态 AI 聊天、公式渲染、Mermaid 与模型配置
│   │   ├── QuickNotes/                 # 语音速记流与编辑器
│   │   ├── Notes/                      # 全局笔记与书签汇总及 Markdown 导出
│   │   ├── Profile/                    # 阅读历史与 7 日柱状图组件
│   │   ├── Common/                     # 公共输入组件
│   │   └── Reader/                     # 阅读容器、设置面板、目录抽屉、划线工具条、笔记编辑
│   ├── Resources/                      # 离线 KaTeX（css/js/fonts）、mermaid.min.js 与动图素材
│   └── Assets.xcassets/                # 1024x1024 应用图标与主题强调色
├── EasyLibTests/
│   └── EasyLibTests.swift              # 34 项核心单元测试（含真实 WKWebView 验证）
├── Design/
│   └── AppIcon.svg                     # 矢量应用图标源文件
├── docs/                               # 双语落地页（GitHub Pages / Cloudflare / Vercel）、截图、48s 视频与三比例封面
├── wrangler.jsonc                      # Cloudflare Workers 静态托管配置（./docs）
├── vercel.json                         # Vercel 静态部署配置（./docs）
├── project.yml                         # XcodeGen 工程配置
└── EasyLib.xcodeproj                   # 可直接双击打开的 Xcode 工程
```

---

## 快速开始（Xcode 真机安装）

### 环境要求
- macOS + **Xcode 16+**（iOS 17.0+ SDK）
- iPhone / iPad（**iOS 17.0+**）或 iOS 模拟器
- 可选：[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`，仅在增删源文件修改 `project.yml` 时需要）

### 安装步骤
1. **克隆仓库并打开工程**：
   ```bash
   git clone https://github.com/davidzhanghui/easylib.git
   cd easylib
   open EasyLib.xcodeproj
   ```
2. **配置个人签名（支持免费 Apple ID）**：
   - 在 Xcode 左侧选择 **EasyLib** 项目 → **Targets → EasyLib → Signing & Capabilities**。
   - 勾选 **Automatically manage signing**。
   - **Team** 选择你的 Apple ID（普通免费个人账号即可）。
   - 如提示 Bundle Identifier 冲突，将 `com.easylib.reader` 修改为任意唯一标识（例如 `com.yourname.easylib`）。
3. **编译安装到手机**：
   - 使用数据线连接 iPhone（开启无线调试后可无线运行），在顶部选择你的设备，按 **`⌘ + R`** 编译安装。
4. **首次信任证书**：
   - 首次使用免费账号安装后，在 iPhone 上前往 **设置 → 通用 → VPN 与设备管理** 信任你的开发者证书，即可正常打开使用。

> **关于免费 Apple ID 7 天有效期**：使用免费个人账号签名的 App 每 7 天会过期无法打开。过期后**切勿卸载 App**，直接连上 Mac（或同一 Wi-Fi 下）在 Xcode 中按一次 **`⌘ + R`** 覆盖安装即可秒续 7 天，书架上的所有书籍、订阅、划线、笔记、对话与阅读记录全部无损保留。

---

## 运行单元测试

项目内置 **34 项**自动化单元测试，覆盖 TXT/EPUB/PDF 解析与字符集修复、阅读器横竖屏分页对齐与下拉无偏移、在线文库订阅同步、三协议 AI 与 ReAct 工具预算、离线 KaTeX 公式渲染无残留、语音速记、Wi-Fi 分块断点续传以及 JSON v1/v2 备份挂回闭环：

```bash
xcodebuild test \
  -project EasyLib.xcodeproj \
  -scheme EasyLib \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

---

## 参与贡献

欢迎提交 Issue 与 Pull Request！请遵循以下项目约定：
1. 保持 **零外部 Swift 第三方依赖**（不引入 SPM / CocoaPods 包）。
2. 保持 **免费 Apple ID 兼容**（不引入需付费开发者账号的 Capability）。
3. 若增删了 Swift 或资源文件，请使用 `xcodegen generate` 重新生成工程（注意不要在 `project.yml` 中添加 `info:` 块覆盖 `EasyLib/App/Info.plist`）。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
