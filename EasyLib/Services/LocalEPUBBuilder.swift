import Foundation

struct LocalEPUBChapter: Equatable {
    let id: String
    let title: String
    let bodyHTML: String
}

struct LocalEPUBDocument: Equatable {
    let identifier: String
    let title: String
    let subtitle: String?
    let author: String
    let publishedAt: String
    let sourceLabel: String?
    let webURL: String?
    let sourceURL: String?
    let chapters: [LocalEPUBChapter]
}

enum LocalEPUBBuilderError: LocalizedError {
    case emptyChapters
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .emptyChapters:
            return "无法生成空内容的阅读文档"
        case .encodingFailed:
            return "阅读文档 UTF-8 编码失败"
        }
    }
}

enum LocalEPUBBuilder {
    private struct ZipItem {
        let path: String
        let data: Data
    }

    static func build(document: LocalEPUBDocument) throws -> Data {
        guard !document.chapters.isEmpty else {
            throw LocalEPUBBuilderError.emptyChapters
        }

        let safeChapters = document.chapters.enumerated().map { index, chapter -> LocalEPUBChapter in
            let safeID = sanitizeIdentifier(chapter.id, fallback: "chapter-\(index + 1)")
            return LocalEPUBChapter(id: safeID, title: chapter.title, bodyHTML: chapter.bodyHTML)
        }

        var zipItems: [ZipItem] = []

        // 1. mimetype MUST be the first entry and stored uncompressed (method 0).
        zipItems.append(ZipItem(path: "mimetype", data: Data("application/epub+zip".utf8)))

        // 2. META-INF/container.xml
        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        zipItems.append(ZipItem(path: "META-INF/container.xml", data: Data(containerXML.utf8)))

        // 3. OEBPS/style.css (theme-neutral so EasyLib's 4 eye-care themes control bg/text colors)
        let styleCSS = """
        body {
          font-family: -apple-system, "PingFang SC", "Hiragino Sans GB", serif;
          line-height: 1.72;
          margin: 0;
          padding: 0 2px 24px 2px;
          word-break: break-word;
        }
        h1 {
          font-size: 1.45em;
          line-height: 1.32;
          margin: 0.2em 0 0.45em 0;
          font-weight: 600;
        }
        h2 {
          font-size: 1.18em;
          line-height: 1.38;
          margin: 1.25em 0 0.45em 0;
          font-weight: 600;
          border-bottom: 1px solid rgba(128, 128, 128, 0.22);
          padding-bottom: 0.2em;
        }
        h3 {
          font-size: 1.04em;
          line-height: 1.42;
          margin: 1.0em 0 0.35em 0;
          font-weight: 600;
        }
        p {
          margin: 0.65em 0;
        }
        ul, ol {
          margin: 0.55em 0;
          padding-left: 1.35em;
        }
        li {
          margin: 0.38em 0;
        }
        blockquote {
          margin: 0.85em 0;
          padding: 0.5em 0.9em;
          border-left: 3px solid rgba(204, 120, 92, 0.72);
          background: rgba(128, 128, 128, 0.08);
          border-radius: 4px;
        }
        .doc-meta {
          font-size: 0.86em;
          opacity: 0.72;
          margin: 0 0 1.0em 0;
          padding-bottom: 0.65em;
          border-bottom: 1px solid rgba(128, 128, 128, 0.22);
        }
        .doc-subtitle {
          font-size: 0.96em;
          opacity: 0.82;
          margin: 0.2em 0 0.55em 0;
        }
        .entry-card, .el-doc-card {
          margin: 1.0em 0;
          padding: 0.78em 0.88em;
          border: 1px solid rgba(120, 100, 80, 0.16);
          border-radius: 12px;
          background: rgba(255, 255, 255, 0.52);
        }
        .el-doc-lead {
          background: rgba(204, 120, 92, 0.065);
          border-left: 3.5px solid #b85a3a;
        }
        .entry-title, .el-doc-title {
          font-size: 1.07em;
          font-weight: 700;
          color: #141413;
          margin: 0 0 0.35em 0;
          line-height: 1.42;
        }
        .entry-meta, .el-doc-meta {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          gap: 6px;
          font-size: 0.8em;
          color: #8a5a2b;
          margin: 0 0 0.5em 0;
        }
        .el-doc-source {
          display: inline-block;
          color: #236b63;
          background: rgba(35, 107, 99, 0.10);
          padding: 2px 8px;
          border-radius: 999px;
          font-weight: 600;
        }
        .el-doc-time {
          color: #8a5a2b;
        }
        .el-doc-body {
          color: #3f3b36;
          font-size: 0.96em;
          line-height: 1.72;
          margin: 0 0 0.45em 0;
        }
        .entry-links, .el-doc-links, .source-footer {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          gap: 8px;
          font-size: 0.84em;
          margin-top: 0.55em;
          padding-top: 0.5em;
          border-top: 1px solid rgba(120, 100, 80, 0.16);
        }
        .el-doc-link {
          display: inline-block;
          text-decoration: none;
          font-weight: 600;
          padding: 3px 10px;
          border-radius: 999px;
          color: #b85a3a;
          background: rgba(204, 120, 92, 0.12);
        }
        .el-doc-link-origin {
          color: #236b63;
          background: rgba(35, 107, 99, 0.10);
        }
        .el-doc-section-heading {
          border-left: 3.5px solid #b85a3a;
          padding-left: 10px;
          border-bottom: none;
          margin: 1.15em 0 0.6em 0;
        }
        .el-doc-quote {
          background: rgba(120, 100, 80, 0.07);
          border-left: 3px solid #b85a3a;
          border-radius: 8px;
          padding: 10px 12px;
        }
        .el-doc-flash-list {
          list-style: none;
          padding-left: 0;
          margin: 0;
        }
        .el-doc-flash-item {
          padding: 10px 0;
          border-bottom: 1px solid rgba(120, 100, 80, 0.16);
        }
        .el-doc-flash-title {
          color: #141413;
          font-weight: 600;
          text-decoration: none;
        }
        .source-footer {
          margin-top: 1.6em;
          padding-top: 0.8em;
        }
        .media-ref {
          font-size: 0.88em;
          opacity: 0.78;
          padding: 0.45em 0.7em;
          border: 1px dashed rgba(128, 128, 128, 0.35);
          border-radius: 6px;
        }
        a {
          color: #cc785c;
          text-decoration: underline;
        }
        pre, code {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-size: 0.9em;
        }
        pre {
          padding: 0.65em 0.8em;
          overflow-x: auto;
          background: rgba(128, 128, 128, 0.1);
          border-radius: 6px;
        }
        """
        zipItems.append(ZipItem(path: "OEBPS/style.css", data: Data(styleCSS.utf8)))

        // 4. OEBPS/content.opf
        let escapedTitle = xmlEscape(document.title)
        let escapedAuthor = xmlEscape(document.author)
        let escapedIdentifier = xmlEscape(document.identifier)
        let escapedDate = xmlEscape(document.publishedAt)

        var manifestLines: [String] = [
            "    <item id=\"style\" href=\"style.css\" media-type=\"text/css\"/>",
            "    <item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>",
            "    <item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>"
        ]
        var spineLines: [String] = []
        var navLines: [String] = []
        var ncxPoints: [String] = []

        for (index, chapter) in safeChapters.enumerated() {
            let href = "\(chapter.id).xhtml"
            let escapedChapTitle = xmlEscape(chapter.title)
            manifestLines.append("    <item id=\"\(chapter.id)\" href=\"\(href)\" media-type=\"application/xhtml+xml\"/>")
            spineLines.append("    <itemref idref=\"\(chapter.id)\"/>")
            navLines.append("      <li><a href=\"\(href)\">\(escapedChapTitle)</a></li>")
            ncxPoints.append("""
                <navPoint id="navPoint-\(index + 1)" playOrder="\(index + 1)">
                  <navLabel><text>\(escapedChapTitle)</text></navLabel>
                  <content src="\(href)"/>
                </navPoint>
            """)
        }

        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="BookId" xml:lang="zh-CN">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="BookId">\(escapedIdentifier)</dc:identifier>
            <dc:title>\(escapedTitle)</dc:title>
            <dc:creator>\(escapedAuthor)</dc:creator>
            <dc:language>zh-CN</dc:language>
            <dc:date>\(escapedDate)</dc:date>
            <meta property="dcterms:modified">\(xmlEscape(isoTimestampNow()))</meta>
          </metadata>
          <manifest>
        \(manifestLines.joined(separator: "\n"))
          </manifest>
          <spine toc="ncx">
        \(spineLines.joined(separator: "\n"))
          </spine>
        </package>
        """
        zipItems.append(ZipItem(path: "OEBPS/content.opf", data: Data(opfXML.utf8)))

        // 5. OEBPS/nav.xhtml
        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh-CN" lang="zh-CN">
        <head>
          <meta charset="utf-8"/>
          <title>目录</title>
          <link rel="stylesheet" type="text/css" href="style.css"/>
        </head>
        <body>
          <nav epub:type="toc" id="toc">
            <h1>目录</h1>
            <ol>
        \(navLines.joined(separator: "\n"))
            </ol>
          </nav>
        </body>
        </html>
        """
        zipItems.append(ZipItem(path: "OEBPS/nav.xhtml", data: Data(navXHTML.utf8)))

        // 6. OEBPS/toc.ncx
        let tocNCX = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <head>
            <meta name="dtb:uid" content="\(escapedIdentifier)"/>
            <meta name="dtb:depth" content="1"/>
            <meta name="dtb:totalPageCount" content="0"/>
            <meta name="dtb:maxPageNumber" content="0"/>
          </head>
          <docTitle><text>\(escapedTitle)</text></docTitle>
          <navMap>
        \(ncxPoints.joined(separator: "\n"))
          </navMap>
        </ncx>
        """
        zipItems.append(ZipItem(path: "OEBPS/toc.ncx", data: Data(tocNCX.utf8)))

        // 7. OEBPS/<chapter>.xhtml
        for (index, chapter) in safeChapters.enumerated() {
            let escapedChapTitle = xmlEscape(chapter.title)
            var headerBlock = ""
            if index == 0 {
                var metaParts: [String] = []
                if !document.author.isEmpty { metaParts.append(xmlEscape(document.author)) }
                if !document.publishedAt.isEmpty { metaParts.append(xmlEscape(document.publishedAt)) }
                if let label = document.sourceLabel, !label.isEmpty { metaParts.append(xmlEscape(label)) }
                let subtitleHTML: String = {
                    guard let subtitle = document.subtitle, !subtitle.isEmpty else { return "" }
                    return "<p class=\"doc-subtitle\">\(xmlEscape(subtitle))</p>\n"
                }()
                headerBlock = """
                  <h1>\(escapedTitle)</h1>
                  \(subtitleHTML)<p class="doc-meta">\(metaParts.joined(separator: " · "))</p>
                """
            } else {
                headerBlock = "  <h1>\(escapedChapTitle)</h1>"
            }

            let footerBlock: String
            if index == safeChapters.count - 1 {
                footerBlock = buildFooterLinksHTML(webURL: document.webURL, sourceURL: document.sourceURL)
            } else {
                footerBlock = ""
            }

            let xhtml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE html>
            <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN" lang="zh-CN">
            <head>
              <meta charset="utf-8"/>
              <title>\(escapedChapTitle)</title>
              <link rel="stylesheet" type="text/css" href="style.css"/>
            </head>
            <body>
            \(headerBlock)
            \(chapter.bodyHTML)
            \(footerBlock)
            </body>
            </html>
            """
            zipItems.append(ZipItem(path: "OEBPS/\(chapter.id).xhtml", data: Data(xhtml.utf8)))
        }

        return encodeStoredZip(items: zipItems)
    }

    static func buildToTemporaryFile(document: LocalEPUBDocument, suggestedFileName: String) throws -> URL {
        let data = try build(document: document)
        let safeName = sanitizeIdentifier(
            (suggestedFileName as NSString).deletingPathExtension,
            fallback: "article"
        )
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName)-\(UUID().uuidString).epub")
        try data.write(to: tempURL, options: .atomic)
        return tempURL
    }

    private static func buildFooterLinksHTML(webURL: String?, sourceURL: String?) -> String {
        var links: [String] = []
        if let webURL = sanitizeSafeLinkURL(webURL) {
            links.append("<a class=\"el-doc-link el-doc-link-aihot\" href=\"\(xmlEscape(webURL))\">在浏览器打开阅读页</a>")
        }
        if let sourceURL = sanitizeSafeLinkURL(sourceURL), sourceURL != webURL {
            links.append("<a class=\"el-doc-link el-doc-link-origin\" href=\"\(xmlEscape(sourceURL))\">查看原文出处</a>")
        }
        guard !links.isEmpty else { return "" }
        return "<div class=\"source-footer\">\(links.joined(separator: " "))</div>"
    }

    // MARK: - HTML Sanitization & XML Escaping

    static func xmlEscape(_ text: String) -> String {
        stripControlCharacters(text)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func sanitizeSafeLinkURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              components.host != nil else {
            return nil
        }
        return trimmed
    }

    /// Sanitizes third-party RSS/Atom HTML fragments for safe offline reading:
    /// strips active tags/handlers/javascript URLs and replaces remote `<img>` tags
    /// with lightweight text links so no external image downloads happen.
    static func sanitizeHTMLFragment(_ rawHTML: String) -> String {
        var html = stripControlCharacters(rawHTML)

        // 1. Strip dangerous block elements including their content.
        for tag in ["script", "style", "iframe", "object", "noscript", "svg"] {
            html = html.replacingOccurrences(
                of: "(?is)<\(tag)\\b[^>]*>.*?</\(tag)>",
                with: "",
                options: .regularExpression
            )
            html = html.replacingOccurrences(
                of: "(?is)<\(tag)\\b[^>]*/?>",
                with: "",
                options: .regularExpression
            )
        }
        html = html.replacingOccurrences(
            of: "(?is)<embed\\b[^>]*/?>",
            with: "",
            options: .regularExpression
        )

        // 2. Replace <img> tags with lightweight text references (zero external image downloads).
        html = replaceImageTagsWithLinks(in: html)

        // 3. Remove inline event handlers (on*="...", on*='...', on*=value) and javascript:/vbscript:/data: href/src.
        html = html.replacingOccurrences(
            of: "(?is)\\s+on[a-z0-9_-]+\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)",
            with: "",
            options: .regularExpression
        )
        html = html.replacingOccurrences(
            of: "(?is)\\b(href|src)\\s*=\\s*\"\\s*(?:javascript|vbscript|data):[^\"]*\"",
            with: "$1=\"#\"",
            options: .regularExpression
        )
        html = html.replacingOccurrences(
            of: "(?is)\\b(href|src)\\s*=\\s*'\\s*(?:javascript|vbscript|data):[^']*'",
            with: "$1='#'",
            options: .regularExpression
        )

        // 4. Normalize HTML void tags to valid XHTML self-closing form.
        html = html.replacingOccurrences(
            of: "(?i)<br(\\s*[^>/]*)(?<!/)>",
            with: "<br$1/>",
            options: .regularExpression
        )
        html = html.replacingOccurrences(
            of: "(?i)<hr(\\s*[^>/]*)(?<!/)>",
            with: "<hr$1/>",
            options: .regularExpression
        )

        // 5. Remove leftover HTML comments to keep XHTML clean.
        html = html.replacingOccurrences(
            of: "(?s)<!--.*?-->",
            with: "",
            options: .regularExpression
        )

        return html.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceImageTagsWithLinks(in html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<img\\b([^>]*)/?>", options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return html
        }
        let nsHTML = html as NSString
        let matches = regex.matches(in: html, options: [], range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return html }

        var result = html
        for match in matches.reversed() {
            let attrRange = match.range(at: 1)
            let attrs = attrRange.location != NSNotFound ? nsHTML.substring(with: attrRange) : ""
            let src = extractHTMLAttribute("src", from: attrs)
            let alt = extractHTMLAttribute("alt", from: attrs)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (alt?.isEmpty == false) ? xmlEscape(alt!) : "查看原图"

            let replacement: String
            if let safeSrc = sanitizeSafeLinkURL(src) {
                replacement = "<p class=\"media-ref\">[图片：<a href=\"\(xmlEscape(safeSrc))\">\(label)</a>]</p>"
            } else if let alt, !alt.isEmpty {
                replacement = "<p class=\"media-ref\">[图片：\(xmlEscape(alt))]</p>"
            } else {
                replacement = ""
            }

            if let swiftRange = Range(match.range, in: result) {
                result.replaceSubrange(swiftRange, with: replacement)
            }
        }
        return result
    }

    private static func extractHTMLAttribute(_ name: String, from attributes: String) -> String? {
        let pattern = "(?is)\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: attributes, options: [], range: NSRange(location: 0, length: (attributes as NSString).length)) else {
            return nil
        }
        let nsAttrs = attributes as NSString
        for group in 1...3 {
            let range = match.range(at: group)
            if range.location != NSNotFound {
                return nsAttrs.substring(with: range)
            }
        }
        return nil
    }

    private static func sanitizeIdentifier(_ raw: String, fallback: String) -> String {
        let filtered = raw.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                return Character(scalar)
            }
            return "-"
        }
        let collapsed = String(filtered)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return collapsed.isEmpty ? fallback : String(collapsed.prefix(64))
    }

    private static func stripControlCharacters(_ input: String) -> String {
        let scalars = input.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v == 0x09 || v == 0x0A || v == 0x0D || v >= 0x20
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func isoTimestampNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }

    // MARK: - Minimal Stored ZIP Writer (Method 0 + UTF-8 flag + IEEE CRC32)

    private static func encodeStoredZip(items: [ZipItem]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for item in items {
            let nameData = Data(item.path.utf8)
            let fileData = item.data
            let crc = crc32(fileData)
            let localOffset = UInt32(archive.count)
            let size = UInt32(fileData.count)
            let flags: UInt16 = 0x0800 // UTF-8 filename

            // Local file header (30 bytes)
            archive.appendLE32(0x04034b50)
            archive.appendLE16(20) // version needed to extract
            archive.appendLE16(flags)
            archive.appendLE16(0) // method: STORE
            archive.appendLE16(0) // mod time
            archive.appendLE16(0) // mod date
            archive.appendLE32(crc)
            archive.appendLE32(size)
            archive.appendLE32(size)
            archive.appendLE16(UInt16(nameData.count))
            archive.appendLE16(0) // extra length
            archive.append(nameData)
            archive.append(fileData)

            // Central directory file header (46 bytes)
            centralDirectory.appendLE32(0x02014b50)
            centralDirectory.appendLE16(20) // version made by
            centralDirectory.appendLE16(20) // version needed
            centralDirectory.appendLE16(flags)
            centralDirectory.appendLE16(0) // method: STORE
            centralDirectory.appendLE16(0) // mod time
            centralDirectory.appendLE16(0) // mod date
            centralDirectory.appendLE32(crc)
            centralDirectory.appendLE32(size)
            centralDirectory.appendLE32(size)
            centralDirectory.appendLE16(UInt16(nameData.count))
            centralDirectory.appendLE16(0) // extra length
            centralDirectory.appendLE16(0) // comment length
            centralDirectory.appendLE16(0) // disk number start
            centralDirectory.appendLE16(0) // internal attrs
            centralDirectory.appendLE32(0) // external attrs
            centralDirectory.appendLE32(localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        let entryCount = UInt16(items.count)

        archive.append(centralDirectory)

        // End of central directory record (22 bytes)
        archive.appendLE32(0x06054b50)
        archive.appendLE16(0) // disk number
        archive.appendLE16(0) // start disk
        archive.appendLE16(entryCount)
        archive.appendLE16(entryCount)
        archive.appendLE32(cdSize)
        archive.appendLE32(cdOffset)
        archive.appendLE16(0) // comment length

        return archive
    }

    private static let crc32Table: [UInt32] = {
        (0..<256).map { i in
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func appendLE16(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE32(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
