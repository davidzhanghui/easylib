import SwiftUI
import UIKit
import WebKit

enum ReflowableContentSource: Equatable {
    case epubFile(fileURL: URL, readAccessURL: URL)
    case htmlString(html: String, identifier: String)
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

    static func effectiveHorizontalMargin(
        baseMargin: Double,
        viewportWidth: CGFloat,
        viewportHeight: CGFloat
    ) -> Double {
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
    let command: ReflowableNavigationCommand?

    let onProgressChange: (_ chapterProgress: Double, _ currentPage: Int, _ totalPages: Int, _ excerpt: String) -> Void
    let onToggleChrome: () -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPreviousChapter: () -> Void
    let onSelectionChanged: (_ selection: PendingTextSelection?) -> Void
    let onHighlightTapped: (_ highlightId: UUID) -> Void
    let onPullBookmarkOffsetChanged: (_ offset: CGFloat) -> Void
    let onPullBookmarkReleased: (_ shouldToggle: Bool) -> Void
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
            horizontalMargin: horizontalMargin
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
    }

    // MARK: - Per-WebView Isolated Channel

    fileprivate final class WebViewChannel: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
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

    private struct PendingFallbackTransition {
        let direction: ChapterSwipeDirection
        let snapshot: UIView
        let initialOverscroll: CGFloat
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ReflowableWebReaderView
        weak var hostView: ReaderWebHostView?
        private weak var pullPanGesture: UIPanGestureRecognizer?

        private var activeChannel: WebViewChannel?
        private var nextChannel: WebViewChannel?
        private var prevChannel: WebViewChannel?

        var loadedSource: ReflowableContentSource?
        var lastStyleSignature: StyleSignature?
        var lastHighlights: [HighlightRenderPayload] = []
        var lastCommandToken: UUID?

        private var hasActiveSelection = false
        private var didFirePullHaptic = false
        private var isPullingBookmark = false
        private var pullSettleWorkItem: DispatchWorkItem?
        private let pullTriggerThreshold: CGFloat = 64

        // Viewport & rotation tracking
        private var currentViewportSize: CGSize = .zero
        private var currentSafeAreaBottom: CGFloat = 0
        private var isRelayouting = false
        private var relayoutSettleWorkItem: DispatchWorkItem?
        private var lastKnownProgress: Double = 0

        // Cross-chapter gesture & transition tracking
        private var isTransitioningChapter = false
        private var dragStartOffsetX: CGFloat = 0
        private var isTrackingHorizontalDrag = false
        private var pendingFallbackTransition: PendingFallbackTransition?

        init(parent: ReflowableWebReaderView) {
            self.parent = parent
            self.lastKnownProgress = parent.initialProgress
        }

        deinit {
            relayoutSettleWorkItem?.cancel()
            pullSettleWorkItem?.cancel()
            activeChannel?.tearDown()
            nextChannel?.tearDown()
            prevChannel?.tearDown()
        }

        func attachHostView(_ hostView: ReaderWebHostView) {
            self.hostView = hostView
            hostView.onLayoutChanged = { [weak self] size, bottomInset in
                self?.handleViewportSizeChanged(size: size, safeAreaBottom: bottomInset)
            }
        }

        private func beginPullBookmark() {
            pullSettleWorkItem?.cancel()
            pullSettleWorkItem = nil
            isPullingBookmark = true
            hostView?.isPullingBookmark = true
        }

        private func endPullBookmark() {
            pullSettleWorkItem?.cancel()
            // Keep relayout suppressed until the spring-back animation & status-bar transition finish.
            let settle = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.isPullingBookmark = false
                self.hostView?.settleAfterPullBookmark()
            }
            pullSettleWorkItem = settle
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: settle)
        }

        func syncAppearance(on hostView: ReaderWebHostView) {
            let bg = UIColor(parent.theme.backgroundColor)
            hostView.backgroundColor = bg
            if let webView = activeChannel?.webView {
                webView.backgroundColor = bg
                webView.scrollView.backgroundColor = bg
                webView.scrollView.showsVerticalScrollIndicator = parent.pageTurnMode == .scroll
            }
        }

        private func currentEffectiveSize() -> CGSize {
            if let hostView, hostView.bounds.width > 100, hostView.bounds.height > 100 {
                return hostView.bounds.size
            }
            if currentViewportSize.width > 100, currentViewportSize.height > 100 {
                return currentViewportSize
            }
            return UIScreen.main.bounds.size
        }

        private func currentEffectiveSafeAreaBottom() -> CGFloat {
            if let hostView {
                return hostView.stableBottomSafeAreaInset
            }
            return currentSafeAreaBottom
        }

        // MARK: - Active Channel Lifecycle

        func loadActiveContent(source: ReflowableContentSource, progress: Double, anchor: String?) {
            guard let hostView else { return }
            loadedSource = source
            lastKnownProgress = progress
            lastStyleSignature = nil
            lastHighlights = []
            hasActiveSelection = false

            invalidatePreloadedChannels()

            // If a fallback transition snapshot is active, keep it above the loading WebView.
            let existingFallback = pendingFallbackTransition

            if let old = activeChannel {
                removePullGesture(from: old.webView)
                old.tearDown()
                activeChannel = nil
            }

            let frame = hostView.bounds.width > 100 ? hostView.bounds : CGRect(origin: .zero, size: currentEffectiveSize())
            let channel = WebViewChannel(
                frame: frame,
                theme: parent.theme,
                pageTurnMode: parent.pageTurnMode,
                source: source,
                initialProgress: progress,
                initialAnchor: anchor,
                highlights: parent.highlights,
                coordinator: self
            )
            channel.webView.scrollView.delegate = self
            attachPullGesture(to: channel.webView)

            if let fallback = existingFallback {
                hostView.insertSubview(channel.webView, belowSubview: fallback.snapshot)
                channel.webView.alpha = 0
            } else {
                hostView.addSubview(channel.webView)
            }

            hostView.activeWebView = channel.webView
            activeChannel = channel
            channel.startLoading()
        }

        private func attachPullGesture(to webView: WKWebView) {
            if let old = pullPanGesture {
                old.view?.removeGestureRecognizer(old)
            }
            let pullPan = UIPanGestureRecognizer(
                target: self,
                action: #selector(Coordinator.handlePullDownPan(_:))
            )
            pullPan.delegate = self
            pullPan.cancelsTouchesInView = false
            webView.addGestureRecognizer(pullPan)
            pullPanGesture = pullPan
        }

        private func removePullGesture(from webView: WKWebView) {
            if let pull = pullPanGesture, pull.view === webView {
                webView.removeGestureRecognizer(pull)
                pullPanGesture = nil
            }
        }

        // MARK: - Viewport Rotation & Layout Alignment

        private func handleViewportSizeChanged(size: CGSize, safeAreaBottom: CGFloat) {
            guard !isPullingBookmark else { return }
            let previousSize = currentViewportSize
            currentViewportSize = size
            currentSafeAreaBottom = safeAreaBottom

            guard let channel = activeChannel, channel.isDocumentReady else { return }

            let sizeChanged = abs(size.width - previousSize.width) > 0.5 || abs(size.height - previousSize.height) > 0.5
            if sizeChanged {
                invalidatePreloadedChannels()
            }

            // Lock progress reporting during rotation so intermediate scroll offsets never corrupt saved progress.
            isRelayouting = true
            relayoutSettleWorkItem?.cancel()

            // Immediately re-configure CSS for the new viewport so the user doesn't see stale columns.
            performRelayout(on: channel, size: size, safeAreaBottom: safeAreaBottom, unlockAfter: false)

            // Perform a final authoritative settle & snap after the rotation animation finishes.
            let settle = DispatchWorkItem { [weak self, weak channel] in
                guard let self, let channel, channel === self.activeChannel else { return }
                let finalSize = self.currentEffectiveSize()
                let finalBottom = self.currentEffectiveSafeAreaBottom()
                self.performRelayout(on: channel, size: finalSize, safeAreaBottom: finalBottom, unlockAfter: true)
            }
            relayoutSettleWorkItem = settle
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: settle)
        }

        private func performRelayout(
            on channel: WebViewChannel,
            size: CGSize,
            safeAreaBottom: CGFloat,
            unlockAfter: Bool
        ) {
            guard channel.isDocumentReady, size.width > 100, size.height > 100 else {
                if unlockAfter { isRelayouting = false }
                return
            }

            let isPaginated = parent.pageTurnMode == .paginated
            let isLandscape = size.width > size.height
            let pads = ReaderPaginationHelper.verticalPadding(safeAreaBottom: safeAreaBottom, isLandscape: isLandscape)
            let effectiveMargin = ReaderPaginationHelper.effectiveHorizontalMargin(
                baseMargin: parent.horizontalMargin,
                viewportWidth: size.width,
                viewportHeight: size.height
            )

            channel.webView.frame = CGRect(origin: .zero, size: size)
            channel.webView.scrollView.isPagingEnabled = isPaginated
            channel.webView.scrollView.alwaysBounceHorizontal = isPaginated
            channel.webView.scrollView.alwaysBounceVertical = !isPaginated

            let payload: [String: Any] = [
                "bg": parent.theme.backgroundHex,
                "fg": parent.theme.textHex,
                "muted": parent.theme.secondaryTextHex,
                "isDark": parent.theme.isDark,
                "fontSize": parent.fontSize,
                "lineHeight": parent.lineHeight,
                "fontFamily": parent.fontFamily.cssValue,
                "margin": effectiveMargin,
                "mode": isPaginated ? "paginated" : "scroll",
                "viewportWidth": Double(size.width),
                "viewportHeight": Double(size.height),
                "topPad": pads.top,
                "bottomPad": pads.bottom,
                "fallbackProgress": lastKnownProgress
            ]

            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else {
                if unlockAfter { isRelayouting = false }
                return
            }

            channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.relayout(\(json));") { [weak self, weak channel] result, _ in
                guard let self, let channel, channel === self.activeChannel else { return }
                if let dict = result as? [String: Any] {
                    self.applyNativeSnapFromMetrics(dict, on: channel)
                } else {
                    self.snapActiveScrollViewToNearestPage(on: channel)
                }

                if unlockAfter {
                    // Run one extra frame snap after WebKit commits layout to eliminate any 1-frame residual drift.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak channel] in
                        guard let self, let channel, channel === self.activeChannel else { return }
                        self.snapActiveScrollViewToNearestPage(on: channel)
                        self.isRelayouting = false
                        channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.reportProgress();")
                        self.schedulePreloadsIfNeeded()
                    }
                }
            }
        }

        private func applyNativeSnapFromMetrics(_ dict: [String: Any], on channel: WebViewChannel) {
            let totalPages = max(dict["totalPages"] as? Int ?? 1, 1)
            let pageIdx = max((dict["currentPage"] as? Int ?? 1) - 1, 0)
            let progress = dict["progress"] as? Double ?? lastKnownProgress
            let excerpt = dict["excerpt"] as? String ?? channel.reportedExcerpt

            channel.reportedTotalPages = totalPages
            channel.reportedCurrentPage = min(pageIdx + 1, totalPages)
            channel.reportedProgress = progress
            if !excerpt.isEmpty { channel.reportedExcerpt = excerpt }

            if parent.pageTurnMode == .paginated {
                let pageWidth = channel.webView.scrollView.bounds.width
                if pageWidth > 1 {
                    let targetX = CGFloat(min(pageIdx, totalPages - 1)) * pageWidth
                    channel.webView.scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
                }
            }
        }

        private func snapActiveScrollViewToNearestPage(on channel: WebViewChannel) {
            guard parent.pageTurnMode == .paginated else { return }
            let scrollView = channel.webView.scrollView
            let pageWidth = scrollView.bounds.width
            guard pageWidth > 1 else { return }
            let totalPages = max(channel.reportedTotalPages ?? Int(round(max(scrollView.contentSize.width, pageWidth) / pageWidth)), 1)
            let snappedX = ReaderPaginationHelper.snappedOffsetX(
                currentOffsetX: scrollView.contentOffset.x,
                pageWidth: pageWidth,
                totalPages: totalPages
            )
            if abs(scrollView.contentOffset.x - snappedX) > 0.5 || abs(scrollView.contentOffset.y) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: snappedX, y: 0), animated: false)
            }
        }

        // MARK: - Style, Highlight & Navigation Application

        fileprivate func channelDidFinishNavigation(_ channel: WebViewChannel) {
            if channel === activeChannel {
                lastStyleSignature = currentStyleSignature()
                lastHighlights = parent.highlights
                configure(
                    channel: channel,
                    initialProgress: channel.initialProgress,
                    anchor: channel.initialAnchor,
                    preserveAnchor: false
                ) { [weak self, weak channel] in
                    guard let self, let channel, channel === self.activeChannel else { return }
                    channel.initialAnchor = nil
                    self.applyHighlights(to: channel, highlights: self.parent.highlights)
                    self.completePendingFallbackTransitionIfNeeded(for: channel)
                    self.schedulePreloadsIfNeeded()
                }
            } else if channel === nextChannel || channel === prevChannel {
                configure(
                    channel: channel,
                    initialProgress: channel.initialProgress,
                    anchor: nil,
                    preserveAnchor: false
                ) { [weak self, weak channel] in
                    guard let self, let channel else { return }
                    self.applyHighlights(to: channel, highlights: channel.highlights)
                }
            }
        }

        private func currentStyleSignature() -> StyleSignature {
            StyleSignature(
                theme: parent.theme,
                fontSize: parent.fontSize,
                lineHeight: parent.lineHeight,
                fontFamily: parent.fontFamily,
                pageTurnMode: parent.pageTurnMode,
                horizontalMargin: parent.horizontalMargin
            )
        }

        func applyStylesToActive(preserveAnchor: Bool) {
            guard let channel = activeChannel, channel.isDocumentReady else { return }
            configure(
                channel: channel,
                initialProgress: nil,
                anchor: nil,
                preserveAnchor: preserveAnchor
            ) { [weak self] in
                self?.schedulePreloadsIfNeeded()
            }
        }

        private func configure(
            channel: WebViewChannel,
            initialProgress: Double?,
            anchor: String?,
            preserveAnchor: Bool,
            completion: (() -> Void)? = nil
        ) {
            guard channel.isDocumentReady else { return }
            let size = currentEffectiveSize()
            let safeBottom = currentEffectiveSafeAreaBottom()
            let isPaginated = parent.pageTurnMode == .paginated
            let isLandscape = size.width > size.height
            let pads = ReaderPaginationHelper.verticalPadding(safeAreaBottom: safeBottom, isLandscape: isLandscape)
            let effectiveMargin = ReaderPaginationHelper.effectiveHorizontalMargin(
                baseMargin: parent.horizontalMargin,
                viewportWidth: size.width,
                viewportHeight: size.height
            )

            channel.webView.scrollView.isPagingEnabled = isPaginated
            channel.webView.scrollView.alwaysBounceHorizontal = isPaginated
            channel.webView.scrollView.alwaysBounceVertical = !isPaginated
            channel.webView.scrollView.showsVerticalScrollIndicator = !isPaginated
            channel.webView.backgroundColor = UIColor(parent.theme.backgroundColor)
            channel.webView.scrollView.backgroundColor = UIColor(parent.theme.backgroundColor)

            var payload: [String: Any] = [
                "bg": parent.theme.backgroundHex,
                "fg": parent.theme.textHex,
                "muted": parent.theme.secondaryTextHex,
                "isDark": parent.theme.isDark,
                "fontSize": parent.fontSize,
                "lineHeight": parent.lineHeight,
                "fontFamily": parent.fontFamily.cssValue,
                "margin": effectiveMargin,
                "mode": isPaginated ? "paginated" : "scroll",
                "viewportWidth": Double(size.width),
                "viewportHeight": Double(size.height),
                "topPad": pads.top,
                "bottomPad": pads.bottom,
                "preserveAnchor": preserveAnchor,
                "fallbackProgress": lastKnownProgress
            ]
            if let initialProgress {
                payload["initialProgress"] = initialProgress
            }
            if let anchor {
                payload["anchor"] = anchor
            }

            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else {
                completion?()
                return
            }

            channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.configure(\(json));") { [weak self, weak channel] result, _ in
                guard let self, let channel else { return }
                if let dict = result as? [String: Any] {
                    self.applyNativeSnapFromMetrics(dict, on: channel)
                }
                // Wait one short layout tick for WebKit scrollView contentSize to settle before marking ready.
                let settleProgressArg = initialProgress.map { String($0) } ?? "null"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self, weak channel] in
                    guard let self, let channel else { return }
                    channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.syncAndMeasure(\(settleProgressArg));") { [weak self, weak channel] settled, _ in
                        guard let self, let channel else { return }
                        if let dict = settled as? [String: Any] {
                            self.applyNativeSnapFromMetrics(dict, on: channel)
                        }
                        channel.isLayoutReady = true
                        if channel === self.activeChannel {
                            channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.reportProgress();")
                        }
                        completion?()
                    }
                }
            }
        }

        func applyHighlightsToActive() {
            guard let channel = activeChannel, channel.isDocumentReady else { return }
            applyHighlights(to: channel, highlights: parent.highlights)
        }

        private func applyHighlights(to channel: WebViewChannel, highlights: [HighlightRenderPayload]) {
            guard channel.isDocumentReady else { return }
            channel.highlights = highlights
            guard let data = try? JSONEncoder().encode(highlights),
                  let json = String(data: data, encoding: .utf8) else { return }
            channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.renderHighlights(\(json));")
        }

        func execute(command: ReflowableNavigationCommand) {
            guard let channel = activeChannel, channel.isDocumentReady else { return }
            switch command.action {
            case .seekToProgress(let progress):
                lastKnownProgress = progress
                channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.seekToProgress(\(progress));") { [weak self, weak channel] result, _ in
                    guard let self, let channel else { return }
                    if let dict = result as? [String: Any] {
                        self.applyNativeSnapFromMetrics(dict, on: channel)
                    }
                }
            case .scrollToAnchor(let anchor):
                if let encoded = try? JSONEncoder().encode(anchor),
                   let str = String(data: encoded, encoding: .utf8) {
                    channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.scrollToAnchor(\(str));")
                }
            case .nextPage:
                channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.turnPage(1);")
            case .previousPage:
                channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.turnPage(-1);")
            case .clearSelection:
                channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.clearSelection();")
            }
        }

        // MARK: - Adjacent Chapter Preloading (Paginated Mode)

        func invalidatePreloadedChannels() {
            nextChannel?.tearDown()
            nextChannel = nil
            prevChannel?.tearDown()
            prevChannel = nil
        }

        func schedulePreloadsIfNeeded() {
            guard parent.pageTurnMode == .paginated,
                  !isRelayouting,
                  !isTransitioningChapter,
                  let hostView,
                  let active = activeChannel,
                  active.isLayoutReady else {
                return
            }

            let size = currentEffectiveSize()
            guard size.width > 100, size.height > 100 else { return }

            let totalPages = max(active.reportedTotalPages ?? 1, 1)
            let currentPage = max(active.reportedCurrentPage, 1)

            // Preload next chapter when within last 2 pages (or short chapter)
            if let nextSrc = parent.nextSource, currentPage >= max(totalPages - 1, 1) {
                if nextChannel?.source != nextSrc {
                    nextChannel?.tearDown()
                    nextChannel = createPreloadedChannel(
                        source: nextSrc,
                        initialProgress: 0.0,
                        highlights: parent.nextHighlights,
                        frame: CGRect(x: size.width, y: 0, width: size.width, height: size.height),
                        hostView: hostView
                    )
                }
            } else if parent.nextSource == nil {
                nextChannel?.tearDown()
                nextChannel = nil
            }

            // Preload previous chapter (positioned at its last page) when within first 2 pages
            if let prevSrc = parent.previousSource, currentPage <= 2 {
                if prevChannel?.source != prevSrc {
                    prevChannel?.tearDown()
                    prevChannel = createPreloadedChannel(
                        source: prevSrc,
                        initialProgress: 1.0,
                        highlights: parent.previousHighlights,
                        frame: CGRect(x: -size.width, y: 0, width: size.width, height: size.height),
                        hostView: hostView
                    )
                }
            } else if parent.previousSource == nil {
                prevChannel?.tearDown()
                prevChannel = nil
            }
        }

        private func createPreloadedChannel(
            source: ReflowableContentSource,
            initialProgress: Double,
            highlights: [HighlightRenderPayload],
            frame: CGRect,
            hostView: ReaderWebHostView
        ) -> WebViewChannel {
            let channel = WebViewChannel(
                frame: frame,
                theme: parent.theme,
                pageTurnMode: .paginated,
                source: source,
                initialProgress: initialProgress,
                initialAnchor: nil,
                highlights: highlights,
                coordinator: self
            )
            channel.webView.isHidden = true
            channel.webView.isUserInteractionEnabled = false
            hostView.addSubview(channel.webView)
            channel.startLoading()
            return channel
        }

        private func applyPageShadow(to view: UIView, visible: Bool) {
            if visible {
                view.layer.shadowColor = UIColor.black.cgColor
                view.layer.shadowOpacity = parent.theme.isDark ? 0.35 : 0.14
                view.layer.shadowRadius = 10
                view.layer.shadowOffset = CGSize(width: -3, height: 0)
            } else {
                view.layer.shadowOpacity = 0
                view.layer.shadowRadius = 0
            }
        }

        // MARK: - Smooth Cross-Chapter Transition

        private func triggerAnimatedChapterTransition(
            direction: ChapterSwipeDirection,
            initialOverscroll: CGFloat,
            velocityX: CGFloat
        ) {
            guard !isTransitioningChapter,
                  let hostView,
                  let outgoing = activeChannel else { return }

            let expectedSource: ReflowableContentSource? = (direction == .next) ? parent.nextSource : parent.previousSource
            guard let targetSource = expectedSource else {
                // Boundary reached (last chapter or first chapter) — let parent show toast.
                if direction == .next {
                    parent.onRequestNextChapter()
                } else {
                    parent.onRequestPreviousChapter()
                }
                return
            }

            let pageWidth = max(hostView.bounds.width, 1)
            let pageHeight = max(hostView.bounds.height, 1)
            let clampedOverscroll = min(max(initialOverscroll, 0), pageWidth * 0.85)

            isTransitioningChapter = true
            hostView.isAnimatingTransition = true

            // Freeze current visual state (including any live rubber-band overscroll) so UIKit
            // bounce-back on the outgoing scrollView is completely invisible.
            let outgoingSnapshot = outgoing.webView.snapshotView(afterScreenUpdates: false) ?? UIView(frame: hostView.bounds)
            outgoingSnapshot.frame = hostView.bounds
            outgoing.webView.scrollView.isScrollEnabled = false

            let preloadedCandidate: WebViewChannel? = (direction == .next) ? nextChannel : prevChannel

            if let incoming = preloadedCandidate,
               incoming.isLayoutReady,
               incoming.source == targetSource {
                // FAST PATH: Preloaded chapter is ready -> zero-flicker, continuous slide promotion!
                if direction == .next {
                    nextChannel = nil
                    prevChannel?.tearDown()
                    prevChannel = nil
                } else {
                    prevChannel = nil
                    nextChannel?.tearDown()
                    nextChannel = nil
                }

                let startX: CGFloat = (direction == .next)
                    ? (pageWidth - clampedOverscroll)
                    : (-pageWidth + clampedOverscroll)
                let outgoingEndX: CGFloat = (direction == .next)
                    ? -(pageWidth - clampedOverscroll)
                    : (pageWidth - clampedOverscroll)

                hostView.addSubview(outgoingSnapshot)
                outgoing.webView.isHidden = true

                incoming.webView.frame = CGRect(x: startX, y: 0, width: pageWidth, height: pageHeight)
                incoming.webView.isHidden = false
                incoming.webView.alpha = 1
                hostView.bringSubviewToFront(incoming.webView)
                applyPageShadow(to: incoming.webView, visible: true)

                let speedFactor = min(max(abs(velocityX), 0), 2.5)
                let duration = max(0.18, 0.27 - Double(speedFactor) * 0.03)

                UIView.animate(
                    withDuration: duration,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction]
                ) {
                    outgoingSnapshot.frame.origin.x = outgoingEndX
                    incoming.webView.frame.origin.x = 0
                } completion: { [weak self, weak hostView] _ in
                    guard let self, let hostView else { return }
                    outgoingSnapshot.removeFromSuperview()
                    self.applyPageShadow(to: incoming.webView, visible: false)

                    self.removePullGesture(from: outgoing.webView)
                    outgoing.tearDown()

                    // Promote incoming channel to active without triggering a reload in updateUIView!
                    incoming.webView.frame = hostView.bounds
                    incoming.webView.isUserInteractionEnabled = true
                    incoming.webView.scrollView.delegate = self
                    incoming.webView.scrollView.isScrollEnabled = true
                    self.attachPullGesture(to: incoming.webView)

                    self.activeChannel = incoming
                    hostView.activeWebView = incoming.webView
                    self.loadedSource = incoming.source
                    self.lastStyleSignature = self.currentStyleSignature()
                    self.lastHighlights = incoming.highlights
                    self.lastKnownProgress = incoming.reportedProgress
                    self.hasActiveSelection = false

                    hostView.isAnimatingTransition = false
                    self.isTransitioningChapter = false

                    // Notify SwiftUI to advance chapter index; because loadedSource == source,
                    // updateUIView will NOT reload the WebView.
                    if direction == .next {
                        self.parent.onRequestNextChapter()
                    } else {
                        self.parent.onRequestPreviousChapter()
                    }

                    // Immediately publish accurate page count & progress for the newly promoted chapter.
                    self.parent.onProgressChange(
                        incoming.reportedProgress,
                        incoming.reportedCurrentPage,
                        max(incoming.reportedTotalPages ?? 1, 1),
                        incoming.reportedExcerpt
                    )
                    self.schedulePreloadsIfNeeded()
                }
            } else {
                // FALLBACK PATH: Chapter wasn't preloaded yet -> hold snapshot over outgoing page
                // while loading new chapter, then slide the freshly rendered chapter smoothly in.
                hostView.addSubview(outgoingSnapshot)
                pendingFallbackTransition = PendingFallbackTransition(
                    direction: direction,
                    snapshot: outgoingSnapshot,
                    initialOverscroll: clampedOverscroll
                )
                if direction == .next {
                    parent.onRequestNextChapter()
                } else {
                    parent.onRequestPreviousChapter()
                }
            }
        }

        private func completePendingFallbackTransitionIfNeeded(for channel: WebViewChannel) {
            guard let fallback = pendingFallbackTransition,
                  let hostView else { return }
            pendingFallbackTransition = nil

            let pageWidth = max(hostView.bounds.width, 1)
            let pageHeight = max(hostView.bounds.height, 1)
            let overscroll = fallback.initialOverscroll
            let startX: CGFloat = (fallback.direction == .next)
                ? (pageWidth - overscroll)
                : (-pageWidth + overscroll)
            let outgoingEndX: CGFloat = (fallback.direction == .next)
                ? -(pageWidth - overscroll)
                : (pageWidth - overscroll)

            channel.webView.frame = CGRect(x: startX, y: 0, width: pageWidth, height: pageHeight)
            channel.webView.alpha = 1
            hostView.bringSubviewToFront(channel.webView)
            applyPageShadow(to: channel.webView, visible: true)

            UIView.animate(
                withDuration: 0.24,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction]
            ) {
                fallback.snapshot.frame.origin.x = outgoingEndX
                channel.webView.frame.origin.x = 0
            } completion: { [weak self, weak hostView] _ in
                fallback.snapshot.removeFromSuperview()
                self?.applyPageShadow(to: channel.webView, visible: false)
                if let hostView {
                    channel.webView.frame = hostView.bounds
                    hostView.isAnimatingTransition = false
                }
                self?.isTransitioningChapter = false
            }
        }

        // MARK: - Pull-Down Bookmark Gesture (Paginated Mode)

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pullPanGesture,
                  parent.enablePullBookmark,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let webView = activeChannel?.webView,
                  parent.pageTurnMode == .paginated,
                  !isTransitioningChapter,
                  !hasActiveSelection else {
                return false
            }
            let velocity = pan.velocity(in: webView)
            return velocity.y > 40 && abs(velocity.y) > abs(velocity.x) * 1.4
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc func handlePullDownPan(_ pan: UIPanGestureRecognizer) {
            guard parent.pageTurnMode == .paginated, let webView = activeChannel?.webView else { return }
            let rawY = max(pan.translation(in: webView).y, 0)
            let damped = min(rawY * 0.52, 112)

            switch pan.state {
            case .began:
                beginPullBookmark()
                didFirePullHaptic = false
            case .changed:
                if !isPullingBookmark { beginPullBookmark() }
                parent.onPullBookmarkOffsetChanged(damped)
                if damped >= pullTriggerThreshold && !didFirePullHaptic {
                    didFirePullHaptic = true
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                } else if damped < pullTriggerThreshold - 8 {
                    didFirePullHaptic = false
                }
            case .ended:
                let shouldToggle = damped >= pullTriggerThreshold
                parent.onPullBookmarkOffsetChanged(0)
                parent.onPullBookmarkReleased(shouldToggle)
                didFirePullHaptic = false
                endPullBookmark()
            case .cancelled, .failed:
                parent.onPullBookmarkOffsetChanged(0)
                didFirePullHaptic = false
                endPullBookmark()
            default:
                break
            }
        }

        // MARK: - UIScrollViewDelegate (Live Adjacent Reveal + Single-Swipe Cross-Chapter + Page Snap)

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            guard scrollView === activeChannel?.webView.scrollView else { return }
            dragStartOffsetX = scrollView.contentOffset.x
            isTrackingHorizontalDrag = (parent.pageTurnMode == .paginated)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === activeChannel?.webView.scrollView,
                  !isRelayouting,
                  !isTransitioningChapter else { return }

            if parent.pageTurnMode == .scroll {
                if parent.enablePullBookmark && scrollView.isDragging && scrollView.contentOffset.y < 0 {
                    beginPullBookmark()
                    let pull = min(-scrollView.contentOffset.y, 112)
                    parent.onPullBookmarkOffsetChanged(pull)
                    if pull >= pullTriggerThreshold && !didFirePullHaptic {
                        didFirePullHaptic = true
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    } else if pull < pullTriggerThreshold - 8 {
                        didFirePullHaptic = false
                    }
                } else if !scrollView.isDragging {
                    parent.onPullBookmarkOffsetChanged(0)
                    if isPullingBookmark { endPullBookmark() }
                }
                return
            }

            // Paginated mode: live edge-coupled peek of the preloaded adjacent chapter while dragging!
            guard let hostView, let active = activeChannel else { return }
            let pageWidth = max(scrollView.bounds.width, 1)
            let pageHeight = max(hostView.bounds.height, 1)
            let maxX = ReaderPaginationHelper.effectiveMaxOffsetX(
                contentWidth: scrollView.contentSize.width,
                pageWidth: pageWidth,
                reportedTotalPages: active.reportedTotalPages
            )

            let overscrollRight = scrollView.contentOffset.x - maxX
            let overscrollLeft = -scrollView.contentOffset.x

            if overscrollRight > 0.5, let next = nextChannel, next.isLayoutReady, dragStartOffsetX >= maxX - 6 {
                next.webView.isHidden = false
                next.webView.frame = CGRect(x: pageWidth - overscrollRight, y: 0, width: pageWidth, height: pageHeight)
                hostView.bringSubviewToFront(next.webView)
                applyPageShadow(to: next.webView, visible: true)
            } else if let next = nextChannel, !next.webView.isHidden {
                next.webView.isHidden = true
                applyPageShadow(to: next.webView, visible: false)
            }

            if overscrollLeft > 0.5, let prev = prevChannel, prev.isLayoutReady, dragStartOffsetX <= 6 {
                prev.webView.isHidden = false
                prev.webView.frame = CGRect(x: -pageWidth + overscrollLeft, y: 0, width: pageWidth, height: pageHeight)
                hostView.bringSubviewToFront(prev.webView)
                applyPageShadow(to: prev.webView, visible: true)
            } else if let prev = prevChannel, !prev.webView.isHidden {
                prev.webView.isHidden = true
                applyPageShadow(to: prev.webView, visible: false)
            }
        }

        func scrollViewWillEndDragging(
            _ scrollView: UIScrollView,
            withVelocity velocity: CGPoint,
            targetContentOffset: UnsafeMutablePointer<CGPoint>
        ) {
            guard scrollView === activeChannel?.webView.scrollView,
                  parent.pageTurnMode == .paginated,
                  !isRelayouting,
                  !isTransitioningChapter,
                  let active = activeChannel else { return }

            let pageWidth = max(scrollView.bounds.width, 1)
            let maxX = ReaderPaginationHelper.effectiveMaxOffsetX(
                contentWidth: scrollView.contentSize.width,
                pageWidth: pageWidth,
                reportedTotalPages: active.reportedTotalPages
            )
            let translationX = scrollView.panGestureRecognizer.translation(in: scrollView).x
            let currentX = scrollView.contentOffset.x

            if ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .next,
                dragStartOffsetX: dragStartOffsetX,
                currentOffsetX: currentX,
                maxOffsetX: maxX,
                velocityX: velocity.x,
                translationX: translationX
            ) {
                targetContentOffset.pointee = scrollView.contentOffset
                isTrackingHorizontalDrag = false
                triggerAnimatedChapterTransition(
                    direction: .next,
                    initialOverscroll: max(currentX - maxX, 0),
                    velocityX: velocity.x
                )
                return
            }

            if ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .previous,
                dragStartOffsetX: dragStartOffsetX,
                currentOffsetX: currentX,
                maxOffsetX: maxX,
                velocityX: velocity.x,
                translationX: translationX
            ) {
                targetContentOffset.pointee = scrollView.contentOffset
                isTrackingHorizontalDrag = false
                triggerAnimatedChapterTransition(
                    direction: .previous,
                    initialOverscroll: max(-currentX, 0),
                    velocityX: velocity.x
                )
                return
            }

            // Guarantee normal intra-chapter targetContentOffset lands strictly on an exact integer page.
            let totalPages = max(active.reportedTotalPages ?? Int(round(max(scrollView.contentSize.width, pageWidth) / pageWidth)), 1)
            let snappedTarget = ReaderPaginationHelper.snappedOffsetX(
                currentOffsetX: targetContentOffset.pointee.x,
                pageWidth: pageWidth,
                totalPages: totalPages
            )
            targetContentOffset.pointee = CGPoint(x: snappedTarget, y: 0)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard scrollView === activeChannel?.webView.scrollView,
                  !isTransitioningChapter else { return }

            if parent.pageTurnMode == .scroll {
                let pull = -scrollView.contentOffset.y
                parent.onPullBookmarkOffsetChanged(0)
                didFirePullHaptic = false
                if isPullingBookmark { endPullBookmark() }
                if parent.enablePullBookmark && pull >= pullTriggerThreshold {
                    parent.onPullBookmarkReleased(true)
                    return
                }

                let maxY = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
                if scrollView.contentOffset.y > maxY + 60 {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parent.onRequestNextChapter()
                    return
                }
            }

            if !decelerate {
                finishPageSettle()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard scrollView === activeChannel?.webView.scrollView,
                  !isTransitioningChapter else { return }
            finishPageSettle()
        }

        private func finishPageSettle() {
            isTrackingHorizontalDrag = false
            if let next = nextChannel, !next.webView.isHidden {
                next.webView.isHidden = true
                applyPageShadow(to: next.webView, visible: false)
            }
            if let prev = prevChannel, !prev.webView.isHidden {
                prev.webView.isHidden = true
                applyPageShadow(to: prev.webView, visible: false)
            }
            guard let active = activeChannel, !isRelayouting else { return }
            snapActiveScrollViewToNearestPage(on: active)
            active.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.reportProgress();")
        }

        // MARK: - JS Bridge Message Routing

        fileprivate func channel(_ channel: WebViewChannel, didReceiveMessage body: [String: Any]) {
            guard let type = body["type"] as? String else { return }

            if type == "progress" {
                let progress = body["progress"] as? Double ?? 0
                let currentPage = max(body["currentPage"] as? Int ?? 1, 1)
                let totalPages = max(body["totalPages"] as? Int ?? 1, 1)
                let excerpt = body["excerpt"] as? String ?? ""

                channel.reportedProgress = progress
                channel.reportedCurrentPage = currentPage
                channel.reportedTotalPages = totalPages
                if !excerpt.isEmpty { channel.reportedExcerpt = excerpt }

                guard channel === activeChannel, !isRelayouting, !isTransitioningChapter else { return }
                lastKnownProgress = progress
                parent.onProgressChange(progress, currentPage, totalPages, excerpt)
                schedulePreloadsIfNeeded()
                return
            }

            // All interactive messages only apply to the active chapter channel.
            guard channel === activeChannel else { return }

            switch type {
            case "toggleChrome":
                parent.onToggleChrome()

            case "nextChapter":
                if parent.pageTurnMode == .paginated {
                    triggerAnimatedChapterTransition(direction: .next, initialOverscroll: 0, velocityX: 0.4)
                } else {
                    parent.onRequestNextChapter()
                }

            case "prevChapter":
                if parent.pageTurnMode == .paginated {
                    triggerAnimatedChapterTransition(direction: .previous, initialOverscroll: 0, velocityX: -0.4)
                } else {
                    parent.onRequestPreviousChapter()
                }

            case "selection":
                guard parent.enableHighlights else { return }
                let text = (body["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                hasActiveSelection = !text.isEmpty
                if text.isEmpty {
                    parent.onSelectionChanged(nil)
                } else {
                    let startOffset = body["startOffset"] as? Int ?? 0
                    let endOffset = body["endOffset"] as? Int ?? (startOffset + text.count)
                    parent.onSelectionChanged(
                        PendingTextSelection(
                            text: text,
                            chapterIndex: parent.chapterIndex,
                            chapterTitle: parent.chapterTitle,
                            startOffset: startOffset,
                            endOffset: endOffset,
                            pdfRectsJSON: nil
                        )
                    )
                }

            case "highlightTapped":
                guard parent.enableHighlights else { return }
                if let idStr = body["id"] as? String, let uuid = UUID(uuidString: idStr) {
                    parent.onHighlightTapped(uuid)
                }

            default:
                break
            }
        }
    }

    // MARK: - Injected Reader Bridge JavaScript

    private static let bridgeJavaScript = #"""
    (function() {
      if (window.EasyLib) return;

      // Normalize viewport meta so EPUB files without a mobile viewport never zoom or drift on rotation.
      function ensureViewportMeta() {
        let meta = document.querySelector('meta[name="viewport"]');
        if (!meta) {
          meta = document.createElement('meta');
          meta.name = 'viewport';
          (document.head || document.documentElement).appendChild(meta);
        }
        meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
      }
      ensureViewportMeta();

      const styleEl = document.createElement('style');
      styleEl.id = 'easylib-injected-style';
      (document.head || document.documentElement).appendChild(styleEl);

      function ensureContentWrapper() {
        let wrapper = document.getElementById('easylib-content');
        if (!wrapper) {
          wrapper = document.createElement('div');
          wrapper.id = 'easylib-content';
          while (document.body.firstChild) {
            wrapper.appendChild(document.body.firstChild);
          }
          document.body.appendChild(wrapper);
        }
        return wrapper;
      }

      let currentMode = 'paginated';
      let currentMargin = 22;
      let explicitViewportWidth = 0;
      let explicitViewportHeight = 0;
      let currentTopPad = 42;
      let currentBottomPad = 56;
      let scrollTimer = null;
      let selectionTimer = null;
      let touchStartX = 0;
      let touchStartY = 0;
      let touchStartTime = 0;

      function post(payload) {
        try {
          window.webkit.messageHandlers.easylib.postMessage(payload);
        } catch (e) {}
      }

      function computeViewportWidth() {
        if (explicitViewportWidth > 100) return explicitViewportWidth;
        return Math.max(window.innerWidth || document.documentElement.clientWidth || 375, 200);
      }

      function computeViewportHeight() {
        if (explicitViewportHeight > 100) return explicitViewportHeight;
        return Math.max(window.innerHeight || document.documentElement.clientHeight || 667, 200);
      }

      function collectTextNodes() {
        const root = document.getElementById('easylib-content') || document.body;
        const nodes = [];
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
          acceptNode(node) {
            if (!node.nodeValue || node.nodeValue.length === 0) return NodeFilter.FILTER_REJECT;
            const parent = node.parentElement;
            if (!parent) return NodeFilter.FILTER_REJECT;
            if (parent.classList && parent.classList.contains('el-note-badge')) return NodeFilter.FILTER_REJECT;
            const tag = parent.tagName;
            if (tag === 'SCRIPT' || tag === 'STYLE') return NodeFilter.FILTER_REJECT;
            return NodeFilter.FILTER_ACCEPT;
          }
        });
        let cur;
        let offset = 0;
        while ((cur = walker.nextNode())) {
          const len = cur.nodeValue.length;
          nodes.push({ node: cur, start: offset, end: offset + len });
          offset += len;
        }
        return nodes;
      }

      function captureVisibleCharOffset() {
        try {
          if (!document.caretRangeFromPoint) return -1;
          const vw = computeViewportWidth();
          const probePoints = [
            [Math.floor(vw * 0.25), currentTopPad + 18],
            [Math.floor(vw * 0.5), currentTopPad + 36],
            [Math.floor(vw * 0.5), Math.floor(computeViewportHeight() * 0.35)]
          ];
          const nodes = collectTextNodes();
          for (const [px, py] of probePoints) {
            const range = document.caretRangeFromPoint(px, py);
            if (!range || !range.startContainer) continue;
            for (const item of nodes) {
              if (item.node === range.startContainer) {
                return item.start + range.startOffset;
              }
            }
          }
        } catch (e) {}
        return -1;
      }

      function locatePageForCharOffset(charOffset) {
        if (charOffset < 0 || currentMode !== 'paginated') return -1;
        try {
          const nodes = collectTextNodes();
          for (const item of nodes) {
            if (charOffset >= item.start && charOffset <= item.end) {
              const localOffset = Math.min(Math.max(charOffset - item.start, 0), Math.max(item.node.nodeValue.length - 1, 0));
              const range = document.createRange();
              range.setStart(item.node, localOffset);
              range.setEnd(item.node, Math.min(localOffset + 1, item.node.nodeValue.length));
              const rect = range.getBoundingClientRect();
              if (rect && (rect.width > 0 || rect.height > 0)) {
                const vw = computeViewportWidth();
                const absLeft = rect.left + (window.scrollX || document.documentElement.scrollLeft || 0);
                return Math.max(Math.floor((absLeft + 2) / vw), 0);
              }
            }
          }
        } catch (e) {}
        return -1;
      }

      function updateCSS(cfg) {
        ensureViewportMeta();
        ensureContentWrapper();
        currentMode = cfg.mode || 'paginated';
        currentMargin = typeof cfg.margin === 'number' ? cfg.margin : 22;
        if (typeof cfg.viewportWidth === 'number' && cfg.viewportWidth > 100) {
          explicitViewportWidth = cfg.viewportWidth;
        }
        if (typeof cfg.viewportHeight === 'number' && cfg.viewportHeight > 100) {
          explicitViewportHeight = cfg.viewportHeight;
        }
        currentTopPad = typeof cfg.topPad === 'number' ? cfg.topPad : 42;
        currentBottomPad = typeof cfg.bottomPad === 'number' ? cfg.bottomPad : 56;

        const vw = computeViewportWidth();
        const vh = computeViewportHeight();
        const topPad = currentTopPad;
        const bottomPad = currentBottomPad;

        const darkImageRule = cfg.isDark
          ? 'img, svg { opacity: 0.88; } a { color: #6CB4FF !important; }'
          : 'a { color: #1B87F5; }';

        let layoutRules = '';
        if (currentMode === 'paginated') {
          // Exact single-page column stride locked to native scrollView.bounds.width (vw)
          // and bounds.height (vh), preventing multi-column drift on landscape & rotation.
          layoutRules = `
            html {
              width: ${vw}px !important;
              min-width: ${vw}px !important;
              max-width: ${vw}px !important;
              height: ${vh}px !important;
              overflow-y: hidden !important;
              overflow-x: auto !important;
              margin: 0 !important;
              padding: 0 !important;
            }
            body {
              width: ${vw}px !important;
              min-width: ${vw}px !important;
              max-width: ${vw}px !important;
              height: ${vh}px !important;
              min-height: ${vh}px !important;
              max-height: ${vh}px !important;
              box-sizing: border-box !important;
              margin: 0 !important;
              padding: ${topPad}px 0px ${bottomPad}px 0px !important;
              column-width: ${vw}px !important;
              -webkit-column-width: ${vw}px !important;
              column-gap: 0px !important;
              -webkit-column-gap: 0px !important;
              column-fill: auto !important;
              -webkit-column-fill: auto !important;
              overflow-wrap: break-word !important;
            }
            #easylib-content {
              width: 100% !important;
              box-sizing: border-box !important;
              padding-left: ${currentMargin}px !important;
              padding-right: ${currentMargin}px !important;
              margin: 0 !important;
            }
            #easylib-content > :last-child {
              margin-bottom: 0 !important;
            }
          `;
        } else {
          layoutRules = `
            html {
              width: 100% !important;
              min-width: 0 !important;
              max-width: none !important;
              height: auto !important;
              overflow-x: hidden !important;
              overflow-y: auto !important;
              margin: 0 !important;
              padding: 0 !important;
            }
            body {
              width: 100% !important;
              min-width: 0 !important;
              max-width: none !important;
              height: auto !important;
              min-height: 0 !important;
              max-height: none !important;
              column-width: auto !important;
              -webkit-column-width: auto !important;
              margin: 0 !important;
              padding: ${topPad}px 0px ${bottomPad + 40}px 0px !important;
              box-sizing: border-box !important;
              overflow-wrap: break-word !important;
            }
            #easylib-content {
              width: 100% !important;
              box-sizing: border-box !important;
              padding-left: ${currentMargin}px !important;
              padding-right: ${currentMargin}px !important;
              margin: 0 !important;
            }
          `;
        }

        styleEl.textContent = `
          ${layoutRules}
          html, body {
            background-color: ${cfg.bg} !important;
            color: ${cfg.fg} !important;
            font-family: ${cfg.fontFamily} !important;
            font-size: ${cfg.fontSize}px !important;
            line-height: ${cfg.lineHeight} !important;
            -webkit-text-size-adjust: none !important;
            -webkit-touch-callout: none;
          }
          body * {
            color: inherit !important;
            background-color: transparent !important;
            font-family: inherit !important;
            line-height: inherit !important;
            max-width: 100% !important;
            box-sizing: border-box !important;
          }
          h1, h2, h3, h4, h5, h6 {
            color: ${cfg.fg} !important;
            break-after: avoid;
            -webkit-column-break-after: avoid;
          }
          img, svg, figure {
            max-width: 100% !important;
            max-height: ${Math.max(Math.floor(vh - topPad - bottomPad - 24), 80)}px !important;
            height: auto !important;
            object-fit: contain;
            break-inside: avoid;
            -webkit-column-break-inside: avoid;
          }
          p {
            text-align: justify;
            margin-top: 0;
            margin-bottom: 0.85em;
          }
          ${darkImageRule}
          mark.el-hl {
            color: inherit !important;
            border-radius: 3px;
            padding: 1px 0;
            cursor: pointer;
          }
          mark.el-hl-underline {
            background-color: transparent !important;
            text-decoration-line: underline !important;
            text-decoration-style: dashed !important;
            text-decoration-thickness: 1.4px !important;
            text-underline-offset: 5px !important;
          }
          span.el-note-badge {
            display: inline-flex;
            align-items: center;
            justify-content: center;
            font-size: 11px;
            line-height: 1;
            margin-left: 2px;
            padding: 1px 4px;
            border-radius: 6px;
            background-color: rgba(27, 135, 245, 0.16) !important;
            color: #1B87F5 !important;
            vertical-align: middle;
            user-select: none;
            -webkit-user-select: none;
          }
        `;

        // Force synchronous reflow so scrollWidth & page counts reflect the updated geometry immediately.
        void document.body.offsetWidth;
      }

      function getPageMetrics() {
        const vw = computeViewportWidth();
        const vh = computeViewportHeight();
        if (currentMode === 'paginated') {
          const totalWidth = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth, vw);
          const totalPages = Math.max(Math.ceil((totalWidth - 2) / vw), 1);
          const scrollLeft = Math.max(window.scrollX || document.documentElement.scrollLeft || 0, 0);
          const pageIdx = Math.min(Math.max(Math.round(scrollLeft / vw), 0), totalPages - 1);
          const progress = totalPages <= 1 ? 0 : pageIdx / (totalPages - 1);
          return { progress, currentPage: pageIdx + 1, totalPages, vw };
        } else {
          const docHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight, vh);
          const maxScroll = Math.max(docHeight - vh, 1);
          const scrollTop = Math.max(window.scrollY || document.documentElement.scrollTop || 0, 0);
          const progress = Math.min(Math.max(scrollTop / maxScroll, 0), 1);
          const totalPages = Math.max(Math.ceil(docHeight / vh), 1);
          const currentPage = Math.min(Math.max(Math.floor(scrollTop / vh) + 1, 1), totalPages);
          return { progress, currentPage, totalPages, vw };
        }
      }

      function getVisibleExcerpt() {
        try {
          const x = Math.floor(computeViewportWidth() * 0.5);
          const y = currentTopPad + 36;
          let text = '';
          if (document.caretRangeFromPoint) {
            const range = document.caretRangeFromPoint(x, y);
            if (range && range.startContainer) {
              const block = range.startContainer.nodeType === 3
                ? range.startContainer.parentElement
                : range.startContainer;
              if (block && block.innerText) {
                text = block.innerText.trim();
              }
            }
          }
          if (!text) {
            text = (document.body.innerText || '').trim();
          }
          return text.replace(/\s+/g, ' ').slice(0, 60);
        } catch (e) {
          return '';
        }
      }

      function reportProgress() {
        const m = getPageMetrics();
        post({
          type: 'progress',
          progress: m.progress,
          currentPage: m.currentPage,
          totalPages: m.totalPages,
          excerpt: getVisibleExcerpt()
        });
        return {
          progress: m.progress,
          currentPage: m.currentPage,
          totalPages: m.totalPages,
          excerpt: getVisibleExcerpt()
        };
      }

      function seekToPageIndex(pageIndex) {
        const vw = computeViewportWidth();
        const m = getPageMetrics();
        const clamped = Math.min(Math.max(pageIndex, 0), m.totalPages - 1);
        window.scrollTo({ left: clamped * vw, top: 0, behavior: 'auto' });
        const after = getPageMetrics();
        return {
          progress: after.progress,
          currentPage: after.currentPage,
          totalPages: after.totalPages,
          excerpt: getVisibleExcerpt()
        };
      }

      function seekToProgress(progress, shouldReport) {
        const p = Math.min(Math.max(Number(progress) || 0, 0), 1);
        const vw = computeViewportWidth();
        const vh = computeViewportHeight();
        if (currentMode === 'paginated') {
          const totalWidth = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth, vw);
          const totalPages = Math.max(Math.ceil((totalWidth - 2) / vw), 1);
          const targetPage = Math.min(Math.max(Math.round(p * (totalPages - 1)), 0), totalPages - 1);
          window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'auto' });
        } else {
          const docHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight, vh);
          const maxScroll = Math.max(docHeight - vh, 0);
          window.scrollTo({ left: 0, top: p * maxScroll, behavior: 'auto' });
        }
        const m = getPageMetrics();
        const res = {
          progress: m.progress,
          currentPage: m.currentPage,
          totalPages: m.totalPages,
          excerpt: getVisibleExcerpt()
        };
        if (shouldReport !== false) {
          post({
            type: 'progress',
            progress: res.progress,
            currentPage: res.currentPage,
            totalPages: res.totalPages,
            excerpt: res.excerpt
          });
        }
        return res;
      }

      function scrollToAnchor(anchorId) {
        if (!anchorId) return reportProgress();
        const el = document.getElementById(anchorId) || document.querySelector(`[name="${anchorId}"]`);
        if (!el) return reportProgress();
        if (currentMode === 'paginated') {
          const vw = computeViewportWidth();
          const rect = el.getBoundingClientRect();
          const absoluteLeft = rect.left + (window.scrollX || 0);
          const targetPage = Math.max(Math.floor((absoluteLeft + 2) / vw), 0);
          window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'auto' });
        } else {
          el.scrollIntoView({ behavior: 'auto', block: 'start' });
        }
        return reportProgress();
      }

      function turnPage(delta) {
        if (currentMode === 'paginated') {
          const vw = computeViewportWidth();
          const m = getPageMetrics();
          const targetPage = (m.currentPage - 1) + delta;
          if (targetPage < 0) {
            post({ type: 'prevChapter' });
            return;
          }
          if (targetPage >= m.totalPages) {
            post({ type: 'nextChapter' });
            return;
          }
          window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'smooth' });
          setTimeout(reportProgress, 260);
        } else {
          const vh = computeViewportHeight();
          const step = Math.floor(vh * 0.82) * delta;
          const curY = window.scrollY || 0;
          const maxScroll = Math.max(document.documentElement.scrollHeight - vh, 0);
          if (delta < 0 && curY <= 4) {
            post({ type: 'prevChapter' });
            return;
          }
          if (delta > 0 && curY >= maxScroll - 4) {
            post({ type: 'nextChapter' });
            return;
          }
          window.scrollBy({ top: step, left: 0, behavior: 'smooth' });
          setTimeout(reportProgress, 260);
        }
      }

      function computeSelectionOffsets(range) {
        const nodes = collectTextNodes();
        let startOffset = -1;
        let endOffset = -1;
        for (const item of nodes) {
          if (item.node === range.startContainer) {
            startOffset = item.start + range.startOffset;
          }
          if (item.node === range.endContainer) {
            endOffset = item.start + range.endOffset;
          }
        }
        if (startOffset < 0 || endOffset <= startOffset) {
          const fullText = nodes.map(n => n.node.nodeValue).join('');
          const selected = range.toString();
          const found = fullText.indexOf(selected);
          if (found >= 0) {
            startOffset = found;
            endOffset = found + selected.length;
          } else {
            startOffset = 0;
            endOffset = selected.length;
          }
        }
        return { startOffset, endOffset };
      }

      function unwrapAllHighlights() {
        const badges = document.querySelectorAll('span.el-note-badge');
        badges.forEach(b => b.remove());
        const marks = document.querySelectorAll('mark.el-hl');
        marks.forEach(mark => {
          const parent = mark.parentNode;
          if (!parent) return;
          while (mark.firstChild) {
            parent.insertBefore(mark.firstChild, mark);
          }
          parent.removeChild(mark);
        });
        document.body.normalize();
      }

      function wrapRangeOffsets(hl) {
        const nodes = collectTextNodes();
        const fullText = nodes.map(n => n.node.nodeValue).join('');

        let start = hl.startOffset;
        let end = hl.endOffset;

        const sliceAtSaved = (start >= 0 && end > start && end <= fullText.length)
          ? fullText.slice(start, end)
          : '';

        if (!sliceAtSaved || sliceAtSaved.trim() !== hl.text.trim()) {
          const idx = fullText.indexOf(hl.text);
          if (idx >= 0) {
            start = idx;
            end = idx + hl.text.length;
          } else {
            return;
          }
        }

        const targets = [];
        for (const item of nodes) {
          if (item.end <= start || item.start >= end) continue;
          const localStart = Math.max(0, start - item.start);
          const localEnd = Math.min(item.node.nodeValue.length, end - item.start);
          if (localEnd > localStart) {
            targets.push({ node: item.node, localStart, localEnd });
          }
        }

        let lastMark = null;
        for (let i = targets.length - 1; i >= 0; i--) {
          const t = targets[i];
          const range = document.createRange();
          range.setStart(t.node, t.localStart);
          range.setEnd(t.node, t.localEnd);

          const mark = document.createElement('mark');
          mark.className = 'el-hl ' + (hl.style === 'underline' ? 'el-hl-underline' : 'el-hl-marker');
          mark.dataset.hlId = hl.id;
          if (hl.style === 'underline') {
            mark.style.setProperty('text-decoration-color', hl.underlineColor, 'important');
          } else {
            mark.style.setProperty('background-color', hl.bgColor, 'important');
          }

          try {
            range.surroundContents(mark);
            if (!lastMark) lastMark = mark;
          } catch (e) {}
        }

        if (hl.hasNote && lastMark && lastMark.parentNode) {
          const badge = document.createElement('span');
          badge.className = 'el-note-badge';
          badge.dataset.hlId = hl.id;
          badge.textContent = '注';
          lastMark.parentNode.insertBefore(badge, lastMark.nextSibling);
        }
      }

      function renderHighlights(list) {
        unwrapAllHighlights();
        if (!Array.isArray(list)) return;
        for (const hl of list) {
          wrapRangeOffsets(hl);
        }
      }

      function clearSelection() {
        const sel = window.getSelection();
        if (sel) sel.removeAllRanges();
        post({ type: 'selection', text: '' });
      }

      document.addEventListener('selectionchange', () => {
        clearTimeout(selectionTimer);
        selectionTimer = setTimeout(() => {
          const sel = window.getSelection();
          if (!sel || sel.isCollapsed || sel.rangeCount === 0) {
            post({ type: 'selection', text: '' });
            return;
          }
          const text = sel.toString().trim();
          if (!text) {
            post({ type: 'selection', text: '' });
            return;
          }
          const range = sel.getRangeAt(0);
          const offsets = computeSelectionOffsets(range);
          post({
            type: 'selection',
            text: text,
            startOffset: offsets.startOffset,
            endOffset: offsets.endOffset
          });
        }, 180);
      });

      document.addEventListener('touchstart', (e) => {
        if (e.touches.length === 1) {
          touchStartX = e.touches[0].clientX;
          touchStartY = e.touches[0].clientY;
          touchStartTime = Date.now();
        }
      }, { passive: true });

      document.addEventListener('click', (e) => {
        const sel = window.getSelection();
        if (sel && !sel.isCollapsed && sel.toString().trim().length > 0) {
          return;
        }

        const hlTarget = e.target.closest ? e.target.closest('mark.el-hl, span.el-note-badge') : null;
        if (hlTarget && hlTarget.dataset.hlId) {
          e.preventDefault();
          e.stopPropagation();
          post({ type: 'highlightTapped', id: hlTarget.dataset.hlId });
          return;
        }

        const linkTarget = e.target.closest ? e.target.closest('a') : null;
        if (linkTarget) return;

        const dt = Date.now() - touchStartTime;
        const dx = Math.abs(e.clientX - touchStartX);
        const dy = Math.abs(e.clientY - touchStartY);
        if (dt > 500 || dx > 14 || dy > 14) return;

        const vw = computeViewportWidth();
        const ratio = e.clientX / vw;
        if (currentMode === 'paginated') {
          if (ratio < 0.28) {
            turnPage(-1);
          } else if (ratio > 0.72) {
            turnPage(1);
          } else {
            post({ type: 'toggleChrome' });
          }
        } else {
          post({ type: 'toggleChrome' });
        }
      });

      window.addEventListener('scroll', () => {
        clearTimeout(scrollTimer);
        scrollTimer = setTimeout(reportProgress, 180);
      }, { passive: true });

      window.EasyLib = {
        configure(cfg) {
          const anchorOffset = cfg.preserveAnchor ? captureVisibleCharOffset() : -1;
          const prevProgress = typeof cfg.fallbackProgress === 'number'
            ? cfg.fallbackProgress
            : getPageMetrics().progress;
          updateCSS(cfg);

          if (cfg.anchor) {
            return scrollToAnchor(cfg.anchor);
          }
          if (typeof cfg.initialProgress === 'number') {
            return seekToProgress(cfg.initialProgress, false);
          }
          if (anchorOffset >= 0 && currentMode === 'paginated') {
            const targetPage = locatePageForCharOffset(anchorOffset);
            if (targetPage >= 0) {
              return seekToPageIndex(targetPage);
            }
          }
          return seekToProgress(prevProgress, false);
        },
        relayout(cfg) {
          const anchorOffset = captureVisibleCharOffset();
          const fallbackProgress = typeof cfg.fallbackProgress === 'number'
            ? cfg.fallbackProgress
            : getPageMetrics().progress;
          updateCSS(cfg);
          if (anchorOffset >= 0 && currentMode === 'paginated') {
            const targetPage = locatePageForCharOffset(anchorOffset);
            if (targetPage >= 0) {
              return seekToPageIndex(targetPage);
            }
          }
          return seekToProgress(fallbackProgress, false);
        },
        syncAndMeasure(targetProgress) {
          if (typeof targetProgress === 'number') {
            return seekToProgress(targetProgress, false);
          }
          const m = getPageMetrics();
          if (currentMode === 'paginated') {
            const targetX = (m.currentPage - 1) * m.vw;
            window.scrollTo({ left: targetX, top: 0, behavior: 'auto' });
          }
          const settled = getPageMetrics();
          return {
            progress: settled.progress,
            currentPage: settled.currentPage,
            totalPages: settled.totalPages,
            excerpt: getVisibleExcerpt()
          };
        },
        renderHighlights,
        seekToProgress,
        scrollToAnchor,
        turnPage,
        clearSelection,
        reportProgress
      };
    })();
    """#
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
