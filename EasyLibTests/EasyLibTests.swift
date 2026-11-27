import Compression
import PDFKit
import SwiftData
import UIKit
import XCTest
@testable import EasyLib

final class EasyLibTests: XCTestCase {

    // MARK: - TXT Parser Tests

    func testTXTParserChineseChaptersAndUTF8() {
        let sample = """
        序言
        这是一段简洁的开篇说明文字，长度超过二十个字符以便被识别为前言内容。

        第一章 初见
        春风十里，不如读一页好书。
        第二段正文内容。

        第二章 远行
        山川湖海，皆在字里行间。
        """

        let parsed = TXTParser.parse(text: sample, title: "测试小说")
        XCTAssertEqual(parsed.chapters.count, 3)
        XCTAssertEqual(parsed.chapters[0].title, "序言")
        XCTAssertEqual(parsed.chapters[1].title, "第一章 初见")
        XCTAssertTrue(parsed.chapters[1].content.contains("春风十里"))
        XCTAssertEqual(parsed.chapters[2].title, "第二章 远行")
        XCTAssertEqual(parsed.toc.count, 3)
    }

    func testTXTParserGB18030Decoding() {
        let text = "第一章 江湖夜雨\n十年灯火照无眠。"
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        guard let encoded = text.data(using: String.Encoding(rawValue: gb18030)) else {
            XCTFail("GB18030 编码失败")
            return
        }
        let decoded = TXTParser.decodeText(from: encoded)
        XCTAssertEqual(decoded, text)
    }

    func testTXTParserVirtualSectionSplitting() {
        let paragraph = String(repeating: "阅读让心灵安静下来。", count: 100)
        let longText = Array(repeating: paragraph, count: 15).joined(separator: "\n")
        let parsed = TXTParser.parse(text: longText, title: "无章节长文")
        XCTAssertGreaterThan(parsed.chapters.count, 1)
        XCTAssertEqual(parsed.chapters.first?.title, "第 1 节")
    }

    // MARK: - ZIP & EPUB Parser Tests

    func testZipAndEPUBParsingWithDeflate() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let epubURL = tempDir.appendingPathComponent("sample.epub")
        let extractDir = tempDir.appendingPathComponent("extracted", isDirectory: true)

        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """

        let contentOPF = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="BookId">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>轻阅测试书籍</dc:title>
            <dc:creator>测试作者</dc:creator>
          </metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx">
            <itemref idref="ch1"/>
            <itemref idref="ch2"/>
          </spine>
        </package>
        """

        let tocNCX = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <navMap>
            <navPoint id="np1" playOrder="1">
              <navLabel><text>卷一 · 起步</text></navLabel>
              <content src="Text/ch1.xhtml"/>
            </navPoint>
            <navPoint id="np2" playOrder="2">
              <navLabel><text>卷二 · 进阶</text></navLabel>
              <content src="Text/ch2.xhtml#sec2"/>
            </navPoint>
          </navMap>
        </ncx>
        """

        let ch1HTML = "<html><body><h1>卷一</h1><p>这是第一章正文内容。</p></body></html>"
        let ch2HTML = "<html><body><h1 id=\"sec2\">卷二</h1><p>这是第二章正文内容。</p></body></html>"

        let zipData = TestZipBuilder.buildZip(files: [
            ("mimetype", Data("application/epub+zip".utf8), false),
            ("META-INF/container.xml", Data(containerXML.utf8), true),
            ("OEBPS/content.opf", Data(contentOPF.utf8), true),
            ("OEBPS/toc.ncx", Data(tocNCX.utf8), true),
            ("OEBPS/Text/ch1.xhtml", Data(ch1HTML.utf8), true),
            ("OEBPS/Text/ch2.xhtml", Data(ch2HTML.utf8), true)
        ])
        try zipData.write(to: epubURL)

        let epub = try EPUBParser.parse(epubURL: epubURL, extractDirectory: extractDir)
        XCTAssertEqual(epub.title, "轻阅测试书籍")
        XCTAssertEqual(epub.author, "测试作者")
        XCTAssertEqual(epub.spine.count, 2)
        XCTAssertEqual(epub.toc.count, 2)
        XCTAssertEqual(epub.toc[0].title, "卷一 · 起步")
        XCTAssertEqual(epub.toc[0].chapterIndex, 0)
        XCTAssertEqual(epub.toc[1].title, "卷二 · 进阶")
        XCTAssertEqual(epub.toc[1].chapterIndex, 1)
        XCTAssertEqual(epub.toc[1].anchor, "sec2")

        let extractedCh1 = try String(contentsOf: epub.spine[0].fileURL, encoding: .utf8)
        XCTAssertTrue(extractedCh1.contains("这是第一章正文内容"))
    }

    // MARK: - PDF Parser Tests

    func testPDFParserMetadataAndCover() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-test-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let bounds = CGRect(x: 0, y: 0, width: 300, height: 420)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let data = renderer.pdfData { ctx in
            ctx.beginPage()
            ("第一页测试标题" as NSString).draw(
                at: CGPoint(x: 24, y: 40),
                withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
            )
            ctx.beginPage()
            ("第二页正文内容" as NSString).draw(
                at: CGPoint(x: 24, y: 40),
                withAttributes: [.font: UIFont.systemFont(ofSize: 16)]
            )
        }
        try data.write(to: tempURL)

        let meta = PDFParser.extractMetadata(from: tempURL)
        XCTAssertEqual(meta.pageCount, 2)
        XCTAssertNotNil(meta.coverImageData)
        XCTAssertGreaterThan(meta.coverImageData?.count ?? 0, 100)

        let doc = try XCTUnwrap(PDFDocument(url: tempURL))
        let toc = PDFParser.extractTOC(from: doc)
        XCTAssertEqual(toc.count, 2)
    }

    // MARK: - Wi-Fi Transfer Server End-to-End HTTP Tests

    @MainActor
    func testWiFiTransferServerGETAndUpload() async throws {
        let server = WiFiTransferServer()
        var receivedName = ""
        var receivedContent = ""

        server.start { tempURL, fileName in
            receivedName = fileName
            receivedContent = (try? String(contentsOf: tempURL, encoding: .utf8)) ?? ""
            return (true, "已导入测试文件")
        }
        defer { server.stop() }

        // Wait until listener transitions to ready
        for _ in 0..<40 {
            if server.isRunning { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(server.isRunning, "WiFiTransferServer failed to start: \(server.statusError ?? "unknown")")

        // 1. Test GET / upload webpage
        let getURL = URL(string: "http://127.0.0.1:8089/")!
        let (getData, getResp) = try await URLSession.shared.data(from: getURL)
        let httpGet = try XCTUnwrap(getResp as? HTTPURLResponse)
        XCTAssertEqual(httpGet.statusCode, 200)
        let html = String(decoding: getData, as: UTF8.self)
        XCTAssertTrue(html.contains("轻阅 EasyLib · Wi-Fi 传书"))

        // 2. Test POST /upload with Chinese filename
        let uploadURL = URL(string: "http://127.0.0.1:8089/upload")!
        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        let encodedName = "三体测试.txt".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        req.setValue(encodedName, forHTTPHeaderField: "X-Filename")
        let payload = "第一章 科学边界\n测试正文内容。".data(using: .utf8)!
        req.httpBody = payload

        let (postData, postResp) = try await URLSession.shared.data(for: req)
        let httpPost = try XCTUnwrap(postResp as? HTTPURLResponse)
        XCTAssertEqual(httpPost.statusCode, 200)
        let postBody = String(decoding: postData, as: UTF8.self)
        XCTAssertTrue(postBody.contains(#""ok":true"#))
        XCTAssertEqual(receivedName, "三体测试.txt")
        XCTAssertTrue(receivedContent.contains("科学边界"))

        // 3. Test large (~8MB) multi-chunk TXT upload
        var largeByteCount = 0
        let largeLine = "第一章 遮天测试正文内容，用于验证大体积长篇小说多分片局域网传输稳定性。\n"
        let largePayload = Data(String(repeating: largeLine, count: 80_000).utf8)
        XCTAssertGreaterThan(largePayload.count, 7 * 1024 * 1024)

        var largeReq = URLRequest(url: uploadURL)
        largeReq.httpMethod = "POST"
        let largeName = "e-book-《落榜神仙》作者：冰临神下.txt".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        largeReq.setValue(largeName, forHTTPHeaderField: "X-Filename")
        largeReq.httpBody = largePayload

        let (largeRespData, largeResp) = try await URLSession.shared.data(for: largeReq)
        let httpLarge = try XCTUnwrap(largeResp as? HTTPURLResponse)
        XCTAssertEqual(httpLarge.statusCode, 200)
        XCTAssertTrue(String(decoding: largeRespData, as: UTF8.self).contains(#""ok":true"#))
        largeByteCount = receivedContent.utf8.count
        XCTAssertEqual(largeByteCount, largePayload.count)
        XCTAssertEqual(receivedName, "e-book-《落榜神仙》作者：冰临神下.txt")
        // 4. Test 0-byte empty file rejection returns 400 with clear reason
        var emptyReq = URLRequest(url: uploadURL)
        emptyReq.httpMethod = "POST"
        emptyReq.setValue("empty.txt", forHTTPHeaderField: "X-Filename")
        emptyReq.httpBody = Data()
        let (emptyData, emptyResp) = try await URLSession.shared.data(for: emptyReq)
        let httpEmpty = try XCTUnwrap(emptyResp as? HTTPURLResponse)
        XCTAssertEqual(httpEmpty.statusCode, 400)
        XCTAssertTrue(String(decoding: emptyData, as: UTF8.self).contains("0 字节"))
    }

    func testTXTParserLossyGB18030WithCorruptByte() {
        let text = "正文 第一章 落榜神仙\n这是一本可能带有个别损坏字节的GBK长篇小说。\n第二章 风起云涌\n后文内容依然保持清晰可读。"
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        guard var encoded = text.data(using: String.Encoding(rawValue: gb18030)) else {
            XCTFail("GB18030 编码失败")
            return
        }
        // Inject a lone invalid byte in the middle to mimic scraped TXT novels
        encoded.insert(0xFF, at: 12)
        let decoded = TXTParser.decodeText(from: encoded)
        XCTAssertTrue(decoded.contains("落榜神仙"))
        XCTAssertTrue(decoded.contains("后文内容依然保持清晰可读"))
        let parsed = TXTParser.parse(text: decoded, title: "落榜神仙")
        XCTAssertGreaterThanOrEqual(parsed.chapters.count, 2)
    }

    func testTXTParserEdgeCasesEmptyNULUltraLongLineAndOversizedChapter() {
        // 1. Blank/whitespace-only TXT should not crash and returns friendly placeholder
        let blankParsed = TXTParser.parse(text: "   \r\n\t\u{FEFF}\0  ", title: "空白文本")
        XCTAssertEqual(blankParsed.chapters.count, 1)
        XCTAssertTrue(blankParsed.chapters[0].content.contains("暂无可读文字"))

        // 2. Ultra-long single line with zero newlines (20,000 chars) must split cleanly into multiple sections
        let singleLine = String(repeating: "这是一句没有换行符的超长正文句子。", count: 1_200)
        let longLineParsed = TXTParser.parse(text: singleLine, title: "无换行长文")
        XCTAssertGreaterThanOrEqual(longLineParsed.chapters.count, 3)

        // 3. Oversized chapter (>15,000 chars) auto-splits into numbered sub-parts
        let hugeBody = String(repeating: "山河万里长风起。\n", count: 2_600)
        let hugeBook = "第一章 巨章测试\n\(hugeBody)\n第二章 正常章节\n简短结尾。"
        let hugeParsed = TXTParser.parse(text: hugeBook, title: "巨章小说")
        XCTAssertGreaterThanOrEqual(hugeParsed.chapters.count, 3)
        XCTAssertTrue(hugeParsed.chapters[0].title.contains("第一章 巨章测试 (1/"))
    }

    func testReadingStatsHelperStreakAnd7DayChart() {
        let now = Date()
        let cal = Calendar.current
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: now)!
        let bookId = UUID()

        let sessions = [
            ReadingSession(bookId: bookId, bookTitle: "遮天", chapterTitle: "第一章", startedAt: now, endedAt: now.addingTimeInterval(600), durationSeconds: 600, startProgress: 0.0, endProgress: 0.05),
            ReadingSession(bookId: bookId, bookTitle: "遮天", chapterTitle: "第二章", startedAt: yesterday, endedAt: yesterday.addingTimeInterval(1200), durationSeconds: 1200, startProgress: 0.05, endProgress: 0.12),
            ReadingSession(bookId: bookId, bookTitle: "遮天", chapterTitle: "第三章", startedAt: twoDaysAgo, endedAt: twoDaysAgo.addingTimeInterval(300), durationSeconds: 300, startProgress: 0.12, endProgress: 0.15)
        ]

        XCTAssertEqual(ReadingStatsHelper.todaySeconds(from: sessions, now: now), 600)
        XCTAssertEqual(ReadingStatsHelper.streakDays(from: sessions, now: now), 3)
        let weekly = ReadingStatsHelper.last7DaysStats(from: sessions, now: now)
        XCTAssertEqual(weekly.count, 7)
        XCTAssertEqual(weekly.last?.minutes, 10)
        XCTAssertTrue(weekly.last?.isToday == true)
    }

    @MainActor
    func testBackupExportRestoreAutoReattachAndIdempotency() throws {
        let schema = Schema([Book.self, Highlight.self, Bookmark.self, ReadingSession.self])
        let srcConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let srcContainer = try ModelContainer(for: schema, configurations: [srcConfig])
        let srcContext = srcContainer.mainContext

        let testHash = "testhash-\(UUID().uuidString)"
        let book = Book(
            title: "遮天",
            author: "辰东",
            format: .txt,
            fileName: "zhetian.txt",
            fileHash: testHash,
            fileSize: 15_000_000,
            isPinned: true,
            progress: 0.265,
            currentChapterIndex: 122,
            currentChapterProgress: 0.4,
            totalChapters: 465,
            readingSeconds: 3600
        )
        let hl = Highlight(
            selectedText: "九龙拉棺横渡虚空",
            note: "开篇名场面",
            color: .blue,
            style: .underline,
            chapterIndex: 122,
            chapterTitle: "第123章",
            startOffset: 10,
            endOffset: 18,
            book: book
        )
        let bm = Bookmark(
            chapterIndex: 122,
            chapterProgress: 0.4,
            overallProgress: 0.265,
            chapterTitle: "第123章",
            excerpt: "叶凡抬头望天",
            book: book
        )
        book.highlights.append(hl)
        book.bookmarks.append(bm)
        srcContext.insert(book)
        srcContext.insert(hl)
        srcContext.insert(bm)

        let session = ReadingSession(
            bookId: book.id,
            bookTitle: "遮天",
            chapterTitle: "第123章",
            startedAt: Date().addingTimeInterval(-1800),
            endedAt: Date(),
            durationSeconds: 1800,
            startProgress: 0.20,
            endProgress: 0.265
        )
        srcContext.insert(session)
        try srcContext.save()

        // 1. Export JSON backup
        let backupData = try BackupService.exportBackupData(modelContext: srcContext)
        XCTAssertGreaterThan(backupData.count, 100)

        // 2. Restore into a fresh empty SwiftData container (book not re-imported yet -> pending)
        let dstConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let dstContainer = try ModelContainer(for: schema, configurations: [dstConfig])
        let dstContext = dstContainer.mainContext

        let firstRestore = try BackupService.restoreBackup(from: backupData, modelContext: dstContext)
        XCTAssertEqual(firstRestore.matchedBooksCount, 0)
        XCTAssertEqual(firstRestore.pendingBooksCount, 1)
        XCTAssertEqual(firstRestore.restoredSessionsCount, 1)

        // 3. Simulate re-importing the same original book file (same SHA-256 hash) -> auto-reattach!
        let reimportedBook = Book(
            title: "遮天_重命名版",
            author: "本地文档",
            format: .txt,
            fileName: "renamed.txt",
            fileHash: testHash,
            fileSize: 15_000_000,
            totalChapters: 465
        )
        dstContext.insert(reimportedBook)
        let pendingResult = BackupService.applyPendingRestoreIfAvailable(for: reimportedBook, modelContext: dstContext)
        XCTAssertNotNil(pendingResult)
        XCTAssertEqual(pendingResult?.highlightsRestored, 1)
        XCTAssertEqual(pendingResult?.bookmarksRestored, 1)
        XCTAssertEqual(reimportedBook.progress, 0.265, accuracy: 0.0001)
        XCTAssertEqual(reimportedBook.currentChapterIndex, 122)
        XCTAssertEqual(reimportedBook.readingSeconds, 3600)
        XCTAssertEqual(reimportedBook.author, "辰东")
        XCTAssertEqual(reimportedBook.highlights.first?.note, "开篇名场面")
        XCTAssertEqual(reimportedBook.bookmarks.first?.excerpt, "叶凡抬头望天")

        // 4. Re-running restore must be idempotent (zero duplicate highlights, bookmarks, or sessions)
        let secondRestore = try BackupService.restoreBackup(from: backupData, modelContext: dstContext)
        XCTAssertEqual(secondRestore.matchedBooksCount, 1)
        XCTAssertEqual(secondRestore.restoredHighlightsCount, 0)
        XCTAssertEqual(secondRestore.restoredBookmarksCount, 0)
        XCTAssertEqual(secondRestore.restoredSessionsCount, 0)
    }
}

// MARK: - Minimal Test ZIP Builder (Stored & Raw Deflate)

private enum TestZipBuilder {
    static func buildZip(files: [(name: String, data: Data, compress: Bool)]) -> Data {
        var archive = Data()
        var centralDir = Data()

        for file in files {
            let nameData = Data(file.name.utf8)
            let rawData = file.data
            let compressed: Data
            let method: UInt16

            if file.compress, let deflated = rawDeflate(rawData) {
                compressed = deflated
                method = 8
            } else {
                compressed = rawData
                method = 0
            }

            let localHeaderOffset = UInt32(archive.count)
            // Local file header
            archive.appendLE(UInt32(0x04034b50))
            archive.appendLE(UInt16(20)) // version needed
            archive.appendLE(UInt16(0x0800)) // UTF-8 flag
            archive.appendLE(method)
            archive.appendLE(UInt16(0)) // mod time
            archive.appendLE(UInt16(0)) // mod date
            archive.appendLE(UInt32(0)) // crc32 (unused by ZipArchive)
            archive.appendLE(UInt32(compressed.count))
            archive.appendLE(UInt32(rawData.count))
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0)) // extra length
            archive.append(nameData)
            archive.append(compressed)

            // Central directory header
            centralDir.appendLE(UInt32(0x02014b50))
            centralDir.appendLE(UInt16(20)) // version made by
            centralDir.appendLE(UInt16(20)) // version needed
            centralDir.appendLE(UInt16(0x0800)) // UTF-8 flag
            centralDir.appendLE(method)
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt32(0))
            centralDir.appendLE(UInt32(compressed.count))
            centralDir.appendLE(UInt32(rawData.count))
            centralDir.appendLE(UInt16(nameData.count))
            centralDir.appendLE(UInt16(0)) // extra
            centralDir.appendLE(UInt16(0)) // comment
            centralDir.appendLE(UInt16(0)) // disk
            centralDir.appendLE(UInt16(0)) // internal attr
            centralDir.appendLE(UInt32(0)) // external attr
            centralDir.appendLE(localHeaderOffset)
            centralDir.append(nameData)
        }

        let centralOffset = UInt32(archive.count)
        archive.append(centralDir)

        // End of central directory
        archive.appendLE(UInt32(0x06054b50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(files.count))
        archive.appendLE(UInt16(files.count))
        archive.appendLE(UInt32(centralDir.count))
        archive.appendLE(centralOffset)
        archive.appendLE(UInt16(0))

        return archive
    }

    private static func rawDeflate(_ data: Data) -> Data? {
        if data.isEmpty { return Data() }
        let dstCapacity = max(data.count * 2, 1024)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCapacity)
        defer { dst.deallocate() }

        let compressedSize = data.withUnsafeBytes { rawBuf -> Int in
            guard let src = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(dst, dstCapacity, src, data.count, nil, COMPRESSION_ZLIB)
        }
        guard compressedSize > 0 else { return nil }
        return Data(bytes: dst, count: compressedSize)
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        append(UnsafeBufferPointer(start: &v, count: 1))
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        append(UnsafeBufferPointer(start: &v, count: 1))
    }
}
