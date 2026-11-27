<div align="center">
  <img src="docs/assets/app-icon.svg" width="112" height="112" alt="EasyLib App Icon" />
  <h1>EasyLib · 轻阅</h1>
  <p><strong>A zero-dependency, local-first native iOS e-book reader crafted with SwiftUI &amp; SwiftData.</strong></p>

  <p>
    <a href="README.md"><strong>English</strong></a> &nbsp;·&nbsp;
    <a href="README_ZH.md">简体中文</a> &nbsp;·&nbsp;
    <a href="https://davidzhanghui.github.io/easylib/">Landing Page</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/Platform-iOS%2017.0%2B-1978F0?style=flat-square&logo=apple" alt="iOS 17.0+" />
    <img src="https://img.shields.io/badge/Swift-5%20%7C%20SwiftUI%20%7C%20SwiftData-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/badge/Dependencies-Zero%20Third--Party-2EA866?style=flat-square" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/Signing-Free%20Apple%20ID%20Ready-F59E2D?style=flat-square" alt="Free Apple ID Ready" />
    <img src="https://img.shields.io/badge/License-MIT-555555?style=flat-square" alt="MIT License" />
  </p>
</div>

---

## Why EasyLib?

Most reading apps lock your books behind cloud accounts, ads, or subscriptions. **EasyLib (轻阅)** is designed for readers who simply want a fast, calm, WeRead-inspired reading experience on their own iPhone or iPad:

- **100% Local & Private**: Every book, highlight, thought, bookmark, and reading session stays in your device sandbox (SwiftData + Documents). No account, no telemetry, no cloud lock-in.
- **Zero External Dependencies**: Built purely with Apple native frameworks (`SwiftUI`, `SwiftData`, `WebKit`, `PDFKit`, `Compression`, `Network`, `CryptoKit`). Clone and build immediately in Xcode — no CocoaPods, no SPM downloads.
- **Free Apple ID Friendly**: Uses no paid-only entitlements (no CloudKit / Push Notifications), so anyone can compile and install it directly onto a personal iPhone/iPad via Xcode with a free Apple ID.

---

## Screenshots & Demo

<div align="center">
  <table>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/shelf.png" width="300" alt="EasyLib Bookshelf" /><br />
        <sub><strong>Bookshelf &amp; Continue Reading</strong> — Format filters, search, reading progress &amp; today's reading time</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/stats.png" width="300" alt="EasyLib Reading Statistics" /><br />
        <sub><strong>Reading Analytics &amp; History</strong> — 7-day trend chart, reading streak &amp; per-session log</sub>
      </td>
    </tr>
  </table>
</div>

> **Product Video & Interactive Preview**: Visit the [Landing Page](https://davidzhanghui.github.io/easylib/) (or open [`docs/index.html`](docs/index.html) locally) to watch the product promo video and try all 7 reading themes interactively.

---

## Features

### 1. Native Multi-Format Parsing Engine
- **EPUB (2 & 3)**: Pure Swift ZIP archive reader + Apple `Compression` raw DEFLATE streaming decompressor. Parses OPF metadata, covers, multi-level NCX/Nav TOC, and reflowable HTML chapters.
- **PDF**: Native `PDFKit` rendering with outline TOC, single-page / continuous scroll modes, eye-care theme tinting, and native highlight / underline annotations.
- **TXT**: Smart encoding detection (`UTF-8`, `UTF-16`, `UTF-32`, `GB18030`, `GBK`, `Big5`) with 64 KB chunked fault-tolerant GBK decoding, Chinese/English volume & chapter recognition, and automatic subdivision of oversized chapters (`> 15,000` chars) for crisp pagination.

### 2. Four Effortless Ways to Import Books
| Method | How it works |
| --- | --- |
| **Files / iCloud Drive** | Tap `+` → *Import from Files* (supports multi-select `.epub`, `.pdf`, `.txt`). |
| **AirDrop / Share Sheet** | Open any book from WeChat, Safari, AirDrop, or Mail via *Open in EasyLib*. |
| **LAN Wi-Fi Transfer** | Built-in `NWListener` HTTP server (port `8089`). Drag & drop books or backup `.json` files from any desktop browser with live progress, cancel, and retry. |
| **Mac Finder USB Sharing** | Drop files directly into *Finder → iPhone → Files → EasyLib*; the app auto-scans and imports on launch. |

### 3. Distraction-Free Reading Experience
- **7 Eye-Care Themes**: Pure White (`#FFFFFF`), Ivory (`#FAF8F3`), Sepia (`#F5EEDB`), Pine Green (`#E1EDE2`), Sky Mist (`#E7F0F7`), Warm Slate (`#272A2E`), and Midnight Dark (`#121315`).
- **Typography Control**: Switch between System Sans, Songti (Serif), and Kaiti fonts; fine-tune font size, line height, horizontal margins, and screen brightness.
- **Flexible Page Turning**: Smooth horizontal pagination with seamless cross-chapter overscroll swipe, or continuous vertical scrolling.

### 4. Highlights, Thoughts, Bookmarks & TOC
- **WeRead-Style Pull-Down Bookmark**: Pull down anywhere on a page to drop or remove a golden bookmark ribbon with haptic feedback.
- **Highlights & Notes**: Select any passage to choose from 4 colors (Warm Yellow, WeRead Blue, Coral Pink, Emerald Green), switch between Marker and Dashed Underline styles, and attach personal thoughts (indicated by an inline `注` badge).
- **3-in-1 Navigation Drawer**: Browse TOC (with live search, reverse order, and jump-to-current-chapter), Highlights & Notes, and Bookmarks in one sheet.
- **Markdown Export**: Export all highlights and thoughts across your library as clean Markdown with one tap.

### 5. Reading Duration & Habit Tracking
- Automatically tracks each reading session (`ReadingSession`) with start/end timestamps, chapter info, and progress delta when closing a book or moving to background.
- Visualizes **Today's Reading Time**, **Consecutive Streak Days**, **7-Day Bar Chart**, and full session history.

### 6. Local JSON Backup & Smart SHA-256 Reattachment
- Export all reading metadata (reading progress, highlights, thoughts, bookmarks, session history) into a lightweight versioned `.json` file via Files/iCloud, Share Sheet, or one-click download from the Wi-Fi transfer web UI.
- Restore from Files, *Open in EasyLib*, or drag-and-drop onto the Wi-Fi web page.
- **Smart Pending Restore**: Books are matched by `SHA-256` file hash. If you restore a backup on a fresh device *before* re-importing the book files, EasyLib safely stages unmatched records in `Documents/PendingRestore/` and automatically reattaches your progress, highlights, and bookmarks the moment the original book is imported later.

---

## Architecture

```mermaid
flowchart TB
    subgraph UI["SwiftUI Presentation Layer"]
        Shelf["BookshelfView<br/>Grid/List · Search · Batch Ops"]
        Reader["ReaderContainerView<br/>Pull Bookmark · HUD · Session Timer"]
        Notes["AllNotesView<br/>Search · Filter · Markdown Export"]
        Profile["ProfileSettingsView<br/>7-Day Chart · Streak · JSON Backup"]
    end

    subgraph Engine["Native Reader Engines"]
        Web["ReflowableWebReaderView<br/>WKWebView + JS Bridge<br/>EPUB & TXT Multi-Column / Scroll"]
        PDF["PDFReaderEngineView<br/>Apple PDFKit + Native Annotations"]
    end

    subgraph Services["Zero-Dependency Services"]
        Import["BookImportService<br/>Streaming SHA-256 · Dedup"]
        Parsers["ZipArchive · EPUBParser<br/>TXTParser · PDFParser"]
        WiFi["WiFiTransferServer<br/>NWListener HTTP + Bonjour :8089"]
        Backup["BackupService<br/>JSON v1 Export · PendingRestore"]
    end

    subgraph Storage["Local Persistence"]
        SD[("SwiftData<br/>Book · Highlight · Bookmark · ReadingSession")]
        FS[("App Sandbox Documents<br/>Books/ · Covers/ · PendingRestore/")]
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

## Project Structure

```text
easylib/
├── EasyLib/
│   ├── App/
│   │   ├── EasyLibApp.swift            # App entry, SwiftData ModelContainer, onOpenURL
│   │   ├── Info.plist                  # Document types (EPUB/PDF/TXT/JSON), LAN & File Sharing
│   │   └── LaunchScreen.storyboard     # Full-screen native launch screen
│   ├── Models/
│   │   ├── Book.swift                  # @Model Book & sandbox path helpers
│   │   ├── Highlight.swift             # @Model Highlight & thoughts
│   │   ├── Bookmark.swift              # @Model Bookmark
│   │   ├── ReadingSession.swift        # @Model per-session duration & progress log
│   │   ├── ReaderSettings.swift        # Persistent typography & theme preferences
│   │   └── BookContentTypes.swift      # 7 themes, 4 highlight colors, fonts & enums
│   ├── Services/
│   │   ├── ZipArchive.swift            # Pure Swift ZIP + Apple Compression DEFLATE
│   │   ├── EPUBParser.swift            # EPUB 2/3 OPF, NCX/Nav TOC & cover parser
│   │   ├── TXTParser.swift             # Multi-encoding + fault-tolerant GBK + chapter splitter
│   │   ├── PDFParser.swift             # PDFKit metadata, thumbnail & outline extractor
│   │   ├── BookImportService.swift     # Streaming SHA-256 import & folder scanner
│   │   ├── WiFiTransferServer.swift    # NWListener HTTP server + embedded web UI
│   │   └── BackupService.swift         # Versioned JSON backup, merge & PendingRestore
│   ├── Readers/
│   │   ├── ReflowableWebReaderView.swift # WKWebView pagination, JS highlight & pull bookmark
│   │   └── PDFReaderEngineView.swift     # PDFKit view, annotations & theme tinting
│   ├── Views/
│   │   ├── MainTabView.swift           # 3-tab shell & Profile/Backup settings
│   │   ├── Bookshelf/                  # BookshelfView, BookCoverView, WiFiTransferView
│   │   ├── Reader/                     # ReaderContainerView, Settings, TOC, HighlightBar, NoteEditor
│   │   ├── Notes/                      # AllNotesView & Markdown exporter
│   │   └── Profile/                    # ReadingHistoryView & 7-day trend chart
│   └── Assets.xcassets/                # AppIcon (1024x1024) & AccentColor
├── EasyLibTests/
│   └── EasyLibTests.swift              # 10 unit tests covering parsers, Wi-Fi, stats & backup
├── Design/
│   └── AppIcon.svg                     # Vector source for the App Icon
├── docs/                               # Landing page (GitHub Pages / Cloudflare / Vercel), screenshots, video & covers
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

> **Note on Free Apple ID 7-Day Signing**: Apps signed with a free Personal Team expire after 7 days. Simply reconnect (or stay on the same Wi-Fi) and press **`⌘ + R`** in Xcode to re-sign in place — **do not delete the app**, and all your books, highlights, and reading history remain completely intact.

---

## Running Tests

EasyLib ships with unit tests covering TXT encoding/chapter edge cases, pure-Swift ZIP/EPUB decompression, PDF parsing, Wi-Fi HTTP multi-chunk uploads (including 8 MB payloads), reading streak statistics, and full JSON backup/restore/reattach round-trips:

```bash
xcodebuild test \
  -project EasyLib.xcodeproj \
  -scheme EasyLib \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

---

## Contributing

Issues and Pull Requests are warmly welcome! Please keep contributions aligned with EasyLib's core principles:
1. Keep **zero external third-party dependencies**.
2. Stay **free-Apple-ID compatible** (avoid entitlements requiring a paid Apple Developer Program).
3. If you add or remove files, update `EasyLib.xcodeproj` with `xcodegen generate` (never add an `info:` overwrite block in `project.yml`).

---

## License

Released under the [MIT License](LICENSE).
