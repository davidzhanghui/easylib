import SwiftUI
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

struct ReflowableWebReaderView: UIViewRepresentable {
    let source: ReflowableContentSource
    let chapterIndex: Int
    let chapterTitle: String
    let initialProgress: Double
    let initialAnchor: String?
    let highlights: [HighlightRenderPayload]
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

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true

        let controller = WKUserContentController()
        controller.add(WeakScriptMessageHandler(delegate: context.coordinator), name: "easylib")
        let bridgeScript = WKUserScript(
            source: Self.bridgeJavaScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        controller.addUserScript(bridgeScript)
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(theme.backgroundColor)
        webView.scrollView.backgroundColor = UIColor(theme.backgroundColor)
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.showsVerticalScrollIndicator = pageTurnMode == .scroll
        webView.scrollView.bounces = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = context.coordinator

        // Vertical pull-down gesture for paginated mode bookmark ribbon (WeRead style)
        let pullPan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePullDownPan(_:))
        )
        pullPan.delegate = context.coordinator
        pullPan.cancelsTouchesInView = false
        webView.addGestureRecognizer(pullPan)
        context.coordinator.pullPanGesture = pullPan

        context.coordinator.webView = webView
        context.coordinator.loadContent(source: source, progress: initialProgress, anchor: initialAnchor)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        webView.backgroundColor = UIColor(theme.backgroundColor)
        webView.scrollView.backgroundColor = UIColor(theme.backgroundColor)
        webView.scrollView.showsVerticalScrollIndicator = pageTurnMode == .scroll

        if coordinator.loadedSource != source {
            coordinator.loadContent(source: source, progress: initialProgress, anchor: initialAnchor)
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
            coordinator.applyStyles()
        }

        if coordinator.lastHighlights != highlights {
            coordinator.lastHighlights = highlights
            coordinator.applyHighlights()
        }

        if let command, coordinator.lastCommandToken != command.token {
            coordinator.lastCommandToken = command.token
            coordinator.execute(command: command)
        }
    }

    struct StyleSignature: Equatable {
        let theme: ReaderTheme
        let fontSize: Double
        let lineHeight: Double
        let fontFamily: ReaderFontFamily
        let pageTurnMode: PageTurnMode
        let horizontalMargin: Double
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ReflowableWebReaderView
        weak var webView: WKWebView?
        weak var pullPanGesture: UIPanGestureRecognizer?
        var loadedSource: ReflowableContentSource?
        var lastStyleSignature: StyleSignature?
        var lastHighlights: [HighlightRenderPayload] = []
        var lastCommandToken: UUID?

        private var pendingInitialProgress: Double = 0
        private var pendingInitialAnchor: String?
        private var isDocumentReady = false
        private var hasActiveSelection = false
        private var didFirePullHaptic = false
        private let pullTriggerThreshold: CGFloat = 64

        init(parent: ReflowableWebReaderView) {
            self.parent = parent
        }

        func loadContent(source: ReflowableContentSource, progress: Double, anchor: String?) {
            guard let webView else { return }
            loadedSource = source
            pendingInitialProgress = progress
            pendingInitialAnchor = anchor
            isDocumentReady = false
            lastStyleSignature = nil
            lastHighlights = []

            switch source {
            case .epubFile(let fileURL, let readAccessURL):
                webView.loadFileURL(fileURL, allowingReadAccessTo: readAccessURL)
            case .htmlString(let html, _):
                webView.loadHTMLString(html, baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isDocumentReady = true
            lastStyleSignature = StyleSignature(
                theme: parent.theme,
                fontSize: parent.fontSize,
                lineHeight: parent.lineHeight,
                fontFamily: parent.fontFamily,
                pageTurnMode: parent.pageTurnMode,
                horizontalMargin: parent.horizontalMargin
            )
            lastHighlights = parent.highlights
            applyStyles(initialProgress: pendingInitialProgress, anchor: pendingInitialAnchor)
            applyHighlights()
            pendingInitialAnchor = nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                if url.scheme == "http" || url.scheme == "https" {
                    UIApplication.shared.open(url)
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }

        func applyStyles(initialProgress: Double? = nil, anchor: String? = nil) {
            guard isDocumentReady, let webView else { return }
            let isPaginated = parent.pageTurnMode == .paginated
            webView.scrollView.isPagingEnabled = isPaginated
            webView.scrollView.alwaysBounceHorizontal = isPaginated
            webView.scrollView.alwaysBounceVertical = !isPaginated

            let payload: [String: Any] = [
                "bg": parent.theme.backgroundHex,
                "fg": parent.theme.textHex,
                "muted": parent.theme.secondaryTextHex,
                "isDark": parent.theme.isDark,
                "fontSize": parent.fontSize,
                "lineHeight": parent.lineHeight,
                "fontFamily": parent.fontFamily.cssValue,
                "margin": parent.horizontalMargin,
                "mode": isPaginated ? "paginated" : "scroll",
                "initialProgress": initialProgress as Any,
                "anchor": anchor as Any
            ]

            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            webView.evaluateJavaScript("window.EasyLib && window.EasyLib.configure(\(json));")
        }

        func applyHighlights() {
            guard isDocumentReady, let webView else { return }
            guard let data = try? JSONEncoder().encode(parent.highlights),
                  let json = String(data: data, encoding: .utf8) else { return }
            webView.evaluateJavaScript("window.EasyLib && window.EasyLib.renderHighlights(\(json));")
        }

        func execute(command: ReflowableNavigationCommand) {
            guard isDocumentReady, let webView else { return }
            switch command.action {
            case .seekToProgress(let progress):
                webView.evaluateJavaScript("window.EasyLib && window.EasyLib.seekToProgress(\(progress));")
            case .scrollToAnchor(let anchor):
                if let encoded = try? JSONEncoder().encode(anchor),
                   let str = String(data: encoded, encoding: .utf8) {
                    webView.evaluateJavaScript("window.EasyLib && window.EasyLib.scrollToAnchor(\(str));")
                }
            case .nextPage:
                webView.evaluateJavaScript("window.EasyLib && window.EasyLib.turnPage(1);")
            case .previousPage:
                webView.evaluateJavaScript("window.EasyLib && window.EasyLib.turnPage(-1);")
            case .clearSelection:
                webView.evaluateJavaScript("window.EasyLib && window.EasyLib.clearSelection();")
            }
        }

        // MARK: - Pull-Down Bookmark Gesture (Paginated Mode)

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pullPanGesture,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  parent.pageTurnMode == .paginated,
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
            guard parent.pageTurnMode == .paginated else { return }
            let rawY = max(pan.translation(in: webView).y, 0)
            let damped = min(rawY * 0.52, 112)

            switch pan.state {
            case .began:
                didFirePullHaptic = false
            case .changed:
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
            case .cancelled, .failed:
                parent.onPullBookmarkOffsetChanged(0)
                didFirePullHaptic = false
            default:
                break
            }
        }

        // MARK: - ScrollView Delegate (Cross-Chapter Swipe + Scroll-Mode Pull Bookmark)

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard parent.pageTurnMode == .scroll else { return }
            if scrollView.isDragging && scrollView.contentOffset.y < 0 {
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
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            webView?.evaluateJavaScript("window.EasyLib && window.EasyLib.reportProgress();")
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            let threshold: CGFloat = 34
            if parent.pageTurnMode == .paginated {
                let maxX = max(scrollView.contentSize.width - scrollView.bounds.width, 0)
                if scrollView.contentOffset.x > maxX + threshold {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parent.onRequestNextChapter()
                    return
                } else if scrollView.contentOffset.x < -threshold {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parent.onRequestPreviousChapter()
                    return
                }
            } else {
                let pull = -scrollView.contentOffset.y
                parent.onPullBookmarkOffsetChanged(0)
                didFirePullHaptic = false
                if pull >= pullTriggerThreshold {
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
                webView?.evaluateJavaScript("window.EasyLib && window.EasyLib.reportProgress();")
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }

            switch type {
            case "progress":
                let progress = body["progress"] as? Double ?? 0
                let currentPage = body["currentPage"] as? Int ?? 1
                let totalPages = body["totalPages"] as? Int ?? 1
                let excerpt = body["excerpt"] as? String ?? ""
                parent.onProgressChange(progress, currentPage, totalPages, excerpt)

            case "toggleChrome":
                parent.onToggleChrome()

            case "nextChapter":
                parent.onRequestNextChapter()

            case "prevChapter":
                parent.onRequestPreviousChapter()

            case "selection":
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

      const styleEl = document.createElement('style');
      styleEl.id = 'easylib-injected-style';
      document.head.appendChild(styleEl);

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
        return Math.floor(Math.max(window.innerWidth || document.documentElement.clientWidth || 375, 200));
      }

      function computeViewportHeight() {
        return Math.floor(Math.max(window.innerHeight || document.documentElement.clientHeight || 667, 200));
      }

      function updateCSS(cfg) {
        ensureContentWrapper();
        currentMode = cfg.mode || 'paginated';
        currentMargin = cfg.margin || 22;
        const vw = computeViewportWidth();
        const vh = computeViewportHeight();
        const topPad = 56;
        const bottomPad = 52;

        const darkImageRule = cfg.isDark
          ? 'img, svg { opacity: 0.88; } a { color: #6CB4FF !important; }'
          : 'a { color: #1B87F5; }';

        let layoutRules = '';
        if (currentMode === 'paginated') {
          // Zero horizontal padding & zero column-gap on body guarantees every column stride is EXACTLY vw,
          // eliminating WebKit's missing right-padding drift on the last page of long chapters!
          layoutRules = `
            html {
              width: ${vw}px !important;
              height: ${vh}px !important;
              overflow-y: hidden !important;
              overflow-x: auto !important;
              margin: 0 !important;
              padding: 0 !important;
            }
            body {
              width: ${vw}px !important;
              height: ${vh}px !important;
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
          `;
        } else {
          layoutRules = `
            html {
              width: 100% !important;
              height: auto !important;
              overflow-x: hidden !important;
              overflow-y: auto !important;
              margin: 0 !important;
              padding: 0 !important;
            }
            body {
              width: 100% !important;
              height: auto !important;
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
            max-height: ${Math.floor(vh - topPad - bottomPad - 24)}px !important;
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
      }

      function getPageMetrics() {
        const vw = computeViewportWidth();
        const vh = computeViewportHeight();
        if (currentMode === 'paginated') {
          const totalWidth = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth, vw);
          const totalPages = Math.max(Math.round(totalWidth / vw), 1);
          const scrollLeft = Math.max(window.scrollX || document.documentElement.scrollLeft || 0, 0);
          const pageIdx = Math.min(Math.max(Math.round(scrollLeft / vw), 0), totalPages - 1);
          const progress = totalPages <= 1 ? 0 : pageIdx / (totalPages - 1);
          return { progress, currentPage: pageIdx + 1, totalPages };
        } else {
          const docHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight, vh);
          const maxScroll = Math.max(docHeight - vh, 1);
          const scrollTop = Math.max(window.scrollY || document.documentElement.scrollTop || 0, 0);
          const progress = Math.min(Math.max(scrollTop / maxScroll, 0), 1);
          const totalPages = Math.max(Math.ceil(docHeight / vh), 1);
          const currentPage = Math.min(Math.max(Math.floor(scrollTop / vh) + 1, 1), totalPages);
          return { progress, currentPage, totalPages };
        }
      }

      function getVisibleExcerpt() {
        try {
          const x = Math.floor(computeViewportWidth() * 0.5);
          const y = 90;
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
      }

      function seekToProgress(progress) {
        const p = Math.min(Math.max(Number(progress) || 0, 0), 1);
        const vw = computeViewportWidth();
        const vh = computeViewportHeight();
        if (currentMode === 'paginated') {
          const totalWidth = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth, vw);
          const totalPages = Math.max(Math.round(totalWidth / vw), 1);
          const targetPage = Math.min(Math.max(Math.round(p * (totalPages - 1)), 0), totalPages - 1);
          window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'auto' });
        } else {
          const docHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight, vh);
          const maxScroll = Math.max(docHeight - vh, 0);
          window.scrollTo({ left: 0, top: p * maxScroll, behavior: 'auto' });
        }
        reportProgress();
      }

      function scrollToAnchor(anchorId) {
        if (!anchorId) return;
        const el = document.getElementById(anchorId) || document.querySelector(`[name="${anchorId}"]`);
        if (!el) return;
        if (currentMode === 'paginated') {
          const vw = computeViewportWidth();
          const rect = el.getBoundingClientRect();
          const absoluteLeft = rect.left + (window.scrollX || 0);
          const targetPage = Math.max(Math.floor(absoluteLeft / vw), 0);
          window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'auto' });
        } else {
          el.scrollIntoView({ behavior: 'auto', block: 'start' });
        }
        reportProgress();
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
          const prevProgress = getPageMetrics().progress;
          updateCSS(cfg);
          setTimeout(() => {
            if (cfg.anchor) {
              scrollToAnchor(cfg.anchor);
            } else if (typeof cfg.initialProgress === 'number') {
              seekToProgress(cfg.initialProgress);
            } else {
              seekToProgress(prevProgress);
            }
          }, 40);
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
