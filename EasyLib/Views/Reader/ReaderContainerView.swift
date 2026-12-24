import Combine
import PDFKit
import SwiftData
import SwiftUI
import UIKit

struct ReaderContainerView: View {
    let book: Book
    var initialChapterIndex: Int? = nil
    var initialChapterProgress: Double? = nil
    var preserveReadingProgress: Bool = false
    var isArticleMode: Bool = false
    var sourceFeed: LibraryFeed? = nil

    private let favoritesStore = LibraryFavoritesStore.shared

    private var isArticleReader: Bool {
        isArticleMode || book.isLibraryArticle
    }

    private var activePageTurnMode: PageTurnMode {
        settings.pageTurnMode(for: book.format, isArticle: isArticleReader)
    }

    private struct SavedReadingSpot {
        let chapterIndex: Int
        let chapterProgress: Double
        let overallProgress: Double
    }

    private final class ReadingSessionTracker {
        var startDate: Date?
        var startProgress: Double = 0
        var flushedSeconds: Int = 0
    }

    private final class TXTHTMLRenderCache {
        private var storage: [Int: String] = [:]

        func html(for chapter: TXTChapter) -> String {
            if let cached = storage[chapter.index] {
                return cached
            }
            let rendered = TXTParser.renderChapterHTML(chapter)
            storage[chapter.index] = rendered
            return rendered
        }

        func clear() {
            storage.removeAll()
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(ReaderSettings.self) private var settings

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    // Loaded content states
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var epubData: EPUBBookData?
    @State private var txtData: TXTBookData?
    @State private var pdfDocument: PDFDocument?
    @State private var tocItems: [TOCItem] = []

    // Reading navigation & progress state
    @State private var currentChapterIndex: Int = 0
    @State private var currentChapterProgress: Double = 0
    @State private var currentPageInChapter: Int = 1
    @State private var totalPagesInChapter: Int = 1
    @State private var currentExcerpt: String = ""
    @State private var pendingAnchor: String?
    @State private var scrubberValue: Double = 0
    @State private var previousScrubSpot: (chapter: Int, progress: Double)?
    @State private var isScrubbing = false

    // Engine commands
    @State private var reflowCommand: ReflowableNavigationCommand?
    @State private var pdfCommand: PDFNavigationCommand?

    // UI overlays & sheets
    @State private var showChrome = false
    @State private var showTOCSheet = false
    @State private var initialPanelTab: ReaderPanelTab = .toc
    @State private var showSettingsSheet = false
    @State private var lastLightTheme: ReaderTheme = .sepia
    @State private var readerToast: String?

    // Pull-down bookmark gesture state (WeRead style)
    @State private var pullBookmarkOffset: CGFloat = 0
    private let pullTriggerThreshold: CGFloat = 64

    // Pull-up next-chapter gesture state (Scroll mode)
    @State private var pullNextChapterOffset: CGFloat = 0
    private let nextChapterPullThreshold: CGFloat = 28

    // Fullscreen zoomable illustration lightbox
    @State private var lightboxImage: ReaderLightboxImage?

    // Bookmark preview state (keeps original reading progress untouched when viewing a bookmark)
    @State private var savedReadingSpot: SavedReadingSpot?

    private var isBookmarkPreviewMode: Bool {
        savedReadingSpot != nil
    }

    // Selection & Highlights
    @State private var pendingSelection: PendingTextSelection?
    @State private var showNewNoteEditor = false
    @State private var editingHighlight: Highlight?

    // Per-session reading duration tracking (stored outside SwiftUI diff to avoid 1Hz redraws)
    @State private var sessionTracker = ReadingSessionTracker()
    @State private var txtHTMLCache = TXTHTMLRenderCache()
    @State private var displayedSessionMinutes: Int = 0
    @State private var progressSaveTask: Task<Void, Never>?

    // Flush elapsed reading seconds every 15 seconds rather than forcing 1Hz SwiftUI view updates
    private let readingTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    private var totalUnits: Int {
        switch book.format {
        case .epub: return max(epubData?.spine.count ?? book.totalChapters, 1)
        case .txt: return max(txtData?.chapters.count ?? book.totalChapters, 1)
        case .pdf: return max(pdfDocument?.pageCount ?? book.totalChapters, 1)
        }
    }

    private var currentChapterTitle: String {
        switch book.format {
        case .epub:
            if let spine = epubData?.spine, spine.indices.contains(currentChapterIndex) {
                return spine[currentChapterIndex].title
            }
            return book.title
        case .txt:
            if let chapters = txtData?.chapters, chapters.indices.contains(currentChapterIndex) {
                return chapters[currentChapterIndex].title
            }
            return book.title
        case .pdf:
            return "第 \(currentChapterIndex + 1) / \(totalUnits) 页"
        }
    }

    private var previousChapterTitle: String? {
        guard currentChapterIndex > 0 else { return nil }
        switch book.format {
        case .epub:
            guard let spine = epubData?.spine, spine.indices.contains(currentChapterIndex - 1) else { return nil }
            return spine[currentChapterIndex - 1].title
        case .txt:
            guard let chapters = txtData?.chapters, chapters.indices.contains(currentChapterIndex - 1) else { return nil }
            return chapters[currentChapterIndex - 1].title
        case .pdf:
            return nil
        }
    }

    private var nextChapterTitle: String? {
        guard currentChapterIndex + 1 < totalUnits else { return nil }
        switch book.format {
        case .epub:
            guard let spine = epubData?.spine, spine.indices.contains(currentChapterIndex + 1) else { return nil }
            return spine[currentChapterIndex + 1].title
        case .txt:
            guard let chapters = txtData?.chapters, chapters.indices.contains(currentChapterIndex + 1) else { return nil }
            return chapters[currentChapterIndex + 1].title
        case .pdf:
            return nil
        }
    }

    private var usesSingleUnitProgressScrubber: Bool {
        ReaderPaginationHelper.isSingleUnitProgressScrubber(
            totalUnits: totalUnits,
            isPDF: book.format == .pdf
        )
    }

    private var overallProgress: Double {
        guard totalUnits > 0 else { return 0 }
        if book.format == .pdf {
            if totalUnits <= 1 { return 1.0 }
            return Double(currentChapterIndex) / Double(totalUnits - 1)
        } else {
            let unitSpan = 1.0 / Double(totalUnits)
            return min(max((Double(currentChapterIndex) + currentChapterProgress) * unitSpan, 0), 1)
        }
    }

    private var matchingBookmarksAtCurrentSpot: [Bookmark] {
        book.bookmarks.filter { bm in
            ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
                bookmarkChapterIndex: bm.chapterIndex,
                bookmarkProgress: bm.chapterProgress,
                currentChapterIndex: currentChapterIndex,
                currentChapterProgress: currentChapterProgress,
                currentPageInChapter: currentPageInChapter,
                totalPagesInChapter: totalPagesInChapter,
                isPDF: book.format == .pdf,
                isPaginated: activePageTurnMode == .paginated
            )
        }
    }

    private var activeBookmarkAtCurrentSpot: Bookmark? {
        matchingBookmarksAtCurrentSpot.first
    }

    private func highlightsPayload(forChapter chapterIdx: Int) -> [HighlightRenderPayload] {
        guard !isArticleReader, chapterIdx >= 0 && chapterIdx < totalUnits else { return [] }
        return book.highlights
            .filter { $0.chapterIndex == chapterIdx }
            .map { hl in
                HighlightRenderPayload(
                    id: hl.id.uuidString,
                    text: hl.selectedText,
                    startOffset: hl.startOffset,
                    endOffset: hl.endOffset,
                    bgColor: hl.color.cssBackground,
                    underlineColor: hl.color.cssUnderline,
                    style: hl.style.rawValue,
                    hasNote: hl.hasNote
                )
            }
    }

    private var currentChapterHighlightsPayload: [HighlightRenderPayload] {
        highlightsPayload(forChapter: currentChapterIndex)
    }

    private func epubSource(at index: Int, in epub: EPUBBookData) -> ReflowableContentSource? {
        guard epub.spine.indices.contains(index) else { return nil }
        return .epubFile(fileURL: epub.spine[index].fileURL, readAccessURL: epub.rootDirectory)
    }

    private func txtSource(at index: Int, in txt: TXTBookData) -> ReflowableContentSource? {
        guard txt.chapters.indices.contains(index) else { return nil }
        let chapter = txt.chapters[index]
        return .htmlString(
            html: txtHTMLCache.html(for: chapter),
            identifier: "\(book.id.uuidString)-ch-\(chapter.index)"
        )
    }

    private var allPDFHighlightsPayload: [PDFHighlightPayload] {
        book.highlights.compactMap { hl in
            guard let json = hl.pdfRectsJSON else { return nil }
            return PDFHighlightPayload(
                id: hl.id,
                pageIndex: hl.chapterIndex,
                color: hl.color,
                style: hl.style,
                rectsJSON: json
            )
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            settings.theme.backgroundColor
                .ignoresSafeArea()

            if isLoading {
                VStack(spacing: 14) {
                    Spacer()
                    ProgressView()
                        .tint(settings.theme.textColor)
                    Text("正在打开《\(book.title)》...")
                        .font(.subheadline)
                        .foregroundStyle(settings.theme.textColor.opacity(0.75))
                    Spacer()
                }
            } else if let error = loadError {
                VStack(spacing: 16) {
                    Spacer()
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(WeReadColors.warmAmber)
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(settings.theme.textColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("返回书架") { dismiss() }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                }
            } else {
                // Pull-down bookmark header revealed behind the pulled page (WeRead style, Screenshot 1)
                if !isArticleReader && pullBookmarkOffset > 1 {
                    PullBookmarkBanner(
                        offset: pullBookmarkOffset,
                        threshold: pullTriggerThreshold,
                        isBookmarked: activeBookmarkAtCurrentSpot != nil,
                        headerColor: settings.theme.pullBookmarkHeaderColor
                    )
                    .zIndex(5)
                }

                // Main Reader Canvas (slides down smoothly while pulling to bookmark)
                ZStack {
                    readerEngineContent
                        .ignoresSafeArea(edges: .bottom)

                    minimalHUD
                }
                .offset(y: isArticleReader ? 0 : pullBookmarkOffset)
                .animation(.interactiveSpring(response: 0.28, dampingFraction: 0.85), value: pullBookmarkOffset == 0)

                // Pull-up next chapter banner (Scroll mode, suppressed on final chapter or single-unit articles)
                if activePageTurnMode == .scroll && nextChapterTitle != nil && pullNextChapterOffset > 1 && pendingSelection == nil {
                    VStack {
                        Spacer()
                        PullNextChapterBanner(
                            offset: pullNextChapterOffset,
                            threshold: nextChapterPullThreshold,
                            nextChapterTitle: nextChapterTitle,
                            theme: settings.theme
                        )
                        .padding(.bottom, 18)
                    }
                    .transition(.opacity)
                    .zIndex(15)
                    .allowsHitTesting(false)
                }

                // Floating text selection toolbar (WeRead style)
                if !isArticleReader, let selection = pendingSelection {
                    VStack {
                        Spacer()
                        HighlightActionBar(
                            selectedText: selection.text,
                            selectedStyle: Bindable(settings).defaultHighlightStyle,
                            onHighlight: { color, style in
                                saveHighlight(from: selection, color: color, style: style, note: "")
                            },
                            onWriteNote: {
                                showNewNoteEditor = true
                            },
                            onCopy: {
                                UIPasteboard.general.string = selection.text
                                clearActiveSelection()
                                showToast("已复制到剪贴板")
                            },
                            onCancel: {
                                clearActiveSelection()
                            }
                        )
                        .frame(maxWidth: isRegularWidth ? WeReadAdaptiveLayout.readerFloatingBarMaxWidth : .infinity)
                        .padding(.horizontal, 12)
                        .padding(.bottom, showChrome ? 136 : 40)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
                }

                // Bookmark preview floating bar (keeps original reading progress untouched)
                if isBookmarkPreviewMode && pendingSelection == nil {
                    VStack {
                        Spacer()
                        bookmarkPreviewBar
                            .frame(maxWidth: isRegularWidth ? WeReadAdaptiveLayout.readerFloatingBarMaxWidth : .infinity)
                            .padding(.horizontal, 16)
                            .padding(.bottom, showChrome ? 136 : 36)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(25)
                }

                // Top & Bottom immersive toolbars
                if showChrome {
                    chromeOverlay
                        .transition(.opacity)
                        .zIndex(30)
                }

                // Subtle reader toast
                if let toast = readerToast {
                    VStack {
                        WeReadToastBanner(message: toast)
                            .padding(.top, 60)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
                    .allowsHitTesting(false)
                }
            }
        }
        .statusBarHidden(!showChrome && pullBookmarkOffset <= 1)
        .preferredColorScheme(settings.theme.isDark ? .dark : .light)
        .focusable(true)
        .onKeyPress(phases: .down) { press in
            handleReaderKeyPress(press)
        }
        .animation(.easeInOut(duration: 0.2), value: showChrome)
        .animation(.easeInOut(duration: 0.2), value: pendingSelection != nil)
        .animation(.easeInOut(duration: 0.2), value: readerToast)
        .task {
            if !settings.theme.isDark {
                lastLightTheme = settings.theme
            }
            await loadBookContent()
        }
        .onReceive(readingTimer) { _ in
            guard !isLoading && loadError == nil && scenePhase == .active else { return }
            flushSessionReadingSeconds()
            persistReadingProgress()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                finalizeReadingSession()
                persistReadingProgress()
            case .inactive:
                flushSessionReadingSeconds()
                persistReadingProgress()
            case .active:
                if !isLoading && loadError == nil && sessionTracker.startDate == nil {
                    beginReadingSession()
                }
            @unknown default:
                break
            }
        }
        .onDisappear {
            finalizeReadingSession()
            persistReadingProgress()
        }
        .sheet(isPresented: $showTOCSheet) {
            ReaderTOCSheet(
                book: book,
                tocItems: tocItems,
                currentChapterIndex: currentChapterIndex,
                currentChapterProgress: currentChapterProgress,
                currentPageInChapter: currentPageInChapter,
                totalPagesInChapter: totalPagesInChapter,
                isPaginated: activePageTurnMode == .paginated,
                isArticleMode: isArticleReader,
                selectedTab: isArticleReader ? .toc : initialPanelTab,
                onSelectTOC: { item in
                    jumpToChapter(item.chapterIndex, progress: 0, anchor: item.anchor)
                },
                onSelectHighlight: { hl in
                    jumpToChapter(hl.chapterIndex, progress: 0, anchor: nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        editingHighlight = hl
                    }
                },
                onDeleteHighlight: { hl in
                    book.highlights.removeAll { $0.id == hl.id }
                    modelContext.delete(hl)
                    try? modelContext.save()
                },
                onSelectBookmark: { bm in
                    let alreadyOnBookmarkSpot = ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
                        bookmarkChapterIndex: bm.chapterIndex,
                        bookmarkProgress: bm.chapterProgress,
                        currentChapterIndex: currentChapterIndex,
                        currentChapterProgress: currentChapterProgress,
                        currentPageInChapter: currentPageInChapter,
                        totalPagesInChapter: totalPagesInChapter,
                        isPDF: book.format == .pdf,
                        isPaginated: activePageTurnMode == .paginated
                    )
                    if !alreadyOnBookmarkSpot && savedReadingSpot == nil {
                        persistReadingProgress()
                        savedReadingSpot = SavedReadingSpot(
                            chapterIndex: currentChapterIndex,
                            chapterProgress: currentChapterProgress,
                            overallProgress: overallProgress
                        )
                    }
                    jumpToChapter(bm.chapterIndex, progress: bm.chapterProgress, anchor: nil)
                },
                onDeleteBookmark: { bm in
                    deleteBookmarks([bm])
                },
                onDeleteBookmarks: { items in
                    deleteBookmarks(items)
                }
            )
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showSettingsSheet) {
            ReaderSettingsSheet(bookFormat: book.format, isArticleMode: isArticleReader)
                .presentationDetents([.medium, .height(480)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showNewNoteEditor) {
            if let selection = pendingSelection {
                NoteEditorSheet(
                    quotedText: selection.text,
                    chapterTitle: selection.chapterTitle,
                    isEditingExisting: false,
                    selectedColor: .yellow,
                    selectedStyle: settings.defaultHighlightStyle,
                    noteText: "",
                    onSave: { color, style, note in
                        saveHighlight(from: selection, color: color, style: style, note: note)
                    },
                    onDelete: nil
                )
                .presentationDetents([.medium, .large])
            }
        }
        .sheet(item: $editingHighlight) { hl in
            NoteEditorSheet(
                quotedText: hl.selectedText,
                chapterTitle: hl.chapterTitle,
                isEditingExisting: true,
                selectedColor: hl.color,
                selectedStyle: hl.style,
                noteText: hl.note,
                onSave: { color, style, note in
                    hl.color = color
                    hl.style = style
                    hl.note = note
                    hl.updatedAt = Date()
                    try? modelContext.save()
                    showToast("已更新想法")
                },
                onDelete: {
                    modelContext.delete(hl)
                    try? modelContext.save()
                    showToast("已删除划线")
                }
            )
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(item: $lightboxImage) { item in
            ReaderImageLightboxView(item: item)
        }
    }

    @ViewBuilder
    private var readerEngineContent: some View {
        switch book.format {
        case .epub:
            if let epub = epubData, epub.spine.indices.contains(currentChapterIndex) {
                let spineItem = epub.spine[currentChapterIndex]
                ReflowableWebReaderView(
                    source: .epubFile(fileURL: spineItem.fileURL, readAccessURL: epub.rootDirectory),
                    previousSource: epubSource(at: currentChapterIndex - 1, in: epub),
                    nextSource: epubSource(at: currentChapterIndex + 1, in: epub),
                    chapterIndex: currentChapterIndex,
                    chapterTitle: spineItem.title,
                    previousChapterTitle: previousChapterTitle,
                    nextChapterTitle: nextChapterTitle,
                    isArticleMode: isArticleReader,
                    initialProgress: currentChapterProgress,
                    initialAnchor: pendingAnchor,
                    highlights: currentChapterHighlightsPayload,
                    previousHighlights: highlightsPayload(forChapter: currentChapterIndex - 1),
                    nextHighlights: highlightsPayload(forChapter: currentChapterIndex + 1),
                    theme: settings.theme,
                    fontSize: settings.fontSize,
                    lineHeight: settings.lineHeight,
                    fontFamily: settings.fontFamily,
                    pageTurnMode: activePageTurnMode,
                    horizontalMargin: settings.horizontalMargin,
                    wideScreenTwoColumn: settings.wideScreenTwoColumn,
                    command: reflowCommand,
                    onProgressChange: handleReflowProgress,
                    onToggleChrome: { showChrome.toggle() },
                    onRequestNextChapter: goToNextChapter,
                    onRequestPreviousChapter: goToPreviousChapterAtEnd,
                    onSelectionChanged: { if !isArticleReader { pendingSelection = $0 } },
                    onHighlightTapped: { if !isArticleReader { handleHighlightTap($0) } },
                    onPullBookmarkOffsetChanged: { if !isArticleReader { pullBookmarkOffset = $0 } },
                    onPullBookmarkReleased: { shouldToggle in
                        if !isArticleReader && shouldToggle { toggleBookmark() }
                    },
                    onPullNextChapterOffsetChanged: { pullNextChapterOffset = $0 },
                    onImageTapped: { src, alt in
                        lightboxImage = ReaderLightboxImage(src: src, alt: alt)
                    },
                    enablePullBookmark: !isArticleReader,
                    enableHighlights: !isArticleReader
                )
            }

        case .txt:
            if let txt = txtData, txt.chapters.indices.contains(currentChapterIndex) {
                let chapter = txt.chapters[currentChapterIndex]
                ReflowableWebReaderView(
                    source: .htmlString(
                        html: txtHTMLCache.html(for: chapter),
                        identifier: "\(book.id.uuidString)-ch-\(chapter.index)"
                    ),
                    previousSource: txtSource(at: currentChapterIndex - 1, in: txt),
                    nextSource: txtSource(at: currentChapterIndex + 1, in: txt),
                    chapterIndex: currentChapterIndex,
                    chapterTitle: chapter.title,
                    previousChapterTitle: previousChapterTitle,
                    nextChapterTitle: nextChapterTitle,
                    isArticleMode: isArticleReader,
                    initialProgress: currentChapterProgress,
                    initialAnchor: nil,
                    highlights: currentChapterHighlightsPayload,
                    previousHighlights: highlightsPayload(forChapter: currentChapterIndex - 1),
                    nextHighlights: highlightsPayload(forChapter: currentChapterIndex + 1),
                    theme: settings.theme,
                    fontSize: settings.fontSize,
                    lineHeight: settings.lineHeight,
                    fontFamily: settings.fontFamily,
                    pageTurnMode: activePageTurnMode,
                    horizontalMargin: settings.horizontalMargin,
                    wideScreenTwoColumn: settings.wideScreenTwoColumn,
                    command: reflowCommand,
                    onProgressChange: handleReflowProgress,
                    onToggleChrome: { showChrome.toggle() },
                    onRequestNextChapter: goToNextChapter,
                    onRequestPreviousChapter: goToPreviousChapterAtEnd,
                    onSelectionChanged: { if !isArticleReader { pendingSelection = $0 } },
                    onHighlightTapped: { if !isArticleReader { handleHighlightTap($0) } },
                    onPullBookmarkOffsetChanged: { if !isArticleReader { pullBookmarkOffset = $0 } },
                    onPullBookmarkReleased: { shouldToggle in
                        if !isArticleReader && shouldToggle { toggleBookmark() }
                    },
                    onPullNextChapterOffsetChanged: { pullNextChapterOffset = $0 },
                    onImageTapped: { src, alt in
                        lightboxImage = ReaderLightboxImage(src: src, alt: alt)
                    },
                    enablePullBookmark: !isArticleReader,
                    enableHighlights: !isArticleReader
                )
            }

        case .pdf:
            if let doc = pdfDocument {
                PDFReaderEngineView(
                    document: doc,
                    initialPageIndex: currentChapterIndex,
                    highlights: allPDFHighlightsPayload,
                    theme: settings.theme,
                    pageTurnMode: activePageTurnMode,
                    wideScreenTwoColumn: settings.wideScreenTwoColumn,
                    command: pdfCommand,
                    onPageChanged: { pageIndex, totalPages, excerpt in
                        currentChapterIndex = pageIndex
                        currentPageInChapter = pageIndex + 1
                        totalPagesInChapter = totalPages
                        if !excerpt.isEmpty {
                            currentExcerpt = excerpt
                        }
                        if !isScrubbing {
                            scrubberValue = Double(pageIndex)
                        }
                        scheduleDebouncedProgressSave()
                    },
                    onToggleChrome: { showChrome.toggle() },
                    onSelectionChanged: { if !isArticleReader { pendingSelection = $0 } },
                    onHighlightTapped: { if !isArticleReader { handleHighlightTap($0) } },
                    onPullBookmarkOffsetChanged: { if !isArticleReader { pullBookmarkOffset = $0 } },
                    onPullBookmarkReleased: { shouldToggle in
                        if !isArticleReader && shouldToggle { toggleBookmark() }
                    }
                )
            }
        }
    }

    private static let hudTimeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    private func titleForChapterUnit(at index: Int) -> String {
        switch book.format {
        case .epub:
            if let spine = epubData?.spine, spine.indices.contains(index) {
                return spine[index].title
            }
            return "第 \(index + 1) 章"
        case .txt:
            if let chapters = txtData?.chapters, chapters.indices.contains(index) {
                return chapters[index].title
            }
            return "第 \(index + 1) 章"
        case .pdf:
            return "第 \(index + 1) / \(totalUnits) 页"
        }
    }

    private var minimalHUD: some View {
        ZStack(alignment: .topTrailing) {
            VStack {
                HStack {
                    Text(currentChapterTitle)
                        .font(.system(size: 11))
                        .foregroundStyle(settings.theme.textColor.opacity(0.45))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.leading, isRegularWidth ? 28 : 20)
                .padding(.trailing, !isArticleReader && activeBookmarkAtCurrentSpot != nil && pullBookmarkOffset <= 1 ? (isRegularWidth ? 54 : 46) : (isRegularWidth ? 28 : 20))
                .padding(.top, 8)

                Spacer()

                HStack {
                    if book.format == .pdf {
                        Text("第 \(currentChapterIndex + 1) / \(totalUnits) 页")
                    } else if totalUnits <= 1 {
                        Text("第 \(currentPageInChapter)/\(totalPagesInChapter) 页")
                    } else {
                        Text("第 \(currentChapterIndex + 1)/\(totalUnits) 章 · 本章 \(currentPageInChapter)/\(totalPagesInChapter) 页")
                    }
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        HStack(spacing: 8) {
                            Text(Self.hudTimeFormatter.string(from: context.date))
                            Text(String(format: "%.1f%%", overallProgress * 100))
                        }
                    }
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(settings.theme.textColor.opacity(0.45))
                .padding(.horizontal, isRegularWidth ? 28 : 20)
                .padding(.bottom, 10)
            }

            // Subtle physical bookmark ribbon tucked inside top-right safe area when current page is bookmarked
            if !isArticleReader && activeBookmarkAtCurrentSpot != nil && pullBookmarkOffset <= 1 {
                BookmarkRibbonShape()
                    .fill(WeReadColors.bookmarkGold)
                    .frame(width: 14, height: 22)
                    .padding(.top, 4)
                    .padding(.trailing, 22)
            }
        }
        .allowsHitTesting(false)
        .opacity(showChrome ? 0 : 1)
    }

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: 6) {
                Button {
                    finalizeReadingSession()
                    persistReadingProgress()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("返回")

                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(currentChapterTitle)
                            .lineLimit(1)
                        if displayedSessionMinutes >= 1 {
                            Text("·")
                            Text("本次 \(displayedSessionMinutes) 分钟")
                                .foregroundStyle(WeReadColors.accent)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(settings.theme.textColor.opacity(0.6))
                }

                Spacer()

                if isArticleReader {
                    let isFav = favoritesStore.isFavorited(book: book)
                    Button {
                        let nowFavorited = favoritesStore.toggle(book: book, matchingFeed: sourceFeed)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        showToast(nowFavorited ? "已收藏文章" : "已取消收藏")
                    } label: {
                        Image(systemName: isFav ? "star.fill" : "star")
                            .font(.title3)
                            .foregroundStyle(isFav ? WeReadColors.warmAmber : settings.theme.textColor)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(isFav ? "取消收藏文章" : "收藏文章")
                } else {
                    Button {
                        toggleBookmark()
                    } label: {
                        Image(systemName: activeBookmarkAtCurrentSpot != nil ? "bookmark.fill" : "bookmark")
                            .font(.title3)
                            .foregroundStyle(activeBookmarkAtCurrentSpot != nil ? WeReadColors.bookmarkGold : settings.theme.textColor)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("添加或取消书签")
                }
            }
            .padding(.horizontal, isRegularWidth ? 24 : 12)
            .padding(.vertical, 6)
            .frame(maxWidth: isRegularWidth ? WeReadAdaptiveLayout.readerChromeMaxWidth + 120 : .infinity)
            .frame(maxWidth: .infinity)
            .background(settings.theme.chromeBackgroundColor.opacity(0.97))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.08))
                    .frame(height: 0.5)
            }
            .shadow(color: .black.opacity(0.06), radius: 8, y: 2)

            Spacer()

            // Live chapter/page/article scrubbing preview bubble (WeRead style)
            if isScrubbing {
                VStack(spacing: 4) {
                    if usesSingleUnitProgressScrubber {
                        let pct = Int((min(max(scrubberValue, 0), 1) * 100).rounded())
                        Text("跳转到 \(pct)%")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(WeReadColors.accent)
                        Text(currentChapterTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(settings.theme.textColor)
                            .lineLimit(1)
                    } else {
                        let previewIdx = min(max(Int(scrubberValue.rounded()), 0), max(totalUnits - 1, 0))
                        Text(book.format == .pdf ? "跳转到第 \(previewIdx + 1) 页" : "第 \(previewIdx + 1) / \(totalUnits) 章")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(WeReadColors.accent)
                        Text(titleForChapterUnit(at: previewIdx))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(settings.theme.textColor)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(settings.theme.chromeBackgroundColor.opacity(0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(settings.theme.textColor.opacity(0.10), lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }

            if let spot = previousScrubSpot, !isScrubbing {
                HStack(spacing: 4) {
                    Button {
                        previousScrubSpot = nil
                        jumpToChapter(spot.chapter, progress: spot.progress, anchor: nil)
                    } label: {
                        Label("返回跳转前的位置", systemImage: "arrow.uturn.backward")
                            .padding(.leading, 14).frame(minHeight: 44)
                    }
                    Button { previousScrubSpot = nil } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }.accessibilityLabel("关闭返回提示")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(settings.theme.textColor)
                .background(settings.theme.chromeBackgroundColor, in: Capsule())
                .overlay(Capsule().strokeBorder(settings.theme.textColor.opacity(0.12)))
                .padding(.bottom, 10)
            }

            // Bottom bar
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    if usesSingleUnitProgressScrubber {
                        Button {
                            reflowCommand = ReflowableNavigationCommand(token: UUID(), action: .previousPage)
                        } label: {
                            Text("上一屏")
                                .font(.caption.weight(.medium))
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .disabled(currentChapterProgress <= 0.001 && currentPageInChapter <= 1)

                        Slider(
                            value: $scrubberValue,
                            in: 0.0...1.0
                        ) { editing in
                            withAnimation(.easeOut(duration: 0.16)) {
                                isScrubbing = editing
                            }
                            if !editing {
                                let clamped = min(max(scrubberValue, 0), 1)
                                if abs(clamped - currentChapterProgress) > 0.001 {
                                    previousScrubSpot = (currentChapterIndex, currentChapterProgress)
                                    jumpToChapter(currentChapterIndex, progress: clamped, anchor: nil)
                                }
                            }
                        }
                        .tint(WeReadColors.accent)

                        Button {
                            reflowCommand = ReflowableNavigationCommand(token: UUID(), action: .nextPage)
                        } label: {
                            Text("下一屏")
                                .font(.caption.weight(.medium))
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .disabled(currentChapterProgress >= 0.999 && currentPageInChapter >= totalPagesInChapter)
                    } else {
                        Button {
                            if book.format == .pdf {
                                pdfCommand = PDFNavigationCommand(token: UUID(), action: .previousPage)
                            } else {
                                goToPreviousChapter()
                            }
                        } label: {
                            Text(book.format == .pdf ? "上一页" : "上一章")
                                .font(.caption.weight(.medium))
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .disabled(currentChapterIndex <= 0)

                        Slider(
                            value: $scrubberValue,
                            in: 0...Double(max(totalUnits - 1, 1)),
                            step: 1
                        ) { editing in
                            withAnimation(.easeOut(duration: 0.16)) {
                                isScrubbing = editing
                            }
                            if !editing {
                                let target = Int(scrubberValue.rounded())
                                if totalUnits > 1 && target != currentChapterIndex {
                                    previousScrubSpot = (currentChapterIndex, currentChapterProgress)
                                    jumpToChapter(target, progress: 0, anchor: nil)
                                }
                            }
                        }
                        .tint(WeReadColors.accent)
                        .disabled(totalUnits <= 1)
                        .accessibilityLabel(book.format == .pdf ? "页码" : "章节")

                        Button {
                            if book.format == .pdf {
                                pdfCommand = PDFNavigationCommand(token: UUID(), action: .nextPage)
                            } else {
                                goToNextChapter()
                            }
                        } label: {
                            Text(book.format == .pdf ? "下一页" : "下一章")
                                .font(.caption.weight(.medium))
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .disabled(currentChapterIndex >= totalUnits - 1)
                    }
                }
                .padding(.horizontal, 16)

                HStack {
                    bottomBarButton(icon: "list.bullet", label: "目录") {
                        initialPanelTab = .toc
                        showTOCSheet = true
                    }

                    if !isArticleReader {
                        bottomBarButton(
                            icon: "bookmark",
                            label: "书签",
                            badgeCount: book.bookmarks.count
                        ) {
                            initialPanelTab = .bookmarks
                            showTOCSheet = true
                        }

                        bottomBarButton(
                            icon: "quote.bubble",
                            label: "笔记",
                            badgeCount: book.highlights.count
                        ) {
                            initialPanelTab = .notes
                            showTOCSheet = true
                        }
                    }

                    bottomBarButton(
                        icon: settings.theme.isDark ? "sun.max" : "moon",
                        label: settings.theme.isDark ? "日间" : "夜间"
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if settings.theme.isDark {
                            settings.theme = lastLightTheme
                        } else {
                            lastLightTheme = settings.theme
                            settings.theme = .dark
                        }
                    }

                    bottomBarButton(icon: "textformat.size", label: "设置") {
                        showSettingsSheet = true
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(maxWidth: isRegularWidth ? WeReadAdaptiveLayout.readerChromeMaxWidth : .infinity)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .background(settings.theme.chromeBackgroundColor.opacity(0.97))
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.08))
                    .frame(height: 0.5)
            }
            .shadow(color: .black.opacity(0.06), radius: 8, y: -2)
        }
        .foregroundStyle(settings.theme.textColor)
    }

    private var bookmarkPreviewBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "bookmark.fill")
                .font(.caption)
                .foregroundStyle(WeReadColors.bookmarkGold)

            Text("书签浏览")
                .font(.caption.weight(.medium))
                .foregroundStyle(settings.theme.textColor.opacity(0.85))
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                commitCurrentSpotAsReadingProgress()
            } label: {
                Text("设为进度")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(settings.theme.textColor.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(settings.theme.textColor.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                returnToSavedReadingProgress()
            } label: {
                Text("返回原进度")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(WeReadColors.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(settings.theme.chromeBackgroundColor.opacity(0.95), in: Capsule())
        .overlay(
            Capsule()
                .stroke(settings.theme.textColor.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private func returnToSavedReadingProgress() {
        guard let spot = savedReadingSpot else { return }
        savedReadingSpot = nil
        jumpToChapter(spot.chapterIndex, progress: spot.chapterProgress, anchor: nil)
        showToast("已返回原阅读进度")
    }

    private func commitCurrentSpotAsReadingProgress() {
        savedReadingSpot = nil
        persistReadingProgress()
        showToast("已将当前页设为阅读进度")
    }

    private func handleReaderKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard !isLoading,
              loadError == nil,
              !showTOCSheet,
              !showSettingsSheet,
              !showNewNoteEditor,
              editingHighlight == nil else {
            return .ignored
        }

        switch press.key {
        case .rightArrow, .downArrow, .space:
            if book.format == .pdf {
                pdfCommand = PDFNavigationCommand(token: UUID(), action: .nextPage)
            } else {
                reflowCommand = ReflowableNavigationCommand(token: UUID(), action: .nextPage)
            }
            return .handled
        case .leftArrow, .upArrow:
            if book.format == .pdf {
                pdfCommand = PDFNavigationCommand(token: UUID(), action: .previousPage)
            } else {
                reflowCommand = ReflowableNavigationCommand(token: UUID(), action: .previousPage)
            }
            return .handled
        case .escape:
            if pendingSelection != nil {
                clearActiveSelection()
            } else if showChrome {
                showChrome = false
            } else {
                finalizeReadingSession()
                persistReadingProgress()
                dismiss()
            }
            return .handled
        default:
            return .ignored
        }
    }

    private func bottomBarButton(icon: String, label: String, badgeCount: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 18))
                        .frame(width: 28, height: 22)

                    if badgeCount > 0 {
                        Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(WeReadColors.accent, in: Capsule())
                            .offset(x: 9, y: -3)
                    }
                }
                Text(label)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Reading Session Lifecycle

    private func beginReadingSession() {
        sessionTracker.startDate = Date()
        sessionTracker.startProgress = savedReadingSpot?.overallProgress ?? overallProgress
        sessionTracker.flushedSeconds = 0
        displayedSessionMinutes = 0
    }

    private func flushSessionReadingSeconds() {
        guard let start = sessionTracker.startDate else { return }
        let totalElapsed = max(Int(Date().timeIntervalSince(start)), 0)
        let delta = max(totalElapsed - sessionTracker.flushedSeconds, 0)
        if delta > 0 {
            book.readingSeconds += delta
            sessionTracker.flushedSeconds = totalElapsed
        }
        let mins = totalElapsed / 60
        if mins != displayedSessionMinutes {
            displayedSessionMinutes = mins
        }
    }

    private func finalizeReadingSession() {
        guard let start = sessionTracker.startDate else { return }
        flushSessionReadingSeconds()
        let elapsed = sessionTracker.flushedSeconds
        sessionTracker.startDate = nil
        sessionTracker.flushedSeconds = 0
        displayedSessionMinutes = 0

        guard elapsed >= 5 else { return }
        let session = ReadingSession(
            bookId: book.id,
            bookTitle: book.title,
            chapterTitle: currentChapterTitle,
            startedAt: start,
            endedAt: Date(),
            durationSeconds: elapsed,
            startProgress: sessionTracker.startProgress,
            endProgress: savedReadingSpot?.overallProgress ?? overallProgress
        )
        modelContext.insert(session)
        try? modelContext.save()
    }

    // MARK: - Loading & Navigation Logic

    @MainActor
    private func loadBookContent() async {
        isLoading = true
        loadError = nil

        let fileURL = book.fileURL
        let format = book.format
        let extractDir = book.extractedEPUBDirectory
        let bookTitle = book.title

        do {
            switch format {
            case .epub:
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try EPUBParser.parse(epubURL: fileURL, extractDirectory: extractDir)
                }.value
                epubData = parsed
                tocItems = parsed.toc
                book.totalChapters = max(parsed.spine.count, 1)

            case .txt:
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try TXTParser.parse(fileURL: fileURL, fallbackTitle: bookTitle)
                }.value
                txtHTMLCache.clear()
                txtData = parsed
                tocItems = parsed.toc
                book.totalChapters = max(parsed.chapters.count, 1)

            case .pdf:
                let doc = await Task.detached(priority: .userInitiated) {
                    PDFDocument(url: fileURL)
                }.value
                guard let doc else {
                    loadError = "无法解析该 PDF 文件，文件可能已损坏或受密码保护"
                    isLoading = false
                    return
                }
                pdfDocument = doc
                tocItems = PDFParser.extractTOC(from: doc)
                book.totalChapters = max(doc.pageCount, 1)
            }

            let savedChapter = min(max(book.currentChapterIndex, 0), max(totalUnits - 1, 0))
            let savedProgress = min(max(book.currentChapterProgress, 0), 1)
            if preserveReadingProgress {
                savedReadingSpot = SavedReadingSpot(
                    chapterIndex: savedChapter,
                    chapterProgress: savedProgress,
                    overallProgress: book.progress
                )
            }
            let targetChapter = initialChapterIndex ?? savedChapter
            let targetProgress = initialChapterProgress ?? savedProgress
            currentChapterIndex = min(max(targetChapter, 0), max(totalUnits - 1, 0))
            currentChapterProgress = min(max(targetProgress, 0), 1)
            scrubberValue = usesSingleUnitProgressScrubber ? currentChapterProgress : Double(currentChapterIndex)
            if !preserveReadingProgress {
                book.lastOpenedAt = Date()
            }
            try? modelContext.save()
            isLoading = false
            beginReadingSession()
        } catch {
            loadError = error.localizedDescription
            isLoading = false
        }
    }

    private func handleReflowProgress(_ progress: Double, _ page: Int, _ totalPages: Int, _ excerpt: String) {
        let clamped = min(max(progress, 0), 1)
        let meaningfulChange = abs(clamped - currentChapterProgress) >= 0.002
            || page != currentPageInChapter
            || totalPages != totalPagesInChapter
        if meaningfulChange {
            currentChapterProgress = clamped
            currentPageInChapter = page
            totalPagesInChapter = totalPages
            if usesSingleUnitProgressScrubber && !isScrubbing {
                scrubberValue = clamped
            }
            scheduleDebouncedProgressSave()
        }
        if !excerpt.isEmpty && excerpt != currentExcerpt {
            currentExcerpt = excerpt
        }
    }

    private func jumpToChapter(_ index: Int, progress: Double, anchor: String?) {
        let clamped = min(max(index, 0), max(totalUnits - 1, 0))
        clearActiveSelection()

        if book.format == .pdf {
            currentChapterIndex = clamped
            scrubberValue = Double(clamped)
            pdfCommand = PDFNavigationCommand(token: UUID(), action: .goToPage(clamped))
        } else if clamped == currentChapterIndex {
            if let anchor, !anchor.isEmpty {
                reflowCommand = ReflowableNavigationCommand(token: UUID(), action: .scrollToAnchor(anchor))
            } else {
                currentChapterProgress = progress
                if usesSingleUnitProgressScrubber && !isScrubbing {
                    scrubberValue = progress
                }
                reflowCommand = ReflowableNavigationCommand(token: UUID(), action: .seekToProgress(progress))
            }
        } else {
            currentChapterIndex = clamped
            currentChapterProgress = progress
            pendingAnchor = anchor
            scrubberValue = usesSingleUnitProgressScrubber ? progress : Double(clamped)
        }
        persistReadingProgress()
    }

    private func goToNextChapter() {
        guard currentChapterIndex + 1 < totalUnits else {
            showToast("已经是最后一章了")
            return
        }
        jumpToChapter(currentChapterIndex + 1, progress: 0, anchor: nil)
    }

    private func goToPreviousChapter() {
        guard currentChapterIndex > 0 else {
            showToast("已经是第一章了")
            return
        }
        jumpToChapter(currentChapterIndex - 1, progress: 0, anchor: nil)
    }

    private func goToPreviousChapterAtEnd() {
        guard currentChapterIndex > 0 else {
            showToast("已经是第一页了")
            return
        }
        jumpToChapter(currentChapterIndex - 1, progress: 1.0, anchor: nil)
    }

    private func scheduleDebouncedProgressSave() {
        progressSaveTask = Self.debounceProgressSave(replacing: progressSaveTask) {
            persistReadingProgress()
        }
    }

    // Coalesce observable Book mutations as well as the disk write.
    static func debounceProgressSave(
        replacing previous: Task<Void, Never>?,
        delay: Duration = .seconds(1),
        save: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        previous?.cancel()
        return Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func persistReadingProgress() {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        if isBookmarkPreviewMode {
            try? modelContext.save()
            return
        }
        book.currentChapterIndex = currentChapterIndex
        book.currentChapterProgress = currentChapterProgress
        book.progress = overallProgress
        book.lastOpenedAt = Date()
        try? modelContext.save()
    }

    // MARK: - Highlights & Bookmarks

    private func saveHighlight(
        from selection: PendingTextSelection,
        color: HighlightColor,
        style: HighlightStyle,
        note: String
    ) {
        let highlight = Highlight(
            selectedText: selection.text,
            note: note,
            color: color,
            style: style,
            chapterIndex: selection.chapterIndex,
            chapterTitle: selection.chapterTitle,
            startOffset: selection.startOffset,
            endOffset: selection.endOffset,
            pdfRectsJSON: selection.pdfRectsJSON,
            book: book
        )
        book.highlights.append(highlight)
        modelContext.insert(highlight)
        try? modelContext.save()

        clearActiveSelection()
        showToast(note.isEmpty ? "已添加划线" : "已保存划线与想法")
    }

    private func clearActiveSelection() {
        pendingSelection = nil
        if book.format == .pdf {
            pdfCommand = PDFNavigationCommand(token: UUID(), action: .clearSelection)
        } else {
            reflowCommand = ReflowableNavigationCommand(token: UUID(), action: .clearSelection)
        }
    }

    private func handleHighlightTap(_ id: UUID) {
        if let found = book.highlights.first(where: { $0.id == id }) {
            editingHighlight = found
        }
    }

    private func deleteBookmarks(_ items: [Bookmark]) {
        guard !items.isEmpty else { return }
        let ids = Set(items.map(\.id))
        book.bookmarks.removeAll { ids.contains($0.id) }
        for item in items {
            modelContext.delete(item)
        }
        try? modelContext.save()
    }

    private func toggleBookmark() {
        let existingList = matchingBookmarksAtCurrentSpot
        if !existingList.isEmpty {
            deleteBookmarks(existingList)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast("已删除书签")
        } else {
            let bookmark = Bookmark(
                chapterIndex: currentChapterIndex,
                chapterProgress: currentChapterProgress,
                overallProgress: overallProgress,
                chapterTitle: currentChapterTitle,
                excerpt: currentExcerpt,
                book: book
            )
            book.bookmarks.append(bookmark)
            modelContext.insert(bookmark)
            try? modelContext.save()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast("已添加书签")
        }
    }

    private func showToast(_ text: String) {
        readerToast = text
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if readerToast == text {
                readerToast = nil
            }
        }
    }
}

// MARK: - WeRead-Style Pull-Down Bookmark Banner & Ribbon Shape

private struct PullBookmarkBanner: View {
    let offset: CGFloat
    let threshold: CGFloat
    let isBookmarked: Bool
    let headerColor: Color

    private var isReady: Bool {
        offset >= threshold
    }

    private var promptText: String {
        if isBookmarked {
            return isReady ? "松手删除书签" : "下拉删除书签"
        } else {
            return isReady ? "松手添加书签" : "下拉添加书签"
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            headerColor
                .ignoresSafeArea(edges: .top)

            HStack(spacing: 12) {
                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: isReady ? "arrow.up" : "arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                    Text(promptText)
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.95))
                .padding(.bottom, 14)

                BookmarkRibbonShape()
                    .fill(
                        isBookmarked
                            ? (isReady ? Color.white.opacity(0.45) : WeReadColors.bookmarkGold)
                            : (isReady ? WeReadColors.bookmarkGold : Color.white.opacity(0.35))
                    )
                    .frame(width: 22, height: max(offset + 20, 44))
                    .padding(.trailing, 24)
            }
        }
        .frame(height: max(offset, 0))
        .clipped()
        .allowsHitTesting(false)
    }
}

private struct PullNextChapterBanner: View {
    let offset: CGFloat
    let threshold: CGFloat
    let nextChapterTitle: String?
    let theme: ReaderTheme

    private var isReady: Bool {
        offset >= threshold
    }

    private var titleText: String {
        guard let nextChapterTitle, !nextChapterTitle.isEmpty else {
            return "已经是最后一章了"
        }
        return isReady ? "松手进入下一章 · \(nextChapterTitle)" : "继续上拉进入下一章 · \(nextChapterTitle)"
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: nextChapterTitle == nil ? "checkmark.circle" : (isReady ? "arrow.up.circle.fill" : "arrow.up"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(nextChapterTitle == nil ? theme.textColor.opacity(0.6) : WeReadColors.accent)

            Text(titleText)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.textColor.opacity(0.88))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.chromeBackgroundColor.opacity(0.95), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    (isReady && nextChapterTitle != nil)
                        ? WeReadColors.accent.opacity(0.45)
                        : theme.textColor.opacity(0.12),
                    lineWidth: 0.75
                )
        )
        .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
        .opacity(min(Double(offset) / 14.0, 1.0))
        .scaleEffect(isReady ? 1.02 : 0.98)
        .animation(.easeOut(duration: 0.14), value: isReady)
    }
}

private struct BookmarkRibbonShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let notchHeight = min(rect.width * 0.42, rect.height * 0.28)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - notchHeight))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Fullscreen Zoomable Image Lightbox (EPUB & Library Article Illustrations)

private struct ReaderLightboxImage: Identifiable {
    let id = UUID()
    let src: String
    let alt: String
}

private struct ReaderImageLightboxView: View {
    let item: ReaderLightboxImage
    @Environment(\.dismiss) private var dismiss

    @State private var loadedImage: UIImage?
    @State private var isLoading = true
    @State private var zoomScale: CGFloat = 1.0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image = loadedImage {
                ZoomableImageScrollView(image: image, zoomScale: $zoomScale)
                    .ignoresSafeArea()
            } else if isLoading {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.white.opacity(0.7))
                    Text("无法加载图片")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }

            VStack {
                HStack {
                    if zoomScale > 1.04 {
                        Text(String(format: "%.1f×", zoomScale))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.16), in: Capsule())
                    }

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭图片预览")
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                Spacer()

                if !item.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(item.alt)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                }
            }
        }
        .statusBarHidden(true)
        .task {
            loadedImage = await Self.resolveImage(from: item.src)
            isLoading = false
        }
    }

    private static func resolveImage(from src: String) async -> UIImage? {
        let trimmed = src.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("data:"), let commaIdx = trimmed.firstIndex(of: ",") {
            let meta = trimmed[..<commaIdx].lowercased()
            let payload = String(trimmed[trimmed.index(after: commaIdx)...])
            if meta.contains(";base64"), let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) {
                return UIImage(data: data)
            }
            return nil
        }

        if let url = URL(string: trimmed) {
            if url.isFileURL {
                return await Task.detached(priority: .userInitiated) {
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    return UIImage(data: data)
                }.value
            }
            if url.scheme == "http" || url.scheme == "https" {
                if let (data, _) = try? await URLSession.shared.data(from: url) {
                    return UIImage(data: data)
                }
            }
        }
        return nil
    }
}

private struct ZoomableImageScrollView: UIViewRepresentable {
    let image: UIImage
    @Binding var zoomScale: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(zoomScale: $zoomScale)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = ZoomLightboxScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 5.0
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView
        scrollView.onLayout = { [weak coordinator = context.coordinator, weak scrollView] in
            guard let scrollView else { return }
            coordinator?.updateLayoutIfNeeded(in: scrollView, image: image)
        }

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.updateLayoutIfNeeded(in: scrollView, image: image)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        @Binding var zoomScale: CGFloat
        weak var scrollView: UIScrollView?
        weak var imageView: UIImageView?
        private var lastBoundsSize: CGSize = .zero

        init(zoomScale: Binding<CGFloat>) {
            _zoomScale = zoomScale
        }

        func updateLayoutIfNeeded(in scrollView: UIScrollView, image: UIImage) {
            guard let imageView else { return }
            let boundsSize = scrollView.bounds.size
            guard boundsSize.width > 10, boundsSize.height > 10 else { return }
            if imageView.image !== image {
                imageView.image = image
            }
            guard abs(boundsSize.width - lastBoundsSize.width) > 0.5
                    || abs(boundsSize.height - lastBoundsSize.height) > 0.5 else {
                return
            }
            lastBoundsSize = boundsSize
            scrollView.setZoomScale(1.0, animated: false)
            imageView.frame = CGRect(origin: .zero, size: boundsSize)
            scrollView.contentSize = boundsSize
            centerImage(in: scrollView)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerImage(in: scrollView)
            let scale = scrollView.zoomScale
            DispatchQueue.main.async {
                self.zoomScale = scale
            }
        }

        private func centerImage(in scrollView: UIScrollView) {
            guard let imageView else { return }
            let boundsSize = scrollView.bounds.size
            var frame = imageView.frame
            frame.origin.x = frame.size.width < boundsSize.width ? (boundsSize.width - frame.size.width) * 0.5 : 0
            frame.origin.y = frame.size.height < boundsSize.height ? (boundsSize.height - frame.size.height) * 0.5 : 0
            imageView.frame = frame
        }

        @objc func handleDoubleTap(_ tap: UITapGestureRecognizer) {
            guard let scrollView, let imageView else { return }
            let targetScale: CGFloat = scrollView.zoomScale > 1.12 ? 1.0 : 2.5
            if targetScale <= 1.02 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = tap.location(in: imageView)
                let w = scrollView.bounds.width / targetScale
                let h = scrollView.bounds.height / targetScale
                let rect = CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
                scrollView.zoom(to: rect, animated: true)
            }
        }
    }
}

private final class ZoomLightboxScrollView: UIScrollView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
