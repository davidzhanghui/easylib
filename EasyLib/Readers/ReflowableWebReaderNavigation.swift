import SwiftUI
import UIKit
import WebKit

extension ReflowableWebReaderView.Coordinator {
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

    func createPreloadedChannel(
        source: ReflowableContentSource,
        initialProgress: Double,
        highlights: [HighlightRenderPayload],
        frame: CGRect,
        hostView: ReaderWebHostView
    ) -> ReflowableWebReaderView.WebViewChannel {
        let channel = ReflowableWebReaderView.WebViewChannel(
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

    func applyPageShadow(to view: UIView, visible: Bool) {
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

    func triggerAnimatedChapterTransition(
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

        let preloadedCandidate: ReflowableWebReaderView.WebViewChannel? = (direction == .next) ? nextChannel : prevChannel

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
            pendingFallbackTransition = ReflowableWebReaderView.PendingFallbackTransition(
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

    func completePendingFallbackTransitionIfNeeded(for channel: ReflowableWebReaderView.WebViewChannel) {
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

    func finishPageSettle() {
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

    func channel(_ channel: ReflowableWebReaderView.WebViewChannel, didReceiveMessage body: [String: Any]) {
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
