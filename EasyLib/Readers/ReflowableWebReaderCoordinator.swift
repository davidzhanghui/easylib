import SwiftUI
import UIKit
import WebKit

extension ReflowableWebReaderView {
    // MARK: - Coordinator

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ReflowableWebReaderView
        weak var hostView: ReaderWebHostView?
        weak var pullPanGesture: UIPanGestureRecognizer?

        var activeChannel: WebViewChannel?
        var nextChannel: WebViewChannel?
        var prevChannel: WebViewChannel?

        var loadedSource: ReflowableContentSource?
        var lastStyleSignature: StyleSignature?
        var lastHighlights: [HighlightRenderPayload] = []
        var lastCommandToken: UUID?

        var hasActiveSelection = false
        var didFirePullHaptic = false
        var didFireNextChapterHaptic = false
        var isPullingBookmark = false
        var pullSettleWorkItem: DispatchWorkItem?
        var lastReportedPullBookmarkOffset: CGFloat = 0
        var lastReportedPullNextChapterOffset: CGFloat = 0
        var lastScrollHUDProgressReportTime: CFTimeInterval = 0
        var lastSyncedTheme: ReaderTheme?
        var lastSyncedPageTurnMode: PageTurnMode?
        let pullTriggerThreshold: CGFloat = 64
        let nextChapterPullThreshold: CGFloat = 28

        // Viewport & rotation tracking
        var currentViewportSize: CGSize = .zero
        var currentSafeAreaBottom: CGFloat = 0
        var isRelayouting = false
        var relayoutSettleWorkItem: DispatchWorkItem?
        var lastKnownProgress: Double = 0

        // Cross-chapter gesture & transition tracking
        var isTransitioningChapter = false
        var didHandleCurrentDragChapterTransition = false
        var lastEndOfBookToastTime: CFTimeInterval = 0
        var dragStartOffsetX: CGFloat = 0
        var dragStartOffsetY: CGFloat = 0
        var isTrackingHorizontalDrag = false
        var pendingFallbackTransition: PendingFallbackTransition?
        var fallbackTransitionTimeoutWorkItem: DispatchWorkItem?

        init(parent: ReflowableWebReaderView) {
            self.parent = parent
            self.lastKnownProgress = parent.initialProgress
        }

        deinit {
            relayoutSettleWorkItem?.cancel()
            pullSettleWorkItem?.cancel()
            fallbackTransitionTimeoutWorkItem?.cancel()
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

        func beginPullBookmark() {
            pullSettleWorkItem?.cancel()
            pullSettleWorkItem = nil
            isPullingBookmark = true
            hostView?.isPullingBookmark = true
        }

        func endPullBookmark() {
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

        func reportPullBookmarkOffsetIfChanged(_ offset: CGFloat) {
            let clamped = max(offset, 0)
            if clamped == 0 && lastReportedPullBookmarkOffset == 0 { return }
            if clamped > 0 && abs(clamped - lastReportedPullBookmarkOffset) < 0.5 { return }
            lastReportedPullBookmarkOffset = clamped
            parent.onPullBookmarkOffsetChanged(clamped)
        }

        func reportPullNextChapterOffsetIfChanged(_ offset: CGFloat) {
            let clamped = max(offset, 0)
            if clamped == 0 && lastReportedPullNextChapterOffset == 0 { return }
            if clamped > 0 && abs(clamped - lastReportedPullNextChapterOffset) < 0.5 { return }
            lastReportedPullNextChapterOffset = clamped
            parent.onPullNextChapterOffsetChanged?(clamped)
        }

        func syncAppearance(on hostView: ReaderWebHostView) {
            guard lastSyncedTheme != parent.theme || lastSyncedPageTurnMode != parent.pageTurnMode else {
                return
            }
            lastSyncedTheme = parent.theme
            lastSyncedPageTurnMode = parent.pageTurnMode
            let bg = UIColor(parent.theme.backgroundColor)
            hostView.backgroundColor = bg
            if let webView = activeChannel?.webView {
                webView.backgroundColor = bg
                webView.scrollView.backgroundColor = bg
                webView.scrollView.showsVerticalScrollIndicator = parent.pageTurnMode == .scroll
            }
        }

        func currentEffectiveSize() -> CGSize {
            if let hostView, hostView.bounds.width > 100, hostView.bounds.height > 100 {
                return hostView.bounds.size
            }
            if currentViewportSize.width > 100, currentViewportSize.height > 100 {
                return currentViewportSize
            }
            if let windowBounds = hostView?.window?.bounds,
               windowBounds.width > 100,
               windowBounds.height > 100 {
                return windowBounds.size
            }
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first,
               let keyBounds = activeScene.keyWindow?.bounds ?? activeScene.windows.first?.bounds,
               keyBounds.width > 100,
               keyBounds.height > 100 {
                return keyBounds.size
            }
            return UIScreen.main.bounds.size
        }

        func currentEffectiveSafeAreaBottom() -> CGFloat {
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

        func attachPullGesture(to webView: WKWebView) {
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

        func removePullGesture(from webView: WKWebView) {
            if let pull = pullPanGesture, pull.view === webView {
                webView.removeGestureRecognizer(pull)
                pullPanGesture = nil
            }
        }

        // MARK: - Viewport Rotation & Layout Alignment

        func handleViewportSizeChanged(size: CGSize, safeAreaBottom: CGFloat) {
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

        func performRelayout(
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
            let useTwoColumns = ReaderPaginationHelper.shouldUseTwoColumns(
                viewportWidth: size.width,
                viewportHeight: size.height,
                isPaginated: isPaginated,
                twoColumnEnabled: parent.wideScreenTwoColumn
            )
            let pads = ReaderPaginationHelper.verticalPadding(safeAreaBottom: safeAreaBottom, isLandscape: isLandscape)
            let effectiveMargin = ReaderPaginationHelper.effectiveHorizontalMargin(
                baseMargin: parent.horizontalMargin,
                viewportWidth: size.width,
                viewportHeight: size.height,
                isTwoColumn: useTwoColumns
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
                "columnCount": useTwoColumns ? 2 : 1,
                "hasPrevChapter": parent.previousSource != nil,
                "prevChapterTitle": parent.previousChapterTitle ?? "",
                "hasNextChapter": parent.nextSource != nil,
                "nextChapterTitle": parent.nextChapterTitle ?? "",
                "isArticle": parent.isArticleMode,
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

        func applyNativeSnapFromMetrics(_ dict: [String: Any], on channel: WebViewChannel) {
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

        func snapActiveScrollViewToNearestPage(on channel: WebViewChannel) {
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

        func channelDidFinishNavigation(_ channel: WebViewChannel) {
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

        func channelDidFailNavigation(_ channel: WebViewChannel, error: Error) {
            if channel === nextChannel {
                nextChannel?.tearDown()
                nextChannel = nil
                return
            }
            if channel === prevChannel {
                prevChannel?.tearDown()
                prevChannel = nil
                return
            }
            guard channel === activeChannel else { return }

            fallbackTransitionTimeoutWorkItem?.cancel()
            fallbackTransitionTimeoutWorkItem = nil
            if let fallback = pendingFallbackTransition {
                fallback.snapshot.removeFromSuperview()
                pendingFallbackTransition = nil
            }
            isTransitioningChapter = false
            hostView?.isAnimatingTransition = false
            channel.webView.alpha = 1
        }

        func channelWebContentDidTerminate(_ channel: WebViewChannel) {
            if channel === nextChannel {
                nextChannel?.tearDown()
                nextChannel = nil
                return
            }
            if channel === prevChannel {
                prevChannel?.tearDown()
                prevChannel = nil
                return
            }
            guard channel === activeChannel else { return }

            fallbackTransitionTimeoutWorkItem?.cancel()
            fallbackTransitionTimeoutWorkItem = nil
            if let fallback = pendingFallbackTransition {
                fallback.snapshot.removeFromSuperview()
                pendingFallbackTransition = nil
            }
            isTransitioningChapter = false
            isRelayouting = false
            hostView?.isAnimatingTransition = false
            loadActiveContent(source: channel.source, progress: lastKnownProgress, anchor: nil)
        }

        func updateActiveScrollChrome() {
            guard parent.pageTurnMode == .scroll,
                  let channel = activeChannel,
                  channel.isDocumentReady else { return }
            let payload: [String: Any] = [
                "hasPrevChapter": parent.previousSource != nil,
                "prevChapterTitle": parent.previousChapterTitle ?? "",
                "hasNextChapter": parent.nextSource != nil,
                "nextChapterTitle": parent.nextChapterTitle ?? "",
                "isArticle": parent.isArticleMode
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            channel.webView.evaluateJavaScript("window.EasyLib && window.EasyLib.updateScrollChrome(\(json));")
        }

        func currentStyleSignature() -> StyleSignature {
            StyleSignature(
                theme: parent.theme,
                fontSize: parent.fontSize,
                lineHeight: parent.lineHeight,
                fontFamily: parent.fontFamily,
                pageTurnMode: parent.pageTurnMode,
                horizontalMargin: parent.horizontalMargin,
                wideScreenTwoColumn: parent.wideScreenTwoColumn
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

        func configure(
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
            let useTwoColumns = ReaderPaginationHelper.shouldUseTwoColumns(
                viewportWidth: size.width,
                viewportHeight: size.height,
                isPaginated: isPaginated,
                twoColumnEnabled: parent.wideScreenTwoColumn
            )
            let pads = ReaderPaginationHelper.verticalPadding(safeAreaBottom: safeBottom, isLandscape: isLandscape)
            let effectiveMargin = ReaderPaginationHelper.effectiveHorizontalMargin(
                baseMargin: parent.horizontalMargin,
                viewportWidth: size.width,
                viewportHeight: size.height,
                isTwoColumn: useTwoColumns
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
                "columnCount": useTwoColumns ? 2 : 1,
                "hasPrevChapter": (channel === activeChannel) ? (parent.previousSource != nil) : (channel !== prevChannel || parent.previousSource != nil),
                "prevChapterTitle": (channel === activeChannel) ? (parent.previousChapterTitle ?? "") : "",
                "hasNextChapter": (channel === activeChannel) ? (parent.nextSource != nil) : (channel !== nextChannel || parent.nextSource != nil),
                "nextChapterTitle": (channel === activeChannel) ? (parent.nextChapterTitle ?? "") : "",
                "isArticle": parent.isArticleMode,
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

        func applyHighlights(to channel: WebViewChannel, highlights: [HighlightRenderPayload]) {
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

    }
}
