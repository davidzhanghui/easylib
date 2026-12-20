import CryptoKit
import Foundation

enum RSSFeedParser {
    static func isLikelyRSSURL(_ urlString: String) -> Bool {
        guard let components = URLComponents(string: urlString),
              let host = components.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if host.contains("rsshub") || host.contains("hnrss") || host.hasPrefix("feeds.") {
            return true
        }
        let path = components.path.lowercased()
        if path.hasSuffix(".xml") || path.hasSuffix(".rss") || path.hasSuffix(".atom") {
            return true
        }
        let segments = path.split(separator: "/")
        if segments.contains(where: { $0 == "feed" || $0 == "feeds" || $0 == "rss" || $0 == "rss2" || $0 == "rsshub" || $0 == "atom" }) {
            return true
        }
        if let queryItems = components.queryItems {
            for item in queryItems {
                let name = item.name.lowercased()
                let value = item.value?.lowercased() ?? ""
                if name == "rss" && value != "false" && value != "0" {
                    return true
                }
                if (name == "format" || name == "type" || name == "feed" || name == "output"),
                   value == "rss" || value == "rss2" || value == "atom" || value == "xml" {
                    return true
                }
            }
        }
        return false
    }

    static func looksLikeXMLFeed(data: Data, contentType: String?) -> Bool {
        if let ct = contentType?.lowercased(),
           ct.contains("rss") || ct.contains("atom") || ct.contains("xml") {
            return true
        }
        let prefixBytes = data.prefix(256)
        guard let prefix = String(data: prefixBytes, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            .lowercased() else {
            return false
        }
        return prefix.hasPrefix("<?xml")
            || prefix.hasPrefix("<rss")
            || prefix.hasPrefix("<feed")
            || prefix.hasPrefix("<rdf:rdf")
    }

    static func parse(data: Data, feedURL: String) throws -> RemoteLibraryCatalog {
        let delegate = XMLFeedDelegate()
        let firstParser = XMLParser(data: data)
        firstParser.shouldProcessNamespaces = false
        firstParser.delegate = delegate
        if !firstParser.parse() {
            // Retry once after stripping invalid XML 1.0 control chars and escaping bare `&` outside CDATA.
            guard let rawText = String(data: data, encoding: .utf8),
                  let cleanedData = sanitizeMalformedXML(rawText).data(using: .utf8) else {
                let detail = firstParser.parserError?.localizedDescription ?? "无法解析 XML"
                throw LibraryFeedError.invalidCatalogFormat("RSS/Atom 解析失败：\(detail)")
            }
            let retryDelegate = XMLFeedDelegate()
            let retryParser = XMLParser(data: cleanedData)
            retryParser.shouldProcessNamespaces = false
            retryParser.delegate = retryDelegate
            guard retryParser.parse() else {
                let detail = retryParser.parserError?.localizedDescription ?? "无法解析 XML"
                throw LibraryFeedError.invalidCatalogFormat("RSS/Atom 解析失败：\(detail)")
            }
            return buildCatalog(from: retryDelegate, feedURL: feedURL)
        }

        return buildCatalog(from: delegate, feedURL: feedURL)
    }

    private static func sanitizeMalformedXML(_ xml: String) -> String {
        // Strip XML 1.0 disallowed control chars
        let validScalars = xml.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v == 0x09 || v == 0x0A || v == 0x0D || v >= 0x20
        }
        let stripped = String(String.UnicodeScalarView(validScalars))

        // Escape bare `&` only outside <![CDATA[ ... ]]> sections.
        let parts = stripped.components(separatedBy: "<![CDATA[")
        var result = escapeBareAmpersands(parts[0])
        for part in parts.dropFirst() {
            if let endRange = part.range(of: "]]>") {
                let cdataContent = String(part[..<endRange.lowerBound])
                let afterCDATA = String(part[endRange.upperBound...])
                result += "<![CDATA[" + cdataContent + "]]>" + escapeBareAmpersands(afterCDATA)
            } else {
                result += "<![CDATA[" + part
            }
        }
        return result
    }

    private static func escapeBareAmpersands(_ text: String) -> String {
        text.replacingOccurrences(
            of: "&(?!(?:amp|lt|gt|quot|apos|#\\d+|#x[0-9a-fA-F]+);)",
            with: "&amp;",
            options: .regularExpression
        )
    }

    private static func buildCatalog(from delegate: XMLFeedDelegate, feedURL: String) -> RemoteLibraryCatalog {

        let feedHost = URL(string: feedURL)?.host ?? "RSS"
        let channelTitle = cleanText(delegate.channelTitle).nonEmpty ?? feedHost
        let channelDescription = cleanText(delegate.channelDescription).nonEmpty
        let channelLink = delegate.channelLink.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty

        let articles: [RemoteLibraryArticle] = delegate.entries.compactMap { raw in
            let title = cleanText(raw.title)
            guard !title.isEmpty else { return nil }

            let bodySource = raw.contentEncoded.nonEmpty ?? raw.descriptionHTML.nonEmpty ?? ""
            let descSource = raw.descriptionHTML.nonEmpty ?? bodySource

            let extractedLinks = extractLinks(from: descSource + "\n" + bodySource)
            let itemLink = raw.link.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            let isAIHOTItemLink = itemLink.map { $0.lowercased().contains("aihot.news") } ?? false

            let webURL = itemLink ?? extractedLinks.first { $0.lowercased().contains("aihot.news") }
            let originalURL: String? = {
                if let external = extractedLinks.first(where: { !$0.lowercased().contains("aihot.news") }) {
                    return external
                }
                if let itemLink, !isAIHOTItemLink {
                    return itemLink
                }
                return nil
            }()

            let plainSummarySource = raw.descriptionHTML.nonEmpty ?? bodySource
            let summaryText = truncateSummary(cleanText(plainSummarySource), maxLength: 180)
            let bodyPlainCount = cleanText(bodySource).count
            let estimatedMinutes = max(1, (bodyPlainCount + 399) / 400)

            let parsedDate = parseDate(raw.pubDate)
            let publishedDay = parsedDate.map(formatDayString) ?? ""
            let addedISO = parsedDate.map(formatISOString) ?? ""

            let identitySeed = raw.guid.nonEmpty ?? itemLink ?? "\(feedURL)|\(title)|\(publishedDay)"
            let shortHash = String(sha256Hex(identitySeed).prefix(16))
            let safeID = "rss-\(shortHash)"

            let versionFingerprint = String(sha256Hex("\(title)|\(bodySource)").prefix(24))
            let author = cleanAuthor(raw.author).nonEmpty ?? channelTitle

            let normalizedBodyHTML: String = {
                let sanitized = LocalEPUBBuilder.sanitizeHTMLFragment(bodySource)
                if !sanitized.isEmpty {
                    return sanitized
                }
                return "<p>\(LocalEPUBBuilder.xmlEscape(summaryText.isEmpty ? title : summaryText))</p>"
            }()

            return RemoteLibraryArticle(
                id: safeID,
                title: title,
                subtitle: nil,
                author: author,
                publishedAt: publishedDay,
                addedAt: addedISO.isEmpty ? nil : addedISO,
                summary: summaryText.isEmpty ? title : summaryText,
                estimatedMinutes: estimatedMinutes,
                imageCount: 0,
                cover: nil,
                epub: "rss://inline/\(safeID)",
                webUrl: webURL,
                sourceUrl: originalURL,
                sha256: "v:rss2:\(versionFingerprint)",
                fileSize: Int64(max(normalizedBodyHTML.utf8.count, 512)),
                inlineHTML: normalizedBodyHTML,
                categoryTag: raw.categories.first.map { cleanText($0) }.flatMap(\.nonEmpty)
            )
        }

        let sortedArticles = articles.sorted { lhs, rhs in
            let lt = lhs.sortTimestamp(for: .addedAt)
            let rt = rhs.sortTimestamp(for: .addedAt)
            if lt != rt {
                return lt > rt
            }
            return lhs.publishedAt > rhs.publishedAt
        }

        let catalogID = "rss-\(sha256Hex(feedURL).prefix(12))"
        let categoryName = (channelTitle.lowercased().contains("aihot")) ? "AIHOT" : "RSS 订阅"

        return RemoteLibraryCatalog(
            schemaVersion: 1,
            id: catalogID,
            title: channelTitle,
            description: channelDescription,
            category: categoryName,
            homepage: channelLink,
            generatedAt: formatISOString(Date()),
            items: sortedArticles
        )
    }

    static func buildEPUB(for article: RemoteLibraryArticle, feedTitle: String) throws -> Data {
        let body = article.inlineHTML.map { LocalEPUBBuilder.sanitizeHTMLFragment($0) }
            ?? "<p>\(LocalEPUBBuilder.xmlEscape(article.summary))</p>"
        let sourceLabel = [feedTitle, article.categoryTag].compactMap { $0?.nonEmpty }.joined(separator: " · ")

        let doc = LocalEPUBDocument(
            identifier: "urn:easylib:rss:\(article.id)",
            title: article.title,
            subtitle: article.subtitle,
            author: article.author,
            publishedAt: article.publishedAt,
            sourceLabel: sourceLabel.isEmpty ? nil : sourceLabel,
            webURL: article.webUrl,
            sourceURL: article.sourceUrl,
            chapters: [
                LocalEPUBChapter(id: "article", title: article.title, bodyHTML: "<div class=\"el-doc-body\">\(body)</div>")
            ]
        )
        return try LocalEPUBBuilder.build(document: doc)
    }

    // MARK: - XML Delegate

    private struct RawEntry {
        var title = ""
        var link = ""
        var guid = ""
        var author = ""
        var pubDate = ""
        var descriptionHTML = ""
        var contentEncoded = ""
        var categories: [String] = []
    }

    private final class XMLFeedDelegate: NSObject, XMLParserDelegate {
        var channelTitle = ""
        var channelDescription = ""
        var channelLink = ""
        var entries: [RawEntry] = []

        private var isAtom = false
        private var inEntry = false
        private var inAuthorTag = false
        private var currentElement = ""
        private var currentText = ""
        private var currentEntry = RawEntry()
        private var currentAtomLinkPriority = -1
        private var channelAtomLinkPriority = -1

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let name = elementName.lowercased()
            currentElement = name
            currentText = ""

            if name == "feed" {
                isAtom = true
            } else if name == "item" || name == "entry" {
                inEntry = true
                currentEntry = RawEntry()
                currentAtomLinkPriority = -1
                if name == "entry" { isAtom = true }
            } else if name == "author" && inEntry {
                inAuthorTag = true
            } else if name == "link", let href = attributeDict["href"], !href.isEmpty {
                let rel = (attributeDict["rel"] ?? "alternate").lowercased()
                let priority = rel == "alternate" ? 2 : (rel == "self" ? 0 : 1)
                if inEntry {
                    if priority > currentAtomLinkPriority {
                        currentEntry.link = href
                        currentAtomLinkPriority = priority
                    }
                } else {
                    if priority > channelAtomLinkPriority {
                        channelLink = href
                        channelAtomLinkPriority = priority
                    }
                }
            } else if name == "category", isAtom, inEntry, let term = attributeDict["term"], !term.isEmpty {
                currentEntry.categories.append(term)
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            currentText += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let text = String(data: CDATABlock, encoding: .utf8) {
                currentText += text
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let name = elementName.lowercased()
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

            if inEntry {
                switch name {
                case "item", "entry":
                    entries.append(currentEntry)
                    inEntry = false
                    inAuthorTag = false
                case "title":
                    if currentEntry.title.isEmpty { currentEntry.title = trimmed }
                case "link":
                    if currentEntry.link.isEmpty && !trimmed.isEmpty {
                        currentEntry.link = trimmed
                    }
                case "guid", "id":
                    if currentEntry.guid.isEmpty && !trimmed.isEmpty {
                        currentEntry.guid = trimmed
                    }
                case "author":
                    if !trimmed.isEmpty && currentEntry.author.isEmpty {
                        currentEntry.author = trimmed
                    }
                    inAuthorTag = false
                case "name":
                    if inAuthorTag && !trimmed.isEmpty {
                        currentEntry.author = trimmed
                    }
                case "dc:creator":
                    if !trimmed.isEmpty {
                        currentEntry.author = trimmed
                    }
                case "pubdate", "published", "dc:date":
                    if currentEntry.pubDate.isEmpty && !trimmed.isEmpty {
                        currentEntry.pubDate = trimmed
                    }
                case "updated":
                    if currentEntry.pubDate.isEmpty && !trimmed.isEmpty {
                        currentEntry.pubDate = trimmed
                    }
                case "description", "summary":
                    if currentEntry.descriptionHTML.isEmpty && !trimmed.isEmpty {
                        currentEntry.descriptionHTML = trimmed
                    }
                case "content:encoded", "content":
                    if currentEntry.contentEncoded.isEmpty && !trimmed.isEmpty {
                        currentEntry.contentEncoded = trimmed
                    }
                case "category":
                    if !trimmed.isEmpty {
                        currentEntry.categories.append(trimmed)
                    }
                default:
                    break
                }
            } else {
                switch name {
                case "title":
                    if channelTitle.isEmpty && !trimmed.isEmpty {
                        channelTitle = trimmed
                    }
                case "description", "subtitle":
                    if channelDescription.isEmpty && !trimmed.isEmpty {
                        channelDescription = trimmed
                    }
                case "link":
                    if channelLink.isEmpty && !trimmed.isEmpty {
                        channelLink = trimmed
                    }
                default:
                    break
                }
            }

            currentText = ""
            currentElement = ""
        }
    }

    // MARK: - Helpers

    private static func extractLinks(from html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?is)href\\s*=\\s*[\"']([^\"']+)[\"']") else {
            return []
        }
        let nsHTML = html as NSString
        return regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)).compactMap { match in
            let range = match.range(at: 1)
            guard range.location != NSNotFound else { return nil }
            let raw = decodeHTMLEntities(nsHTML.substring(with: range))
            return LocalEPUBBuilder.sanitizeSafeLinkURL(raw)
        }
    }

    private static func cleanAuthor(_ raw: String) -> String {
        let trimmed = cleanText(raw)
        // Convert "noreply@aihot.news (Jan Leike)" -> "Jan Leike"
        if let open = trimmed.firstIndex(of: "("),
           let close = trimmed.lastIndex(of: ")"),
           open < close {
            let inside = trimmed[trimmed.index(after: open)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
            if !inside.isEmpty {
                return inside
            }
        }
        return trimmed
    }

    private static func cleanText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "(?is)<br\\s*/?>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)</p>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<[^>]+>", with: "", options: .regularExpression)
        text = decodeHTMLEntities(text)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")

        if let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|\\d+);") {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let codeStr = ns.substring(with: match.range(at: 1))
                let scalarValue: UInt32? = codeStr.lowercased().hasPrefix("x")
                    ? UInt32(codeStr.dropFirst(), radix: 16)
                    : UInt32(codeStr, radix: 10)
                if let value = scalarValue, let scalar = UnicodeScalar(value),
                   let swiftRange = Range(match.range, in: result) {
                    result.replaceSubrange(swiftRange, with: String(scalar))
                }
            }
        }
        return result
    }

    private static func truncateSummary(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxLength)
        return String(text[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: trimmed) { return d }

        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]
        if let d = isoBasic.date(from: trimmed) { return d }

        let rfcFormats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss zzz",
            "dd MMM yyyy HH:mm:ss Z",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in rfcFormats {
            formatter.dateFormat = format
            if let d = formatter.date(from: trimmed) {
                return d
            }
        }
        return nil
    }

    private static func formatDayString(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: date)
    }

    private static func formatISOString(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.string(from: date)
    }

    private static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
