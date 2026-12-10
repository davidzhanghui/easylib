import SwiftUI
import UIKit
import WebKit

// MARK: - 离线 LaTeX 渲染（内置 KaTeX，MIT 许可）

/// 公式渲染服务：把 LaTeX 交给内置 KaTeX（离线，资源已打包进 App）渲染成图片并做 LRU 缓存。
/// 与 Mermaid 一样不依赖任何第三方 SPM / CocoaPods 库。
@MainActor
final class ChatMathRenderService {
    static let shared = ChatMathRenderService()

    private final class Slot {
        let webView: WKWebView
        var isReady = false
        var readyWaiters: [CheckedContinuation<Bool, Never>] = []
        var isBusy = false
        var busyWaiters: [CheckedContinuation<Void, Never>] = []
        var navigationDelegate: NavigationDelegate?

        init(webView: WKWebView) { self.webView = webView }
    }

    final class NavigationDelegate: NSObject, WKNavigationDelegate {
        var onFinish: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish?()
        }
    }

    private var slots: [Slot] = []
    private var nextSlotIndex = 0
    private var hostWindow: UIWindow?
    private var hostContainer: UIView?
    private var cache: [String: UIImage] = [:]
    private var cacheOrder: [String] = []
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private static let maxCacheCount = 160
    private static let slotCount = 2

    // MARK: - Public API

    /// 渲染 LaTeX。失败（语法错误等）返回 nil，调用方应回退为原始文本。
    func render(latex: String, displayMode: Bool, fontSize: CGFloat, isDark: Bool) async -> UIImage? {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4000 else { return nil }

        let key = "\(displayMode ? "B" : "I")|\(isDark ? "D" : "L")|\(Int(fontSize.rounded()))|\(trimmed)"
        if let cached = cache[key] { return cached }
        if let running = inFlight[key] { return await running.value }

        let task = Task { [weak self] () -> UIImage? in
            guard let self else { return nil }
            let image = await self.performRender(latex: trimmed, displayMode: displayMode, fontSize: fontSize, isDark: isDark)
            if let image { self.store(image, for: key) }
            self.inFlight[key] = nil
            return image
        }
        inFlight[key] = task
        return await task.value
    }

    /// 同步读取已缓存的图片（用于行内公式首帧直接命中缓存）。
    func cachedImage(latex: String, displayMode: Bool, fontSize: CGFloat, isDark: Bool) -> UIImage? {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = "\(displayMode ? "B" : "I")|\(isDark ? "D" : "L")|\(Int(fontSize.rounded()))|\(trimmed)"
        return cache[key]
    }

    // MARK: - Rendering

    private func performRender(latex: String, displayMode: Bool, fontSize: CGFloat, isDark: Bool) async -> UIImage? {
        let slot = acquireSlot()
        await acquire(slot)
        let image = await renderInSlot(slot, latex: latex, displayMode: displayMode, fontSize: fontSize, isDark: isDark)
        await cleanupSlot(slot)
        release(slot)
        return image
    }

    private func renderInSlot(_ slot: Slot, latex: String, displayMode: Bool, fontSize: CGFloat, isDark: Bool) async -> UIImage? {
        guard await ensureReady(slot) else { return nil }
        ensureAttached(slot.webView)
        slot.webView.isHidden = false

        let raw = try? await slot.webView.callAsyncJavaScript(
            "return await window.__easylibRenderMath(latex, displayMode, fontSize, isDark);",
            arguments: [
                "latex": latex,
                "displayMode": displayMode,
                "fontSize": Double(fontSize),
                "isDark": isDark
            ],
            in: nil,
            contentWorld: .page
        )
        guard let raw,
              let json = raw as? String,
              let data = json.data(using: .utf8),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              info["ok"] as? Bool == true,
              let width = info["width"] as? Double,
              let height = info["height"] as? Double,
              width > 0, height > 0, width < 3000, height < 3000 else {
            return nil
        }

        let size = CGSize(width: CGFloat(width), height: CGFloat(height))
        slot.webView.frame = CGRect(origin: .zero, size: size)
        slot.webView.setNeedsDisplay()
        slot.webView.layoutIfNeeded()
        slot.webView.superview?.layoutIfNeeded()
        slot.webView.window?.layoutIfNeeded()
        slot.webView.scrollView.contentInset = .zero
        slot.webView.scrollView.setContentOffset(.zero, animated: false)

        // 让 WebKit 完成一帧绘制后再截图
        try? await Task.sleep(nanoseconds: 150_000_000)

        if let image = await snapshot(slot.webView, size: size), !isBlankImage(image) {
            return image
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
        if let image = await snapshot(slot.webView, size: size), !isBlankImage(image) {
            return image
        }
        return nil
    }

    private func cleanupSlot(_ slot: Slot) async {
        _ = try? await slot.webView.callAsyncJavaScript(
            "if (window.__easylibClearMath) { window.__easylibClearMath(); }",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        slot.webView.isHidden = true
        slot.webView.frame = .zero
    }

    private func snapshot(_ webView: WKWebView, size: CGSize) async -> UIImage? {
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(origin: .zero, size: size)
        config.afterScreenUpdates = true
        return await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: config) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// 快照偶发为全透明/纯色时视为失败，调用方会回退源码而不是显示空白。
    private func isBlankImage(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return true }
        let width = 16
        let height = 16
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }

        var maxAlpha: UInt8 = 0
        var minRGB: UInt8 = 255
        var maxRGB: UInt8 = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = pixels[index]
            let g = pixels[index + 1]
            let b = pixels[index + 2]
            let a = pixels[index + 3]
            maxAlpha = max(maxAlpha, a)
            if a > 0 {
                minRGB = min(minRGB, min(r, min(g, b)))
                maxRGB = max(maxRGB, max(r, max(g, b)))
            }
        }
        if maxAlpha == 0 { return true }
        return maxRGB - minRGB < 2
    }

    private func ensureReady(_ slot: Slot) async -> Bool {
        if slot.isReady { return true }
        return await withCheckedContinuation { continuation in
            slot.readyWaiters.append(continuation)
        }
    }

    // MARK: - Slot & WebView Management

    private func acquireSlot() -> Slot {
        if slots.isEmpty {
            for _ in 0..<Self.slotCount {
                slots.append(makeSlot())
            }
        }
        let slot = slots[nextSlotIndex % slots.count]
        nextSlotIndex += 1
        return slot
    }

    private func acquire(_ slot: Slot) async {
        if !slot.isBusy {
            slot.isBusy = true
            return
        }
        await withCheckedContinuation { continuation in
            slot.busyWaiters.append(continuation)
        }
    }

    private func release(_ slot: Slot) {
        if let waiter = slot.busyWaiters.first {
            slot.busyWaiters.removeFirst()
            waiter.resume()
        } else {
            slot.isBusy = false
        }
    }

    private func makeSlot() -> Slot {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 120), configuration: WKWebViewConfiguration())
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.isUserInteractionEnabled = false
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.contentInset = .zero
        webView.scrollView.scrollIndicatorInsets = .zero

        let slot = Slot(webView: webView)
        let delegate = NavigationDelegate()
        delegate.onFinish = { [weak self, weak slot] in
            guard let self, let slot else { return }
            Task { @MainActor in
                // 字体全部就绪后再对外标记可用，避免首次截图出现缺字
                _ = try? await slot.webView.callAsyncJavaScript(
                    "return await document.fonts.ready.then(() => true);",
                    arguments: [:],
                    in: nil,
                    contentWorld: .page
                )
                slot.isReady = true
                if !slot.isBusy {
                    slot.webView.isHidden = true
                    slot.webView.frame = .zero
                }
                let waiters = slot.readyWaiters
                slot.readyWaiters.removeAll()
                waiters.forEach { $0.resume(returning: true) }
            }
        }
        slot.navigationDelegate = delegate
        webView.navigationDelegate = delegate

        ensureAttached(webView)
        webView.loadHTMLString(KaTeXRuntime.buildHTML(), baseURL: nil)
        return slot
    }

    private func ensureAttached(_ webView: WKWebView) {
        if hostWindow?.rootViewController?.view == nil || hostContainer?.superview == nil {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
            hostWindow = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        }
        guard let root = hostWindow?.rootViewController?.view else { return }

        let container = hostContainer ?? UIView(frame: .zero)
        container.frame = .zero
        container.clipsToBounds = true
        container.isOpaque = false
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        container.accessibilityElementsHidden = true
        if container.superview !== root {
            root.insertSubview(container, at: 0)
        }
        hostContainer = container

        webView.alpha = 1.0
        webView.isUserInteractionEnabled = false
        if webView.superview !== container {
            container.addSubview(webView)
        }
    }

    // MARK: - Cache

    private func store(_ image: UIImage, for key: String) {
        cache[key] = image
        if let idx = cacheOrder.firstIndex(of: key) { cacheOrder.remove(at: idx) }
        cacheOrder.append(key)
        while cacheOrder.count > Self.maxCacheCount {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

}

// MARK: - KaTeX 内置资源

enum KaTeXRuntime {
    static let cachedInlinedCSS: String = inlinedCSS()
    static let cachedJS: String = bundledText(named: "katex.min", ext: "js") ?? ""

    private static let html: String = {
        let css = cachedInlinedCSS
        let js = cachedJS
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>
        \(css)
        html, body {
          margin: 0;
          padding: 0;
          background: transparent;
          overflow: hidden;
          -webkit-text-size-adjust: 100%;
        }
        #math { display: inline-block; padding: 1px 1px 2px 1px; }
        #math .katex-display { margin: 2px 0; }
        </style>
        </head>
        <body>
        <div id="math"></div>
        <script>
        \(js)
        </script>
        <script>
        window.__easylibRenderMath = async function(latex, displayMode, fontSize, isDark) {
          const el = document.getElementById('math');
          document.body.style.color = isDark ? '#FAF9F5' : '#141413';
          el.style.fontSize = fontSize + 'px';
          try {
            if (typeof katex === 'undefined') {
              return JSON.stringify({ ok: false, error: 'KaTeX 未加载' });
            }
            katex.render(latex, el, {
              displayMode: !!displayMode,
              throwOnError: true,
              strict: false,
              trust: false,
              output: 'html'
            });
          } catch (err) {
            return JSON.stringify({ ok: false, error: String((err && err.message) || err) });
          }
          try { await document.fonts.ready; } catch (_) {}
          const rect = el.getBoundingClientRect();
          const width = Math.ceil(rect.width);
          const height = Math.ceil(rect.height);
          if (!(width > 0) || !(height > 0)) {
            return JSON.stringify({ ok: false, error: 'empty' });
          }
          return JSON.stringify({ ok: true, width: width, height: height });
        };
        window.__easylibClearMath = function() {
          const el = document.getElementById('math');
          if (el) { el.innerHTML = ''; }
        };
        </script>
        </body>
        </html>
        """
    }()

    static func buildHTML() -> String { html }

    /// 把 CSS 里的字体引用替换为 base64 data URI，实现完全离线的单页渲染。
    private static func inlinedCSS() -> String {
        guard let css = bundledText(named: "katex.min", ext: "css") else { return "" }
        var fontData: [String: String] = [:]
        var result = css

        func base64FontDataURI(named name: String) -> String? {
            if let cached = fontData[name] {
                return cached
            }
            guard let url = fontURL(named: name), let data = try? Data(contentsOf: url) else {
                return nil
            }
            let dataURI = "data:font/woff2;base64,\(data.base64EncodedString())"
            fontData[name] = dataURI
            return dataURI
        }

        // First collapse full multi-format @font-face src lists to a single woff2 data URI
        if let srcListRegex = try? NSRegularExpression(
            pattern: #"src:url\(fonts/([A-Za-z0-9_-]+)\.woff2\)\s*format\("woff2"\)(?:,url\(fonts/[^)]+\)\s*format\("[^"]+"\))*"#
        ) {
            let nsResult = result as NSString
            let matches = srcListRegex.matches(in: result, range: NSRange(location: 0, length: nsResult.length))
            for match in matches.reversed() {
                guard let nameRange = Range(match.range(at: 1), in: result) else { continue }
                let name = String(result[nameRange])
                guard let dataURI = base64FontDataURI(named: name),
                      let fullRange = Range(match.range, in: result) else { continue }
                result.replaceSubrange(fullRange, with: "src:url(\(dataURI)) format(\"woff2\")")
            }
        }

        // Fallback for any standalone font url() references
        if let fallbackRegex = try? NSRegularExpression(pattern: #"url\(fonts/([A-Za-z0-9_-]+)\.(?:woff2|woff|ttf)\)"#) {
            let nsResult = result as NSString
            let matches = fallbackRegex.matches(in: result, range: NSRange(location: 0, length: nsResult.length))
            for match in matches.reversed() {
                guard let nameRange = Range(match.range(at: 1), in: result) else { continue }
                let name = String(result[nameRange])
                guard let dataURI = base64FontDataURI(named: name),
                      let fullRange = Range(match.range, in: result) else { continue }
                result.replaceSubrange(fullRange, with: "url(\(dataURI))")
            }
        }

        return result
    }

    private static func fontURL(named name: String) -> URL? {
        let bundle = Bundle.main
        return bundle.url(forResource: name, withExtension: "woff2")
            ?? bundle.url(forResource: name, withExtension: "woff2", subdirectory: "KaTeX/fonts")
            ?? bundle.url(forResource: name, withExtension: "woff2", subdirectory: "fonts")
    }

    private static func bundledText(named name: String, ext: String) -> String? {
        let bundle = Bundle.main
        let url = bundle.url(forResource: name, withExtension: ext)
            ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "KaTeX")
        guard let url else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

// MARK: - 块级公式卡片

struct ChatMathBlockCard: View {
    let latex: String
    let isReadyToRender: Bool
    let colorScheme: ColorScheme
    var fontSize: CGFloat = 16
    var onCopy: (() -> Void)? = nil

    @State private var image: UIImage?
    @State private var renderFailed = false
    @State private var showSource = false
    @State private var copied = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "function")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WeReadColors.accent)
                Text("公式")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if isReadyToRender {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { showSource.toggle() }
                    } label: {
                        Text(showSource ? "公式" : "源码")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    UIPasteboard.general.string = latex
                    onCopy?()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(copied ? WeReadColors.freshGreen : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制公式源码")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(WeReadColors.surfaceSoft)

            Divider()

            if !isReadyToRender {
                Text(latex)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            } else if showSource || renderFailed {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(latex)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
            } else if let image {
                ScrollView(.horizontal, showsIndicators: true) {
                    Image(uiImage: image)
                        .interpolation(.high)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在渲染公式…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
            }
        }
        .background(WeReadColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(WeReadColors.hairline, lineWidth: 0.75)
        )
        .task(id: renderTaskID) {
            guard isReadyToRender else { return }
            guard !showSource else { return }
            if let cached = ChatMathRenderService.shared.cachedImage(
                latex: latex, displayMode: true, fontSize: fontSize, isDark: isDark
            ) {
                image = cached
                renderFailed = false
                return
            }
            let rendered = await ChatMathRenderService.shared.render(
                latex: latex, displayMode: true, fontSize: fontSize, isDark: isDark
            )
            image = rendered
            renderFailed = rendered == nil
        }
    }

    private var renderTaskID: String {
        "\(latex)|\(isDark ? "D" : "L")|\(isReadyToRender ? "R" : "W")|\(Int(fontSize.rounded()))"
    }
}
