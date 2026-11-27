<div align="center">
  <img src="docs/assets/app-icon.svg" width="112" height="112" alt="轻阅 EasyLib 图标" />
  <h1>轻阅 · EasyLib</h1>
  <p><strong>零第三方依赖、纯本地隐私优先的原生 iOS 电子书阅读器（SwiftUI + SwiftData）</strong></p>

  <p>
    <a href="README.md">English</a> &nbsp;·&nbsp;
    <a href="README_ZH.md"><strong>简体中文</strong></a> &nbsp;·&nbsp;
    <a href="https://davidzhanghui.github.io/easylib/">项目落地页</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/Platform-iOS%2017.0%2B-1978F0?style=flat-square&logo=apple" alt="iOS 17.0+" />
    <img src="https://img.shields.io/badge/Swift-5%20%7C%20SwiftUI%20%7C%20SwiftData-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/badge/Dependencies-零第三方依赖-2EA866?style=flat-square" alt="零第三方依赖" />
    <img src="https://img.shields.io/badge/Signing-支持免费%20Apple%20ID-F59E2D?style=flat-square" alt="支持免费 Apple ID" />
    <img src="https://img.shields.io/badge/License-MIT-555555?style=flat-square" alt="MIT License" />
  </p>
</div>

---

## 为什么做「轻阅」？

市面上大多数电子书阅读器要么充斥开屏广告与社交干扰，要么必须登录云账号、受限于网盘或订阅会员。**轻阅（EasyLib）** 是为「只想在自己 iPhone / iPad 上安静读书」的人打造的个人原生阅读器：

- **100% 本地存储与隐私保护**：所有电子书、划线、想法、书签与阅读记录均保存在本机沙盒（SwiftData + Documents），无需账号、无广告、无数据上报。
- **零外部第三方依赖**：完全基于 Apple 原生框架（`SwiftUI`、`SwiftData`、`WebKit`、`PDFKit`、`Compression`、`Network`、`CryptoKit`）构建。拉下代码即可直接编译，无需等待 CocoaPods 或 SPM 下载。
- **免费 Apple ID 友好**：不使用 CloudKit / 推送等付费开发者专属权限，普通免费个人 Apple ID 通过 Xcode 即可直接编译装进自己的 iPhone / iPad。

---

## 界面预览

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

> **产品宣传片与交互体验**：访问 [项目落地页](https://davidzhanghui.github.io/easylib/)（或在本地直接打开 [`docs/index.html`](docs/index.html)），可观看完整产品介绍视频并在线体验 7 套护眼阅读主题与下拉书签效果。

---

## 核心功能

### 1. 原生多格式解析引擎
- **EPUB（2 & 3）**：纯 Swift 实现 ZIP 容器解析 + Apple `Compression` 原生 DEFLATE 流式解压，自动提取 OPF 元数据、封面图、NCX/Nav 多级目录并流畅重排。
- **PDF**：基于 Apple `PDFKit` 原生渲染，支持大纲目录跳转、单页/连续滚动、护眼色调适配与页内原生高亮/下划线标注。
- **TXT 长篇小说深度优化**：自动识别 `UTF-8`、`UTF-16`、`UTF-32`、`GB18030`、`GBK`、`Big5` 编码，内置 64 KB 分块容错 GBK 解码（避免坏字节导致整本空白），智能识别中英文卷/章/回标题，并对超过 `15,000` 字的超长章节自动细分，翻页精准不偏移。

### 2. 四种无痛传书方式
| 导入方式 | 使用说明 |
| --- | --- |
| **系统「文件」/ iCloud Drive** | 书架右上角 `+` →「从文件导入」，支持多选 `.epub` / `.pdf` / `.txt`。 |
| **AirDrop / 微信「用轻阅打开」** | 在任意 App 分享电子书并选择「轻阅」，即刻自动导入。 |
| **局域网 Wi-Fi 电脑网页传书** | 内置 `NWListener` HTTP 服务（端口 `8089`），电脑浏览器打开局域网地址即可拖拽传书或恢复 `.json` 备份，支持实时进度条、取消与重试。 |
| **Mac 访达 USB 文件共享** | 连接 Mac 后拖入「访达 → iPhone → 文件 → 轻阅」，打开 App 自动扫描入库。 |

### 3. 沉浸阅读与护眼排版
- **7 套精选护眼底色**：纯净白（`#FFFFFF`）、象牙纸（`#FAF8F3`）、羊皮纸（`#F5EEDB`）、松烟绿（`#E1EDE2`）、海天青（`#E7F0F7`）、暖夜灰（`#272A2E`）、深夜黑（`#121315`）。
- **精细排版调节**：支持系统黑体 / 宋体 / 楷体切换，独立调节字号、行距、页边距与阅读亮度。
- **自由翻页模式**：支持左右分页翻页（章末继续左滑自动无缝进入下一章，章首右滑返回上一章）与上下连续滚动。

### 4. 类微信读书的划线、想法与下拉书签
- **下拉丝带书签**：阅读时下拉页面即可添加或移除当前页金色书签丝带，附带细腻触感反馈。
- **4 色划线与想法批注**：选中任意正文弹出浮层工具条，支持暖黄 / 微读蓝 / 珊瑚粉 / 青绿 4 色、荧光笔 / 虚线下划线双样式；写下想法后文末自动显示「注」角标，随时点击回看或修改。
- **目录 / 笔记 / 书签三合一抽屉**：目录支持关键字实时搜索、正倒序切换与一键定位当前章节。
- **一键导出 Markdown 读书笔记**：在全局「笔记」Tab 中可跨书检索全部划线与想法，一键导出整洁的 Markdown 文档。

### 5. 阅读时长与习惯统计
- 自动记录每一次阅读会话（`ReadingSession`），退出阅读器或切入后台时自动落盘本次时长、章节与进度区间。
- 「我的」页面直观展示 **今日阅读时长**、**连续阅读天数（Streak）**、**近 7 天阅读柱状图** 以及 **每次阅读历史记录**。

### 6. 本地 JSON 数据备份与 SHA-256 智能挂回
- 一键导出全部阅读数据（每本书的进度、划线、想法、书签与阅读时长历史）为轻量级 `.json` 文件，支持保存到系统「文件」/ iCloud、隔空投送/微信发送，或在电脑浏览器打开 Wi-Fi 传书页一键下载。
- 支持通过系统「文件」、AirDrop / 微信「用轻阅打开」、或直接将 `.json` 拖入 Wi-Fi 传书网页恢复。
- **SHA-256 智能待挂回（PendingRestore）**：即使先在新设备/重装后恢复 JSON 备份、之后才陆续把原书重新导入，轻阅也会自动暂存未匹配的记录，并在原书入库瞬间精准挂回全部历史进度、划线与书签！

---

## 技术架构

```mermaid
flowchart TB
    subgraph UI["SwiftUI 界面层"]
        Shelf["BookshelfView<br/>网格/列表 · 搜索 · 批量管理"]
        Reader["ReaderContainerView<br/>下拉书签 · 沉浸 HUD · 时长计时"]
        Notes["AllNotesView<br/>跨书搜索 · 筛选 · Markdown 导出"]
        Profile["ProfileSettingsView<br/>7日趋势图 · 连续打卡 · JSON 备份"]
    end

    subgraph Engine["原生阅读引擎层"]
        Web["ReflowableWebReaderView<br/>WKWebView + JS Bridge<br/>EPUB / TXT 多栏分页与滚动"]
        PDF["PDFReaderEngineView<br/>Apple PDFKit + 原生标注"]
    end

    subgraph Services["零依赖核心服务层"]
        Import["BookImportService<br/>流式 SHA-256 · 去重入库"]
        Parsers["ZipArchive · EPUBParser<br/>TXTParser · PDFParser"]
        WiFi["WiFiTransferServer<br/>NWListener HTTP + Bonjour :8089"]
        Backup["BackupService<br/>JSON v1 导出 · PendingRestore"]
    end

    subgraph Storage["本地持久化层"]
        SD[("SwiftData<br/>Book · Highlight · Bookmark · ReadingSession")]
        FS[("App 沙盒 Documents<br/>Books/ · Covers/ · PendingRestore/")]
    end

    Shelf --> Reader
    Reader --> Web
    Reader --> PDF
    Shelf --> WiFi
    Shelf --> Import
    Profile --> Backup
    WiFi --> Import
    WiFi --> Backup
    Import --> Parsers
    Import --> Backup
    Import --> SD
    Import --> FS
    Backup --> SD
    Backup --> FS
    Reader --> SD
    Notes --> SD
```

---

## 目录结构

```text
easylib/
├── EasyLib/
│   ├── App/
│   │   ├── EasyLibApp.swift            # App 入口、SwiftData 容器初始化、外部文件打开
│   │   ├── Info.plist                  # 文件关联（EPUB/PDF/TXT/JSON）、局域网与文件共享声明
│   │   └── LaunchScreen.storyboard     # 全屏原生启动页
│   ├── Models/
│   │   ├── Book.swift                  # 书籍模型与沙盒路径管理
│   │   ├── Highlight.swift             # 划线与想法模型
│   │   ├── Bookmark.swift              # 书签模型
│   │   ├── ReadingSession.swift        # 单次阅读时长与进度记录模型
│   │   ├── ReaderSettings.swift        # 排版与主题设置持久化
│   │   └── BookContentTypes.swift      # 7 套主题、4 色高亮、字体与公共枚举
│   ├── Services/
│   │   ├── ZipArchive.swift            # 纯 Swift ZIP 解析 + Apple Compression 解压
│   │   ├── EPUBParser.swift            # EPUB 2/3 元数据、封面与多级目录解析
│   │   ├── TXTParser.swift             # 多编码识别、GBK 容错解码与智能分章
│   │   ├── PDFParser.swift             # PDFKit 元数据、封面缩略图与大纲提取
│   │   ├── BookImportService.swift     # 流式 SHA-256 去重导入与共享目录扫描
│   │   ├── WiFiTransferServer.swift    # 内置 HTTP 服务与桌面端上传/备份网页
│   │   └── BackupService.swift         # 版本化 JSON 备份、合并去重与智能挂回
│   ├── Readers/
│   │   ├── ReflowableWebReaderView.swift # WKWebView 重排阅读器、JS 划线与下拉书签
│   │   └── PDFReaderEngineView.swift     # PDFKit 阅读器、原生高亮与护眼滤镜
│   ├── Views/
│   │   ├── MainTabView.swift           # 三 Tab 主框架与「我的」统计/备份页
│   │   ├── Bookshelf/                  # 书架、动态封面、Wi-Fi 传书页
│   │   ├── Reader/                     # 阅读容器、设置面板、目录抽屉、划线工具条、笔记编辑
│   │   ├── Notes/                      # 全局笔记汇总与 Markdown 导出
│   │   └── Profile/                    # 阅读历史与 7 日柱状图组件
│   └── Assets.xcassets/                # 1024x1024 应用图标与主题强调色
├── EasyLibTests/
│   └── EasyLibTests.swift              # 10 项核心单元测试
├── Design/
│   └── AppIcon.svg                     # 矢量应用图标源文件
├── docs/                               # 落地页（兼容 GitHub Pages / Cloudflare / Vercel）、截图、视频与封面图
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

> **关于免费 Apple ID 7 天有效期**：使用免费个人账号签名的 App 每 7 天会过期无法打开。过期后**切勿卸载 App**，直接连上 Mac（或同一 Wi-Fi 下）在 Xcode 中按一次 **`⌘ + R`** 覆盖安装即可秒续 7 天，书架上的所有书籍、划线、笔记与阅读记录全部无损保留。

---

## 运行单元测试

项目内置 10 项自动化单元测试，覆盖 TXT 多编码与超长章边界、纯 Swift ZIP/EPUB 解压、PDF 解析、Wi-Fi 8MB 分块上传与 0 字节拦截、阅读连续天数统计，以及完整的 JSON 备份/恢复/智能挂回闭环：

```bash
xcodebuild test \
  -project EasyLib.xcodeproj \
  -scheme EasyLib \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

---

## 参与贡献

欢迎提交 Issue 与 Pull Request！请遵循以下项目约定：
1. 保持 **零外部第三方依赖**。
2. 保持 **免费 Apple ID 兼容**（不引入需付费开发者账号的 Capability）。
3. 若增删了 Swift 或资源文件，请使用 `xcodegen generate` 重新生成工程（注意不要在 `project.yml` 中添加 `info:` 块覆盖 `EasyLib/App/Info.plist`）。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
