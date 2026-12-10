import SwiftUI
import UIKit
import WebKit

// MARK: - Artifact Preview & Share Payloads

struct ChatArtifactPayload: Identifiable {
    let id = UUID()
    let kind: ChatArtifactKind
    let code: String
    let title: String?
}

struct ChatShareFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ChatActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Sandboxed Artifact WKWebView

struct ChatArtifactWebView: UIViewRepresentable {
    let kind: ChatArtifactKind
    let source: String
    let isDark: Bool
    let interactive: Bool
    var reloadNonce: Int = 0
    var onHeightChange: ((CGFloat) -> Void)?
    var onLoadFinished: (() -> Void)?
    var onLoadError: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            interactive: interactive,
            onHeightChange: onHeightChange,
            onLoadFinished: onLoadFinished,
            onLoadError: onLoadError
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        if !interactive {
            let weakHandler = WeakScriptMessageHandler(delegate: context.coordinator)
            controller.add(weakHandler, name: "artifactBridge")
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.isUserInteractionEnabled = interactive
        webView.scrollView.isScrollEnabled = interactive
        webView.scrollView.bounces = interactive
        webView.scrollView.pinchGestureRecognizer?.isEnabled = (interactive && kind == .svg)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.interactive = interactive
        context.coordinator.onHeightChange = onHeightChange
        context.coordinator.onLoadFinished = onLoadFinished
        context.coordinator.onLoadError = onLoadError

        let signature = "\(kind.rawValue)|\(isDark ? "D" : "L")|\(interactive ? "I" : "C")|\(reloadNonce)|\(source)"
        guard context.coordinator.lastLoadedSignature != signature else { return }
        context.coordinator.lastLoadedSignature = signature

        let html = ChatArtifactExportService.buildPreviewHTML(
            kind: kind,
            source: source,
            isDark: isDark,
            interactive: interactive
        )
        webView.loadHTMLString(html, baseURL: nil)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "artifactBridge")
    }

    final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
        private weak var delegate: WKScriptMessageHandler?

        init(delegate: WKScriptMessageHandler) {
            self.delegate = delegate
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            delegate?.userContentController(userContentController, didReceive: message)
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        var interactive: Bool
        var onHeightChange: ((CGFloat) -> Void)?
        var onLoadFinished: (() -> Void)?
        var onLoadError: ((String) -> Void)?
        var lastLoadedSignature: String?

        init(
            interactive: Bool,
            onHeightChange: ((CGFloat) -> Void)?,
            onLoadFinished: (() -> Void)?,
            onLoadError: ((String) -> Void)?
        ) {
            self.interactive = interactive
            self.onHeightChange = onHeightChange
            self.onLoadFinished = onLoadFinished
            self.onLoadError = onLoadError
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else { return }
            DispatchQueue.main.async {
                if type == "height", let h = dict["height"] as? Double {
                    self.onHeightChange?(CGFloat(h))
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            let scheme = (url.scheme ?? "").lowercased()
            let urlString = url.absoluteString.lowercased()

            // Allow initial loadHTMLString navigation
            if navigationAction.navigationType == .other &&
                (urlString == "about:blank" || urlString.hasPrefix("about:srcdoc")) {
                decisionHandler(.allow)
                return
            }

            // Open http(s) links externally only on explicit user tap in interactive mode
            if interactive,
               navigationAction.navigationType == .linkActivated,
               (scheme == "http" || scheme == "https") {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }

            // Block file://, redirects, and arbitrary internal navigations
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.onLoadFinished?()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.onLoadError?(error.localizedDescription)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.onLoadError?(error.localizedDescription)
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if interactive,
               navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                UIApplication.shared.open(url)
            }
            return nil
        }
    }
}

// MARK: - Inline Artifact Card

struct ChatArtifactCard: View {
    let kind: ChatArtifactKind
    let code: String
    let isReadyToRender: Bool
    let colorScheme: ColorScheme
    let onCopy: () -> Void
    let onExpandFullscreen: (String?) -> Void
    let onShareFile: (URL) -> Void
    var onFeedback: ((String) -> Void)?

    @State private var showSource = false
    @State private var renderedHeight: CGFloat = 220
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var isExportingPDF = false
    @State private var copied = false

    private var extractedTitle: String? {
        guard kind == .html else { return nil }
        return ChatArtifactExportService.extractTitle(fromHTML: code)
    }

    private var headerTitle: String {
        if let extractedTitle, !extractedTitle.isEmpty {
            return extractedTitle
        }
        return kind.displayName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Card header
            HStack(spacing: 7) {
                Image(systemName: kind.systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WeReadColors.accent)

                Text(headerTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(kind.badgeLabel)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(WeReadColors.accent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(WeReadColors.accent.opacity(0.12), in: Capsule())

                Spacer(minLength: 6)

                if isReadyToRender {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showSource.toggle()
                        }
                    } label: {
                        Text(showSource ? "预览" : "源码")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        onExpandFullscreen(extractedTitle)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("全屏预览产物")

                    Menu {
                        Button {
                            exportRawArtifact()
                        } label: {
                            Label("导出 .\(kind.fileExtension) 文件", systemImage: kind.systemImage)
                        }

                        Button {
                            exportPDFArtifact()
                        } label: {
                            Label("导出 PDF (.pdf)", systemImage: "doc.richtext")
                        }
                    } label: {
                        if isExportingPDF {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(isExportingPDF)
                    .accessibilityLabel("导出产物")
                }

                Button {
                    onCopy()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(copied ? WeReadColors.freshGreen : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制源码")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(WeReadColors.surfaceSoft)

            Divider()

            if !isReadyToRender {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在生成 \(kind.badgeLabel) 产物…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Text(code)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                }
                .padding(10)
            } else if showSource || loadError != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let loadError, !showSource {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.warmAmber)
                            Text("预览加载失败，已展示源码：\(loadError)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 8)
                    }
                    ChatScrollableCodeView(
                        code: code,
                        language: kind.fileExtension,
                        colorScheme: colorScheme
                    )
                    .background(WeReadColors.surfaceDarkSoft)
                }
            } else {
                ZStack(alignment: .bottomTrailing) {
                    ChatArtifactWebView(
                        kind: kind,
                        source: code,
                        isDark: colorScheme == .dark,
                        interactive: false,
                        onHeightChange: { height in
                            renderedHeight = min(max(height, 180), 420)
                            isLoading = false
                            loadError = nil
                        },
                        onLoadFinished: {
                            isLoading = false
                            loadError = nil
                        },
                        onLoadError: { err in
                            isLoading = false
                            loadError = err
                        }
                    )
                    .frame(height: renderedHeight)

                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    Button {
                        onExpandFullscreen(extractedTitle)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("全屏交互")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(WeReadColors.ink)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(WeReadColors.hairline, lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onExpandFullscreen(extractedTitle)
                }
            }
        }
        .background(WeReadColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(WeReadColors.hairline, lineWidth: 0.75)
        )
        .onChange(of: code) { _, _ in
            loadError = nil
            isLoading = true
        }
    }

    private func exportRawArtifact() {
        do {
            let text = ChatArtifactExportService.buildExportableArtifactText(kind: kind, source: code)
            let fileName = ChatArtifactExportService.suggestedFileName(
                titleHint: extractedTitle,
                fallbackPrefix: "artifact",
                fileExtension: kind.fileExtension
            )
            let url = try ChatArtifactExportService.writeTextFile(text, fileName: fileName)
            onShareFile(url)
        } catch {
            onFeedback?(error.localizedDescription)
        }
    }

    private func exportPDFArtifact() {
        guard !isExportingPDF else { return }
        isExportingPDF = true
        Task { @MainActor in
            defer { isExportingPDF = false }
            do {
                let html = ChatArtifactExportService.buildPreviewHTML(
                    kind: kind,
                    source: code,
                    isDark: false,
                    interactive: true
                )
                let pdfData = try await ChatArtifactExportService.renderPDF(fromHTML: html)
                let fileName = ChatArtifactExportService.suggestedFileName(
                    titleHint: extractedTitle,
                    fallbackPrefix: "artifact",
                    fileExtension: "pdf"
                )
                let url = try ChatArtifactExportService.writeExportFile(data: pdfData, fileName: fileName)
                onShareFile(url)
            } catch {
                onFeedback?(error.localizedDescription)
            }
        }
    }
}

// MARK: - Fullscreen Interactive Artifact Sheet

struct ChatArtifactFullscreenSheet: View {
    let payload: ChatArtifactPayload
    let onCopy: () -> Void
    var onFeedback: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showSource = false
    @State private var reloadNonce = 0
    @State private var isExportingPDF = false
    @State private var shareFileItem: ChatShareFileItem?

    private var titleText: String {
        if let title = payload.title, !title.isEmpty {
            return title
        }
        return payload.kind.displayName
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if showSource {
                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        Text(CodeSyntaxHighlighter.highlight(
                            payload.code,
                            language: payload.kind.fileExtension,
                            isDark: colorScheme == .dark
                        ))
                        .font(.system(size: 13, design: .monospaced))
                        .lineSpacing(3.5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    }
                    .scrollIndicators(.visible)
                    .scrollIndicatorsFlash(onAppear: true)
                    .environment(\.colorScheme, .dark)
                    .background(WeReadColors.surfaceDarkSoft)
                } else {
                    ChatArtifactWebView(
                        kind: payload.kind,
                        source: payload.code,
                        isDark: colorScheme == .dark,
                        interactive: true,
                        reloadNonce: reloadNonce
                    )
                    .ignoresSafeArea(edges: .bottom)
                }

                if isExportingPDF {
                    Color.black.opacity(0.22)
                        .ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在生成 PDF…")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button(showSource ? "预览" : "源码") {
                        showSource.toggle()
                    }

                    if !showSource {
                        Button {
                            reloadNonce += 1
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("刷新预览")
                    }

                    Menu {
                        Button {
                            exportRawFile()
                        } label: {
                            Label("导出 .\(payload.kind.fileExtension) 文件", systemImage: payload.kind.systemImage)
                        }

                        Button {
                            exportPDFFile()
                        } label: {
                            Label("导出 PDF (.pdf)", systemImage: "doc.richtext")
                        }

                        Divider()

                        Button {
                            onCopy()
                        } label: {
                            Label("复制源码", systemImage: "doc.on.doc")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(isExportingPDF)
                    .accessibilityLabel("导出产物")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $shareFileItem) { item in
                ChatActivityShareSheet(items: [item.url])
            }
        }
    }

    private func exportRawFile() {
        do {
            let text = ChatArtifactExportService.buildExportableArtifactText(
                kind: payload.kind,
                source: payload.code
            )
            let fileName = ChatArtifactExportService.suggestedFileName(
                titleHint: payload.title,
                fallbackPrefix: "artifact",
                fileExtension: payload.kind.fileExtension
            )
            let url = try ChatArtifactExportService.writeTextFile(text, fileName: fileName)
            shareFileItem = ChatShareFileItem(url: url)
        } catch {
            onFeedback?(error.localizedDescription)
        }
    }

    private func exportPDFFile() {
        guard !isExportingPDF else { return }
        isExportingPDF = true
        Task { @MainActor in
            defer { isExportingPDF = false }
            do {
                let html = ChatArtifactExportService.buildPreviewHTML(
                    kind: payload.kind,
                    source: payload.code,
                    isDark: false,
                    interactive: true
                )
                let pdfData = try await ChatArtifactExportService.renderPDF(fromHTML: html)
                let fileName = ChatArtifactExportService.suggestedFileName(
                    titleHint: payload.title,
                    fallbackPrefix: "artifact",
                    fileExtension: "pdf"
                )
                let url = try ChatArtifactExportService.writeExportFile(data: pdfData, fileName: fileName)
                shareFileItem = ChatShareFileItem(url: url)
            } catch {
                onFeedback?(error.localizedDescription)
            }
        }
    }
}
