import Foundation

struct TXTChapter: Identifiable, Hashable {
    let index: Int
    let title: String
    let content: String

    var id: Int { index }
}

struct TXTBookData {
    let title: String
    let chapters: [TXTChapter]
    let toc: [TOCItem]
}

enum TXTParser {
    private static let maxCharsPerVirtualSection = 6_000
    private static let maxCharsPerChapter = 15_000

    private static let chapterRegex: NSRegularExpression = {
        let pattern = #"^[ \t\u3000]*(?:(?:正文[ \t\u3000]*|正文卷[ \t\u3000]*|【|\[|（|\()?(?:第[零〇一二三四五六七八九十百千万两0-9]{1,10}[章节回卷集部篇幕][^\r\n]{0,45}|卷[零〇一二三四五六七八九十百千万0-9]{1,6}[ \t\u3000:：·\-][^\r\n]{0,40})|(?:[序引楔尾][言子声]|前[言记]|后记|楔子|尾声|番外|外传|终章|大结局)[^\r\n]{0,30}|(?:Chapter|CHAPTER|Part|PART|Section|SECTION)\s+[0-9IVXLC]+[^\r\n]{0,50}|(?:Prologue|PROLOGUE|Epilogue|EPILOGUE)[^\r\n]{0,30})[ \t\u3000]*$"#
        return try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }()

    static func decodeText(from data: Data) -> String {
        guard !data.isEmpty else { return "" }

        // 1. UTF-8 BOM
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            let body = data.dropFirst(3)
            if let str = String(data: body, encoding: .utf8) {
                return sanitizeText(str)
            }
            return sanitizeText(String(decoding: body, as: UTF8.self))
        }

        // 2. UTF-16 LE / BE BOM
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let str = String(data: data, encoding: .utf16) {
            return sanitizeText(str)
        }

        // 3. UTF-32 BOM
        if data.starts(with: [0xFF, 0xFE, 0x00, 0x00]) || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]),
           let str = String(data: data, encoding: .utf32) {
            return sanitizeText(str)
        }

        // 4. Strict UTF-8
        if let str = String(data: data, encoding: .utf8) {
            return sanitizeText(str)
        }

        // 5. Strict GB18030 (superset of GBK & GB2312)
        let gb18030Raw = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        let gb18030 = String.Encoding(rawValue: gb18030Raw)
        if let str = String(data: data, encoding: gb18030) {
            return sanitizeText(str)
        }

        // 6. Strict Big5 (Traditional Chinese)
        let big5Raw = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        )
        let big5 = String.Encoding(rawValue: big5Raw)
        if let str = String(data: data, encoding: big5) {
            return sanitizeText(str)
        }

        // 7. Heuristic detection on first 64KB sample for files with occasional corrupted bytes
        let sample = data.prefix(65_536)
        if looksLikeUTF8WithErrors(sample) {
            return sanitizeText(String(decoding: data, as: UTF8.self))
        }

        // 8. Chunked fault-tolerant GB18030 decode (recovers 99.9%+ Chinese text even when stray bad bytes exist)
        let recoveredGB = decodeLossyByChunks(data: data, encoding: gb18030)
        if !recoveredGB.isEmpty {
            return sanitizeText(recoveredGB)
        }

        // 9. NSString fallback
        var converted: NSString?
        let options: [StringEncodingDetectionOptionsKey: Any] = [
            .suggestedEncodingsKey: [gb18030Raw, String.Encoding.utf8.rawValue, big5Raw],
            .allowLossyKey: true
        ]
        if NSString.stringEncoding(
            for: data,
            encodingOptions: options,
            convertedString: &converted,
            usedLossyConversion: nil
        ) != 0, let str = converted as String? {
            return sanitizeText(str)
        }

        return sanitizeText(String(decoding: data, as: UTF8.self))
    }

    static func estimateChapterCount(fileURL: URL) -> Int {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? Int64 else {
            return 1
        }
        return max(Int(size / 12_000), 1)
    }

    static func parse(fileURL: URL, fallbackTitle: String? = nil) throws -> TXTBookData {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        let text = decodeText(from: data)
        let title = fallbackTitle ?? fileURL.deletingPathExtension().lastPathComponent
        return parse(text: text, title: title)
    }

    static func parse(text: String, title: String) -> TXTBookData {
        let cleaned = sanitizeText(text)
        let trimmedAll = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else {
            let emptyChapter = TXTChapter(index: 0, title: title, content: "（该文本文件暂无可读文字内容）")
            return TXTBookData(
                title: title,
                chapters: [emptyChapter],
                toc: [TOCItem(id: "txt-0", title: title, chapterIndex: 0)]
            )
        }

        let nsText = cleaned as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = chapterRegex.matches(in: cleaned, options: [], range: fullRange)

        var chapters: [TXTChapter] = []

        if matches.count >= 2 {
            chapters.reserveCapacity(matches.count + 1)

            let firstLocation = matches[0].range.location
            if firstLocation > 0 {
                let preamble = nsText.substring(with: NSRange(location: 0, length: firstLocation))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if preamble.utf16.count > 20 {
                    appendSplitIfOversized(title: "前言", content: preamble, into: &chapters)
                }
            }

            for i in 0..<matches.count {
                let matchRange = matches[i].range
                let chapterTitle = nsText.substring(with: matchRange)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let bodyStart = matchRange.location + matchRange.length
                let bodyEnd = (i + 1 < matches.count) ? matches[i + 1].range.location : nsText.length
                let bodyLength = max(bodyEnd - bodyStart, 0)
                let body = nsText.substring(with: NSRange(location: bodyStart, length: bodyLength))
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                appendSplitIfOversized(
                    title: chapterTitle.isEmpty ? "第 \(chapters.count + 1) 章" : chapterTitle,
                    content: body,
                    into: &chapters
                )
            }
        } else {
            chapters = splitIntoVirtualSections(text: cleaned, maxCharsPerSection: maxCharsPerVirtualSection)
        }

        if chapters.isEmpty {
            chapters = [TXTChapter(index: 0, title: title, content: trimmedAll)]
        }

        let toc = chapters.map { chapter in
            TOCItem(
                id: "txt-\(chapter.index)",
                title: chapter.title,
                chapterIndex: chapter.index,
                anchor: nil,
                level: 0
            )
        }

        return TXTBookData(title: title, chapters: chapters, toc: toc)
    }

    static func renderChapterHTML(_ chapter: TXTChapter) -> String {
        let escapedTitle = escapeHTML(chapter.title)
        let paragraphs = chapter.content
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let bodyHTML: String
        if paragraphs.isEmpty {
            bodyHTML = "<p>（本章暂无内容）</p>"
        } else {
            bodyHTML = paragraphs
                .map { "<p>\(escapeHTML($0))</p>" }
                .joined(separator: "\n")
        }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
        <title>\(escapedTitle)</title>
        <style>
          h1.easylib-chapter-title {
            font-size: 1.35em;
            font-weight: 600;
            line-height: 1.45;
            margin: 0.4em 0 1.2em 0;
            text-indent: 0 !important;
          }
          p {
            text-indent: 2em;
            margin: 0 0 0.9em 0;
          }
        </style>
        </head>
        <body>
          <h1 class="easylib-chapter-title">\(escapedTitle)</h1>
          \(bodyHTML)
        </body>
        </html>
        """
    }

    // MARK: - Oversized Chapter & Ultra-Long Line Splitting

    private static func appendSplitIfOversized(title: String, content: String, into chapters: inout [TXTChapter]) {
        if content.utf16.count <= maxCharsPerChapter {
            chapters.append(TXTChapter(index: chapters.count, title: title, content: content))
            return
        }

        let parts = splitIntoVirtualSections(text: content, maxCharsPerSection: maxCharsPerChapter)
        for (offset, part) in parts.enumerated() {
            let partTitle = parts.count > 1 ? "\(title) (\(offset + 1)/\(parts.count))" : title
            chapters.append(TXTChapter(index: chapters.count, title: partTitle, content: part.content))
        }
    }

    private static func splitIntoVirtualSections(text: String, maxCharsPerSection: Int) -> [TXTChapter] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.utf16.count <= maxCharsPerSection {
            return [TXTChapter(index: 0, title: "正文", content: trimmed)]
        }

        let rawLines = trimmed.components(separatedBy: "\n")
        var sections: [TXTChapter] = []
        var buffer = ""
        var bufferLen = 0

        func flushBuffer() {
            let clean = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                let index = sections.count
                sections.append(TXTChapter(index: index, title: "第 \(index + 1) 节", content: clean))
            }
            buffer = ""
            bufferLen = 0
        }

        for line in rawLines {
            let lineLen = line.utf16.count
            // Handle degenerate ultra-long lines with no newlines (e.g. 500K chars on one line)
            if lineLen > maxCharsPerSection {
                flushBuffer()
                let pieces = splitUltraLongLine(line, maxChars: maxCharsPerSection)
                for piece in pieces {
                    let index = sections.count
                    sections.append(TXTChapter(index: index, title: "第 \(index + 1) 节", content: piece))
                }
                continue
            }

            if bufferLen > 0 && (bufferLen + lineLen + 1) > maxCharsPerSection {
                flushBuffer()
                buffer = line
                bufferLen = lineLen
            } else {
                if bufferLen > 0 {
                    buffer += "\n"
                    bufferLen += 1
                }
                buffer += line
                bufferLen += lineLen
            }
        }

        flushBuffer()
        return sections
    }

    private static func splitUltraLongLine(_ line: String, maxChars: Int) -> [String] {
        let ns = line as NSString
        let total = ns.length
        var result: [String] = []
        var start = 0
        let breakPunctuation = CharacterSet(charactersIn: "。！？；.!?;")

        while start < total {
            let remaining = total - start
            if remaining <= maxChars {
                let tail = ns.substring(with: NSRange(location: start, length: remaining))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty { result.append(tail) }
                break
            }

            // Try to break cleanly near sentence-ending punctuation within the last 20% of the window
            let nominalEnd = start + maxChars
            let searchWindowStart = max(start + Int(Double(maxChars) * 0.8), start)
            let windowRange = NSRange(location: searchWindowStart, length: nominalEnd - searchWindowStart)
            let foundRange = ns.rangeOfCharacter(from: breakPunctuation, options: .backwards, range: windowRange)

            let cutEnd: Int
            if foundRange.location != NSNotFound {
                cutEnd = foundRange.location + foundRange.length
            } else {
                let composedRange = ns.rangeOfComposedCharacterSequence(at: nominalEnd - 1)
                cutEnd = max(composedRange.location + composedRange.length, start + 1)
            }

            let slice = ns.substring(with: NSRange(location: start, length: cutEnd - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !slice.isEmpty {
                result.append(slice)
            }
            start = cutEnd
        }

        return result
    }

    // MARK: - Fault-Tolerant Encoding Helpers

    private static func looksLikeUTF8WithErrors(_ sample: Data) -> Bool {
        let bytes = Array(sample)
        var i = 0
        var validMultiByte = 0
        var invalidMultiByte = 0

        while i < bytes.count {
            let b = bytes[i]
            if b < 0x80 {
                i += 1
            } else if (b & 0xE0) == 0xC0, i + 1 < bytes.count, (bytes[i + 1] & 0xC0) == 0x80 {
                validMultiByte += 1
                i += 2
            } else if (b & 0xF0) == 0xE0, i + 2 < bytes.count,
                      (bytes[i + 1] & 0xC0) == 0x80, (bytes[i + 2] & 0xC0) == 0x80 {
                validMultiByte += 1
                i += 3
            } else if (b & 0xF8) == 0xF0, i + 3 < bytes.count,
                      (bytes[i + 1] & 0xC0) == 0x80, (bytes[i + 2] & 0xC0) == 0x80, (bytes[i + 3] & 0xC0) == 0x80 {
                validMultiByte += 1
                i += 4
            } else {
                invalidMultiByte += 1
                i += 1
            }
        }

        let total = validMultiByte + invalidMultiByte
        guard total > 0 else { return true }
        return Double(validMultiByte) / Double(total) > 0.85
    }

    private static func decodeLossyByChunks(data: Data, encoding: String.Encoding) -> String {
        let chunkSize = 65_536
        var result = ""
        result.reserveCapacity(data.count / 2)
        var offset = 0

        while offset < data.count {
            var end = min(offset + chunkSize, data.count)
            // Try to split on newline boundary so we don't bisect a 2-byte GB18030 character
            if end < data.count {
                let lookbackLimit = max(offset + chunkSize - 512, offset)
                var nlPos = end - 1
                while nlPos >= lookbackLimit {
                    if data[nlPos] == 0x0A {
                        end = nlPos + 1
                        break
                    }
                    nlPos -= 1
                }
            }

            let chunk = data.subdata(in: offset..<end)
            if let decoded = String(data: chunk, encoding: encoding) {
                result += decoded
            } else {
                result += decodeChunkLineByLine(chunk, encoding: encoding)
            }
            offset = end
        }

        return result
    }

    private static func decodeChunkLineByLine(_ chunk: Data, encoding: String.Encoding) -> String {
        var out = ""
        var start = 0
        for idx in 0..<chunk.count {
            if chunk[idx] == 0x0A || idx == chunk.count - 1 {
                let lineData = chunk.subdata(in: start..<(idx + 1))
                if let lineStr = String(data: lineData, encoding: encoding) {
                    out += lineStr
                } else {
                    out += decodeCorruptedLine(lineData, encoding: encoding)
                }
                start = idx + 1
            }
        }
        return out
    }

    private static func decodeCorruptedLine(_ lineData: Data, encoding: String.Encoding) -> String {
        var out = ""
        var i = 0
        while i < lineData.count {
            let b = lineData[i]
            if b < 0x80 {
                out.append(Character(UnicodeScalar(b)))
                i += 1
            } else if i + 1 < lineData.count,
                      let ch = String(data: lineData.subdata(in: i..<(i + 2)), encoding: encoding) {
                out += ch
                i += 2
            } else if i + 3 < lineData.count,
                      let ch = String(data: lineData.subdata(in: i..<(i + 4)), encoding: encoding) {
                out += ch
                i += 4
            } else {
                // Skip isolated corrupt byte
                i += 1
            }
        }
        return out
    }

    private static func sanitizeText(_ text: String) -> String {
        var cleaned = text
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Remove NUL and non-printable control chars (except \n and \t) that can break WebKit/NSString
        if cleaned.unicodeScalars.contains(where: { isIllegalControlScalar($0) }) {
            let filtered = cleaned.unicodeScalars.filter { !isIllegalControlScalar($0) }
            cleaned = String(String.UnicodeScalarView(filtered))
        }
        return cleaned
    }

    private static func isIllegalControlScalar(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        if v == 0x09 || v == 0x0A { return false }
        return v < 0x20 || v == 0x7F
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
