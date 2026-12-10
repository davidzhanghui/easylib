import SwiftUI
import UIKit

// MARK: - 行内公式解析（$...$ 与 \(...\)）

struct ChatInlineSegment: Identifiable, Equatable {
    let id: Int
    let isMath: Bool
    let content: String
}

enum ChatInlineMathParser {
    /// 把一行文本拆成「普通文本 / 行内公式」片段。
    /// 只把明确带定界符的写法当作公式，避免把普通文本里的 `$`（如价格）误判。
    static func split(_ raw: String) -> [ChatInlineSegment] {
        var segments: [ChatInlineSegment] = []
        var buffer = ""
        var idx = raw.startIndex
        var nextID = 0

        func flushBuffer() {
            if !buffer.isEmpty {
                segments.append(ChatInlineSegment(id: nextID, isMath: false, content: buffer))
                nextID += 1
                buffer = ""
            }
        }

        while idx < raw.endIndex {
            let ch = raw[idx]

            // \( ... \)
            if ch == "\\", raw.index(after: idx) < raw.endIndex, raw[raw.index(after: idx)] == "(" {
                let bodyStart = raw.index(idx, offsetBy: 2)
                if let closeRange = raw.range(of: "\\)", range: bodyStart..<raw.endIndex) {
                    let body = String(raw[bodyStart..<closeRange.lowerBound])
                    if isPlausibleMath(body) {
                        flushBuffer()
                        segments.append(ChatInlineSegment(id: nextID, isMath: true, content: body))
                        nextID += 1
                        idx = closeRange.upperBound
                        continue
                    }
                }
            }

            // $ ... $ / $$ ... $$
            if ch == "$" {
                let isDouble = raw.index(after: idx) < raw.endIndex && raw[raw.index(after: idx)] == "$"
                let delimiterLen = isDouble ? 2 : 1
                let bodyStart = raw.index(idx, offsetBy: delimiterLen)
                let delimiter = isDouble ? "$$" : "$"

                if bodyStart < raw.endIndex,
                   let closeRange = raw.range(of: delimiter, range: bodyStart..<raw.endIndex),
                   closeRange.lowerBound > bodyStart {
                    let body = String(raw[bodyStart..<closeRange.lowerBound])
                    // 单 $ 定界符要求紧贴内容，避免 `$5 和 $10` 这类误判
                    let opensTight = !(body.first == " " || body.first == "\t")
                    if opensTight && isPlausibleMath(body) {
                        flushBuffer()
                        segments.append(ChatInlineSegment(id: nextID, isMath: true, content: body))
                        nextID += 1
                        idx = closeRange.upperBound
                        continue
                    }
                }
            }

            buffer.append(ch)
            idx = raw.index(after: idx)
        }

        flushBuffer()
        return segments
    }

    /// 粗略校验：排除空内容、纯数字、以及明显是金额/价格的写法（如 `$5 和 $10`）。
    private static func isPlausibleMath(_ body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 1200 else { return false }

        // 纯数字（如 $5、$1,000）不视为公式
        if trimmed.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) { return false }

        // 含空格则要求出现明确的 LaTeX 命令或数学结构，否则大概率是普通文本被两个 $ 夹住
        if trimmed.contains(" ") {
            let hasLatexCommand = trimmed.contains("\\")
            let hasStructure = trimmed.contains(where: { $0 == "^" || $0 == "_" || $0 == "{" || $0 == "}" || $0 == "=" })
            guard hasLatexCommand || hasStructure else { return false }
        }

        // 没有任何数学/字母符号的不视为公式
        let hasMathSignal = trimmed.contains(where: { ch in
            ch.isLetter || ch == "\\" || ch == "^" || ch == "_" || ch == "=" || ch == "+"
                || ch == "-" || ch == "*" || ch == "/" || ch == "{" || ch == "}"
        })
        return hasMathSignal
    }
}

// MARK: - 行内公式流式布局

/// 把文本与行内公式拼成可自动换行的行。
struct ChatInlineMathFlow: View {
    let segments: [ChatInlineSegment]
    let fontSize: CGFloat
    let weight: Font.Weight
    let colorScheme: ColorScheme
    var design: Font.Design = .default

    private var isDark: Bool { colorScheme == .dark }

    private var rows: [[ChatInlineSegment]] {
        var result: [[ChatInlineSegment]] = [[]]
        for segment in segments {
            // 文本中的换行符作为强制断行
            if !segment.isMath {
                let parts = segment.content.components(separatedBy: "\n")
                for (i, part) in parts.enumerated() {
                    if i > 0 { result.append([]) }
                    if !part.isEmpty {
                        result[result.count - 1].append(
                            ChatInlineSegment(id: segment.id * 100 + i, isMath: false, content: part)
                        )
                    }
                }
            } else {
                result[result.count - 1].append(segment)
            }
        }
        return result.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(row) { segment in
                        if segment.isMath {
                            ChatInlineMathImage(
                                latex: segment.content,
                                fontSize: fontSize + 1,
                                isDark: isDark
                            )
                            .padding(.horizontal, 1.5)
                        } else {
                            Text(markdownText(segment.content))
                                .font(.system(size: fontSize, weight: weight, design: design))
                                .lineSpacing(3.5)
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func markdownText(_ raw: String) -> AttributedString {
        guard let attr = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return AttributedString(raw)
        }
        var result = attr
        for run in result.runs {
            if let presentation = run.inlinePresentationIntent, presentation.contains(.code) {
                result[run.range].font = .system(size: fontSize - 1, design: .monospaced)
                result[run.range].backgroundColor = isDark
                    ? Color.white.opacity(0.11)
                    : Color(red: 0.937, green: 0.914, blue: 0.871)
            }
        }
        return result
    }
}

// MARK: - 单个行内公式

private struct ChatInlineMathImage: View {
    let latex: String
    let fontSize: CGFloat
    let isDark: Bool

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .interpolation(.high)
            } else if failed {
                Text(latex)
                    .font(.system(size: fontSize - 1, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                Text(latex)
                    .font(.system(size: fontSize - 1, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .opacity(0.55)
            }
        }
        .task(id: taskID) {
            if let cached = ChatMathRenderService.shared.cachedImage(
                latex: latex, displayMode: false, fontSize: fontSize, isDark: isDark
            ) {
                image = cached
                failed = false
                return
            }
            let rendered = await ChatMathRenderService.shared.render(
                latex: latex, displayMode: false, fontSize: fontSize, isDark: isDark
            )
            image = rendered
            failed = rendered == nil
        }
    }

    private var taskID: String { "\(latex)|\(isDark ? "D" : "L")|\(Int(fontSize.rounded()))" }
}
