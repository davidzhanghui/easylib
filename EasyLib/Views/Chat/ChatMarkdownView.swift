import SwiftUI
import UIKit
import WebKit

// MARK: - Block-Level Markdown AST & Parser

enum ChatMarkdownBlock: Identifiable, Equatable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case codeBlock(id: Int, language: String, code: String, isClosed: Bool)
    case artifact(id: Int, kind: ChatArtifactKind, code: String, isClosed: Bool)
    case mermaid(id: Int, code: String, isClosed: Bool)
    case blockquote(id: Int, text: String)
    case listItem(id: Int, marker: String, indentLevel: Int, text: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case mathBlock(id: Int, latex: String, isClosed: Bool)
    case divider(id: Int)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _, _),
             .artifact(let id, _, _, _),
             .mermaid(id: let id, _, _),
             .blockquote(let id, _),
             .listItem(let id, _, _, _),
             .table(let id, _, _),
             .mathBlock(let id, _, _),
             .divider(let id):
            return id
        }
    }
}

enum ChatMarkdownParser {
    private final class CachedBlocksBox: NSObject {
        let blocks: [ChatMarkdownBlock]
        init(_ blocks: [ChatMarkdownBlock]) {
            self.blocks = blocks
        }
    }

    private static let cache: NSCache<NSString, CachedBlocksBox> = {
        let c = NSCache<NSString, CachedBlocksBox>()
        c.countLimit = 200
        return c
    }()

    static func parseCached(_ source: String) -> [ChatMarkdownBlock] {
        let key = source as NSString
        if let hit = cache.object(forKey: key) {
            return hit.blocks
        }
        let parsed = parse(source)
        cache.setObject(CachedBlocksBox(parsed), forKey: key)
        return parsed
    }

    static func parse(_ source: String) -> [ChatMarkdownBlock] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [ChatMarkdownBlock] = []
        var nextID = 0
        var idx = 0

        func makeID() -> Int {
            defer { nextID += 1 }
            return nextID
        }

        while idx < lines.count {
            let rawLine = lines[idx]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            // Skip blank lines
            if trimmed.isEmpty {
                idx += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~)
            if let fence = parseFenceOpen(trimmed) {
                let fenceChar = fence.char
                let fenceLen = fence.length
                let lang = fence.language
                idx += 1
                var codeLines: [String] = []
                var closed = false

                while idx < lines.count {
                    let candidate = lines[idx].trimmingCharacters(in: .whitespaces)
                    if isFenceClose(candidate, char: fenceChar, minLength: fenceLen) {
                        closed = true
                        idx += 1
                        break
                    }
                    codeLines.append(lines[idx])
                    idx += 1
                }

                let codeBody = codeLines.joined(separator: "\n")
                if lang.lowercased() == "mermaid" {
                    blocks.append(.mermaid(id: makeID(), code: codeBody, isClosed: closed))
                } else if let artifactKind = ChatArtifactKind.detect(language: lang, code: codeBody) {
                    blocks.append(.artifact(id: makeID(), kind: artifactKind, code: codeBody, isClosed: closed))
                } else {
                    blocks.append(.codeBlock(id: makeID(), language: lang, code: codeBody, isClosed: closed))
                }
                continue
            }

            // 2. Block math: $$ ... $$ (single line or multi-line), \[ ... \]
            if let inlineBody = parseBlockMathStart(trimmed) {
                idx += 1
                var bodyLines: [String] = []
                var closed = false
                if !inlineBody.isEmpty {
                    bodyLines.append(inlineBody)
                    closed = true
                }
                while !closed && idx < lines.count {
                    let candidate = lines[idx].trimmingCharacters(in: .whitespaces)
                    if let prefix = blockMathClosing(in: candidate) {
                        if !prefix.isEmpty {
                            bodyLines.append(prefix)
                        }
                        closed = true
                        idx += 1
                        break
                    }
                    bodyLines.append(lines[idx])
                    idx += 1
                }
                blocks.append(.mathBlock(
                    id: makeID(),
                    latex: bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                    isClosed: closed
                ))
                continue
            }

            // 3. Horizontal rule (---, ***, ___)
            if isHorizontalRule(trimmed) {
                blocks.append(.divider(id: makeID()))
                idx += 1
                continue
            }

            // 4. Heading (# ... ######)
            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(id: makeID(), level: heading.level, text: heading.text))
                idx += 1
                continue
            }

            // 5. Table (header row + separator row |---|---|)
            if idx + 1 < lines.count,
               looksLikeTableRow(trimmed),
               isTableSeparator(lines[idx + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = splitTableCells(trimmed)
                idx += 2
                var rows: [[String]] = []
                while idx < lines.count {
                    let rowLine = lines[idx].trimmingCharacters(in: .whitespaces)
                    if rowLine.isEmpty || !looksLikeTableRow(rowLine) {
                        break
                    }
                    rows.append(splitTableCells(rowLine))
                    idx += 1
                }
                blocks.append(.table(id: makeID(), headers: headers, rows: rows))
                continue
            }

            // 6. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while idx < lines.count {
                    let t = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var content = String(t.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    idx += 1
                }
                blocks.append(.blockquote(id: makeID(), text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 7. List item (-, *, +, •, or 1. / 1))
            if let item = parseListItem(rawLine) {
                var itemLines = [item.text]
                idx += 1
                // Continuation indented lines
                while idx < lines.count {
                    let nextRaw = lines[idx]
                    let nextTrimmed = nextRaw.trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty
                        || parseFenceOpen(nextTrimmed) != nil
                        || parseBlockMathStart(nextTrimmed) != nil
                        || parseHeading(nextTrimmed) != nil
                        || isHorizontalRule(nextTrimmed)
                        || nextTrimmed.hasPrefix(">")
                        || parseListItem(nextRaw) != nil
                        || (idx + 1 < lines.count && looksLikeTableRow(nextTrimmed) && isTableSeparator(lines[idx + 1].trimmingCharacters(in: .whitespaces))) {
                        break
                    }
                    if nextRaw.hasPrefix("  ") || nextRaw.hasPrefix("\t") {
                        itemLines.append(nextTrimmed)
                        idx += 1
                    } else {
                        break
                    }
                }
                blocks.append(.listItem(
                    id: makeID(),
                    marker: item.marker,
                    indentLevel: item.indentLevel,
                    text: itemLines.joined(separator: "\n")
                ))
                continue
            }

            // 8. Paragraph (merge contiguous plain lines)
            var paraLines: [String] = [rawLine]
            idx += 1
            while idx < lines.count {
                let nextRaw = lines[idx]
                let nextTrimmed = nextRaw.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty
                    || parseFenceOpen(nextTrimmed) != nil
                    || parseBlockMathStart(nextTrimmed) != nil
                    || parseHeading(nextTrimmed) != nil
                    || isHorizontalRule(nextTrimmed)
                    || nextTrimmed.hasPrefix(">")
                    || parseListItem(nextRaw) != nil
                    || (idx + 1 < lines.count && looksLikeTableRow(nextTrimmed) && isTableSeparator(lines[idx + 1].trimmingCharacters(in: .whitespaces))) {
                    break
                }
                paraLines.append(nextRaw)
                idx += 1
            }
            blocks.append(.paragraph(id: makeID(), text: paraLines.joined(separator: "\n")))
        }

        return blocks
    }

    // MARK: - Block Math Helpers

    /// 识别块级公式起始行：`$$`、`\[`。
    /// 返回 nil 表示不是块级公式；返回空串表示需要继续收集后续行；返回非空串表示同行已闭合。
    private static func parseBlockMathStart(_ line: String) -> String? {
        if line == "$$" || line == "\\[" { return "" }
        if line.hasPrefix("$$") {
            let rest = String(line.dropFirst(2))
            if let closeRange = rest.range(of: "$$") {
                let body = String(rest[rest.startIndex..<closeRange.lowerBound])
                if !body.trimmingCharacters(in: .whitespaces).isEmpty { return body }
            }
            return ""
        }
        if line.hasPrefix("\\[") {
            let rest = String(line.dropFirst(2))
            if let closeRange = rest.range(of: "\\]") {
                let body = String(rest[rest.startIndex..<closeRange.lowerBound])
                if !body.trimmingCharacters(in: .whitespaces).isEmpty { return body }
            }
            return ""
        }
        return nil
    }

    /// 识别块级公式闭合行：`$$` 或 `\]`，允许闭合符前有正文。
    /// 返回 nil 表示未闭合；返回空串表示整行只有闭合符；非空串为闭合符之前的正文。
    private static func blockMathClosing(in line: String) -> String? {
        if line == "$$" || line == "\\]" { return "" }
        if let range = line.range(of: "$$") {
            return String(line[line.startIndex..<range.lowerBound])
        }
        if let range = line.range(of: "\\]") {
            return String(line[line.startIndex..<range.lowerBound])
        }
        return nil
    }

    private static func parseFenceOpen(_ line: String) -> (char: Character, length: Int, language: String)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let count = line.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let rest = line.dropFirst(count).trimmingCharacters(in: .whitespaces)
        // Backtick fence info string cannot contain backticks
        if first == "`" && rest.contains("`") { return nil }
        let lang = rest.split(separator: " ").first.map(String.init) ?? ""
        return (first, count, lang)
    }

    private static func isFenceClose(_ line: String, char: Character, minLength: Int) -> Bool {
        guard !line.isEmpty else { return false }
        let count = line.prefix(while: { $0 == char }).count
        guard count >= minLength else { return false }
        return line.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let after = line.dropFirst(hashes)
        guard after.first == " " || after.first == "\t" else { return nil }
        let title = after.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }

    private static func parseListItem(_ rawLine: String) -> (marker: String, indentLevel: Int, text: String)? {
        var leadingSpaces = 0
        for ch in rawLine {
            if ch == " " { leadingSpaces += 1 }
            else if ch == "\t" { leadingSpaces += 4 }
            else { break }
        }
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        let indent = min(3, leadingSpaces / 2)

        // Unordered: "- ", "* ", "+ ", "• "
        if let first = trimmed.first, first == "-" || first == "*" || first == "+" || first == "•" {
            let rest = trimmed.dropFirst()
            if rest.first == " " || rest.first == "\t" {
                let body = rest.trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    return ("•", indent, body)
                }
            }
        }

        // Ordered: "1. " or "1) "
        let digits = trimmed.prefix(while: { $0.isNumber })
        if !digits.isEmpty && digits.count <= 4 {
            let afterDigits = trimmed.dropFirst(digits.count)
            if let punct = afterDigits.first, (punct == "." || punct == ")") {
                let afterPunct = afterDigits.dropFirst()
                if afterPunct.first == " " || afterPunct.first == "\t" {
                    let body = afterPunct.trimmingCharacters(in: .whitespaces)
                    if !body.isEmpty {
                        return ("\(digits).", indent, body)
                    }
                }
            }
        }

        return nil
    }

    private static func looksLikeTableRow(_ line: String) -> Bool {
        line.contains("|") && line.filter({ $0 == "|" }).count >= 2
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("|") && line.contains("-") else { return false }
        let cells = splitTableCells(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let cleaned = cell.trimmingCharacters(in: .whitespaces)
            guard cleaned.contains("-") else { return false }
            return cleaned.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - Rich Markdown View

struct ChatMarkdownView: View {
    let text: String
    let isStreaming: Bool
    var baseFontSize: CGFloat = 14.5
    var onCopyFeedback: ((String) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var fullscreenMermaidCode: MermaidPreviewPayload?
    @State private var fullscreenArtifact: ChatArtifactPayload?
    @State private var shareFileItem: ChatShareFileItem?

    private var blocks: [ChatMarkdownBlock] {
        isStreaming ? ChatMarkdownParser.parse(text) : ChatMarkdownParser.parseCached(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                blockView(block)
            }
        }
        .sheet(item: $fullscreenMermaidCode) { payload in
            MermaidFullscreenSheet(
                code: payload.code,
                onCopy: {
                    UIPasteboard.general.string = payload.code
                    onCopyFeedback?("已复制 Mermaid 源码")
                },
                onFeedback: { msg in
                    onCopyFeedback?(msg)
                }
            )
        }
        .sheet(item: $fullscreenArtifact) { payload in
            ChatArtifactFullscreenSheet(
                payload: payload,
                onCopy: {
                    UIPasteboard.general.string = payload.code
                    onCopyFeedback?("已复制 \(payload.kind.badgeLabel) 源码")
                },
                onFeedback: { msg in
                    onCopyFeedback?(msg)
                }
            )
        }
        .sheet(item: $shareFileItem) { item in
            ChatActivityShareSheet(items: [item.url])
        }
    }

    @ViewBuilder
    private func blockView(_ block: ChatMarkdownBlock) -> some View {
        switch block {
        case .heading(_, let level, let content):
            inlineMarkdownText(
                content,
                fontSize: headingFontSize(for: level),
                weight: level <= 2 ? .medium : .semibold,
                design: level <= 2 ? .serif : .default
            )
            .padding(.top, level <= 2 ? 4 : 2)

        case .paragraph(_, let content):
            inlineMarkdownText(content, fontSize: baseFontSize)

        case .blockquote(_, let content):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(WeReadColors.accent.opacity(0.75))
                    .frame(width: 3)
                inlineMarkdownText(content, fontSize: baseFontSize - 0.5)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))

        case .listItem(_, let marker, let indentLevel, let content):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(.system(size: marker == "•" ? baseFontSize : baseFontSize - 1, weight: .semibold, design: marker == "•" ? .default : .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: marker == "•" ? 10 : 20, alignment: .trailing)
                inlineMarkdownText(content, fontSize: baseFontSize)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(indentLevel) * 14)

        case .divider:
            Divider()
                .padding(.vertical, 2)

        case .codeBlock(_, let language, let code, _):
            ChatCodeBlockCard(
                language: language,
                code: code,
                onCopy: {
                    UIPasteboard.general.string = code
                    onCopyFeedback?("已复制代码")
                },
                onExport: {
                    do {
                        let ext = ChatArtifactExportService.fileExtension(forLanguage: language, code: code)
                        let prefix = language.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "snippet" : language
                        let fileName = ChatArtifactExportService.suggestedFileName(
                            titleHint: nil,
                            fallbackPrefix: prefix,
                            fileExtension: ext
                        )
                        let url = try ChatArtifactExportService.writeTextFile(code, fileName: fileName)
                        shareFileItem = ChatShareFileItem(url: url)
                    } catch {
                        onCopyFeedback?(error.localizedDescription)
                    }
                }
            )

        case .artifact(_, let kind, let code, let isClosed):
            ChatArtifactCard(
                kind: kind,
                code: code,
                isReadyToRender: isClosed || !isStreaming,
                colorScheme: colorScheme,
                onCopy: {
                    UIPasteboard.general.string = code
                    onCopyFeedback?("已复制 \(kind.badgeLabel) 源码")
                },
                onExpandFullscreen: { title in
                    fullscreenArtifact = ChatArtifactPayload(kind: kind, code: code, title: title)
                },
                onShareFile: { url in
                    shareFileItem = ChatShareFileItem(url: url)
                },
                onFeedback: { msg in
                    onCopyFeedback?(msg)
                }
            )

        case .mermaid(_, let code, let isClosed):
            ChatMermaidCard(
                code: code,
                isReadyToRender: isClosed || !isStreaming,
                colorScheme: colorScheme,
                onCopy: {
                    UIPasteboard.general.string = code
                    onCopyFeedback?("已复制 Mermaid 源码")
                },
                onExpandFullscreen: {
                    fullscreenMermaidCode = MermaidPreviewPayload(code: code)
                },
                onShareFile: { url in
                    shareFileItem = ChatShareFileItem(url: url)
                },
                onFeedback: { msg in
                    onCopyFeedback?(msg)
                }
            )

        case .mathBlock(_, let latex, let isClosed):
            ChatMathBlockCard(
                latex: latex,
                isReadyToRender: isClosed || !isStreaming,
                colorScheme: colorScheme,
                fontSize: baseFontSize + 2
            ) {
                UIPasteboard.general.string = latex
                onCopyFeedback?("已复制公式源码")
            }

        case .table(_, let headers, let rows):
            ChatTableCard(headers: headers, rows: rows, fontSize: baseFontSize - 1.5)
        }
    }

    private func headingFontSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return baseFontSize + 3.0
        case 2: return baseFontSize + 1.8
        case 3: return baseFontSize + 0.8
        default: return baseFontSize
        }
    }

    @ViewBuilder
    private func inlineMarkdownText(
        _ raw: String,
        fontSize: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        let segments = ChatInlineMathParser.split(raw)
        if segments.contains(where: { $0.isMath }) {
            ChatInlineMathFlow(segments: segments, fontSize: fontSize, weight: weight, colorScheme: colorScheme, design: design)
        } else {
            plainInlineText(raw, fontSize: fontSize, weight: weight, design: design)
        }
    }

    @ViewBuilder
    private func plainInlineText(
        _ raw: String,
        fontSize: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        Group {
            if let attr = try? AttributedString(
                markdown: raw,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                Text(styledInlineCode(attr, baseSize: fontSize))
            } else {
                Text(raw)
            }
        }
        .font(.system(size: fontSize, weight: weight, design: design))
        .lineSpacing(3.5)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func styledInlineCode(_ input: AttributedString, baseSize: CGFloat) -> AttributedString {
        var result = input
        for run in result.runs {
            if let presentation = run.inlinePresentationIntent, presentation.contains(.code) {
                result[run.range].font = .system(size: baseSize - 1, design: .monospaced)
                result[run.range].backgroundColor = colorScheme == .dark
                    ? Color.white.opacity(0.11)
                    : Color(red: 0.937, green: 0.914, blue: 0.871)
            }
        }
        return result
    }
}

// MARK: - Code Block Card with Lightweight Syntax Highlighting

enum ChatCodeScrollPolicy {
    static let maxInlineLines = 18
    static let maxInlineHeight: CGFloat = 340

    static func lineCount(for code: String) -> Int {
        guard !code.isEmpty else { return 0 }
        let normalized = code
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized.components(separatedBy: "\n").count
    }

    static func needsVerticalScroll(for code: String) -> Bool {
        lineCount(for: code) > maxInlineLines
    }
}

struct ChatScrollableCodeView: View {
    let code: String
    let language: String
    let colorScheme: ColorScheme
    var fontSize: CGFloat = 12
    var lineSpacing: CGFloat = 3
    var contentPadding: CGFloat = 10
    var maxHeight: CGFloat = ChatCodeScrollPolicy.maxInlineHeight
    var useSyntaxHighlighting: Bool = true
    var forceDarkScrollIndicators: Bool = true

    private var needsVerticalScroll: Bool {
        ChatCodeScrollPolicy.needsVerticalScroll(for: code)
    }

    @ViewBuilder
    private var codeContent: some View {
        Group {
            if useSyntaxHighlighting {
                Text(CodeSyntaxHighlighter.highlight(code, language: language, isDark: colorScheme == .dark))
            } else {
                Text(code)
            }
        }
        .font(.system(size: fontSize, design: .monospaced))
        .lineSpacing(lineSpacing)
        .textSelection(.enabled)
        .fixedSize(horizontal: true, vertical: true)
        .padding(contentPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var scrollContainer: some View {
        if needsVerticalScroll {
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                codeContent
            }
            .frame(height: maxHeight)
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
            .scrollIndicatorsFlash(trigger: needsVerticalScroll)
        } else {
            ScrollView(.horizontal, showsIndicators: true) {
                codeContent
            }
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
        }
    }

    var body: some View {
        if forceDarkScrollIndicators {
            scrollContainer
                .environment(\.colorScheme, .dark)
        } else {
            scrollContainer
        }
    }
}

private struct ChatCodeBlockCard: View {
    let language: String
    let code: String
    let onCopy: () -> Void
    let onExport: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var copied = false

    private var displayLanguage: String {
        let clean = language.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "CODE" : clean.uppercased()
    }

    var body: some View {
        let lineCount = ChatCodeScrollPolicy.lineCount(for: code)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(WeReadColors.onDarkSoft)
                Text(displayLanguage)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(WeReadColors.onDarkSoft)
                if lineCount > ChatCodeScrollPolicy.maxInlineLines {
                    Text("· \(lineCount) 行")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(WeReadColors.onDarkSoft.opacity(0.75))
                }
                Spacer()
                Button {
                    onExport()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "square.and.arrow.up")
                        Text("导出")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WeReadColors.onDarkSoft)
                }
                .buttonStyle(.plain)

                Button {
                    onCopy()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "已复制" : "复制")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(copied ? WeReadColors.freshGreen : WeReadColors.onDarkSoft)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(headerBackground)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)

            ChatScrollableCodeView(
                code: code,
                language: language,
                colorScheme: colorScheme
            )
        }
        .background(bodyBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 0.75)
        )
    }

    private var headerBackground: Color {
        WeReadColors.surfaceDark
    }

    private var bodyBackground: Color {
        WeReadColors.surfaceDarkSoft
    }
}

enum CodeSyntaxHighlighter {
    private static let keywordRegex = try? NSRegularExpression(
        pattern: #"\b(func|let|var|struct|class|enum|protocol|extension|import|return|if|else|guard|for|while|switch|case|default|break|continue|async|await|try|catch|throw|throws|public|private|internal|static|final|override|init|self|Self|nil|true|false|def|from|as|with|yield|lambda|None|True|False|const|function|export|interface|type|extends|implements|new|this|null|undefined|SELECT|FROM|WHERE|JOIN|ORDER|BY|GROUP|INSERT|INTO|UPDATE|DELETE|CREATE|TABLE|AND|OR|NOT|IN|package|go|defer|chan|map|fn|pub|mut|impl|trait|match|use|mod)\b"#
    )
    private static let stringRegex = try? NSRegularExpression(
        pattern: #"(\"([^\"\\]|\\.)*\"|'([^'\\]|\\.)*')"#
    )
    private static let commentRegex = try? NSRegularExpression(
        pattern: #"(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/)"#
    )
    private static let numberRegex = try? NSRegularExpression(
        pattern: #"\b\d+(\.\d+)?\b"#
    )

    static func highlight(_ code: String, language: String, isDark: Bool) -> AttributedString {
        var result = AttributedString(code)
        // Always render on warm charcoal surface (#1F1E1B / #181715) in Claude style
        result.foregroundColor = Color(red: 0.980, green: 0.976, blue: 0.961) // #FAF9F5

        // Skip heavy regex on huge snippets to keep scrolling butter-smooth
        guard code.count <= 12_000 else { return result }

        let nsText = code as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        let numberColor = Color(red: 0.529, green: 0.722, blue: 0.769)  // #87B8C4
        let keywordColor = Color(red: 0.784, green: 0.596, blue: 0.725) // #C898B9
        let stringColor = Color(red: 0.831, green: 0.639, blue: 0.486)  // #D4A37C
        let commentColor = Color(red: 0.557, green: 0.545, blue: 0.510) // #8E8B82

        func apply(_ regex: NSRegularExpression?, color: Color) {
            guard let regex else { return }
            for match in regex.matches(in: code, range: fullRange) {
                if let swiftRange = Range(match.range, in: code),
                   let attrRange = Range(swiftRange, in: result) {
                    result[attrRange].foregroundColor = color
                }
            }
        }

        // Order matters: later rules override earlier rules (strings & comments win over keywords)
        apply(numberRegex, color: numberColor)
        apply(keywordRegex, color: keywordColor)
        apply(stringRegex, color: stringColor)
        apply(commentRegex, color: commentColor)

        return result
    }
}

// MARK: - Markdown Table Card

private struct ChatTableCard: View {
    let headers: [String]
    let rows: [[String]]
    let fontSize: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                // Header row
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { idx, header in
                        cellView(header, isHeader: true)
                        if idx < headers.count - 1 {
                            Divider()
                        }
                    }
                }
                .background(WeReadColors.surfaceSoft)

                Divider()

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(spacing: 0) {
                        ForEach(0..<headers.count, id: \.self) { colIndex in
                            let value = colIndex < row.count ? row[colIndex] : ""
                            cellView(value, isHeader: false)
                            if colIndex < headers.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .background(rowIndex % 2 == 1 ? WeReadColors.surfaceSoft.opacity(0.45) : Color.clear)

                    if rowIndex < rows.count - 1 {
                        Divider()
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(WeReadColors.hairline, lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func cellView(_ text: String, isHeader: Bool) -> some View {
        Group {
            if let attr = try? AttributedString(
                markdown: text,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                Text(attr)
            } else {
                Text(text)
            }
        }
        .font(.system(size: fontSize, weight: isHeader ? .semibold : .regular))
        .frame(minWidth: 78, maxWidth: 210, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
    }
}

// MARK: - Offline Mermaid Diagram Card & Fullscreen Preview

private struct MermaidPreviewPayload: Identifiable {
    let id = UUID()
    let code: String
}

private enum MermaidRuntimeLoader {
    static let bundledScript: String? = {
        guard let url = Bundle.main.url(forResource: "mermaid.min", withExtension: "js") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    static func buildHTML(code: String, isDark: Bool, zoomable: Bool) -> String {
        let escapedJSON: String
        if let data = try? JSONSerialization.data(withJSONObject: [code]),
           let json = String(data: data, encoding: .utf8) {
            escapedJSON = json
        } else {
            escapedJSON = "[\"\"]"
        }

        let viewport = zoomable
            ? "width=device-width, initial-scale=1.0, minimum-scale=0.4, maximum-scale=5.0, user-scalable=yes"
            : "width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no"

        let bgHex = isDark ? "#181715" : "#FAF9F5"
        let fgHex = isDark ? "#FAF9F5" : "#141413"
        let themeVariablesJS = isDark
            ? "{ primaryColor: '#252320', primaryTextColor: '#FAF9F5', primaryBorderColor: '#D98A6C', lineColor: '#A09D96', secondaryColor: '#1F1E1B', tertiaryColor: '#181715', background: '#181715' }"
            : "{ primaryColor: '#EFE9DE', primaryTextColor: '#141413', primaryBorderColor: '#CC785C', lineColor: '#6C6A64', secondaryColor: '#F5F0E8', tertiaryColor: '#FAF9F5', background: '#FAF9F5' }"
        let hasBundled = bundledScript != nil
        let cdnFallback = hasBundled
            ? ""
            : "<script src=\"https://cdn.jsdelivr.net/npm/mermaid@11.4.1/dist/mermaid.min.js\"></script>"

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="\(viewport)">
        <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        html, body {
          background: \(bgHex);
          color: \(fgHex);
          font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
          width: 100%;
          \(zoomable ? "min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 16px;" : "overflow-x: auto; overflow-y: hidden; padding: 12px 8px;")
        }
        #diagram {
          display: flex;
          justify-content: center;
          align-items: center;
          width: 100%;
        }
        #diagram svg {
          \(zoomable ? "max-width: none; height: auto;" : "max-width: 100%; height: auto !important; display: block;")
        }
        </style>
        \(cdnFallback)
        </head>
        <body>
        <div id="diagram"></div>
        <script>
        (async function() {
          function notify(payload) {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mermaidBridge) {
                window.webkit.messageHandlers.mermaidBridge.postMessage(payload);
              }
            } catch (_) {}
          }
          try {
            if (typeof mermaid === 'undefined') {
              notify({ type: 'error', message: 'Mermaid 引擎未加载' });
              return;
            }
            const source = (\(escapedJSON))[0] || '';
            mermaid.initialize({
              startOnLoad: false,
              theme: 'base',
              themeVariables: \(themeVariablesJS),
              securityLevel: 'loose',
              fontFamily: '-apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif',
              flowchart: { useMaxWidth: true, htmlLabels: true },
              sequence: { useMaxWidth: true },
              gantt: { useMaxWidth: true }
            });
            const renderId = 'mmd_' + Math.random().toString(36).slice(2, 10);
            const result = await mermaid.render(renderId, source);
            const container = document.getElementById('diagram');
            container.innerHTML = result.svg;
            const svg = container.querySelector('svg');
            let height = 220;
            if (svg) {
              const rect = svg.getBoundingClientRect();
              if (rect && rect.height > 20) {
                height = Math.ceil(rect.height) + 28;
              }
            }
            notify({ type: 'rendered', height: height });
          } catch (err) {
            notify({ type: 'error', message: (err && err.message) ? String(err.message) : 'Mermaid 语法解析失败' });
          }
        })();
        </script>
        </body>
        </html>
        """
    }
}

private struct ChatMermaidCard: View {
    let code: String
    let isReadyToRender: Bool
    let colorScheme: ColorScheme
    let onCopy: () -> Void
    let onExpandFullscreen: () -> Void
    let onShareFile: (URL) -> Void
    var onFeedback: ((String) -> Void)?

    @State private var showSource = false
    @State private var renderedHeight: CGFloat = 200
    @State private var renderError: String?
    @State private var isRendering = true
    @State private var isExportingPDF = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Card header
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WeReadColors.accent)
                Text("Mermaid 图表")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if isReadyToRender {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showSource.toggle()
                        }
                    } label: {
                        Text(showSource ? "图表" : "源码")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    if !showSource && renderError == nil {
                        Button {
                            onExpandFullscreen()
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("全屏查看图表")
                    }

                    Menu {
                        Button {
                            exportMermaidSource()
                        } label: {
                            Label("导出源码 (.mmd)", systemImage: "doc.text")
                        }

                        Button {
                            exportMermaidPDF()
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
                    .accessibilityLabel("导出 Mermaid 图表")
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
                .accessibilityLabel("复制 Mermaid 源码")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(WeReadColors.surfaceSoft)

            Divider()

            if !isReadyToRender {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在生成 Mermaid 图表…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Text(code)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                }
                .padding(10)
            } else if showSource || renderError != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let renderError, !showSource {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.warmAmber)
                            Text("图表渲染失败，已显示源码：\(renderError)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    ChatScrollableCodeView(
                        code: code,
                        language: "mermaid",
                        colorScheme: colorScheme,
                        contentPadding: 0,
                        useSyntaxHighlighting: false,
                        forceDarkScrollIndicators: false
                    )
                }
                .padding(10)
            } else {
                ZStack {
                    MermaidWebView(
                        code: code,
                        isDark: colorScheme == .dark,
                        zoomable: false,
                        onHeightChange: { h in
                            renderedHeight = min(max(h, 120), 460)
                            isRendering = false
                            renderError = nil
                        },
                        onError: { err in
                            isRendering = false
                            renderError = err
                        }
                    )
                    .frame(height: renderedHeight)

                    if isRendering {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onExpandFullscreen()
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
            renderError = nil
            isRendering = true
        }
    }

    private func exportMermaidSource() {
        do {
            let fileName = ChatArtifactExportService.suggestedFileName(
                titleHint: nil,
                fallbackPrefix: "mermaid-diagram",
                fileExtension: "mmd"
            )
            let url = try ChatArtifactExportService.writeTextFile(code, fileName: fileName)
            onShareFile(url)
        } catch {
            onFeedback?(error.localizedDescription)
        }
    }

    private func exportMermaidPDF() {
        guard !isExportingPDF else { return }
        isExportingPDF = true
        Task { @MainActor in
            defer { isExportingPDF = false }
            do {
                let md = "```mermaid\n\(code)\n```"
                let html = ChatArtifactExportService.buildMarkdownHTML(
                    markdown: md,
                    title: "Mermaid 图表",
                    isDark: false,
                    includeBundledAssets: true
                )
                let pdfData = try await ChatArtifactExportService.renderPDF(fromHTML: html)
                let fileName = ChatArtifactExportService.suggestedFileName(
                    titleHint: nil,
                    fallbackPrefix: "mermaid-diagram",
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

private struct MermaidFullscreenSheet: View {
    let code: String
    let onCopy: () -> Void
    var onFeedback: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showSource = false
    @State private var isExportingPDF = false
    @State private var shareFileItem: ChatShareFileItem?

    var body: some View {
        NavigationStack {
            ZStack {
                if showSource {
                    ScrollView {
                        Text(code)
                            .font(.system(size: 13, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                } else {
                    MermaidWebView(
                        code: code,
                        isDark: colorScheme == .dark,
                        zoomable: true,
                        onHeightChange: { _ in },
                        onError: { _ in }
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
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .navigationTitle("Mermaid 图表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button(showSource ? "图表" : "源码") {
                        showSource.toggle()
                    }
                    Menu {
                        Button {
                            exportMermaidSource()
                        } label: {
                            Label("导出源码 (.mmd)", systemImage: "doc.text")
                        }
                        Button {
                            exportMermaidPDF()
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
                    .accessibilityLabel("导出 Mermaid 图表")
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

    private func exportMermaidSource() {
        do {
            let fileName = ChatArtifactExportService.suggestedFileName(
                titleHint: nil,
                fallbackPrefix: "mermaid-diagram",
                fileExtension: "mmd"
            )
            let url = try ChatArtifactExportService.writeTextFile(code, fileName: fileName)
            shareFileItem = ChatShareFileItem(url: url)
        } catch {
            onFeedback?(error.localizedDescription)
        }
    }

    private func exportMermaidPDF() {
        guard !isExportingPDF else { return }
        isExportingPDF = true
        Task { @MainActor in
            defer { isExportingPDF = false }
            do {
                let md = "```mermaid\n\(code)\n```"
                let html = ChatArtifactExportService.buildMarkdownHTML(
                    markdown: md,
                    title: "Mermaid 图表",
                    isDark: false,
                    includeBundledAssets: true
                )
                let pdfData = try await ChatArtifactExportService.renderPDF(fromHTML: html)
                let fileName = ChatArtifactExportService.suggestedFileName(
                    titleHint: nil,
                    fallbackPrefix: "mermaid-diagram",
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

private struct MermaidWebView: UIViewRepresentable {
    let code: String
    let isDark: Bool
    let zoomable: Bool
    let onHeightChange: (CGFloat) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onHeightChange: onHeightChange, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "mermaidBridge")
        if let script = MermaidRuntimeLoader.bundledScript {
            let userScript = WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            controller.addUserScript(userScript)
        }

        let config = WKWebViewConfiguration()
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.isUserInteractionEnabled = zoomable
        webView.scrollView.isScrollEnabled = zoomable
        webView.scrollView.bounces = zoomable
        webView.scrollView.pinchGestureRecognizer?.isEnabled = zoomable
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onHeightChange = onHeightChange
        context.coordinator.onError = onError

        let signature = "\(isDark ? "D" : "L")|\(zoomable ? "Z" : "F")|\(code)"
        guard context.coordinator.lastLoadedSignature != signature else { return }
        context.coordinator.lastLoadedSignature = signature

        let html = MermaidRuntimeLoader.buildHTML(code: code, isDark: isDark, zoomable: zoomable)
        webView.loadHTMLString(html, baseURL: nil)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "mermaidBridge")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onHeightChange: (CGFloat) -> Void
        var onError: (String) -> Void
        var lastLoadedSignature: String?

        init(onHeightChange: @escaping (CGFloat) -> Void, onError: @escaping (String) -> Void) {
            self.onHeightChange = onHeightChange
            self.onError = onError
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else { return }
            DispatchQueue.main.async {
                if type == "rendered", let h = dict["height"] as? Double {
                    self.onHeightChange(CGFloat(h))
                } else if type == "error", let msg = dict["message"] as? String {
                    self.onError(msg)
                }
            }
        }
    }
}
