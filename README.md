<div align="center">
  <img src="docs/assets/app-icon.svg" width="112" height="112" alt="EasyLib App Icon" />
  <h1>EasyLib · 轻阅</h1>
  <p><strong>A zero-Swift-dependency, local-first native iOS reading &amp; AI companion workspace crafted with SwiftUI &amp; SwiftData.</strong></p>

  <p>
    <a href="README.md"><strong>English</strong></a> &nbsp;·&nbsp;
    <a href="README_ZH.md">简体中文</a> &nbsp;·&nbsp;
    <a href="https://davidzhanghui.github.io/easylib/">Landing Page (with 48s Promo Film)</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/Platform-iOS%2017.0%2B-1978F0?style=flat-square&logo=apple" alt="iOS 17.0+" />
    <img src="https://img.shields.io/badge/Swift-5%20%7C%20SwiftUI%20%7C%20SwiftData-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/badge/Dependencies-Zero%20Third--Party%20Swift-2EA866?style=flat-square" alt="Zero Third-Party Swift Dependencies" />
    <img src="https://img.shields.io/badge/Signing-Free%20Apple%20ID%20Ready-F59E2D?style=flat-square" alt="Free Apple ID Ready" />
    <img src="https://img.shields.io/badge/Tests-34%20Unit%20Tests-1978F0?style=flat-square" alt="34 Unit Tests" />
    <img src="https://img.shields.io/badge/License-MIT-555555?style=flat-square" alt="MIT License" />
  </p>
</div>

---

## Why EasyLib?

Most reading apps lock your library behind cloud accounts, ads, or subscriptions. **EasyLib (轻阅)** gives readers a calm, private, native iOS workspace that unites distraction-free e-book reading, curated feed subscriptions, multimodal AI study, and instant voice notes:

- **100% Local & Private**: Every book, feed cache, highlight, thought, bookmark, chat history, voice note, and reading session lives in your device sandbox (SwiftData + Documents). No account, no telemetry, and AI requests connect directly from your device to your chosen API endpoint.
- **Zero External Swift Dependencies**: Built purely on Apple native frameworks (`SwiftUI`, `SwiftData`, `WebKit`, `PDFKit`, `Compression`, `Network`, `CryptoKit`, `Speech`, `AVFoundation`), with bundled static front-end assets (`KaTeX` MIT & `Mermaid`) for offline rendering. Clone and build in seconds — no CocoaPods or SPM downloads.
- **Free Apple ID Friendly**: Uses zero paid-only entitlements (no CloudKit or Push Notifications), so anyone can compile and install it directly onto a personal iPhone or iPad via Xcode with a free Apple ID.

---

## Screenshots & 48s Promo Film

<div align="center">
  <table>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/shelf.png" width="300" alt="EasyLib Bookshelf" /><br />
        <sub><strong>Bookshelf &amp; Continue Reading</strong> — Format filters, search, live progress &amp; today's reading time</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/stats.png" width="300" alt="EasyLib Reading Statistics" /><br />
        <sub><strong>Reading Analytics &amp; History</strong> — 7-day trend chart, reading streak &amp; per-session log</sub>
      </td>
    </tr>
  </table>
</div>

> **48s Product Film & Interactive Sandbox**: Visit the [Landing Page](https://davidzhanghui.github.io/easylib/) (or open [`docs/index.html`](docs/index.html) locally) to watch the 1080p promo video ([`docs/assets/easylib-promo.mp4`](docs/assets/easylib-promo.mp4)) and interactively try the 7 eye-care themes, pull-down bookmarks, offline AI KaTeX/Mermaid cards, and voice quick notes.

---

## Features

### 1. Native Multi-Format Reading Engine
- **EPUB (2 & 3)**: Pure Swift ZIP archive reader + Apple `Compression` raw DEFLATE streaming decompressor with OPF metadata, cover extraction, multi-level NCX/Nav TOC, and **automatic charset normalization** (fixes missing UTF-8 meta declarations and GB18030/GBK mojibake automatically).
- **PDF**: Native `PDFKit` rendering with outline TOC, single-page / continuous scroll modes, eye-care theme tinting, and native highlight / underline annotations.
- **TXT**: Smart encoding detection (`UTF-8`, `UTF-16`, `UTF-32`, `GB18030`, `GBK`, `Big5`) with 64 KB chunked fault-tolerant decoding, Chinese/English chapter recognition, and automatic subdivision of oversized chapters.
- **Rotation-Accurate Pagination & Cross-Chapter Swipe**: Smooth horizontal pagination (swipe past chapter boundaries seamlessly) and vertical scroll, snapping accurately across portrait/landscape rotations.

### 2. Online Library Feed Subscriptions (`文库` Tab)
- **Static `catalog.json` Feeds & ETag Sync**: Subscribe to remote EPUB article feeds, switch or manage multiple sources, and sync incrementally via HTTP `ETag`.
- **Year-Month Grouping & SHA-256 Sync**: Browse articles grouped by year and month with search, download/favorite filters, and automatic `SHA-256` deduplication against your local bookshelf.

### 3. Multimodal AI Companion (`聊天` Tab)
- **3 Native API Protocols**: Supports **OpenAI Chat Completions**, **OpenAI Responses**, and **Anthropic Messages** with multi-provider management and built-in latency/connectivity testing.
- **Offline KaTeX & Mermaid Rendering**: Renders inline/block LaTeX formulas (`$...$` / `\( ... \)`) and Mermaid flowcharts (with fullscreen pinch-zoom sheet) completely offline using bundled static assets.
- **Attachment Extraction & 200k Context Compression**: Send compressed images plus `.pdf`, `.txt`, and `.md` file attachments with automatic text extraction and 200k-token context budgeting.
- **Dual-Mode Web Search**: Supports both **DeepSeek native server search** and **generic ReAct tool loops** (`web_search` max 10 / `web_fetch` max 4 budget with `reasoning_content` preservation).
- **Slash Commands, Session Drawer & Voice**: Includes `/clear`, `/fork`, `/compact`, a slide-over session drawer, Apple speech dictation + DeepSeek ASR/TTS audio playback, and one-tap export to Quick Notes.

### 4. Voice Quick Notes & Tasks (`速记` Tab)
- **Text & Live Speech Dictation**: Persistent bottom composer bar with live waveform voice recognition (`SpeechRecognizerService`) to capture Ideas or Tasks anytime.
- **Auto `#Hashtags` & Markdown Export**: Automatically extracts `#tags` for instant filtering, tracks task completion, and exports notes cleanly to Markdown.

### 5. Eye-Care Themes, Pull-Down Bookmarks & Global Notes Hub
- **7 Eye-Care Themes**: Pure White (`#FFFFFF`), Ivory (`#FAF8F3`), Sepia (`#F5EEDB`), Pine Green (`#E1EDE2`), Sky Mist (`#E7F0F7`), Warm Slate (`#272A2E`), and Midnight Dark (`#121315`), paired with Sans/Songti/Kaiti fonts and independent typography controls.
- **Pull-Down Ribbon Bookmark & 4-Color Highlights**: Pull down on any page to toggle a golden bookmark ribbon (without layout shifts, matching exact page positions in long chapters) and annotate passages with 4 colors and inline `注` thought badges.
- **Unified Notes & Bookmarks Center**: Search highlights, thoughts, and bookmarks across your entire library, jump straight back to the source page, and export to Markdown.

### 6. Chunked LAN Wi-Fi Transfer (`:8089`) & JSON v2 Smart Reattach
- **Resumable Chunked Wi-Fi Server (`:8089`)**: Built-in `NWListener` HTTP + Bonjour server supporting chunked uploads (`init` → chunks → `complete`), live progress, cancel/retry, and one-click web backup download/restore.
- **4 Import Channels**: Also supports iOS Files / iCloud Drive, AirDrop / Share Sheet (*Open in EasyLib*), and Mac Finder USB File Sharing.
- **JSON v2 Backup & `PendingRestore`**: Backs up reading progress, highlights, thoughts, bookmarks, session history, and Quick Notes (backward-compatible with v1). Restoring a backup on a new device before re-importing books automatically reattaches all data via `SHA-256` file hashes.

---

## Architecture

```mermaid
flowchart TB
    subgraph UI["SwiftUI Presentation Layer (MainTabView)"]
        Shelf["BookshelfView<br/>Grid/List · Filters · Batch Ops"]
        Lib["OnlineLibraryView<br/>Feed Catalogs · Year-Month · Favorites"]
        Chat["AgentChatView<br/>3-Protocol AI · KaTeX/Mermaid · Voice"]
        QN["QuickNotesView<br/>Voice Dictation · #Tags · Tasks"]
        More["More (Notes · Profile)<br/>Global Notes/Bookmarks · 7-Day Stats · Backup"]
    end

    subgraph Engine["Native Reader & Offline Rendering Engines"]
        Web["ReflowableWebReaderView<br/>WKWebView + JS Bridge<br/>EPUB & TXT Multi-Column / Scroll"]
        PDF["PDFReaderEngineView<br/>Apple PDFKit + Native Annotations"]
        Rich["ChatMathRenderer · ChatMarkdownView<br/>Offline KaTeX + Mermaid"]
    end

    subgraph Services["Zero-Swift-Dependency Services"]
        Import["BookImportService<br/>Streaming SHA-256 · Dedup"]
        Parsers["ZipArchive · EPUBParser<br/>TXTParser · PDFParser"]
        Feed["LibraryFeedService<br/>catalog.json · ETag Sync"]
        LLM["LLMChatService · DeepSeekAudioService<br/>SpeechRecognizerService"]
        WiFi["WiFiTransferServer<br/>NWListener :8089 Chunked HTTP"]
        Backup["BackupService<br/>JSON v2 Export · PendingRestore"]
    end

    subgraph Storage["Local Persistence"]
        SD[("SwiftData<br/>Book · Highlight · Bookmark · ReadingSession · QuickNote · LibraryFeed")]
        FS[("App Sandbox Documents<br/>Books/ · Covers/ · Chats/ · PendingRestore/")]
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

## Project Structure

```text
easylib/
├── EasyLib/
│   ├── App/
│   │   ├── EasyLibApp.swift            # App entry, SwiftData ModelContainer, onOpenURL
│   │   ├── Info.plist                  # Document types, LAN, File Sharing & Speech/Mic permissions
│   │   └── LaunchScreen.storyboard     # Full-screen native launch screen
│   ├── Models/
│   │   ├── Book.swift                  # @Model Book & sandbox path helpers
│   │   ├── Highlight.swift             # @Model Highlight & thoughts
│   │   ├── Bookmark.swift              # @Model Bookmark
│   │   ├── ReadingSession.swift        # @Model per-session duration & progress log
│   │   ├── ReaderSettings.swift        # Persistent typography & theme preferences
│   │   ├── BookContentTypes.swift      # 7 themes, 4 highlight colors, fonts & enums
│   │   ├── LibrarySubscription.swift   # @Model LibraryFeed & favorites store
│   │   ├── ChatModels.swift            # Multi-protocol providers, sessions & attachments
│   │   └── QuickNote.swift             # @Model QuickNote (ideas, tasks, #tags)
│   ├── Services/
│   │   ├── ZipArchive.swift            # Pure Swift ZIP + Apple Compression DEFLATE
│   │   ├── EPUBParser.swift            # EPUB 2/3 parser & charset normalization
│   │   ├── TXTParser.swift             # Multi-encoding + fault-tolerant GBK + chapter splitter
│   │   ├── PDFParser.swift             # PDFKit metadata, thumbnail & outline extractor
│   │   ├── BookImportService.swift     # Streaming SHA-256 import & folder scanner
│   │   ├── LibraryFeedService.swift    # Remote catalog.json sync & state machine
│   │   ├── LLMChatService.swift        # 3-protocol streaming SSE, ReAct search & 200k compaction
│   │   ├── DeepSeekAudioService.swift  # DeepSeek ASR & TTS audio service
│   │   ├── SpeechRecognizerService.swift # Apple Speech live transcription
│   │   ├── WiFiTransferServer.swift    # NWListener :8089 chunked HTTP server + web UI
│   │   └── BackupService.swift         # Versioned JSON v2 backup, merge & PendingRestore
│   ├── Readers/
│   │   ├── ReflowableWebReaderView.swift # WKWebView pagination, JS highlight & pull bookmark
│   │   └── PDFReaderEngineView.swift     # PDFKit view, annotations & theme tinting
│   ├── Views/
│   │   ├── MainTabView.swift           # Main TabView shell & Profile/Backup settings
│   │   ├── Bookshelf/                  # BookshelfView, BookCoverView, WiFiTransferView
│   │   ├── Library/                    # OnlineLibraryView & ManageFeedsSheet
│   │   ├── Chat/                       # AgentChatView, ChatMathRenderer, ChatMarkdownView, LLMSettingsSheet
│   │   ├── QuickNotes/                 # QuickNotesView & QuickNoteEditorSheet
│   │   ├── Notes/                      # AllNotesView, AllBookmarksManagementView & Markdown exporter
│   │   ├── Profile/                    # ReadingHistoryView & 7-day trend chart
│   │   ├── Common/                     # Shared input helpers
│   │   └── Reader/                     # ReaderContainerView, Settings, TOC, HighlightBar, NoteEditor
│   ├── Resources/                      # Offline KaTeX (css/js/fonts), mermaid.min.js & mascot GIF
│   └── Assets.xcassets/                # AppIcon (1024x1024) & AccentColor
├── EasyLibTests/
│   └── EasyLibTests.swift              # 34 unit tests (including real WKWebView validation)
├── Design/
│   └── AppIcon.svg                     # Vector source for the App Icon
├── docs/                               # Bilingual landing page, screenshots, 48s promo video & covers
├── wrangler.jsonc                      # Cloudflare Workers Static Assets config (./docs)
├── vercel.json                         # Vercel static deployment config (./docs)
├── project.yml                         # XcodeGen specification
└── EasyLib.xcodeproj                   # Ready-to-open Xcode project
```

---

## Quick Start (Build & Install on Your iPhone)

### Prerequisites
- macOS with **Xcode 16+** (iOS 17.0+ SDK)
- An iPhone or iPad running **iOS 17.0+** (or iOS Simulator)
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) if you add or remove source files in `project.yml`

### Installation Steps
1. **Clone the repository and open the Xcode project**:
   ```bash
   git clone https://github.com/davidzhanghui/easylib.git
   cd easylib
   open EasyLib.xcodeproj
   ```
2. **Configure Signing (Free Apple ID supported)**:
   - Select **EasyLib** project → **Targets → EasyLib → Signing & Capabilities**.
   - Enable **Automatically manage signing**.
   - Choose your Apple ID under **Team** (a free Personal Team works out of the box).
   - If Xcode reports a Bundle Identifier conflict, change `com.easylib.reader` to any unique reverse-DNS identifier (e.g. `com.yourname.easylib`).
3. **Run on Device**:
   - Connect your iPhone via USB (or enable wireless debugging in Xcode), select it as the destination, and press **`⌘ + R`**.
4. **Trust Developer Certificate (First Time Only)**:
   - On your iPhone, go to **Settings → General → VPN & Device Management** and trust your developer profile.

> **Note on Free Apple ID 7-Day Signing**: Apps signed with a free Personal Team expire after 7 days. Simply reconnect (or stay on the same Wi-Fi) and press **`⌘ + R`** in Xcode to re-sign in place — **do not delete the app**, and all your books, feeds, highlights, chats, quick notes, and reading history remain completely intact.

---

## Running Tests

EasyLib ships with **34** unit tests covering TXT/EPUB/PDF parsing & charset fixes, rotation-accurate pagination & pull-down bookmark behavior, feed synchronization, 3-protocol AI requests & ReAct budgets, residue-free KaTeX math rendering, voice quick notes, chunked Wi-Fi uploads, and JSON v1/v2 backup round-trips:

```bash
xcodebuild test \
  -project EasyLib.xcodeproj \
  -scheme EasyLib \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

---

## Contributing

Issues and Pull Requests are warmly welcome! Please keep contributions aligned with EasyLib's core principles:
1. Keep **zero external third-party Swift dependencies** (no SPM / CocoaPods packages).
2. Stay **free-Apple-ID compatible** (avoid entitlements requiring a paid Apple Developer Program).
3. If you add or remove files, update `EasyLib.xcodeproj` with `xcodegen generate` (never add an `info:` overwrite block in `project.yml`).

---

## License

Released under the [MIT License](LICENSE).
