import Foundation
import PDFKit
import UIKit
import WebKit

// MARK: - Artifact & Export Models

enum ChatArtifactKind: String, Equatable, Sendable {
    case html
    case svg

    var displayName: String {
        switch self {
        case .html: return "HTML 预览"
        case .svg: return "SVG 预览"
        }
    }

    var fileExtension: String {
        switch self {
        case .html: return "html"
        case .svg: return "svg"
        }
    }

    var badgeLabel: String {
        switch self {
        case .html: return "HTML"
        case .svg: return "SVG"
        }
    }

    var systemImage: String {
        switch self {
        case .html: return "globe"
        case .svg: return "photo.artframe"
        }
    }

    static func detect(language: String, code: String) -> ChatArtifactKind? {
        let lang = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lang {
        case "html", "htm", "xhtml":
            return .html
        case "svg":
            return .svg
        case "xml":
            let lower = code.lowercased()
            if lower.contains("<svg") && lower.contains("</svg>") {
                return .svg
            }
            return nil
        default:
            return nil
        }
    }
}

enum ChatExportFormat: String, CaseIterable, Identifiable, Sendable {
    case markdown
    case html
    case pdf

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .html: return "html"
        case .pdf: return "pdf"
        }
    }

    var menuTitle: String {
        switch self {
        case .markdown: return "导出 Markdown (.md)"
        case .html: return "导出网页 (.html)"
        case .pdf: return "导出 PDF (.pdf)"
        }
    }

    var systemImage: String {
        switch self {
        case .markdown: return "doc.text"
        case .html: return "globe"
        case .pdf: return "doc.richtext"
        }
    }
}

enum ChatArtifactExportError: LocalizedError {
    case emptyContent
    case pdfGenerationFailed(String)
    case fileWriteFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyContent:
            return "没有可导出的有效内容"
        case .pdfGenerationFailed(let detail):
            return "PDF 生成失败：\(detail)"
        case .fileWriteFailed(let detail):
            return "写入导出文件失败：\(detail)"
        }
    }
}

// MARK: - Artifact & Export Service

enum ChatArtifactExportService {
    private static let fileExtensionMap: [String: String] = [
        "html": "html",
        "htm": "html",
        "xhtml": "html",
        "svg": "svg",
        "md": "md",
        "markdown": "md",
        "js": "js",
        "javascript": "js",
        "mjs": "js",
        "cjs": "js",
        "ts": "ts",
        "typescript": "ts",
        "tsx": "tsx",
        "jsx": "jsx",
        "swift": "swift",
        "py": "py",
        "python": "py",
        "python3": "py",
        "json": "json",
        "jsonc": "json",
        "yaml": "yaml",
        "yml": "yaml",
        "xml": "xml",
        "plist": "xml",
        "css": "css",
        "scss": "scss",
        "less": "less",
        "sql": "sql",
        "sh": "sh",
        "bash": "sh",
        "zsh": "sh",
        "shell": "sh",
        "csv": "csv",
        "tsv": "tsv",
        "go": "go",
        "golang": "go",
        "rs": "rs",
        "rust": "rs",
        "java": "java",
        "kt": "kt",
        "kotlin": "kt",
        "c": "c",
        "cpp": "cpp",
        "c++": "cpp",
        "cc": "cpp",
        "cxx": "cpp",
        "h": "h",
        "hpp": "h",
        "rb": "rb",
        "ruby": "rb",
        "php": "php",
        "dart": "dart",
        "r": "r",
        "toml": "toml",
        "ini": "ini",
        "dockerfile": "dockerfile",
        "mermaid": "mmd",
        "mmd": "mmd",
        "tex": "tex",
        "latex": "tex"
    ]

    private static let timestampFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        return fmt
    }()

    private static let displayDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt
    }()

    private static let htmlTitleRegex = try? NSRegularExpression(
        pattern: #"<title\b[^>]*>([\s\S]*?)</title>"#,
        options: [.caseInsensitive]
    )

    private static let svgTagRegex = try? NSRegularExpression(
        pattern: #"<svg\b[^>]*>"#,
        options: [.caseInsensitive]
    )

    // MARK: - Language Extension & File Naming

    static func fileExtension(forLanguage language: String, code: String = "") -> String {
        let normalized = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "xml" {
            let lowerCode = code.lowercased()
            if lowerCode.contains("<svg") && lowerCode.contains("</svg>") {
                return "svg"
            }
        }
        if let mapped = fileExtensionMap[normalized] {
            return mapped
        }
        return "txt"
    }

    static func extractTitle(fromHTML html: String) -> String? {
        guard let regex = htmlTitleRegex else { return nil }
        let ns = html as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: html, range: range),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound else {
            return nil
        }
        let raw = ns.substring(with: match.range(at: 1))
        let decoded = decodeCommonHTMLEntities(raw)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty else { return nil }
        return String(decoded.prefix(40))
    }

    static func extractTitle(fromMarkdown markdown: String) -> String? {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var fallbackHeading: String?
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#") else { continue }
            let hashes = trimmed.prefix(while: { $0 == "#" })
            let afterHashes = trimmed.dropFirst(hashes.count)
            guard afterHashes.first == " " || afterHashes.first == "\t" else { continue }
            var title = String(afterHashes).trimmingCharacters(in: .whitespaces)
            title = stripInlineMarkdownMarkers(title).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            if hashes.count == 1 {
                return String(title.prefix(40))
            }
            if fallbackHeading == nil {
                fallbackHeading = String(title.prefix(40))
            }
        }
        return fallbackHeading
    }

    static func sanitizeFileName(_ raw: String, fallback: String) -> String {
        let invalidSet = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.controlCharacters)
            .union(.newlines)
        var cleanedScalars: [UnicodeScalar] = []
        for scalar in raw.unicodeScalars {
            if invalidSet.contains(scalar) {
                cleanedScalars.append("-")
            } else {
                cleanedScalars.append(scalar)
            }
        }
        var result = String(String.UnicodeScalarView(cleanedScalars))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"-{2,}"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".- ").union(.whitespacesAndNewlines))

        if result.count > 48 {
            result = String(result.prefix(48))
                .trimmingCharacters(in: CharacterSet(charactersIn: ".- ").union(.whitespacesAndNewlines))
        }
        return result.isEmpty ? fallback : result
    }

    static func suggestedFileName(
        titleHint: String?,
        fallbackPrefix: String,
        fileExtension ext: String,
        date: Date = Date()
    ) -> String {
        let base = sanitizeFileName(titleHint ?? "", fallback: sanitizeFileName(fallbackPrefix, fallback: "export"))
        let stamp = timestampFormatter.string(from: date)
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        if cleanExt.isEmpty {
            return "\(base)-\(stamp)"
        }
        return "\(base)-\(stamp).\(cleanExt)"
    }

    // MARK: - Preview & Exportable Artifact HTML / SVG

    static func buildPreviewHTML(
        kind: ChatArtifactKind,
        source: String,
        isDark: Bool,
        interactive: Bool
    ) -> String {
        switch kind {
        case .html:
            return buildHTMLPreviewDocument(source: source, isDark: isDark, interactive: interactive)
        case .svg:
            return buildSVGPreviewDocument(source: source, isDark: isDark, interactive: interactive)
        }
    }

    static func buildExportableArtifactText(kind: ChatArtifactKind, source: String) -> String {
        switch kind {
        case .html:
            if isCompleteHTMLDocument(source) {
                return source
            }
            return """
            <!DOCTYPE html>
            <html lang="zh-CN">
            <head>
            <meta charset="UTF-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <title>HTML 产物</title>
            <style>
            * { box-sizing: border-box; }
            body {
              margin: 0;
              padding: 20px;
              background: #FAF9F5;
              color: #141413;
              font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
              line-height: 1.65;
            }
            </style>
            </head>
            <body>
            \(source)
            </body>
            </html>
            """
        case .svg:
            return ensureSVGNamespace(in: source)
        }
    }

    private static func isCompleteHTMLDocument(_ source: String) -> Bool {
        let lower = source.lowercased()
        return lower.contains("<!doctype") || lower.contains("<html")
    }

    private static func buildHTMLPreviewDocument(source: String, isDark: Bool, interactive: Bool) -> String {
        var html: String
        if isCompleteHTMLDocument(source) {
            html = source
            if !html.lowercased().contains("name=\"viewport\"") && !html.lowercased().contains("name='viewport'") {
                let viewportTag = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">"
                if let headRange = html.range(of: "<head>", options: [.caseInsensitive]) {
                    html.insert(contentsOf: "\n\(viewportTag)", at: headRange.upperBound)
                } else if let htmlRange = html.range(of: "<html[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                    html.insert(contentsOf: "\n<head>\(viewportTag)</head>", at: htmlRange.upperBound)
                }
            }
        } else {
            let bgHex = isDark ? "#181715" : "#FAF9F5"
            let fgHex = isDark ? "#FAF9F5" : "#141413"
            let borderHex = isDark ? "rgba(250,249,245,0.14)" : "#E6DFD8"
            let cardBg = isDark ? "#211F1C" : "#FDFCF9"
            html = """
            <!DOCTYPE html>
            <html lang="zh-CN">
            <head>
            <meta charset="UTF-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
            * { box-sizing: border-box; }
            html, body {
              margin: 0;
              padding: 0;
              background: \(bgHex);
              color: \(fgHex);
              font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
              line-height: 1.6;
            }
            body { padding: 14px; }
            table { border-collapse: collapse; width: 100%; }
            th, td { border: 1px solid \(borderHex); padding: 6px 10px; text-align: left; }
            pre, code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
            .card { background: \(cardBg); border: 1px solid \(borderHex); border-radius: 10px; padding: 12px; }
            </style>
            </head>
            <body>
            \(source)
            </body>
            </html>
            """
        }

        if !interactive {
            let bridgeScript = heightObserverScript(notifyType: "height")
            html = injectBeforeBodyEnd(bridgeScript, into: html)
        }
        return html
    }

    private static func buildSVGPreviewDocument(source: String, isDark: Bool, interactive: Bool) -> String {
        let svg = ensureSVGNamespace(in: source)
        let bgHex = isDark ? "#181715" : "#FAF9F5"
        let fgHex = isDark ? "#FAF9F5" : "#141413"
        let viewport = interactive
            ? "width=device-width, initial-scale=1.0, minimum-scale=0.3, maximum-scale=6.0, user-scalable=yes"
            : "width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no"
        let bodyLayout = interactive
            ? "min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 16px;"
            : "overflow-x: auto; overflow-y: hidden; padding: 12px;"
        let svgCSS = interactive
            ? "max-width: 100%; height: auto; display: block;"
            : "max-width: 100%; height: auto !important; display: block;"
        let observer = interactive ? "" : heightObserverScript(notifyType: "height")

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="\(viewport)">
        <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        html, body {
          width: 100%;
          background: \(bgHex);
          color: \(fgHex);
          \(bodyLayout)
        }
        #svg-stage {
          width: 100%;
          display: flex;
          align-items: center;
          justify-content: center;
        }
        #svg-stage svg {
          \(svgCSS)
        }
        </style>
        </head>
        <body>
        <div id="svg-stage">
        \(svg)
        </div>
        \(observer)
        </body>
        </html>
        """
    }

    private static func ensureSVGNamespace(in source: String) -> String {
        guard let regex = svgTagRegex else { return source }
        let ns = source as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: source, range: range),
              let tagRange = Range(match.range, in: source) else {
            return source
        }
        let openTag = String(source[tagRange])
        if openTag.lowercased().contains("xmlns=") {
            return source
        }
        var updatedTag = openTag
        if let insertIdx = updatedTag.lastIndex(of: ">") {
            updatedTag.insert(contentsOf: " xmlns=\"http://www.w3.org/2000/svg\"", at: insertIdx)
        }
        var result = source
        result.replaceSubrange(tagRange, with: updatedTag)
        return result
    }

    private static func injectBeforeBodyEnd(_ snippet: String, into html: String) -> String {
        if let range = html.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
            var copy = html
            copy.insert(contentsOf: "\n\(snippet)\n", at: range.lowerBound)
            return copy
        }
        return html + "\n" + snippet
    }

    private static func heightObserverScript(notifyType: String) -> String {
        """
        <script>
        (function() {
          let lastSent = 0;
          let timer = null;
          function measureAndSend() {
            try {
              const docH = document.documentElement ? document.documentElement.scrollHeight : 0;
              const bodyH = document.body ? document.body.scrollHeight : 0;
              const h = Math.max(docH, bodyH, 120);
              if (Math.abs(h - lastSent) < 2) return;
              lastSent = h;
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.artifactBridge) {
                window.webkit.messageHandlers.artifactBridge.postMessage({ type: '\(notifyType)', height: h });
              }
            } catch (_) {}
          }
          function schedule() {
            if (timer) clearTimeout(timer);
            timer = setTimeout(measureAndSend, 60);
          }
          if (document.readyState === 'complete' || document.readyState === 'interactive') {
            schedule();
          }
          document.addEventListener('DOMContentLoaded', schedule);
          window.addEventListener('load', schedule);
          if (typeof ResizeObserver !== 'undefined' && document.body) {
            new ResizeObserver(schedule).observe(document.body);
          }
          setTimeout(measureAndSend, 180);
          setTimeout(measureAndSend, 600);
        })();
        </script>
        """
    }

    // MARK: - Markdown -> Standalone HTML

    static func buildMarkdownHTML(
        markdown: String,
        title: String,
        isDark: Bool = false,
        includeBundledAssets: Bool = false
    ) -> String {
        let blocks = ChatMarkdownParser.parse(markdown)
        let bodyHTML = renderMarkdownBlocksHTML(blocks)
        let safeTitle = escapeHTML(title.isEmpty ? "轻阅导出文档" : title)

        let bgHex = isDark ? "#141311" : "#FAF9F5"
        let cardHex = isDark ? "#211F1C" : "#FDFCF9"
        let softHex = isDark ? "#1E1D1A" : "#F5F0E8"
        let inkHex = isDark ? "#FAF9F5" : "#141413"
        let bodyHex = isDark ? "#D8D4CA" : "#3D3D3A"
        let mutedHex = isDark ? "#9E9A92" : "#6C6A64"
        let borderHex = isDark ? "rgba(250,249,245,0.14)" : "#E6DFD8"
        let accentHex = "#CC785C"
        let codeBgHex = "#1F1E1B"
        let codeFgHex = "#FAF9F5"

        let hasMath = bodyHTML.contains("easylib-math-src")
        let hasMermaid = blocks.contains(where: { if case .mermaid = $0 { return true }; return false })

        var katexStyleBlock = ""
        if includeBundledAssets && hasMath {
            let css = KaTeXRuntime.cachedInlinedCSS
            katexStyleBlock = """
            <style>
            \(css)
            .easylib-math-src .katex-display { margin: 0.2em 0; }
            .katex { font-size: 1.06em; color: \(inkHex); }
            </style>
            """
        }

        var assetsScriptBlock = ""
        if includeBundledAssets && (hasMath || hasMermaid) {
            var scriptParts: [String] = []
            if hasMath {
                let safeKatexJS = KaTeXRuntime.cachedJS
                    .replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive)
                if !safeKatexJS.isEmpty {
                    scriptParts.append("<script>\(safeKatexJS)</script>")
                }
            }
            if hasMermaid,
               let mmdURL = Bundle.main.url(forResource: "mermaid.min", withExtension: "js"),
               let mmdJS = try? String(contentsOf: mmdURL, encoding: .utf8) {
                let safeMmdJS = mmdJS.replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive)
                scriptParts.append("<script>\(safeMmdJS)</script>")
            }
            let themeVars = isDark
                ? "{ primaryColor: '#252320', primaryTextColor: '#FAF9F5', primaryBorderColor: '#D98A6C', lineColor: '#A09D96', secondaryColor: '#1F1E1B', tertiaryColor: '#181715', background: '#181715' }"
                : "{ primaryColor: '#EFE9DE', primaryTextColor: '#141413', primaryBorderColor: '#CC785C', lineColor: '#6C6A64', secondaryColor: '#F5F0E8', tertiaryColor: '#FAF9F5', background: '#FAF9F5' }"
            scriptParts.append("""
            <script>
            window.__easylibRenderDone = false;
            window.__easylibRenderPromise = (async function() {
              try {
                if (typeof katex !== 'undefined') {
                  const mathNodes = document.querySelectorAll('.easylib-math-src');
                  for (let i = 0; i < mathNodes.length; i++) {
                    const el = mathNodes[i];
                    const latex = el.textContent || '';
                    const displayMode = el.dataset.display === 'true';
                    try {
                      katex.render(latex, el, {
                        displayMode: displayMode,
                        throwOnError: false,
                        strict: false,
                        trust: false,
                        output: 'html'
                      });
                    } catch (_) {}
                  }
                  try { await document.fonts.ready; } catch (_) {}
                }
                if (typeof mermaid !== 'undefined') {
                  mermaid.initialize({
                    startOnLoad: false,
                    theme: 'base',
                    themeVariables: \(themeVars),
                    securityLevel: 'loose',
                    fontFamily: '-apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif'
                  });
                  const nodes = document.querySelectorAll('.mermaid-src');
                  for (let i = 0; i < nodes.length; i++) {
                    const el = nodes[i];
                    const code = el.textContent || '';
                    try {
                      const res = await mermaid.render('mmd_exp_' + i, code);
                      el.innerHTML = res.svg;
                      el.classList.add('mermaid-rendered');
                    } catch (_) {}
                  }
                }
              } finally {
                window.__easylibRenderDone = true;
              }
            })();
            </script>
            """)
            assetsScriptBlock = scriptParts.joined(separator: "\n")
        }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>\(safeTitle)</title>
        \(katexStyleBlock)
        <style>
        * { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          background: \(bgHex);
          color: \(bodyHex);
          font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
          line-height: 1.7;
          -webkit-print-color-adjust: exact;
          print-color-adjust: exact;
        }
        main.doc {
          max-width: 780px;
          margin: 0 auto;
          padding: 28px 22px 44px;
        }
        h1, h2, h3, h4, h5, h6 {
          color: \(inkHex);
          line-height: 1.35;
          margin: 1.25em 0 0.55em;
          font-weight: 650;
          page-break-after: avoid;
        }
        h1 { font-size: 1.65em; border-bottom: 1px solid \(borderHex); padding-bottom: 0.35em; }
        h2 { font-size: 1.35em; }
        h3 { font-size: 1.15em; }
        p { margin: 0.65em 0; }
        a { color: \(accentHex); text-decoration: none; border-bottom: 1px solid rgba(204,120,92,0.35); }
        blockquote {
          margin: 0.9em 0;
          padding: 8px 14px;
          border-left: 3px solid \(accentHex);
          background: \(softHex);
          border-radius: 0 8px 8px 0;
          color: \(mutedHex);
        }
        ul, ol { margin: 0.6em 0; padding-left: 1.5em; }
        li { margin: 0.3em 0; }
        hr { border: none; border-top: 1px solid \(borderHex); margin: 1.4em 0; }
        code.inline-code {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-size: 0.9em;
          background: \(softHex);
          padding: 1px 5px;
          border-radius: 4px;
        }
        pre.code-block {
          background: \(codeBgHex);
          color: \(codeFgHex);
          padding: 12px 14px;
          border-radius: 10px;
          overflow-x: auto;
          font-size: 12.5px;
          line-height: 1.5;
          margin: 0.9em 0;
          page-break-inside: avoid;
        }
        .code-lang {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-size: 11px;
          color: #A09D96;
          margin-bottom: 6px;
          text-transform: uppercase;
        }
        table {
          width: 100%;
          border-collapse: collapse;
          margin: 0.9em 0;
          background: \(cardHex);
          border: 1px solid \(borderHex);
          border-radius: 8px;
          overflow: hidden;
          page-break-inside: avoid;
        }
        th, td {
          border: 1px solid \(borderHex);
          padding: 7px 10px;
          text-align: left;
          font-size: 0.93em;
        }
        th { background: \(softHex); color: \(inkHex); font-weight: 600; }
        .svg-box, .mermaid-box, .math-box {
          margin: 0.9em 0;
          padding: 12px;
          background: \(cardHex);
          border: 1px solid \(borderHex);
          border-radius: 10px;
          text-align: center;
          overflow-x: auto;
          page-break-inside: avoid;
        }
        .svg-box svg, .mermaid-rendered svg { max-width: 100%; height: auto; }
        .math-box {
          font-family: "Times New Roman", Georgia, serif;
          font-size: 1.05em;
          color: \(inkHex);
        }
        </style>
        </head>
        <body>
        <main class="doc">
        \(bodyHTML)
        </main>
        \(assetsScriptBlock)
        </body>
        </html>
        """
    }

    private static func renderMarkdownBlocksHTML(_ blocks: [ChatMarkdownBlock]) -> String {
        var htmlParts: [String] = []
        var idx = 0

        while idx < blocks.count {
            let block = blocks[idx]
            switch block {
            case .heading(_, let level, let text):
                let lv = min(max(level, 1), 6)
                htmlParts.append("<h\(lv)>\(renderInlineMarkdownHTML(text))</h\(lv)>")
                idx += 1

            case .paragraph(_, let text):
                htmlParts.append("<p>\(renderInlineMarkdownHTML(text))</p>")
                idx += 1

            case .blockquote(_, let text):
                htmlParts.append("<blockquote>\(renderInlineMarkdownHTML(text))</blockquote>")
                idx += 1

            case .divider:
                htmlParts.append("<hr>")
                idx += 1

            case .listItem(_, let marker, let indentLevel, let text):
                var items: [(marker: String, indent: Int, text: String)] = [(marker, indentLevel, text)]
                var nextIdx = idx + 1
                while nextIdx < blocks.count,
                      case .listItem(_, let m, let ind, let t) = blocks[nextIdx] {
                    items.append((m, ind, t))
                    nextIdx += 1
                }
                htmlParts.append(renderListGroupHTML(items))
                idx = nextIdx

            case .table(_, let headers, let rows):
                var out = "<table><thead><tr>"
                for h in headers {
                    out += "<th>\(renderInlineMarkdownHTML(h))</th>"
                }
                out += "</tr></thead><tbody>"
                for row in rows {
                    out += "<tr>"
                    for col in 0..<headers.count {
                        let cell = col < row.count ? row[col] : ""
                        out += "<td>\(renderInlineMarkdownHTML(cell))</td>"
                    }
                    out += "</tr>"
                }
                out += "</tbody></table>"
                htmlParts.append(out)
                idx += 1

            case .codeBlock(_, let language, let code, _):
                let langLabel = language.trimmingCharacters(in: .whitespacesAndNewlines)
                let header = langLabel.isEmpty ? "" : "<div class=\"code-lang\">\(escapeHTML(langLabel))</div>"
                htmlParts.append("<pre class=\"code-block\">\(header)<code>\(escapeHTML(code))</code></pre>")
                idx += 1

            case .artifact(_, let kind, let code, _):
                switch kind {
                case .svg:
                    htmlParts.append("<div class=\"svg-box\">\(ensureSVGNamespace(in: code))</div>")
                case .html:
                    // Escape HTML artifacts inside exported Markdown reports so embedded snippets never execute scripts unexpectedly
                    htmlParts.append("<pre class=\"code-block\"><div class=\"code-lang\">HTML</div><code>\(escapeHTML(code))</code></pre>")
                }
                idx += 1

            case .mermaid(_, let code, _):
                htmlParts.append("<div class=\"mermaid-box\"><div class=\"mermaid-src\">\(escapeHTML(code))</div></div>")
                idx += 1

            case .mathBlock(_, let latex, _):
                htmlParts.append("<div class=\"math-box\"><div class=\"easylib-math-src\" data-display=\"true\">\(escapeHTML(latex))</div></div>")
                idx += 1
            }
        }

        return htmlParts.joined(separator: "\n")
    }

    private static func renderListGroupHTML(_ items: [(marker: String, indent: Int, text: String)]) -> String {
        var html = ""
        var stack: [String] = []

        for item in items {
            let tag = (item.marker == "•") ? "ul" : "ol"
            let targetDepth = max(1, item.indent + 1)

            while stack.count > targetDepth {
                let closing = stack.removeLast()
                html += "</\(closing)>"
            }
            if stack.count == targetDepth, let currentTag = stack.last, currentTag != tag {
                stack.removeLast()
                html += "</\(currentTag)>"
            }
            while stack.count < targetDepth {
                stack.append(tag)
                html += "<\(tag)>"
            }
            html += "<li>\(renderInlineMarkdownHTML(item.text))</li>"
        }

        while let closing = stack.popLast() {
            html += "</\(closing)>"
        }
        return html
    }

    /// Escapes raw HTML first, then parses inline Markdown syntax and safe links (`http://`, `https://`, `mailto:`).
    private static func renderInlineMarkdownHTML(_ raw: String) -> String {
        var codePlaceholders: [String] = []
        var working = ""
        var i = raw.startIndex

        // 1. Extract inline code spans before math splitting / escaping / formatting
        while i < raw.endIndex {
            if raw[i] == "`" {
                let afterOpen = raw.index(after: i)
                if let closeIdx = raw[afterOpen...].firstIndex(of: "`") {
                    let snippet = String(raw[afterOpen..<closeIdx])
                    let token = "\u{0007}CODE\(codePlaceholders.count)\u{0007}"
                    codePlaceholders.append("<code class=\"inline-code\">\(escapeHTML(snippet))</code>")
                    working += token
                    i = raw.index(after: closeIdx)
                    continue
                }
            }
            working.append(raw[i])
            i = raw.index(after: i)
        }

        // 2. Extract inline math spans ($...$ / \(...\)) so HTML escaping & Markdown regexes never corrupt LaTeX
        var mathPlaceholders: [String] = []
        var mathProtected = ""
        for segment in ChatInlineMathParser.split(working) {
            if segment.isMath {
                let token = "\u{0007}MATH\(mathPlaceholders.count)\u{0007}"
                mathPlaceholders.append("<span class=\"easylib-math-src\" data-display=\"false\">\(escapeHTML(segment.content))</span>")
                mathProtected += token
            } else {
                mathProtected += segment.content
            }
        }

        // 3. Escape all raw HTML tags/entities in remaining prose
        var escaped = escapeHTML(mathProtected)

        // 4. Safe Markdown links: [label](url)
        escaped = replaceRegex(#"\[([^\[\]]+)\]\(([^)\s]+)\)"#, in: escaped) { groups in
            guard groups.count >= 3 else { return groups[0] }
            let label = groups[1]
            let rawURL = decodeCommonHTMLEntities(groups[2]).trimmingCharacters(in: .whitespacesAndNewlines)
            if isSafeExternalURL(rawURL) {
                return "<a href=\"\(escapeHTML(rawURL))\" target=\"_blank\" rel=\"noopener noreferrer\">\(label)</a>"
            }
            return label
        }

        // 5. Bold (**text** or __text__)
        escaped = replaceRegex(#"\*\*([^\*\n]+?)\*\*"#, in: escaped) { "<strong>\($0[1])</strong>" }
        escaped = replaceRegex(#"__([^_\n]+?)__"#, in: escaped) { "<strong>\($0[1])</strong>" }

        // 6. Strikethrough (~~text~~)
        escaped = replaceRegex(#"~~([^~\n]+?)~~"#, in: escaped) { "<del>\($0[1])</del>" }

        // 7. Italic (*text*)
        escaped = replaceRegex(#"(?<!\*)\*([^\*\n]+?)\*(?!\*)"#, in: escaped) { "<em>\($0[1])</em>" }

        // 8. Restore inline math and inline code spans
        for (idx, mathHTML) in mathPlaceholders.enumerated() {
            escaped = escaped.replacingOccurrences(of: "\u{0007}MATH\(idx)\u{0007}", with: mathHTML)
        }
        for (idx, codeHTML) in codePlaceholders.enumerated() {
            escaped = escaped.replacingOccurrences(of: "\u{0007}CODE\(idx)\u{0007}", with: codeHTML)
        }

        return escaped
    }

    private static func isSafeExternalURL(_ rawURL: String) -> Bool {
        let lower = rawURL.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:")
    }

    private static func replaceRegex(
        _ pattern: String,
        in input: String,
        transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }

        var output = ""
        var cursor = 0
        for match in matches {
            let fullRange = match.range
            if fullRange.location > cursor {
                output += ns.substring(with: NSRange(location: cursor, length: fullRange.location - cursor))
            }
            var groups: [String] = []
            for g in 0..<match.numberOfRanges {
                let r = match.range(at: g)
                groups.append(r.location != NSNotFound ? ns.substring(with: r) : "")
            }
            output += transform(groups)
            cursor = fullRange.location + fullRange.length
        }
        if cursor < ns.length {
            output += ns.substring(from: cursor)
        }
        return output
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func decodeCommonHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private static func stripInlineMarkdownMarkers(_ text: String) -> String {
        text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "~~", with: "")
    }

    // MARK: - Conversation Markdown Export

    static func buildConversationMarkdown(_ conversation: ChatConversation) -> String {
        let title = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = title.isEmpty ? "AI 对话记录" : title
        var lines: [String] = [
            "# \(displayTitle)",
            "",
            "> 导出时间：\(displayDateFormatter.string(from: Date()))",
            ""
        ]

        let validMessages = conversation.messages.filter {
            !$0.isError && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        for (index, msg) in validMessages.enumerated() {
            let speaker: String
            if msg.role == .user {
                speaker = "我"
            } else {
                let model = msg.modelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                speaker = model.isEmpty ? "AI 助手" : model
            }
            lines.append("## \(speaker)")
            lines.append("")
            lines.append(msg.content.trimmingCharacters(in: .whitespacesAndNewlines))
            if index < validMessages.count - 1 {
                lines.append("")
                lines.append("---")
                lines.append("")
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Temporary Export File Management

    static func exportDirectoryURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyLibExports", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try? (dir as NSURL).setResourceValue(
            URLFileProtection.completeUntilFirstUserAuthentication,
            forKey: .fileProtectionKey
        )
        cleanupExpiredExportFiles(in: dir)
        return dir
    }

    static func writeExportFile(data: Data, fileName: String) throws -> URL {
        guard !data.isEmpty else {
            throw ChatArtifactExportError.emptyContent
        }
        let dir = try exportDirectoryURL()
        let safeName = sanitizeTargetFileName(fileName)
        let targetURL = dir.appendingPathComponent(safeName, isDirectory: false)
        do {
            try data.write(to: targetURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: targetURL.path
            )
            return targetURL
        } catch {
            throw ChatArtifactExportError.fileWriteFailed(error.localizedDescription)
        }
    }

    static func writeTextFile(_ text: String, fileName: String) throws -> URL {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatArtifactExportError.emptyContent
        }
        guard let data = text.data(using: .utf8) else {
            throw ChatArtifactExportError.fileWriteFailed("UTF-8 编码失败")
        }
        return try writeExportFile(data: data, fileName: fileName)
    }

    private static func sanitizeTargetFileName(_ fileName: String) -> String {
        let url = URL(fileURLWithPath: fileName)
        let ext = url.pathExtension
        let stem = ext.isEmpty ? fileName : url.deletingPathExtension().lastPathComponent
        let safeStem = sanitizeFileName(stem, fallback: "export")
        let safeExt = sanitizeFileName(ext, fallback: "")
        return safeExt.isEmpty ? safeStem : "\(safeStem).\(safeExt)"
    }

    static func exportDirectorySizeBytes() -> Int64 {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyLibExports", isDirectory: true)
        return ChatStorageEngine.directorySizeBytes(at: dir)
    }

    @discardableResult
    static func clearAllExportFiles() -> (removedCount: Int, freedBytes: Int64) {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("EasyLibExports", isDirectory: true)
        guard fm.fileExists(atPath: dir.path),
              let items = try? fm.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return (0, 0)
        }
        var removed = 0
        var freed: Int64 = 0
        for item in items {
            let size = ChatStorageEngine.fileSizeBytes(at: item)
            if (try? fm.removeItem(at: item)) != nil {
                removed += 1
                freed += size
            }
        }
        return (removed, freed)
    }

    private static func cleanupExpiredExportFiles(in directory: URL) {
        let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for item in items {
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey])
            if let modified = values?.contentModificationDate, modified < cutoff {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    // MARK: - Offscreen PDF Rendering

    @MainActor
    static func renderPDF(
        fromHTML html: String,
        baseURL: URL? = nil,
        pageWidth: CGFloat = 595
    ) async throws -> Data {
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatArtifactExportError.emptyContent
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()

        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: pageWidth, height: 842),
            configuration: config
        )

        let navDelegate = PDFRenderNavigationDelegate()
        webView.navigationDelegate = navDelegate

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            navDelegate.attach(continuation: continuation)
            webView.loadHTMLString(html, baseURL: baseURL)

            Task { @MainActor in
                try? await Task.sleep(for: .seconds(12))
                navDelegate.finish(with: .failure(ChatArtifactExportError.pdfGenerationFailed("网页渲染超时")))
            }
        }

        // Wait briefly if page exposes async render promise (e.g. KaTeX / Mermaid rendering)
        let hasPromise = (try? await webView.evaluateJavaScript("Boolean(window.__easylibRenderPromise)") as? Bool) ?? false
        if hasPromise {
            let deadline = Date().addingTimeInterval(4.0)
            while Date() < deadline {
                let done = (try? await webView.evaluateJavaScript("Boolean(window.__easylibRenderDone)") as? Bool) ?? false
                if done { break }
                try? await Task.sleep(for: .milliseconds(60))
            }
        }

        let measuredHeight: CGFloat
        if let rawHeight = try? await webView.evaluateJavaScript(
            "Math.max(document.documentElement ? document.documentElement.scrollHeight : 0, document.body ? document.body.scrollHeight : 0, 400)"
        ) as? Double {
            measuredHeight = min(max(CGFloat(rawHeight), 400), 16_000)
        } else {
            measuredHeight = 842
        }

        webView.frame = CGRect(x: 0, y: 0, width: pageWidth, height: measuredHeight)
        try? await Task.sleep(for: .milliseconds(80))

        let pdfConfig = WKPDFConfiguration()
        pdfConfig.rect = CGRect(x: 0, y: 0, width: pageWidth, height: measuredHeight)

        let pdfData: Data
        do {
            pdfData = try await withCheckedThrowingContinuation { continuation in
                webView.createPDF(configuration: pdfConfig) { result in
                    continuation.resume(with: result)
                }
            }
        } catch {
            throw ChatArtifactExportError.pdfGenerationFailed(error.localizedDescription)
        }

        let pdfPrefix = Data("%PDF".utf8)
        guard pdfData.starts(with: pdfPrefix) else {
            throw ChatArtifactExportError.pdfGenerationFailed("生成的 PDF 数据无效")
        }
        return pdfData
    }
}

private final class PDFRenderNavigationDelegate: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var didFinish = false

    func attach(continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func finish(with result: Result<Void, Error>) {
        guard !didFinish else { return }
        didFinish = true
        let cont = continuation
        continuation = nil
        switch result {
        case .success:
            cont?.resume()
        case .failure(let error):
            cont?.resume(throwing: error)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(with: .success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(ChatArtifactExportError.pdfGenerationFailed(error.localizedDescription)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(ChatArtifactExportError.pdfGenerationFailed(error.localizedDescription)))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(with: .failure(ChatArtifactExportError.pdfGenerationFailed("渲染进程异常终止")))
    }
}
