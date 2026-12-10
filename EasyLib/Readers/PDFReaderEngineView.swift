import PDFKit
import SwiftUI

enum PDFScrollHelper {
    static func resolvedScaleBounds(fitScale: CGFloat) -> (min: CGFloat, max: CGFloat) {
        let safeFit = fitScale.isFinite && fitScale > 0 ? fitScale : 1.0
        let minScale = max(safeFit, 0.25)
        let maxScale = max(safeFit * 4.5, 4.0)
        return (minScale, max(maxScale, minScale * 1.5))
    }

    static func pagesRequiringAnnotationSync(
        previous: Set<Int>,
        next payloads: [PDFHighlightPayload]
    ) -> Set<Int> {
        previous.union(Set(payloads.map(\.pageIndex)))
    }
}

struct PDFHighlightPayload: Equatable {
    let id: UUID
    let pageIndex: Int
    let color: HighlightColor
    let style: HighlightStyle
    let rectsJSON: String
}

struct PDFNavigationCommand: Equatable {
    let token: UUID
    let action: Action

    enum Action: Equatable {
        case goToPage(Int)
        case nextPage
        case previousPage
        case clearSelection
    }
}

struct PDFReaderEngineView: UIViewRepresentable {
    let document: PDFDocument
    let initialPageIndex: Int
    let highlights: [PDFHighlightPayload]
    let theme: ReaderTheme
    let pageTurnMode: PageTurnMode
    var wideScreenTwoColumn: Bool = true
    let command: PDFNavigationCommand?

    let onPageChanged: (_ pageIndex: Int, _ totalPages: Int, _ excerpt: String) -> Void
    let onToggleChrome: () -> Void
    let onSelectionChanged: (_ selection: PendingTextSelection?) -> Void
    let onHighlightTapped: (_ highlightId: UUID) -> Void
    let onPullBookmarkOffsetChanged: (_ offset: CGFloat) -> Void
    let onPullBookmarkReleased: (_ shouldToggle: Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> EasyLibPDFView {
        let pdfView = EasyLibPDFView()
        pdfView.autoScales = true
        pdfView.displayBox = .cropBox
        pdfView.displaysPageBreaks = true
        pdfView.pageBreakMargins = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        pdfView.document = document

        context.coordinator.pdfView = pdfView
        pdfView.onBoundsSizeChanged = { [weak coordinator = context.coordinator] size in
            coordinator?.handleBoundsChanged(size: size)
        }
        let clampedInitial = min(max(initialPageIndex, 0), max(document.pageCount - 1, 0))
        context.coordinator.pendingInitialPageIndex = clampedInitial
        context.coordinator.applyDisplayMode(pageTurnMode, twoUpEnabled: wideScreenTwoColumn)
        context.coordinator.applyTheme(theme)

        if let targetPage = document.page(at: clampedInitial) {
            pdfView.go(to: targetPage)
        }

        context.coordinator.syncAnnotations(highlights)
        context.coordinator.setupObservers()

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        for doubleTap in context.coordinator.findDoubleTapRecognizers(in: pdfView) {
            tap.require(toFail: doubleTap)
        }
        pdfView.addGestureRecognizer(tap)

        let pullPan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePullDownPan(_:)))
        pullPan.cancelsTouchesInView = false
        pullPan.delegate = context.coordinator
        pdfView.addGestureRecognizer(pullPan)
        context.coordinator.pullPanGesture = pullPan

        return pdfView
    }

    func updateUIView(_ pdfView: EasyLibPDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if coordinator.lastPageTurnMode != pageTurnMode || coordinator.lastWideScreenTwoColumn != wideScreenTwoColumn {
            coordinator.applyDisplayMode(pageTurnMode, twoUpEnabled: wideScreenTwoColumn)
        }

        if coordinator.lastTheme != theme {
            coordinator.applyTheme(theme)
        }

        if coordinator.lastHighlights != highlights {
            coordinator.syncAnnotations(highlights)
        }

        if let command, coordinator.lastCommandToken != command.token {
            coordinator.lastCommandToken = command.token
            coordinator.execute(command: command)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PDFReaderEngineView
        weak var pdfView: EasyLibPDFView?
        weak var pullPanGesture: UIPanGestureRecognizer?
        var lastPageTurnMode: PageTurnMode?
        var lastWideScreenTwoColumn: Bool?
        var lastResolvedTwoUp: Bool?
        var lastTheme: ReaderTheme?
        var lastHighlights: [PDFHighlightPayload] = []
        var annotatedPageIndices: Set<Int> = []
        var lastCommandToken: UUID?
        var pendingInitialPageIndex: Int?
        var lastReportedPageIndex: Int?

        private var pageObserver: NSObjectProtocol?
        private var selectionObserver: NSObjectProtocol?
        private var excerptWorkItem: DispatchWorkItem?
        private var didFirePullHaptic = false
        private let pullTriggerThreshold: CGFloat = 64

        init(parent: PDFReaderEngineView) {
            self.parent = parent
        }

        deinit {
            excerptWorkItem?.cancel()
            if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
            if let selectionObserver { NotificationCenter.default.removeObserver(selectionObserver) }
        }

        func setupObservers() {
            guard let pdfView else { return }

            pageObserver = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                self?.reportCurrentPage()
            }

            selectionObserver = NotificationCenter.default.addObserver(
                forName: .PDFViewSelectionChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                self?.reportSelection()
            }

            reportCurrentPage(force: true)
        }

        func handleBoundsChanged(size: CGSize) {
            guard let pdfView, size.width > 100, size.height > 100 else { return }
            let resolvedTwoUp = shouldUseTwoUp(for: size, enabled: parent.wideScreenTwoColumn)
            if resolvedTwoUp != lastResolvedTwoUp {
                applyDisplayMode(parent.pageTurnMode, twoUpEnabled: parent.wideScreenTwoColumn, sizeOverride: size)
            } else {
                let currentPage = pdfView.currentPage
                updateScaleBounds(on: pdfView)
                pdfView.autoScales = true
                if let currentPage, pendingInitialPageIndex == nil {
                    pdfView.go(to: currentPage)
                }
            }

            if let targetIdx = pendingInitialPageIndex, let doc = pdfView.document {
                pendingInitialPageIndex = nil
                let clamped = min(max(targetIdx, 0), max(doc.pageCount - 1, 0))
                if let page = doc.page(at: clamped) {
                    pdfView.go(to: page)
                    reportCurrentPage(force: true)
                }
            }
        }

        private func updateScaleBounds(on pdfView: PDFView) {
            let bounds = PDFScrollHelper.resolvedScaleBounds(fitScale: pdfView.scaleFactorForSizeToFit)
            pdfView.minScaleFactor = bounds.min
            pdfView.maxScaleFactor = bounds.max
        }

        private func shouldUseTwoUp(for size: CGSize, enabled: Bool) -> Bool {
            enabled && size.width >= 900 && size.height >= 500 && size.width > size.height
        }

        func applyDisplayMode(_ mode: PageTurnMode, twoUpEnabled: Bool, sizeOverride: CGSize? = nil) {
            guard let pdfView else { return }
            let currentPage = pdfView.currentPage
            let boundsSize = sizeOverride ?? pdfView.bounds.size
            let useTwoUp = shouldUseTwoUp(for: boundsSize, enabled: twoUpEnabled)

            lastPageTurnMode = mode
            lastWideScreenTwoColumn = twoUpEnabled
            lastResolvedTwoUp = useTwoUp

            switch mode {
            case .paginated:
                if useTwoUp {
                    pdfView.usePageViewController(false)
                    pdfView.displayMode = .twoUp
                    pdfView.displaysAsBook = true
                    pdfView.displayDirection = .horizontal
                } else {
                    pdfView.displayMode = .singlePage
                    pdfView.displaysAsBook = false
                    pdfView.displayDirection = .horizontal
                    pdfView.usePageViewController(true)
                }
            case .scroll:
                pdfView.usePageViewController(false)
                pdfView.displayMode = useTwoUp ? .twoUpContinuous : .singlePageContinuous
                pdfView.displaysAsBook = useTwoUp
                pdfView.displayDirection = .vertical
            }
            updateScaleBounds(on: pdfView)
            pdfView.autoScales = true
            if let currentPage {
                pdfView.go(to: currentPage)
            }
        }

        func applyTheme(_ theme: ReaderTheme) {
            guard let pdfView else { return }
            lastTheme = theme
            pdfView.backgroundColor = UIColor(theme.backgroundColor)
            pdfView.applyThemeTint(theme)
        }

        func execute(command: PDFNavigationCommand) {
            guard let pdfView, let doc = pdfView.document else { return }
            switch command.action {
            case .goToPage(let index):
                let clamped = min(max(index, 0), max(doc.pageCount - 1, 0))
                pendingInitialPageIndex = nil
                if let page = doc.page(at: clamped) {
                    pdfView.go(to: page)
                    reportCurrentPage(force: true)
                }
            case .nextPage:
                if pdfView.canGoToNextPage {
                    pdfView.goToNextPage(nil)
                    reportCurrentPage(force: true)
                }
            case .previousPage:
                if pdfView.canGoToPreviousPage {
                    pdfView.goToPreviousPage(nil)
                    reportCurrentPage(force: true)
                }
            case .clearSelection:
                pdfView.clearSelection()
                parent.onSelectionChanged(nil)
            }
        }

        func syncAnnotations(_ payloads: [PDFHighlightPayload]) {
            guard let doc = pdfView?.document else { return }
            lastHighlights = payloads

            let pagesToSync = PDFScrollHelper.pagesRequiringAnnotationSync(
                previous: annotatedPageIndices,
                next: payloads
            )
            let newAnnotatedPages = Set(payloads.map(\.pageIndex))

            // Incremental cleanup: only inspect pages that previously had or now have highlights.
            for pageIndex in pagesToSync {
                guard pageIndex >= 0, pageIndex < doc.pageCount, let page = doc.page(at: pageIndex) else { continue }
                let managed = page.annotations.filter { ($0.userName ?? "").hasPrefix("easylib:") }
                for ann in managed {
                    page.removeAnnotation(ann)
                }
            }

            // Re-apply current saved highlights
            for item in payloads {
                guard let page = doc.page(at: item.pageIndex),
                      let rects = Self.decodeRects(item.rectsJSON) else { continue }

                for rect in rects {
                    let subtype: PDFAnnotationSubtype = (item.style == .underline) ? .underline : .highlight
                    let annotation = PDFAnnotation(bounds: rect, forType: subtype, withProperties: nil)
                    annotation.color = (item.style == .underline) ? item.color.solidUIColor : item.color.uiColor
                    annotation.userName = "easylib:\(item.id.uuidString)"
                    page.addAnnotation(annotation)
                }
            }

            annotatedPageIndices = newAnnotatedPages
        }

        func reportCurrentPage(force: Bool = false) {
            guard let pdfView,
                  let doc = pdfView.document,
                  let page = pdfView.currentPage else { return }
            let index = doc.index(for: page)
            guard index != NSNotFound else { return }
            if !force && lastReportedPageIndex == index {
                return
            }
            lastReportedPageIndex = index
            let totalPages = max(doc.pageCount, 1)
            parent.onPageChanged(index, totalPages, "")

            excerptWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self, weak page] in
                guard let self, let pdfView = self.pdfView, let doc = pdfView.document, let page else { return }
                guard let livePage = pdfView.currentPage, doc.index(for: livePage) == index else { return }
                let excerpt = (page.string ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                let shortExcerpt = String(excerpt.prefix(60))
                if !shortExcerpt.isEmpty {
                    self.parent.onPageChanged(index, totalPages, shortExcerpt)
                }
            }
            excerptWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
        }

        private func reportSelection() {
            guard let pdfView,
                  let selection = pdfView.currentSelection,
                  let doc = pdfView.document,
                  let rawText = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawText.isEmpty,
                  let firstPage = selection.pages.first else {
                parent.onSelectionChanged(nil)
                return
            }

            let pageIndex = doc.index(for: firstPage)
            guard pageIndex != NSNotFound else { return }

            let lineSelections = selection.selectionsByLine()
            let rects: [CGRect] = lineSelections.compactMap { line in
                guard line.pages.contains(firstPage) else { return nil }
                let b = line.bounds(for: firstPage)
                return b.isEmpty ? nil : b
            }
            let finalRects = rects.isEmpty ? [selection.bounds(for: firstPage)] : rects
            let json = Self.encodeRects(finalRects)

            parent.onSelectionChanged(
                PendingTextSelection(
                    text: rawText,
                    chapterIndex: pageIndex,
                    chapterTitle: "第 \(pageIndex + 1) 页",
                    startOffset: 0,
                    endOffset: rawText.count,
                    pdfRectsJSON: json
                )
            )
        }

        func findInternalScrollView(in view: UIView) -> UIScrollView? {
            if let sv = view as? UIScrollView {
                return sv
            }
            for subview in view.subviews {
                if let found = findInternalScrollView(in: subview) {
                    return found
                }
            }
            return nil
        }

        func findDoubleTapRecognizers(in view: UIView) -> [UITapGestureRecognizer] {
            var found: [UITapGestureRecognizer] = []
            for gesture in view.gestureRecognizers ?? [] {
                if let tap = gesture as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 {
                    found.append(tap)
                }
            }
            for subview in view.subviews {
                found.append(contentsOf: findDoubleTapRecognizers(in: subview))
            }
            return found
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let pdfView else { return }

            if let internalScroll = findInternalScrollView(in: pdfView),
               internalScroll.isDragging || internalScroll.isDecelerating {
                return
            }

            if let sel = pdfView.currentSelection?.string,
               !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return
            }

            let location = gesture.location(in: pdfView)
            if let page = pdfView.page(for: location, nearest: false) {
                let pagePoint = pdfView.convert(location, to: page)
                for annotation in page.annotations {
                    if let userName = annotation.userName,
                       userName.hasPrefix("easylib:"),
                       annotation.bounds.insetBy(dx: -4, dy: -4).contains(pagePoint) {
                        let idStr = String(userName.dropFirst("easylib:".count))
                        if let uuid = UUID(uuidString: idStr) {
                            parent.onHighlightTapped(uuid)
                            return
                        }
                    }
                }
            }

            let width = max(pdfView.bounds.width, 1)
            let ratio = location.x / width
            if parent.pageTurnMode == .paginated {
                if ratio < 0.25 {
                    if pdfView.canGoToPreviousPage { pdfView.goToPreviousPage(nil) }
                } else if ratio > 0.75 {
                    if pdfView.canGoToNextPage { pdfView.goToNextPage(nil) }
                } else {
                    parent.onToggleChrome()
                }
            } else {
                parent.onToggleChrome()
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === pullPanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                guard parent.pageTurnMode == .paginated,
                      (pdfView?.currentSelection?.string ?? "").isEmpty else {
                    return false
                }
                let v = pan.velocity(in: pdfView)
                return v.y > 40 && abs(v.y) > abs(v.x) * 1.4
            }
            return true
        }

        @objc func handlePullDownPan(_ pan: UIPanGestureRecognizer) {
            guard parent.pageTurnMode == .paginated else { return }
            let rawY = max(pan.translation(in: pdfView).y, 0)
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

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            gestureRecognizer !== pullPanGesture
        }

        static func encodeRects(_ rects: [CGRect]) -> String {
            let arrays = rects.map { [Double($0.origin.x), Double($0.origin.y), Double($0.size.width), Double($0.size.height)] }
            guard let data = try? JSONSerialization.data(withJSONObject: arrays),
                  let str = String(data: data, encoding: .utf8) else { return "[]" }
            return str
        }

        static func decodeRects(_ json: String) -> [CGRect]? {
            guard let data = json.data(using: .utf8),
                  let arrays = try? JSONSerialization.jsonObject(with: data) as? [[Double]] else {
                return nil
            }
            return arrays.compactMap { arr in
                guard arr.count == 4 else { return nil }
                return CGRect(x: arr[0], y: arr[1], width: arr[2], height: arr[3])
            }
        }
    }
}

final class EasyLibPDFView: PDFView {
    private let tintOverlay = UIView()
    private var lastReportedBoundsSize: CGSize = .zero
    var onBoundsSizeChanged: ((CGSize) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        tintOverlay.isUserInteractionEnabled = false
        tintOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tintOverlay.frame = bounds
        addSubview(tintOverlay)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        tintOverlay.frame = bounds
        bringSubviewToFront(tintOverlay)
        let currentSize = bounds.size
        if currentSize.width > 100, currentSize.height > 100,
           abs(currentSize.width - lastReportedBoundsSize.width) > 1 ||
           abs(currentSize.height - lastReportedBoundsSize.height) > 1 {
            lastReportedBoundsSize = currentSize
            onBoundsSizeChanged?(currentSize)
        }
    }

    func applyThemeTint(_ theme: ReaderTheme) {
        switch theme {
        case .paper:
            tintOverlay.backgroundColor = .clear
        case .ivory:
            tintOverlay.backgroundColor = UIColor(red: 0.96, green: 0.94, blue: 0.88, alpha: 0.14)
        case .sepia:
            tintOverlay.backgroundColor = UIColor(red: 0.94, green: 0.87, blue: 0.72, alpha: 0.22)
        case .green:
            tintOverlay.backgroundColor = UIColor(red: 0.76, green: 0.89, blue: 0.78, alpha: 0.22)
        case .sky:
            tintOverlay.backgroundColor = UIColor(red: 0.78, green: 0.87, blue: 0.95, alpha: 0.20)
        case .slate:
            tintOverlay.backgroundColor = UIColor(white: 0.0, alpha: 0.20)
        case .dark:
            tintOverlay.backgroundColor = UIColor(white: 0.0, alpha: 0.30)
        }
        tintOverlay.layer.compositingFilter = nil
    }
}
