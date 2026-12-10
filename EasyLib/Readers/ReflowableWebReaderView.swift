import SwiftUI
import UIKit
import WebKit

enum ReflowableContentSource: Equatable {
    case epubFile(fileURL: URL, readAccessURL: URL)
    case htmlString(html: String, identifier: String)

    static func == (lhs: ReflowableContentSource, rhs: ReflowableContentSource) -> Bool {
        switch (lhs, rhs) {
        case (.epubFile(let lFile, let lRoot), .epubFile(let rFile, let rRoot)):
            return lFile == rFile && lRoot == rRoot
        case (.htmlString(_, let lId), .htmlString(_, let rId)):
            return lId == rId
        default:
            return false
        }
    }
}

struct HighlightRenderPayload: Codable, Equatable {
    let id: String
    let text: String
    let startOffset: Int
    let endOffset: Int
    let bgColor: String
    let underlineColor: String
    let style: String
    let hasNote: Bool
}

struct ReflowableNavigationCommand: Equatable {
    let token: UUID
    let action: Action

    enum Action: Equatable {
        case seekToProgress(Double)
        case scrollToAnchor(String)
        case nextPage
        case previousPage
        case clearSelection
    }
}

enum ChapterSwipeDirection: Equatable {
    case next
    case previous
}

/// Pure pagination & cross-chapter swipe math helpers (unit-tested in EasyLibTests).
enum ReaderPaginationHelper {
    static func verticalPadding(safeAreaBottom: CGFloat, isLandscape: Bool) -> (top: Int, bottom: Int) {
        let top = isLandscape ? 36 : 42
        let bottom = max(Int(ceil(max(safeAreaBottom, 0))) + 34, 42)
        return (top, bottom)
    }

    static func shouldUseTwoColumns(
        viewportWidth: CGFloat,
        viewportHeight: CGFloat,
        isPaginated: Bool,
        twoColumnEnabled: Bool
    ) -> Bool {
        isPaginated
            && twoColumnEnabled
            && viewportWidth >= 900
            && viewportHeight >= 500
            && viewportWidth > viewportHeight
    }

    static func effectiveHorizontalMargin(
        baseMargin: Double,
        viewportWidth: CGFloat,
        viewportHeight: CGFloat,
        isTwoColumn: Bool = false
    ) -> Double {
        if isTwoColumn {
            // Each half-viewport column gets symmetrical padding so the center gutter equals 2x padding.
            return min(max((baseMargin + 12).rounded(), 30.0), 46.0)
        }
        // On iPad-class canvases (portrait or wide single-column), center text within a comfortable line width.
        if viewportWidth >= 700 && viewportHeight >= 500 {
            let targetLineWidth: Double
            if baseMargin <= 17 {
                targetLineWidth = 720.0
            } else if baseMargin >= 28 {
                targetLineWidth = 620.0
            } else {
                targetLineWidth = 670.0
            }
            let centeredMargin = floor((Double(viewportWidth) - targetLineWidth) / 2.0)
            return max(baseMargin, centeredMargin)
        }
        if viewportWidth > viewportHeight && viewportWidth >= 560 {
            let comfortMin = min(Double(viewportWidth) * 0.06, 54.0)
            return max(baseMargin, comfortMin.rounded())
        }
        return baseMargin
    }

    static func effectiveMaxOffsetX(
        contentWidth: CGFloat,
        pageWidth: CGFloat,
        reportedTotalPages: Int?
    ) -> CGFloat {
        guard pageWidth > 1 else { return 0 }
        let rawMax = max(contentWidth - pageWidth, 0)
        guard let pages = reportedTotalPages, pages >= 1 else {
            return rawMax
        }
        let logicalMax = CGFloat(pages - 1) * pageWidth
        // Absorb small WebKit multi-column trailing overhang so reaching the logical last page
        // immediately enables a single-swipe transition to the next chapter.
        if rawMax >= logicalMax && rawMax - logicalMax <= pageWidth * 0.65 {
            return logicalMax
        }
        return min(rawMax, logicalMax)
    }

    static func snappedPageIndex(forProgress progress: Double, totalPages: Int) -> Int {
        let clamped = min(max(progress, 0), 1)
        let maxIdx = max(totalPages - 1, 0)
        return min(max(Int((clamped * Double(maxIdx)).rounded()), 0), maxIdx)
    }

    static func bookmarkMatchesCurrentSpot(
        bookmarkChapterIndex: Int,
        bookmarkProgress: Double,
        currentChapterIndex: Int,
        currentChapterProgress: Double,
        currentPageInChapter: Int,
        totalPagesInChapter: Int,
        isPDF: Bool,
        isPaginated: Bool
    ) -> Bool {
        guard bookmarkChapterIndex == currentChapterIndex else { return false }
        if isPDF { return true }
        let safeTotal = max(totalPagesInChapter, 1)
        if isPaginated {
            let clampedPage = min(max(currentPageInChapter, 1), safeTotal)
            let bookmarkPage = snappedPageIndex(forProgress: bookmarkProgress, totalPages: safeTotal) + 1
            return bookmarkPage == clampedPage
        } else {
            let pageStep = safeTotal > 1 ? (1.0 / Double(safeTotal - 1)) : 1.0
            let tolerance = min(pageStep * 0.45, 0.04)
            return abs(bookmarkProgress - currentChapterProgress) <= tolerance
        }
    }

    static func snappedOffsetX(
        currentOffsetX: CGFloat,
        pageWidth: CGFloat,
        totalPages: Int
    ) -> CGFloat {
        guard pageWidth > 1 else { return 0 }
        let maxIdx = max(totalPages - 1, 0)
        let idx = min(max(Int((currentOffsetX / pageWidth).rounded()), 0), maxIdx)
        return CGFloat(idx) * pageWidth
    }

    static func shouldTriggerChapterSwipe(
        direction: ChapterSwipeDirection,
        dragStartOffsetX: CGFloat,
        currentOffsetX: CGFloat,
        maxOffsetX: CGFloat,
        velocityX: CGFloat,
        translationX: CGFloat
    ) -> Bool {
        switch direction {
        case .next:
            guard dragStartOffsetX >= maxOffsetX - 6 else { return false }
            let overscroll = currentOffsetX - maxOffsetX
            if translationX > 0 || velocityX < -0.05 { return false }
            if overscroll >= 18 { return true }
            if velocityX >= 0.16 && (overscroll >= 2 || translationX <= -14) { return true }
            if translationX <= -34 && overscroll >= 1 { return true }
            return false

        case .previous:
            guard dragStartOffsetX <= 6 else { return false }
            let overscroll = -currentOffsetX
            if translationX < 0 || velocityX > 0.05 { return false }
            if overscroll >= 18 { return true }
            if velocityX <= -0.16 && (overscroll >= 2 || translationX >= 14) { return true }
            if translationX >= 34 && overscroll >= 1 { return true }
            return false
        }
    }

    static func shouldTriggerVerticalChapterSwipe(
        dragStartOffsetY: CGFloat,
        currentOffsetY: CGFloat,
        maxOffsetY: CGFloat,
        velocityY: CGFloat,
        translationY: CGFloat,
        hasNextChapter: Bool = true
    ) -> Bool {
        guard hasNextChapter else { return false }
        let safeMaxY = max(maxOffsetY, 0)
        let overscroll = currentOffsetY - safeMaxY
        // Never trigger when dragging back downward or flinging downward.
        if translationY > 0 || velocityY < -0.05 { return false }
        // Pulled clearly past chapter bottom.
        if overscroll >= 28 { return true }
        // Started near chapter bottom and swiped upward with clear intent.
        let startedNearBottom = dragStartOffsetY >= max(safeMaxY - 24, 0)
        if startedNearBottom && overscroll >= 6 && (velocityY >= 0.20 || translationY <= -38) {
            return true
        }
        // Short chapter fitting within a single viewport: deliberate upward swipe advances.
        if safeMaxY <= 2 && translationY <= -42 {
            return true
        }
        return false
    }

    static func shouldTriggerVerticalPreviousChapterSwipe(
        dragStartOffsetY: CGFloat,
        currentOffsetY: CGFloat,
        velocityY: CGFloat,
        translationY: CGFloat,
        hasPreviousChapter: Bool
    ) -> Bool {
        guard hasPreviousChapter else { return false }
        // Never trigger when dragging back upward or flinging upward.
        if translationY < 0 || velocityY > 0.05 { return false }
        let overscrollTop = -currentOffsetY
        if overscrollTop >= 28 { return true }
        let startedNearTop = dragStartOffsetY <= 24
        if startedNearTop && overscrollTop >= 6 && (velocityY <= -0.20 || translationY >= 38) {
            return true
        }
        return false
    }

    static func isSingleUnitProgressScrubber(totalUnits: Int, isPDF: Bool) -> Bool {
        !isPDF && totalUnits <= 1
    }
}

/// Host container that observes live bounds & safe-area changes (portrait/landscape rotation)
/// and hosts the active WKWebView alongside smoothly sliding adjacent-chapter WebViews.
final class ReaderWebHostView: UIView {
    var onLayoutChanged: ((CGSize, CGFloat) -> Void)?
    var isAnimatingTransition = false
    var isPullingBookmark = false
    weak var activeWebView: WKWebView?

    private var lastReportedSize: CGSize = .zero
    private var lastReportedBottomInset: CGFloat = -1

    /// Window-level bottom safe area (Home Indicator only).
    /// Using the view's own `safeAreaInsets.bottom` would inflate by the SwiftUI `.offset(y:)`
    /// distance during pull-down bookmark gestures and trigger unwanted CSS multi-column relayouts.
    var stableBottomSafeAreaInset: CGFloat {
        if let window {
            return window.safeAreaInsets.bottom
        }
        return safeAreaInsets.bottom
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        reportGeometryIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !isAnimatingTransition && !isPullingBookmark, let activeWebView, activeWebView.frame != bounds {
            activeWebView.frame = bounds
        }
        reportGeometryIfNeeded()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        reportGeometryIfNeeded()
    }

    func settleAfterPullBookmark() {
        isPullingBookmark = false
        if !isAnimatingTransition, let activeWebView, activeWebView.frame != bounds {
            activeWebView.frame = bounds
        }
        reportGeometryIfNeeded()
    }

    private func reportGeometryIfNeeded() {
        guard !isPullingBookmark, bounds.width > 100, bounds.height > 100 else { return }
        let bottomInset = stableBottomSafeAreaInset
        let widthChanged = abs(bounds.width - lastReportedSize.width) > 0.5
        let heightChanged = abs(bounds.height - lastReportedSize.height) > 0.5
        let insetChanged = abs(bottomInset - lastReportedBottomInset) > 0.5
        guard widthChanged || heightChanged || insetChanged else { return }
        lastReportedSize = bounds.size
        lastReportedBottomInset = bottomInset
        onLayoutChanged?(bounds.size, bottomInset)
    }
}

struct ReflowableWebReaderView: UIViewRepresentable {
    let source: ReflowableContentSource
    let previousSource: ReflowableContentSource?
    let nextSource: ReflowableContentSource?
    let chapterIndex: Int
    let chapterTitle: String
    var previousChapterTitle: String? = nil
    var nextChapterTitle: String? = nil
    var isArticleMode: Bool = false
    let initialProgress: Double
    let initialAnchor: String?
    let highlights: [HighlightRenderPayload]
    let previousHighlights: [HighlightRenderPayload]
    let nextHighlights: [HighlightRenderPayload]
    let theme: ReaderTheme
    let fontSize: Double
    let lineHeight: Double
    let fontFamily: ReaderFontFamily
    let pageTurnMode: PageTurnMode
    let horizontalMargin: Double
    var wideScreenTwoColumn: Bool = true
    let command: ReflowableNavigationCommand?

    let onProgressChange: (_ chapterProgress: Double, _ currentPage: Int, _ totalPages: Int, _ excerpt: String) -> Void
    let onToggleChrome: () -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPreviousChapter: () -> Void
    let onSelectionChanged: (_ selection: PendingTextSelection?) -> Void
    let onHighlightTapped: (_ highlightId: UUID) -> Void
    let onPullBookmarkOffsetChanged: (_ offset: CGFloat) -> Void
    let onPullBookmarkReleased: (_ shouldToggle: Bool) -> Void
    var onPullNextChapterOffsetChanged: ((_ offset: CGFloat) -> Void)? = nil
    var onImageTapped: ((_ src: String, _ alt: String) -> Void)? = nil
    var enablePullBookmark: Bool = true
    var enableHighlights: Bool = true

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ReaderWebHostView {
        let hostView = ReaderWebHostView(frame: .zero)
        hostView.backgroundColor = UIColor(theme.backgroundColor)
        context.coordinator.attachHostView(hostView)
        context.coordinator.loadActiveContent(source: source, progress: initialProgress, anchor: initialAnchor)
        return hostView
    }

    func updateUIView(_ hostView: ReaderWebHostView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.syncAppearance(on: hostView)

        if coordinator.loadedSource != source {
            coordinator.loadActiveContent(source: source, progress: initialProgress, anchor: initialAnchor)
            return
        }

        let styleSignature = StyleSignature(
            theme: theme,
            fontSize: fontSize,
            lineHeight: lineHeight,
            fontFamily: fontFamily,
            pageTurnMode: pageTurnMode,
            horizontalMargin: horizontalMargin,
            wideScreenTwoColumn: wideScreenTwoColumn
        )
        if coordinator.lastStyleSignature != styleSignature {
            coordinator.lastStyleSignature = styleSignature
            coordinator.invalidatePreloadedChannels()
            coordinator.applyStylesToActive(preserveAnchor: true)
        }

        if coordinator.lastHighlights != highlights {
            coordinator.lastHighlights = highlights
            coordinator.applyHighlightsToActive()
        }

        if let command, coordinator.lastCommandToken != command.token {
            coordinator.lastCommandToken = command.token
            coordinator.execute(command: command)
        }

        coordinator.schedulePreloadsIfNeeded()
    }

    struct StyleSignature: Equatable {
        let theme: ReaderTheme
        let fontSize: Double
        let lineHeight: Double
        let fontFamily: ReaderFontFamily
        let pageTurnMode: PageTurnMode
        let horizontalMargin: Double
        let wideScreenTwoColumn: Bool
    }

    // MARK: - Per-WebView Isolated Channel

    final class WebViewChannel: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let webView: WKWebView
        let source: ReflowableContentSource
        var initialProgress: Double
        var initialAnchor: String?
        var highlights: [HighlightRenderPayload]
        var isDocumentReady = false
        var isLayoutReady = false
        var reportedTotalPages: Int?
        var reportedCurrentPage: Int = 1
        var reportedProgress: Double = 0
        var reportedExcerpt: String = ""

        weak var coordinator: Coordinator?

        init(
            frame: CGRect,
            theme: ReaderTheme,
            pageTurnMode: PageTurnMode,
            source: ReflowableContentSource,
            initialProgress: Double,
            initialAnchor: String?,
            highlights: [HighlightRenderPayload],
            coordinator: Coordinator
        ) {
            self.source = source
            self.initialProgress = initialProgress
            self.initialAnchor = initialAnchor
            self.highlights = highlights
            self.coordinator = coordinator

            let config = WKWebViewConfiguration()
            config.allowsInlineMediaPlayback = true

            let controller = WKUserContentController()
            let bridgeScript = WKUserScript(
                source: ReflowableWebReaderView.bridgeJavaScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
            controller.addUserScript(bridgeScript)
            config.userContentController = controller

            let webView = WKWebView(frame: frame, configuration: config)
            webView.isOpaque = false
            webView.backgroundColor = UIColor(theme.backgroundColor)
            webView.scrollView.backgroundColor = UIColor(theme.backgroundColor)
            webView.scrollView.showsHorizontalScrollIndicator = false
            webView.scrollView.showsVerticalScrollIndicator = pageTurnMode == .scroll
            webView.scrollView.bounces = true
            webView.scrollView.contentInsetAdjustmentBehavior = .never
            self.webView = webView

            super.init()

            controller.add(WeakScriptMessageHandler(delegate: self), name: "easylib")
            webView.navigationDelegate = self
        }

        func startLoading() {
            isDocumentReady = false
            isLayoutReady = false
            reportedTotalPages = nil
            switch source {
            case .epubFile(let fileURL, let readAccessURL):
                webView.loadFileURL(fileURL, allowingReadAccessTo: readAccessURL)
            case .htmlString(let html, _):
                webView.loadHTMLString(html, baseURL: nil)
            }
        }

        func tearDown() {
            webView.stopLoading()
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "easylib")
            webView.navigationDelegate = nil
            webView.scrollView.delegate = nil
            webView.removeFromSuperview()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isDocumentReady = true
            coordinator?.channelDidFinishNavigation(self)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            coordinator?.channelDidFailNavigation(self, error: error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            coordinator?.channelDidFailNavigation(self, error: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            coordinator?.channelWebContentDidTerminate(self)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               (url.scheme == "http" || url.scheme == "https") {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            coordinator?.channel(self, didReceiveMessage: body)
        }
    }

    struct PendingFallbackTransition {
        let direction: ChapterSwipeDirection
        let snapshot: UIView
        let initialOverscroll: CGFloat
    }

    // MARK: - Injected Reader Bridge JavaScript

    static let bridgeJavaScript: String = {
        if let url = Bundle.main.url(forResource: "reader_bridge", withExtension: "js"),
           let js = try? String(contentsOf: url, encoding: .utf8),
           !js.isEmpty {
            return js
        }
        return ""
    }()
}

final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
