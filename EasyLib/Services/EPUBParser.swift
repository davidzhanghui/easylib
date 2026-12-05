import Foundation

struct EPUBSpineItem: Identifiable, Hashable {
    let index: Int
    let idRef: String
    let href: String
    let fileURL: URL
    let title: String

    var id: Int { index }
}

struct EPUBBookData {
    let title: String
    let author: String
    let rootDirectory: URL
    let opfDirectory: URL
    let spine: [EPUBSpineItem]
    let toc: [TOCItem]
    let coverImageData: Data?
}

enum EPUBParserError: LocalizedError {
    case opfNotFound
    case emptySpine

    var errorDescription: String? {
        switch self {
        case .opfNotFound:
            return "无法在 EPUB 中找到 OPF 书籍描述文件"
        case .emptySpine:
            return "EPUB 文件中未找到可读章节"
        }
    }
}

enum EPUBParser {
    static func parse(epubURL: URL, extractDirectory: URL) throws -> EPUBBookData {
        let fm = FileManager.default
        let markerURL = extractDirectory.appendingPathComponent(".easylib_extracted")
        let charsetMarkerURL = extractDirectory.appendingPathComponent(".easylib_charset_v1")

        if !fm.fileExists(atPath: markerURL.path) {
            if fm.fileExists(atPath: extractDirectory.path) {
                try? fm.removeItem(at: extractDirectory)
            }
            try ZipArchive.extract(from: epubURL, to: extractDirectory)
            try Data("ok".utf8).write(to: markerURL)
        }

        // Normalize HTML/XHTML files lacking an explicit UTF-8 meta charset (including
        // already-extracted legacy books) so WKWebView.loadFileURL never falls back to GB18030.
        if !fm.fileExists(atPath: charsetMarkerURL.path) {
            normalizeExtractedHTMLCharsets(in: extractDirectory)
            try? Data("v1".utf8).write(to: charsetMarkerURL)
        }

        let opfURL = try locateOPF(in: extractDirectory)
        let opfDir = opfURL.deletingLastPathComponent()
        let opfData = try Data(contentsOf: opfURL)
        let opfResult = OPFXMLParser.parse(data: opfData)

        var spineItems: [EPUBSpineItem] = []
        var hrefToSpineIndex: [String: Int] = [:]

        for idRef in opfResult.spineIdRefs {
            guard let manifestItem = opfResult.manifest[idRef] else { continue }
            let decodedHref = manifestItem.href.removingPercentEncoding ?? manifestItem.href
            let fileURL = opfDir.appendingPathComponent(decodedHref).standardizedFileURL
            guard fm.fileExists(atPath: fileURL.path) else { continue }

            let idx = spineItems.count
            let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
            spineItems.append(
                EPUBSpineItem(
                    index: idx,
                    idRef: idRef,
                    href: decodedHref,
                    fileURL: fileURL,
                    title: fallbackTitle
                )
            )
            hrefToSpineIndex[normalizeHref(decodedHref)] = idx
            hrefToSpineIndex[normalizeHref(fileURL.lastPathComponent)] = idx
        }

        guard !spineItems.isEmpty else {
            throw EPUBParserError.emptySpine
        }

        var tocItems = parseTOC(
            opfResult: opfResult,
            opfDir: opfDir,
            hrefToSpineIndex: hrefToSpineIndex
        )

        if tocItems.isEmpty {
            tocItems = spineItems.map { item in
                TOCItem(
                    id: "spine-\(item.index)",
                    title: "第 \(item.index + 1) 章",
                    chapterIndex: item.index,
                    anchor: nil,
                    level: 0
                )
            }
        } else {
            // Backfill friendly chapter titles on spine items from TOC
            var titleBySpine: [Int: String] = [:]
            for item in tocItems where titleBySpine[item.chapterIndex] == nil {
                titleBySpine[item.chapterIndex] = item.title
            }
            spineItems = spineItems.map { item in
                EPUBSpineItem(
                    index: item.index,
                    idRef: item.idRef,
                    href: item.href,
                    fileURL: item.fileURL,
                    title: titleBySpine[item.index] ?? "第 \(item.index + 1) 章"
                )
            }
        }

        let coverData = extractCoverData(opfResult: opfResult, opfDir: opfDir)
        let fallbackTitle = epubURL.deletingPathExtension().lastPathComponent
        let title = opfResult.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = opfResult.author.trimmingCharacters(in: .whitespacesAndNewlines)

        return EPUBBookData(
            title: title.isEmpty ? fallbackTitle : title,
            author: author.isEmpty ? "未知作者" : author,
            rootDirectory: extractDirectory,
            opfDirectory: opfDir,
            spine: spineItems,
            toc: tocItems,
            coverImageData: coverData
        )
    }

    // MARK: - HTML Charset Normalization

    private static let headOpenTagRegex = try! NSRegularExpression(
        pattern: #"<head(?:\s[^>]*)?>"#,
        options: [.caseInsensitive]
    )
    private static let htmlOpenTagRegex = try! NSRegularExpression(
        pattern: #"<html(?:\s[^>]*)?>"#,
        options: [.caseInsensitive]
    )
    private static let metaUTF8CharsetRegex = try! NSRegularExpression(
        pattern: #"<meta\b[^>]*charset\s*=\s*["']?\s*utf-8\b"#,
        options: [.caseInsensitive]
    )
    private static let anyCharsetValueRegex = try! NSRegularExpression(
        pattern: #"(charset\s*=\s*["']?)[a-z0-9_\-]+"#,
        options: [.caseInsensitive]
    )
    private static let xmlEncodingValueRegex = try! NSRegularExpression(
        pattern: #"(<\?xml[^>]*encoding\s*=\s*["'])[a-z0-9_\-]+"#,
        options: [.caseInsensitive]
    )

    static func normalizeExtractedHTMLCharsets(in rootDir: URL) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: rootDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let targetExtensions: Set<String> = ["html", "htm", "xhtml"]
        for case let fileURL as URL in enumerator {
            guard targetExtensions.contains(fileURL.pathExtension.lowercased()),
                  let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            guard let rawData = try? Data(contentsOf: fileURL),
                  let normalized = normalizeHTMLDataToUTF8(rawData) else {
                continue
            }
            try? normalized.write(to: fileURL, options: .atomic)
        }
    }

    /// Ensures an EPUB HTML/XHTML document is UTF-8 encoded and carries an explicit `<meta charset="utf-8" />`.
    /// Returns `nil` when the file is already valid UTF-8 with an explicit UTF-8 meta charset.
    static func normalizeHTMLDataToUTF8(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }

        let hasUTF8BOM = data.starts(with: [0xEF, 0xBB, 0xBF])
        let wasOriginallyUTF8: Bool
        var html: String

        if hasUTF8BOM, let decoded = String(data: data.dropFirst(3), encoding: .utf8) {
            wasOriginallyUTF8 = true
            html = decoded
        } else if !data.starts(with: [0xFF, 0xFE]),
                  !data.starts(with: [0xFE, 0xFF]),
                  let decoded = String(data: data, encoding: .utf8) {
            wasOriginallyUTF8 = true
            html = decoded
        } else {
            wasOriginallyUTF8 = false
            html = TXTParser.decodeText(from: data)
        }

        let scanLength = min(html.utf16.count, 2048)
        let scanRange = NSRange(location: 0, length: scanLength)

        if !wasOriginallyUTF8 {
            html = anyCharsetValueRegex.stringByReplacingMatches(
                in: html,
                options: [],
                range: scanRange,
                withTemplate: "$1utf-8"
            )
            let updatedRange = NSRange(location: 0, length: min(html.utf16.count, 2048))
            html = xmlEncodingValueRegex.stringByReplacingMatches(
                in: html,
                options: [],
                range: updatedRange,
                withTemplate: "$1UTF-8"
            )
        }

        let headCheckRange = NSRange(location: 0, length: min(html.utf16.count, 2048))
        let hasMetaUTF8 = metaUTF8CharsetRegex.firstMatch(in: html, options: [], range: headCheckRange) != nil

        if wasOriginallyUTF8 && hasMetaUTF8 {
            return nil
        }

        if !hasMetaUTF8 {
            let nsHTML = html as NSString
            let searchRange = NSRange(location: 0, length: min(nsHTML.length, 4096))
            if let headMatch = headOpenTagRegex.firstMatch(in: html, options: [], range: searchRange) {
                let insertPos = headMatch.range.location + headMatch.range.length
                html = nsHTML.substring(to: insertPos) + "\n<meta charset=\"utf-8\" />" + nsHTML.substring(from: insertPos)
            } else if let htmlMatch = htmlOpenTagRegex.firstMatch(in: html, options: [], range: searchRange) {
                let insertPos = htmlMatch.range.location + htmlMatch.range.length
                html = nsHTML.substring(to: insertPos) + "\n<head><meta charset=\"utf-8\" /></head>" + nsHTML.substring(from: insertPos)
            } else {
                html = "<meta charset=\"utf-8\" />\n" + html
            }
        }

        return Data(html.utf8)
    }

    private static func locateOPF(in rootDir: URL) throws -> URL {
        let fm = FileManager.default
        let containerURL = rootDir.appendingPathComponent("META-INF/container.xml")
        if let containerData = try? Data(contentsOf: containerURL),
           let opfRelative = ContainerXMLParser.parseRootfilePath(data: containerData) {
            let decoded = opfRelative.removingPercentEncoding ?? opfRelative
            let candidate = rootDir.appendingPathComponent(decoded)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        if let enumerator = fm.enumerator(at: rootDir, includingPropertiesForKeys: nil) {
            for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "opf" {
                return fileURL
            }
        }

        throw EPUBParserError.opfNotFound
    }

    private static func parseTOC(
        opfResult: OPFParseResult,
        opfDir: URL,
        hrefToSpineIndex: [String: Int]
    ) -> [TOCItem] {
        // 1. Try EPUB 3 Nav document
        if let navItem = opfResult.manifest.values.first(where: {
            $0.properties.split(separator: " ").contains("nav")
        }) {
            let navURL = opfDir.appendingPathComponent(navItem.href.removingPercentEncoding ?? navItem.href)
            if let navData = try? Data(contentsOf: navURL) {
                let navBaseDir = navURL.deletingLastPathComponent()
                let parsed = NavHTMLTOCParser.parse(
                    data: navData,
                    navBaseDir: navBaseDir,
                    opfDir: opfDir,
                    hrefToSpineIndex: hrefToSpineIndex
                )
                if !parsed.isEmpty {
                    return parsed
                }
            }
        }

        // 2. Try EPUB 2 NCX
        let ncxManifestItem: OPFManifestItem?
        if let tocID = opfResult.spineTOCId, let item = opfResult.manifest[tocID] {
            ncxManifestItem = item
        } else {
            ncxManifestItem = opfResult.manifest.values.first(where: {
                $0.mediaType == "application/x-dtbncx+xml" || $0.href.lowercased().hasSuffix(".ncx")
            })
        }

        if let ncxItem = ncxManifestItem {
            let ncxURL = opfDir.appendingPathComponent(ncxItem.href.removingPercentEncoding ?? ncxItem.href)
            if let ncxData = try? Data(contentsOf: ncxURL) {
                let ncxBaseDir = ncxURL.deletingLastPathComponent()
                let parsed = NCXTOCParser.parse(
                    data: ncxData,
                    ncxBaseDir: ncxBaseDir,
                    opfDir: opfDir,
                    hrefToSpineIndex: hrefToSpineIndex
                )
                if !parsed.isEmpty {
                    return parsed
                }
            }
        }

        return []
    }

    private static func extractCoverData(opfResult: OPFParseResult, opfDir: URL) -> Data? {
        var coverItem: OPFManifestItem?

        if let metaCoverId = opfResult.coverMetaId, let item = opfResult.manifest[metaCoverId] {
            coverItem = item
        }

        if coverItem == nil {
            coverItem = opfResult.manifest.values.first(where: {
                $0.properties.split(separator: " ").contains("cover-image")
            })
        }

        if coverItem == nil {
            coverItem = opfResult.manifest.values.first(where: {
                $0.mediaType.hasPrefix("image/") && (
                    $0.id.lowercased().contains("cover") || $0.href.lowercased().contains("cover")
                )
            })
        }

        guard let item = coverItem else { return nil }
        let decoded = item.href.removingPercentEncoding ?? item.href
        let url = opfDir.appendingPathComponent(decoded)
        return try? Data(contentsOf: url)
    }

    fileprivate static func normalizeHref(_ href: String) -> String {
        let noFragment = href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? href
        let decoded = noFragment.removingPercentEncoding ?? noFragment
        return decoded
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "./"))
            .lowercased()
    }

    fileprivate static func resolveSpineIndex(
        rawSrc: String,
        baseDir: URL,
        opfDir: URL,
        hrefToSpineIndex: [String: Int]
    ) -> (index: Int, anchor: String?)? {
        let parts = rawSrc.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let pathPart = String(parts[0])
        let anchor = parts.count > 1 ? String(parts[1]) : nil
        let decodedPath = pathPart.removingPercentEncoding ?? pathPart

        let resolvedURL = baseDir.appendingPathComponent(decodedPath).standardizedFileURL
        let opfPath = opfDir.standardizedFileURL.path
        let relativeFromOPF: String
        if resolvedURL.path.hasPrefix(opfPath) {
            relativeFromOPF = String(resolvedURL.path.dropFirst(opfPath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            relativeFromOPF = decodedPath
        }

        if let idx = hrefToSpineIndex[normalizeHref(relativeFromOPF)] {
            return (idx, anchor)
        }
        if let idx = hrefToSpineIndex[normalizeHref(decodedPath)] {
            return (idx, anchor)
        }
        if let idx = hrefToSpineIndex[normalizeHref(resolvedURL.lastPathComponent)] {
            return (idx, anchor)
        }
        return nil
    }
}

// MARK: - XML Parsers

private final class ContainerXMLParser: NSObject, XMLParserDelegate {
    private var rootfilePath: String?

    static func parseRootfilePath(data: Data) -> String? {
        let parser = XMLParser(data: data)
        let delegate = ContainerXMLParser()
        parser.delegate = delegate
        parser.parse()
        return delegate.rootfilePath
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName.lowercased().hasSuffix("rootfile"),
           let fullPath = attributeDict["full-path"],
           rootfilePath == nil {
            rootfilePath = fullPath
        }
    }
}

private struct OPFManifestItem {
    let id: String
    let href: String
    let mediaType: String
    let properties: String
}

private struct OPFParseResult {
    var title: String = ""
    var author: String = ""
    var coverMetaId: String?
    var spineTOCId: String?
    var manifest: [String: OPFManifestItem] = [:]
    var spineIdRefs: [String] = []
}

private final class OPFXMLParser: NSObject, XMLParserDelegate {
    private var result = OPFParseResult()
    private var currentElement = ""
    private var currentText = ""

    static func parse(data: Data) -> OPFParseResult {
        let parser = XMLParser(data: data)
        let delegate = OPFXMLParser()
        parser.delegate = delegate
        parser.parse()
        return delegate.result
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        currentElement = localName
        currentText = ""

        switch localName {
        case "meta":
            if attributeDict["name"]?.lowercased() == "cover",
               let content = attributeDict["content"], !content.isEmpty {
                result.coverMetaId = content
            }
        case "item":
            if let id = attributeDict["id"], let href = attributeDict["href"] {
                let item = OPFManifestItem(
                    id: id,
                    href: href,
                    mediaType: attributeDict["media-type"] ?? "",
                    properties: attributeDict["properties"] ?? ""
                )
                result.manifest[id] = item
            }
        case "spine":
            result.spineTOCId = attributeDict["toc"]
        case "itemref":
            if let idref = attributeDict["idref"], attributeDict["linear"]?.lowercased() != "no" {
                result.spineIdRefs.append(idref)
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if localName == "title", result.title.isEmpty, !trimmed.isEmpty {
            result.title = trimmed
        } else if localName == "creator", result.author.isEmpty, !trimmed.isEmpty {
            result.author = trimmed
        }

        currentText = ""
        currentElement = ""
    }
}

private final class NCXTOCParser: NSObject, XMLParserDelegate {
    private let ncxBaseDir: URL
    private let opfDir: URL
    private let hrefToSpineIndex: [String: Int]

    private var items: [TOCItem] = []
    private var depth = -1
    private var inNavLabel = false
    private var inText = false
    private var labelStack: [String] = []
    private var currentText = ""

    init(ncxBaseDir: URL, opfDir: URL, hrefToSpineIndex: [String: Int]) {
        self.ncxBaseDir = ncxBaseDir
        self.opfDir = opfDir
        self.hrefToSpineIndex = hrefToSpineIndex
    }

    static func parse(
        data: Data,
        ncxBaseDir: URL,
        opfDir: URL,
        hrefToSpineIndex: [String: Int]
    ) -> [TOCItem] {
        let parser = XMLParser(data: data)
        let delegate = NCXTOCParser(ncxBaseDir: ncxBaseDir, opfDir: opfDir, hrefToSpineIndex: hrefToSpineIndex)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        switch local {
        case "navpoint":
            depth += 1
            labelStack.append("")
        case "navlabel":
            inNavLabel = true
        case "text":
            if inNavLabel {
                inText = true
                currentText = ""
            }
        case "content":
            if let src = attributeDict["src"],
               let resolved = EPUBParser.resolveSpineIndex(
                   rawSrc: src,
                   baseDir: ncxBaseDir,
                   opfDir: opfDir,
                   hrefToSpineIndex: hrefToSpineIndex
               ) {
                let rawTitle = (labelStack.last ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let title = rawTitle.isEmpty ? "第 \(resolved.index + 1) 章" : rawTitle
                items.append(
                    TOCItem(
                        id: "ncx-\(items.count)-\(resolved.index)",
                        title: title,
                        chapterIndex: resolved.index,
                        anchor: resolved.anchor,
                        level: max(depth, 0)
                    )
                )
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText {
            currentText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        switch local {
        case "text":
            if inText {
                if !labelStack.isEmpty {
                    labelStack[labelStack.count - 1] = currentText
                }
                inText = false
                currentText = ""
            }
        case "navlabel":
            inNavLabel = false
        case "navpoint":
            depth -= 1
            if !labelStack.isEmpty {
                labelStack.removeLast()
            }
        default:
            break
        }
    }
}

private final class NavHTMLTOCParser: NSObject, XMLParserDelegate {
    private let navBaseDir: URL
    private let opfDir: URL
    private let hrefToSpineIndex: [String: Int]

    private var items: [TOCItem] = []
    private var inTOCNav = false
    private var navDepth = 0
    private var olDepth = 0
    private var currentHref: String?
    private var currentTitle = ""

    init(navBaseDir: URL, opfDir: URL, hrefToSpineIndex: [String: Int]) {
        self.navBaseDir = navBaseDir
        self.opfDir = opfDir
        self.hrefToSpineIndex = hrefToSpineIndex
    }

    static func parse(
        data: Data,
        navBaseDir: URL,
        opfDir: URL,
        hrefToSpineIndex: [String: Int]
    ) -> [TOCItem] {
        let parser = XMLParser(data: data)
        let delegate = NavHTMLTOCParser(navBaseDir: navBaseDir, opfDir: opfDir, hrefToSpineIndex: hrefToSpineIndex)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if local == "nav" {
            let epubType = attributeDict["epub:type"] ?? attributeDict["type"] ?? ""
            if epubType.lowercased().contains("toc") || !inTOCNav {
                if epubType.lowercased().contains("toc") {
                    inTOCNav = true
                    navDepth = 1
                }
            } else if inTOCNav {
                navDepth += 1
            }
        } else if inTOCNav {
            if local == "ol" || local == "ul" {
                olDepth += 1
            } else if local == "a", let href = attributeDict["href"] {
                currentHref = href
                currentTitle = ""
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTOCNav && currentHref != nil {
            currentTitle += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if inTOCNav {
            if local == "a", let href = currentHref {
                let title = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty,
                   let resolved = EPUBParser.resolveSpineIndex(
                       rawSrc: href,
                       baseDir: navBaseDir,
                       opfDir: opfDir,
                       hrefToSpineIndex: hrefToSpineIndex
                   ) {
                    items.append(
                        TOCItem(
                            id: "nav-\(items.count)-\(resolved.index)",
                            title: title,
                            chapterIndex: resolved.index,
                            anchor: resolved.anchor,
                            level: max(olDepth - 1, 0)
                        )
                    )
                }
                currentHref = nil
                currentTitle = ""
            } else if local == "ol" || local == "ul" {
                olDepth = max(olDepth - 1, 0)
            } else if local == "nav" {
                navDepth -= 1
                if navDepth <= 0 {
                    inTOCNav = false
                }
            }
        }
    }
}
