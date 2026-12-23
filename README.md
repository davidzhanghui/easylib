<div align="center">
  <img src="docs/assets/app-icon.svg" width="112" height="112" alt="EasyLib App Icon" />
  <h1>EasyLib · 轻阅</h1>
  <p><strong>A zero-Swift-dependency, local-first native iOS / iPadOS reading &amp; AI companion workspace crafted with SwiftUI &amp; SwiftData.</strong></p>

  <p>
    <a href="README.md"><strong>English</strong></a> &nbsp;·&nbsp;
    <a href="README_ZH.md">简体中文</a> &nbsp;·&nbsp;
    <a href="https://davidzhanghui.github.io/easylib/">Landing Page (with 48s Promo Film)</a> &nbsp;·&nbsp;
    <a href="https://easylib.zkf15138.workers.dev/">Cloudflare Mirror</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/Platform-iOS%20%26%20iPadOS%2017%2B-CC785C?style=flat-square&logo=apple" alt="iOS & iPadOS 17+" />
    <img src="https://img.shields.io/badge/Swift-5%20%7C%20SwiftUI%20%7C%20SwiftData-A9583E?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/badge/Design-Claude%20Warm%20Editorial-FAF9F5?style=flat-square" alt="Claude Warm Editorial" />
    <img src="https://img.shields.io/badge/Dependencies-Zero%20Third--Party%20Swift-2E8B57?style=flat-square" alt="Zero Third-Party Swift Dependencies" />
    <img src="https://img.shields.io/badge/Tests-91%20Unit%20Tests-CC785C?style=flat-square" alt="91 Unit Tests" />
    <img src="https://img.shields.io/badge/License-MIT-555555?style=flat-square" alt="MIT License" />
  </p>
</div>

---

## Why EasyLib?

Most reading apps lock your library behind cloud accounts, ads, or subscriptions. **EasyLib (轻阅)** adopts the **Claude Warm Editorial** palette (`#FAF9F5` / `#141311` + terracotta `#CC785C`) to give readers a calm, private, native iPhone & iPad workspace uniting distraction-free reading, RSS/AIHOT digests, 4-protocol AI study, voice notes, and offline Chinese metaphysics charting:

- **100% Local & Private**: Every book, feed cache, highlight, thought, bookmark, LZFSE-compressed chat history, voice note, metaphysics profile, and reading session stays in your device sandbox (SwiftData + Application Support). API keys live in Apple `Keychain`, and AI calls go directly from your device to your chosen endpoint.
- **Zero External Swift Dependencies**: Built purely on Apple native frameworks (`SwiftUI`, `SwiftData`, `WebKit`, `PDFKit`, `Compression`, `Network`, `Security`, `CryptoKit`, `Speech`, `AVFoundation`) with bundled static assets (`KaTeX` MIT & `Mermaid`) for offline rendering.
- **Free Apple ID Friendly**: Zero paid-only entitlements (no CloudKit or Push Notifications) — generate the Xcode project via `xcodegen` and install directly onto a personal iPhone or iPad.

---

## Screenshots & 48s Promo Film

<div align="center">
  <table>
    <tr>
      <td align="center" width="33%">
        <img src="docs/screenshots/shelf.png" width="240" alt="EasyLib Bookshelf" /><br />
        <sub><strong>Warm Editorial Bookshelf</strong> — WeRead-inspired grid, filters &amp; progress</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/library.png" width="240" alt="EasyLib Online Library" /><br />
        <sub><strong>Library &amp; RSS</strong> — AIHOT daily/weekly/monthly &amp; on-device EPUB</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/chat.png" width="240" alt="EasyLib AI Chat" /><br />
        <sub><strong>4-Protocol AI Chat</strong> — Floating model picker, KaTeX &amp; Mermaid</sub>
      </td>
    </tr>
    <tr>
      <td align="center" width="33%">
        <img src="docs/screenshots/notes.png" width="240" alt="EasyLib Quick Notes" /><br />
        <sub><strong>Voice Quick Notes</strong> — #tags, ideas &amp; task checklists</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/stats.png" width="240" alt="EasyLib Profile & Stats" /><br />
        <sub><strong>Profile &amp; Analytics</strong> — 7-day trend, backup &amp; metaphysics entry</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/screenshots/metaphysics.png" width="240" alt="EasyLib Metaphysics" /><br />
        <sub><strong>Private Metaphysics</strong> — 6 traditional engines + AI analysis</sub>
      </td>
    </tr>
  </table>
</div>

> **48s Product Film & Interactive Sandbox**: Visit the [Landing Page](https://davidzhanghui.github.io/easylib/) (or open [`docs/index.html`](docs/index.html) locally) to watch the new warm-editorial 1080p promo film ([`docs/assets/easylib-promo.mp4`](docs/assets/easylib-promo.mp4)) and interactively preview the 7 semantic themes, AIHOT/RSS-to-EPUB flow, 4-protocol AI model switcher, and 6-system metaphysics charting.

---

## Features

### 1. WeRead-Inspired Bookshelf & iPhone / iPad Dual-Device Reader
- **Claude Warm Editorial Design System**: Unified tokens in `WeReadTheme.swift` and a redesigned terracotta editorial app icon following system Light/Dark (`#FAF9F5` / `#141311` + `#CC785C`) with serif display typography.
- **Full iPad Layout Adaptation**: Automatically switches to a collapsible sidebar rail (`WeReadSidebarRail`) on regular-width displays across bookshelf, library, chat, and reader views.
- **Multi-Format Reading Engine (EPUB / PDF / TXT)**:
  - **EPUB (2 & 3)**: Pure Swift ZIP reader (with zip-bomb count/size/ratio caps & path checks) + `Compression` DEFLATE streaming, OPF metadata/cover extraction, and automatic charset normalization.
  - **PDF**: Native `PDFKit` rendering, outline TOC, eye-care tinting, and native highlight/underline annotations.
  - **TXT**: Automatic encoding detection (`UTF-8`, `UTF-16`, `UTF-32`, `GB18030`, `GBK`, `Big5`), 64 KB chunked fault-tolerant decoding, and smart chapter splitting.
- **Reader Polish**: Smooth cross-chapter scrolling, bottom progress scrubber, image lightbox preview, deferred adjacent-chapter preloading, coalesced progress saves, pull-down ribbon bookmarks, and 4 warm highlight/underline colors.
- **7 Semantic Eye-Care Themes**: Pure White (`#FFFFFF`), Cream Paper (`#FAF9F5`), Sepia (`#F5EEDB`), Pine Green (`#E1EDE2`), Sky Mist (`#E7F0F7`), Warm Slate (`#252320`), and Midnight Dark (`#181715`).

### 2. Online Library, AIHOT Digests & Generic RSS / Atom (`文库` Tab)
- **AIHOT Digest API Adapter**: Daily / weekly / monthly tabs with issue-badge cards (`AIHOTFeedAdapter.swift`).
- **Generic RSS / Atom & RSSHub Support**: Detects query-based feeds and RSSHub URLs automatically without forcing `catalog.json`, while staying fully compatible with static `catalog.json` catalogs.
- **On-Device EPUB Builder (`LocalEPUBBuilder`)**: Compiles RSS / AIHOT articles locally into standard EPUB files so they open inside the native reader with full highlights and bookmarks.
- **Per-Source Auto-Refresh & Sorting**: Auto-refreshes stale sources, force-reloads on manual pull, sorts by added or published date, and supports soft-delete/restore with `SHA-256` bookshelf sync.

### 3. 4-Protocol Multimodal AI Companion (`聊天` Tab)
- **4 Native API Protocols & Multi-Model Providers**: **OpenAI Chat Completions**, **OpenAI Responses**, **Anthropic Messages**, and **Google Gemini** — with provider-level multi-model lists, MiniMax China/Global endpoints, split LLM settings tabs, and an in-chat **floating model picker**.
- **Keychain & LZFSE Storage**: API keys are stored in Apple **`KeychainStore`** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`); conversations use **per-session LZFSE compressed lazy loading**, external attachment blobs, deferred draft persistence, and retention pruning (`ChatStorageEngine`).
- **Offline KaTeX & Mermaid**: Full offline rendering of math formulas and zoomable flowcharts.
- **Attachments, 200k Compaction, Web Search & Voice**: Image + `.pdf`/`.txt`/`.md` text extraction, 200k-token context compaction, DeepSeek native search + generic ReAct loop, `/clear` `/fork` `/compact`, Apple dictation, DeepSeek ASR/TTS, and one-tap save to Quick Notes.

### 4. Voice Quick Notes & Tasks (`速记` Tab)
- Persistent composer supporting text or live waveform dictation (`SpeechRecognizerService`), Idea/Task types, auto `#hashtag` extraction, and Markdown export.

### 5. Private Metaphysics Space (`我的` → Private Analysis, optionally pinned as a tab)
- **Local Charting Engines & Privacy-Isolated Profiles**: Runs 100% locally with optional `easylib.metaphysics.pinnedTab` tab pinning.
- **6 Traditional Systems + Chinese Almanac**: **BaZi (四柱八字)**, **ZiWei DouShu (紫微斗数)**, **I Ching 64 Hexagrams (周易六十四卦)**, **MeiHua YiShu (梅花易数)**, **LiuYao NaJia (六爻纳甲)**, **QiMen DunJia (奇门遁甲)**, and traditional almanac calculations.
- **AI Chart Interpretation**: Analyze any local chart directly using your configured 4-protocol LLM (`MetaphysicsAIAnalysisSheet`).

### 6. Chunked LAN Wi-Fi Transfer (`:8089`) & JSON v2 Smart Reattach
- Built-in `NWListener` HTTP + Bonjour server with one-time 6-digit PIN auth, resumable chunked uploads, and web backup tools; plus Files / iCloud Drive, AirDrop, and Finder USB sharing.
- JSON v2 backups cover progress, highlights, thoughts, bookmarks, reading sessions, and Quick Notes with `SHA-256` `PendingRestore` auto-reattachment.

---

## Architecture

```mermaid
flowchart TB
    subgraph UI["SwiftUI Layer (MainTabView · iPhone / iPad Adaptive)"]
        Shelf["BookshelfView<br/>Warm Grid · Filters · Batch Ops"]
        Lib["OnlineLibraryView<br/>AIHOT Digests · RSS/Atom · Favorites"]
        Chat["AgentChatView<br/>4-Protocol AI · Floating Picker · KaTeX/Mermaid"]
        QN["QuickNotesView<br/>Voice Dictation · #Tags · Tasks"]
        Meta["MetaphysicsHomeView<br/>BaZi · ZiWei · IChing · MeiHua · LiuYao · QiMen"]
        More["Notes & Profile<br/>Global Notes · 7-Day Stats · Storage & Backup"]
    end

    subgraph Engine["Native Reader & Offline Rendering Engines"]
        Web["ReflowableWebReaderView<br/>WKWebView + JS Bridge · 7 Semantic Themes"]
        PDF["PDFReaderEngineView<br/>Apple PDFKit + Native Annotations"]
        Rich["ChatMathRenderer · ChatMarkdownView<br/>Offline KaTeX + Mermaid"]
        EpubB["LocalEPUBBuilder<br/>On-Device RSS/AIHOT → EPUB"]
    end

    subgraph Services["Zero-Swift-Dependency Services"]
        Import["BookImportService · ZipArchive<br/>EPUB / TXT / PDF Parsers · Zip-bomb Guard"]
        Feed["LibraryFeedService<br/>AIHOTFeedAdapter · RSSFeedParser"]
        LLM["LLMChatService (4 Protocols)<br/>DeepSeekAudio · SpeechRecognizer"]
        MetaE["Metaphysics Engines<br/>BaZi · ZiWei · IChing · LiuYao · QiMen · Almanac"]
        WiFi["WiFiTransferServer :8089<br/>6-Digit PIN · Chunked Uploads"]
        Backup["BackupService · KeychainStore<br/>JSON v2 · PendingRestore"]
    end

    subgraph Storage["Local Secure Persistence"]
        SD[("SwiftData<br/>Book · Highlight · Bookmark · ReadingSession · QuickNote · LibraryFeed")]
        CS[("ChatStorageEngine<br/>Application Support/AgentChat · LZFSE")]
        KC[("Apple Keychain<br/>API Keys")]
        FS[("App Sandbox<br/>Books/ · Covers/ · PendingRestore/")]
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

## Project Structure

```text
easylib/
├── EasyLib/
│   ├── App/                            # EasyLibApp.swift, Info.plist, LaunchScreen.storyboard
│   ├── Models/                         # SwiftData models, ReaderSettings, ChatModels, Metaphysics/
│   ├── Services/                       # Parsers, AIHOT/RSS, LocalEPUBBuilder, KeychainStore, ChatStorageEngine, LLM*, WiFi*, Backup, Metaphysics/
│   ├── Readers/                        # WKWebView reflowable engine + PDFKit engine
│   ├── Views/                          # MainTabView, Common/WeReadTheme, Bookshelf, Library, Chat, Metaphysics, QuickNotes, Notes, Profile, Reader
│   ├── Resources/                      # Offline KaTeX, mermaid.min.js, reader_bridge.js, wifi_transfer.html
│   └── Assets.xcassets/                # Warm Editorial App Icon & AccentColor
├── EasyLibTests/
│   ├── EasyLibTests.swift              # 79 core unit tests
│   └── MetaphysicsTests.swift          # 12 metaphysics engine unit tests
├── Design/AppIcon.svg                  # Vector app icon source
├── docs/                               # Warm Editorial bilingual landing page, screenshots, 48s promo MP4 & 3-ratio covers
├── wrangler.jsonc / vercel.json        # Cloudflare Workers & Vercel static configs
└── project.yml                         # XcodeGen single source of truth (EasyLib.xcodeproj is not tracked)
```

---

## Quick Start (XcodeGen + Xcode)

### Requirements
- macOS + **Xcode 16+** (iOS 17.0+ SDK)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`) — the generated `EasyLib.xcodeproj` is no longer tracked in Git
- iPhone / iPad (**iOS 17.0+**) or iOS Simulator

### Steps
```bash
git clone https://github.com/davidzhanghui/easylib.git
cd easylib
brew install xcodegen   # if not installed
xcodegen generate
open EasyLib.xcodeproj
```
1. Select **EasyLib** → **Targets → EasyLib → Signing & Capabilities**, enable **Automatically manage signing**, and pick your free personal Apple ID as **Team**.
2. If the Bundle ID conflicts, change `com.easylib.reader` to a unique identifier.
3. Hit **`⌘ + R`** to build and install. On first launch with a free account, trust your certificate under **Settings → General → VPN & Device Management**.

> **Free Apple ID 7-day renewal**: When a free-account signature expires, **do not delete the app**. Re-run **`⌘ + R`** from Xcode to refresh for another 7 days while keeping all books, feeds, highlights, chats, and profiles intact.

---

## Running Unit Tests

91 automated tests (79 `EasyLibTests` + 12 `MetaphysicsTests`; 1 skipped, 0 failures on `iPhone 17 Pro`):

```bash
xcodegen generate
xcodebuild test \
  -project EasyLib.xcodeproj \
  -scheme EasyLib \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

---

## Easy Series · [「轻」系列工具家族](https://easy-series.zkf15138.workers.dev/)

| App | Chinese Name | Description | Repository |
|---|---|---|---|
| **EasyLib** | **轻阅** | **Zero-dependency native iOS/iPadOS e-book reader, RSS/AIHOT & AI companion (this repo)** | **[davidzhanghui/easylib](https://github.com/davidzhanghui/easylib)** |
| **EasyBook** | 轻书 | 42 classics, 777 question-driven deep book teardowns (static HTML) | [davidzhanghui/easybook](https://github.com/davidzhanghui/easybook) |
| **EasyGame** | 轻游 | 31 zero-dependency classic mini-games (Web & Tauri v2 desktop) | [davidzhanghui/easygame](https://github.com/davidzhanghui/easygame) |
| **EasyMail** | 轻邮 | Local-first multi-account macOS mail client (Rust + GPUI) | [davidzhanghui/easymail](https://github.com/davidzhanghui/easymail) |
| **EasyBar** | 轻吧 | macOS selection toolbar & 12-in-1 desktop Deck (Pure Swift) | [davidzhanghui/easybar](https://github.com/davidzhanghui/easybar) |
| **EasyLark** | 轻雀 | Local-first block document editor with whiteboard, sketch, sheets & base | [davidzhanghui/easylark](https://github.com/davidzhanghui/easylark) |

---

## License

Released under the [MIT License](LICENSE).
