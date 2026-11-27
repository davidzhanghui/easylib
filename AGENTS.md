# EasyLib 项目开发规范

## 项目定位
EasyLib（轻阅）是一款面向个人使用的 iOS 本地电子书阅读器，参考微信读书的极简交互体验，支持通过 Xcode 直接编译安装到个人 iPhone/iPad（兼容免费 Apple ID，无需付费开发者账号与 App Store 上架）。

## 技术栈与约束
- **最低系统版本**：iOS 17.0+
- **语言与框架**：Swift + SwiftUI + SwiftData + WebKit + PDFKit + Network + Compression
- **零外部第三方依赖**：不引入 SPM/CocoaPods 第三方库，确保离线秒级编译与跨 Xcode 版本稳定。
- **工程管理**：使用根目录 `project.yml`（XcodeGen）作为工程结构唯一定义源，修改文件结构后运行 `xcodegen generate` 重新生成 `EasyLib.xcodeproj`。

## 核心模块划分
- `EasyLib/Models/`：SwiftData 实体（`Book`、`Highlight`、`Bookmark`）与阅读偏好模型（`ReaderSettings`）。
- `EasyLib/Services/`：
  - `ZipArchive.swift`：基于 Apple `Compression` 框架的原生 ZIP 解压器（支持 Stored / Deflate 与 UTF-8 文件名）。
  - `EPUBParser.swift`：EPUB 2 / EPUB 3 解析器（`container.xml`、`content.opf`、`toc.ncx`、`nav.xhtml`、封面提取）。
  - `TXTParser.swift`：自动识别 UTF-8 / UTF-16 / GB18030 / GBK 编码并智能分章。
  - `PDFParser.swift`：基于 `PDFKit` 提取元数据、封面缩略图与大纲目录。
  - `BookImportService.swift`：电子书统一导入（文件去重、沙盒持久化、外部打开、Finder 共享扫描）。
  - `WiFiTransferServer.swift`：基于 `NWListener` 的局域网 HTTP 传书服务（带拖拽上传页面）。
- `EasyLib/Readers/`：
  - `ReflowableWebReaderView.swift`：EPUB 与 TXT 共用的 `WKWebView` + JS Bridge 沉浸式阅读引擎（支持 4 套护眼主题、字号/行距/字体调节、上下滚动与左右翻页、微信读书风格多色高亮/波浪线与想法弹窗）。
  - `PDFReaderEngineView.swift`：基于 `PDFKit` 的原生 PDF 阅读引擎（支持划线/波浪下划线标注、点击查看想法、护眼主题滤镜、目录与书签）。
- `EasyLib/Views/`：微信读书风格书架、阅读器壳层、目录/笔记/书签抽屉、全局笔记汇总与设置页。

## 代码约定
- UI 与 SwiftData 写入统一在 `@MainActor` 执行，文件解压与大文本解析在后台任务完成。
- 不启用需要付费开发者账号的 Capability（如 CloudKit、Push Notifications）。
- 新增或修改核心解析能力时，需在 `EasyLibTests` 补充对应单元测试并通过 `xcodebuild test` 验证。
