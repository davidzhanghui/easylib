import Compression
import ImageIO
import PDFKit
import SwiftData
import SwiftUI
import UIKit
import WebKit
import XCTest
@testable import EasyLib

final class EasyLibTests: XCTestCase {

    func testShelfCombinesReadingStatusFormatAndSort() {
        let first = Book(title: "卷 2", author: "Ada", format: .txt, fileName: "a", fileHash: "a", fileSize: 1, progress: 0.2)
        let next = Book(title: "卷 10", author: "Ada", format: .txt, fileName: "b", fileHash: "b", fileSize: 1, progress: 0.8)
        let other = Book(title: "卷 1", format: .pdf, fileName: "c", fileHash: "c", fileSize: 1, progress: 0.999)
        let books = [other, next, first]
        var query = ShelfQuery(status: .reading, order: .title, format: .txt, text: " ada ")
        XCTAssertEqual(query.results(in: books).map(\.id), [first.id, next.id])
        query.order = .progress
        XCTAssertEqual(query.results(in: books).first?.id, next.id)
        first.isPinned = true
        XCTAssertEqual(query.results(in: books).first?.id, first.id)
        query.status = .finished
        XCTAssertTrue(query.results(in: books).isEmpty)
        XCTAssertEqual(ShelfQuery(status: .finished).results(in: books).map(\.id), [other.id])
    }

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

        server.start(
            onFileReceived: { tempURL, fileName in
                receivedName = fileName
                receivedContent = (try? String(contentsOf: tempURL, encoding: .utf8)) ?? ""
                return (true, "已导入测试文件")
            },
            onBackupRequested: {
                ("easylib-backup.json", Data(#"{"ok":true}"#.utf8))
            }
        )
        defer { server.stop() }

        // Wait until listener transitions to ready
        for _ in 0..<40 {
            if server.isRunning { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(server.isRunning, "WiFiTransferServer failed to start: \(server.statusError ?? "unknown")")
        let token = server.authToken
        XCTAssertEqual(token.count, 6, "One-time PIN token must be 6 digits")
        XCTAssertTrue(server.serverURLString.contains("?token=\(token)"))

        // 0. Unauthenticated requests must be rejected with 401 and MUST NOT expose wildcard CORS
        let (_, unauthHealthResp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8089/health")!)
        let httpUnauthHealth = try XCTUnwrap(unauthHealthResp as? HTTPURLResponse)
        XCTAssertEqual(httpUnauthHealth.statusCode, 401)
        XCTAssertNil(httpUnauthHealth.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
        XCTAssertEqual(httpUnauthHealth.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
        XCTAssertEqual(httpUnauthHealth.value(forHTTPHeaderField: "X-Frame-Options"), "DENY")

        let (_, unauthBackupResp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8089/backup")!)
        XCTAssertEqual((unauthBackupResp as? HTTPURLResponse)?.statusCode, 401)

        var badTokenUploadReq = URLRequest(url: URL(string: "http://127.0.0.1:8089/upload")!)
        badTokenUploadReq.httpMethod = "POST"
        badTokenUploadReq.setValue("000000-wrong", forHTTPHeaderField: "X-Auth-Token")
        badTokenUploadReq.httpBody = Data("test".utf8)
        let (_, badTokenResp) = try await URLSession.shared.data(for: badTokenUploadReq)
        XCTAssertEqual((badTokenResp as? HTTPURLResponse)?.statusCode, 401)

        // Authorized backup download works
        let (backupData, authBackupResp) = try await URLSession.shared.data(
            from: URL(string: "http://127.0.0.1:8089/backup?token=\(token)")!
        )
        XCTAssertEqual((authBackupResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(String(decoding: backupData, as: UTF8.self), #"{"ok":true}"#)

        // 1. Test GET / upload webpage (bundled wifi_transfer.html)
        let getURL = URL(string: "http://127.0.0.1:8089/")!
        let (getData, getResp) = try await URLSession.shared.data(from: getURL)
        let httpGet = try XCTUnwrap(getResp as? HTTPURLResponse)
        XCTAssertEqual(httpGet.statusCode, 200)
        XCTAssertNil(httpGet.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
        let html = String(decoding: getData, as: UTF8.self)
        XCTAssertTrue(html.contains("轻阅 EasyLib · Wi-Fi 传书"))
        XCTAssertFalse(html.contains(".innerHTML"), "Web UI should avoid dynamic innerHTML assignments")

        // 2. Test POST /upload with Chinese filename + auth token
        let uploadURL = URL(string: "http://127.0.0.1:8089/upload")!
        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "X-Auth-Token")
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
        largeReq.setValue(token, forHTTPHeaderField: "X-Auth-Token")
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
        emptyReq.setValue(token, forHTTPHeaderField: "X-Auth-Token")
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
        let schema = Schema([Book.self, Highlight.self, Bookmark.self, ReadingSession.self, QuickNote.self])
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
            category: "小说",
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

        let quickIdea = QuickNote(
            content: "散步时想到一个 #产品 灵感",
            kind: .idea,
            isPinned: true,
            tags: ["思考"],
            inputMethod: .voice
        )
        let quickTask = QuickNote(
            content: "周末整理书单",
            kind: .task,
            isCompleted: true,
            tags: ["待办"]
        )
        srcContext.insert(quickIdea)
        srcContext.insert(quickTask)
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
        XCTAssertEqual(firstRestore.restoredQuickNotesCount, 2)

        let restoredNotes = try dstContext.fetch(FetchDescriptor<QuickNote>())
        XCTAssertEqual(restoredNotes.count, 2)
        XCTAssertTrue(restoredNotes.contains { $0.inputMethod == .voice && $0.isPinned && $0.kind == .idea })
        XCTAssertTrue(restoredNotes.contains { $0.kind == .task && $0.isCompleted })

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
        XCTAssertEqual(reimportedBook.category, "小说")
        XCTAssertEqual(ShelfQuery(category: "小说").results(in: [reimportedBook]).count, 1)
        reimportedBook.category = "已整理"
        XCTAssertEqual(reimportedBook.highlights.first?.note, "开篇名场面")
        XCTAssertEqual(reimportedBook.bookmarks.first?.excerpt, "叶凡抬头望天")

        // 4. Re-running restore must be idempotent (zero duplicate highlights, bookmarks, sessions, or quick notes)
        let secondRestore = try BackupService.restoreBackup(from: backupData, modelContext: dstContext)
        XCTAssertEqual(reimportedBook.category, "已整理")
        XCTAssertEqual(secondRestore.matchedBooksCount, 1)
        XCTAssertEqual(secondRestore.restoredHighlightsCount, 0)
        XCTAssertEqual(secondRestore.restoredBookmarksCount, 0)
        XCTAssertEqual(secondRestore.restoredSessionsCount, 0)
        XCTAssertEqual(secondRestore.restoredQuickNotesCount, 0)
    }

    // MARK: - QuickNote & Speech Helper Tests

    func testQuickNoteModelHashtagsTasksAndMarkdownExport() {
        let idea = QuickNote(
            content: "读书时冒出的好点子 #阅读 #灵感 #阅读",
            kind: .idea,
            isPinned: true,
            tags: ["#思考", "阅读"],
            inputMethod: .voice
        )
        XCTAssertEqual(idea.allTags, ["思考", "阅读", "灵感"])
        XCTAssertFalse(idea.isCompleted)

        let task = QuickNote(content: "晚上把《浮生六记》看完", kind: .task, tags: ["待办"])
        XCTAssertFalse(task.isCompleted)
        XCTAssertNil(task.completedAt)

        task.toggleCompleted()
        XCTAssertTrue(task.isCompleted)
        XCTAssertNotNil(task.completedAt)

        // Switching task -> idea resets completion state
        let converted = QuickNote(content: "临时任务", kind: .task, isCompleted: true)
        converted.kind = .idea
        XCTAssertFalse(converted.isCompleted)
        XCTAssertNil(converted.completedAt)

        let openTask = QuickNote(content: "买咖啡豆", kind: .task)
        let md = QuickNote.exportMarkdown(from: [idea, task, openTask])
        XCTAssertTrue(md.contains("# 轻阅 EasyLib 速记"))
        XCTAssertTrue(md.contains("- [ ] 买咖啡豆"))
        XCTAssertTrue(md.contains("- [x] 晚上把《浮生六记》看完"))
        XCTAssertTrue(md.contains("📌 读书时冒出的好点子"))
        XCTAssertTrue(md.contains("语音"))
    }

    func testSpeechRecognizerMergeTextHelper() {
        XCTAssertEqual(SpeechRecognizerService.mergeText(base: "", addition: "明天上午十点开会"), "明天上午十点开会")
        XCTAssertEqual(SpeechRecognizerService.mergeText(base: "第一条灵感", addition: "第二条补充"), "第一条灵感\n第二条补充")
        XCTAssertEqual(SpeechRecognizerService.mergeText(base: "Buy milk", addition: "and coffee"), "Buy milk and coffee")
        XCTAssertEqual(SpeechRecognizerService.mergeText(base: "已有内容", addition: "   "), "已有内容")
    }

    @MainActor
    func testBackupRestoreBackwardCompatibilityWithoutQuickNotes() throws {
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "appName": "EasyLib",
          "exportedAt": "2026-01-01T00:00:00Z",
          "books": [],
          "readingSessions": []
        }
        """
        let schema = Schema([Book.self, Highlight.self, Bookmark.self, ReadingSession.self, QuickNote.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])

        let summary = try BackupService.restoreBackup(from: Data(legacyJSON.utf8), modelContext: container.mainContext)
        XCTAssertEqual(summary.restoredQuickNotesCount, 0)
        XCTAssertEqual(summary.matchedBooksCount, 0)
    }

    // MARK: - Reader Pagination & Cross-Chapter Swipe Tests

    func testReaderPaginationPaddingAndSnappingAcrossRotations() {
        // Portrait with Home Indicator (34pt)
        let portraitPad = ReaderPaginationHelper.verticalPadding(safeAreaBottom: 34, isLandscape: false)
        XCTAssertEqual(portraitPad.top, 42)
        XCTAssertEqual(portraitPad.bottom, 68)

        // Landscape with Home Indicator (21pt)
        let landscapePad = ReaderPaginationHelper.verticalPadding(safeAreaBottom: 21, isLandscape: true)
        XCTAssertEqual(landscapePad.top, 36)
        XCTAssertEqual(landscapePad.bottom, 55)

        // Effective horizontal margin adapts comfortably on wide landscape viewports
        XCTAssertEqual(
            ReaderPaginationHelper.effectiveHorizontalMargin(baseMargin: 22, viewportWidth: 393, viewportHeight: 852),
            22
        )
        XCTAssertGreaterThanOrEqual(
            ReaderPaginationHelper.effectiveHorizontalMargin(baseMargin: 22, viewportWidth: 734, viewportHeight: 393),
            40
        )

        // After rotating from landscape back to portrait, stale non-multiple scroll offsets must snap to exact page edges
        let portraitWidth: CGFloat = 393
        let staleLandscapeOffset: CGFloat = 852 // 2 * 393 + 66 -> snaps cleanly to page 2 (786)
        let snapped = ReaderPaginationHelper.snappedOffsetX(
            currentOffsetX: staleLandscapeOffset,
            pageWidth: portraitWidth,
            totalPages: 23
        )
        XCTAssertEqual(snapped, 2 * portraitWidth, accuracy: 0.01)

        // Small WebKit trailing column overhang (e.g. +18pt) is absorbed so last page triggers next chapter in one swipe
        let effectiveMax = ReaderPaginationHelper.effectiveMaxOffsetX(
            contentWidth: 23 * portraitWidth + 18,
            pageWidth: portraitWidth,
            reportedTotalPages: 23
        )
        XCTAssertEqual(effectiveMax, 22 * portraitWidth, accuracy: 0.01)
    }

    func testReaderCrossChapterSingleSwipeDetection() {
        let pageWidth: CGFloat = 393
        let maxX: CGFloat = 22 * pageWidth

        // 1. Light flick at last page triggers next chapter in ONE swipe even when rubber-band overscroll is small
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .next,
                dragStartOffsetX: maxX,
                currentOffsetX: maxX + 8,
                maxOffsetX: maxX,
                velocityX: 0.35,
                translationX: -22
            )
        )

        // 2. Deliberate slow drag past 18pt triggers next chapter even at zero velocity
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .next,
                dragStartOffsetX: maxX,
                currentOffsetX: maxX + 20,
                maxOffsetX: maxX,
                velocityX: 0,
                translationX: -36
            )
        )

        // 3. Swiping from second-to-last page must NOT skip the last page into next chapter
        XCTAssertFalse(
            ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .next,
                dragStartOffsetX: maxX - pageWidth,
                currentOffsetX: maxX + 10,
                maxOffsetX: maxX,
                velocityX: 1.2,
                translationX: -200
            )
        )

        // 4. Tiny accidental nudge at last page does NOT trigger chapter switch
        XCTAssertFalse(
            ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .next,
                dragStartOffsetX: maxX,
                currentOffsetX: maxX + 4,
                maxOffsetX: maxX,
                velocityX: 0.02,
                translationX: -8
            )
        )

        // 5. Light flick right at first page triggers previous chapter in ONE swipe
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .previous,
                dragStartOffsetX: 0,
                currentOffsetX: -7,
                maxOffsetX: maxX,
                velocityX: -0.32,
                translationX: 20
            )
        )

        // 6. Single-page chapter (maxX == 0) supports both next & previous swipes cleanly
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .next,
                dragStartOffsetX: 0,
                currentOffsetX: 10,
                maxOffsetX: 0,
                velocityX: 0.3,
                translationX: -20
            )
        )
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerChapterSwipe(
                direction: .previous,
                dragStartOffsetX: 0,
                currentOffsetX: -10,
                maxOffsetX: 0,
                velocityX: -0.3,
                translationX: 20
            )
        )
    }

    @MainActor
    func testRealWKWebViewLandscapeAndPortraitRotationAlignment() async throws {
        let paragraph = String(repeating: "叶凡微微皱眉，望着远方翻涌的云海，心中思绪万千，这一段用于验证真实 WebKit 分页排版在横竖屏旋转后的列宽与页边界严格对齐。", count: 6)
        let chapter = TXTChapter(
            index: 0,
            title: "第一百六十章 九秘线索",
            content: Array(repeating: paragraph, count: 14).joined(separator: "\n")
        )
        let html = TXTParser.renderChapterHTML(chapter)
        let source = ReflowableContentSource.htmlString(html: html, identifier: "rot-test-ch0")

        var reportedPages = 0
        let reader = ReflowableWebReaderView(
            source: source,
            previousSource: nil,
            nextSource: nil,
            chapterIndex: 0,
            chapterTitle: chapter.title,
            initialProgress: 0,
            initialAnchor: nil,
            highlights: [],
            previousHighlights: [],
            nextHighlights: [],
            theme: .sepia,
            fontSize: 18,
            lineHeight: 1.75,
            fontFamily: .system,
            pageTurnMode: .paginated,
            horizontalMargin: 22,
            command: nil,
            onProgressChange: { _, _, total, _ in
                reportedPages = total
            },
            onToggleChrome: {},
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onSelectionChanged: { _ in },
            onHighlightTapped: { _ in },
            onPullBookmarkOffsetChanged: { _ in },
            onPullBookmarkReleased: { _ in }
        )

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let hostController = UIHostingController(rootView: reader)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        hostController.view.frame = window.bounds
        hostController.view.layoutIfNeeded()

        func findHostView(in view: UIView) -> ReaderWebHostView? {
            if let found = view as? ReaderWebHostView { return found }
            for sub in view.subviews {
                if let found = findHostView(in: sub) { return found }
            }
            return nil
        }

        // Wait for WKWebView initial layout & pagination
        for _ in 0..<40 {
            if reportedPages > 1 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let hostView = try XCTUnwrap(findHostView(in: hostController.view))
        let webView = try XCTUnwrap(hostView.activeWebView)
        XCTAssertGreaterThan(reportedPages, 1)

        // 1. Rotate to landscape (e.g. 734 x 393)
        window.frame = CGRect(x: 0, y: 0, width: 734, height: 393)
        hostController.view.frame = window.bounds
        hostController.view.setNeedsLayout()
        hostController.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(350))

        let landscapeWidth = webView.scrollView.bounds.width
        let landscapeColWidth = try await webView.evaluateJavaScript("parseFloat(getComputedStyle(document.body).columnWidth)") as? Double ?? 0
        let landscapeBodyHeight = try await webView.evaluateJavaScript("parseFloat(getComputedStyle(document.body).height)") as? Double ?? 0
        XCTAssertEqual(landscapeColWidth, Double(landscapeWidth), accuracy: 1.5, "Landscape column-width must match viewport width")
        XCTAssertEqual(landscapeBodyHeight, Double(webView.scrollView.bounds.height), accuracy: 1.5, "Landscape body height must match viewport height")

        // Swipe 2 pages forward in landscape
        let landscapeOffset = landscapeWidth * 2
        webView.scrollView.setContentOffset(CGPoint(x: landscapeOffset, y: 0), animated: false)
        try await Task.sleep(for: .milliseconds(120))

        // 2. Rotate back to portrait (393 x 852)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        hostController.view.frame = window.bounds
        hostController.view.setNeedsLayout()
        hostController.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(350))

        let portraitWidth = webView.scrollView.bounds.width
        let portraitColWidth = try await webView.evaluateJavaScript("parseFloat(getComputedStyle(document.body).columnWidth)") as? Double ?? 0
        let finalOffsetX = webView.scrollView.contentOffset.x
        let remainder = finalOffsetX.truncatingRemainder(dividingBy: portraitWidth)
        let distanceToPageBoundary = min(remainder, portraitWidth - remainder)

        XCTAssertEqual(portraitColWidth, Double(portraitWidth), accuracy: 1.5, "Portrait column-width must match viewport width after rotating back")
        XCTAssertLessThan(distanceToPageBoundary, 1.5, "Scroll offset \(finalOffsetX) must snap cleanly to an integer multiple of portrait width \(portraitWidth)")
    }

    @MainActor
    func testPullDownOffsetDoesNotTriggerRelayoutOrShiftPageContent() async throws {
        let paragraphs = (1...24).map { idx in
            "第\(idx)段：姜家二爷左右为难，论修为他一根指头就能碾死许易十次，可偏偏局面被许易死死掌握着，卡得他脖子都动弹不得。古墓遗宝他无法舍弃，家主爱子之性命他更无法舍弃。"
        }
        let chapter = TXTChapter(
            index: 0,
            title: "第225章骷髅",
            content: paragraphs.joined(separator: "\n")
        )
        let html = TXTParser.renderChapterHTML(chapter)
        let source = ReflowableContentSource.htmlString(html: html, identifier: "pull-bookmark-test-ch0")

        var reportedPages = 0
        let reader = ReflowableWebReaderView(
            source: source,
            previousSource: nil,
            nextSource: nil,
            chapterIndex: 0,
            chapterTitle: chapter.title,
            initialProgress: 0,
            initialAnchor: nil,
            highlights: [],
            previousHighlights: [],
            nextHighlights: [],
            theme: .sepia,
            fontSize: 18,
            lineHeight: 1.75,
            fontFamily: .system,
            pageTurnMode: .paginated,
            horizontalMargin: 22,
            command: nil,
            onProgressChange: { _, _, total, _ in
                reportedPages = total
            },
            onToggleChrome: {},
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onSelectionChanged: { _ in },
            onHighlightTapped: { _ in },
            onPullBookmarkOffsetChanged: { _ in },
            onPullBookmarkReleased: { _ in }
        )

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let hostController = UIHostingController(rootView: reader)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        hostController.view.frame = window.bounds
        hostController.view.layoutIfNeeded()

        func findHostView(in view: UIView) -> ReaderWebHostView? {
            if let found = view as? ReaderWebHostView { return found }
            for sub in view.subviews {
                if let found = findHostView(in: sub) { return found }
            }
            return nil
        }

        for _ in 0..<40 {
            if reportedPages > 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let hostView = try XCTUnwrap(findHostView(in: hostController.view))
        let webView = try XCTUnwrap(hostView.activeWebView)
        XCTAssertGreaterThan(reportedPages, 2)

        // Move to page 2
        let pageWidth = webView.scrollView.bounds.width
        webView.scrollView.setContentOffset(CGPoint(x: pageWidth, y: 0), animated: false)
        try await Task.sleep(for: .milliseconds(150))

        let paddingBefore = try await webView.evaluateJavaScript("parseFloat(getComputedStyle(document.body).paddingBottom)") as? Double ?? 0
        let scrollWidthBefore = try await webView.evaluateJavaScript("document.documentElement.scrollWidth") as? Double ?? 0
        let excerptBefore = try await webView.evaluateJavaScript("(function(){ var r = document.caretRangeFromPoint(60, 60); return r && r.startContainer ? r.startContainer.textContent : ''; })()") as? String ?? ""

        // Simulate SwiftUI `.offset(y: 80)` pushing the host view below window bottom & inflating its local safeAreaInsets.bottom
        hostController.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 80, right: 0)
        hostView.frame.origin.y += 80
        hostView.safeAreaInsetsDidChange()
        hostView.setNeedsLayout()
        hostView.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(220))

        let paddingAfter = try await webView.evaluateJavaScript("parseFloat(getComputedStyle(document.body).paddingBottom)") as? Double ?? 0
        let scrollWidthAfter = try await webView.evaluateJavaScript("document.documentElement.scrollWidth") as? Double ?? 0
        let excerptAfter = try await webView.evaluateJavaScript("(function(){ var r = document.caretRangeFromPoint(60, 60); return r && r.startContainer ? r.startContainer.textContent : ''; })()") as? String ?? ""

        XCTAssertEqual(paddingAfter, paddingBefore, accuracy: 0.5, "Pull-down offset must not inflate CSS body padding-bottom")
        XCTAssertEqual(scrollWidthAfter, scrollWidthBefore, accuracy: 1.0, "Pull-down offset must not trigger multi-column repagination")
        XCTAssertEqual(excerptAfter, excerptBefore, "Page 2 top content must remain unchanged during pull-down bookmark")

        // Also verify pull-lock suppresses transient bounds height shrink (e.g. status bar show on non-notch devices)
        hostView.isPullingBookmark = true
        hostView.frame.size.height -= 24
        hostView.setNeedsLayout()
        hostView.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(150))

        let scrollWidthLocked = try await webView.evaluateJavaScript("document.documentElement.scrollWidth") as? Double ?? 0
        XCTAssertEqual(scrollWidthLocked, scrollWidthBefore, accuracy: 1.0, "Transient height change while pulling bookmark must not trigger relayout")
    }

    func testBookmarkMatchesOnlyExactPageInLongChapter() {
        // 41-page chapter (step = 0.025 per page): bookmark on page 4 (progress = 3 / 40 = 0.075)
        let bookmarkProgress = 3.0 / 40.0
        for page in 1...41 {
            let pageProgress = Double(page - 1) / 40.0
            let matched = ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
                bookmarkChapterIndex: 200,
                bookmarkProgress: bookmarkProgress,
                currentChapterIndex: 200,
                currentChapterProgress: pageProgress,
                currentPageInChapter: page,
                totalPagesInChapter: 41,
                isPDF: false,
                isPaginated: true
            )
            XCTAssertEqual(matched, page == 4, "Page \(page) in a 41-page chapter should match iff page == 4")
        }

        // Different chapter must never match
        XCTAssertFalse(
            ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
                bookmarkChapterIndex: 200,
                bookmarkProgress: bookmarkProgress,
                currentChapterIndex: 201,
                currentChapterProgress: bookmarkProgress,
                currentPageInChapter: 4,
                totalPagesInChapter: 41,
                isPDF: false,
                isPaginated: true
            )
        )

        // Scroll mode uses adaptive narrow tolerance (< half a screen), never spilling across multiple pages
        XCTAssertTrue(
            ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
                bookmarkChapterIndex: 5,
                bookmarkProgress: 0.075,
                currentChapterIndex: 5,
                currentChapterProgress: 0.078,
                currentPageInChapter: 4,
                totalPagesInChapter: 41,
                isPDF: false,
                isPaginated: false
            )
        )
        XCTAssertFalse(
            ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
                bookmarkChapterIndex: 5,
                bookmarkProgress: 0.075,
                currentChapterIndex: 5,
                currentChapterProgress: 0.025,
                currentPageInChapter: 2,
                totalPagesInChapter: 41,
                isPDF: false,
                isPaginated: false
            )
        )

        // PDF matches strictly by page/chapter index
        XCTAssertTrue(
            ReaderPaginationHelper.bookmarkMatchesCurrentSpot(
                bookmarkChapterIndex: 10,
                bookmarkProgress: 0,
                currentChapterIndex: 10,
                currentChapterProgress: 0,
                currentPageInChapter: 11,
                totalPagesInChapter: 100,
                isPDF: true,
                isPaginated: true
            )
        )
    }

    func testBookLibraryArticleFlagAndFavoritesStorePersistence() throws {
        let localBook = Book(
            title: "遮天",
            author: "辰东",
            format: .txt,
            fileName: "zhetian.txt",
            fileHash: "hash-local",
            fileSize: 1024
        )
        XCTAssertFalse(localBook.isLibraryArticle)

        let libraryBook = Book(
            title: "Claude Code 团队如何做代码审查",
            author: "Anthropic",
            format: .epub,
            fileName: "cc-review.epub",
            fileHash: "hash-article",
            fileSize: 2048,
            sourceFeedURL: LibraryFeedService.defaultFeedURL,
            sourceArticleID: "cc-code-review"
        )
        XCTAssertTrue(libraryBook.isLibraryArticle)

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-fav-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let feed = LibraryFeed(
            title: "X 长文深度研读库",
            feedURL: LibraryFeedService.defaultFeedURL
        )
        let article1 = RemoteLibraryArticle(
            id: "cc-code-review",
            title: "Claude Code 团队如何做代码审查",
            subtitle: nil,
            author: "Anthropic",
            publishedAt: "2026-04-01",
            summary: "工程实践拆解",
            estimatedMinutes: 12,
            imageCount: 3,
            cover: nil,
            epub: "articles/cc-code-review.epub",
            webUrl: nil,
            sourceUrl: "https://x.com/example/status/1",
            sha256: "hash-article",
            fileSize: 2048
        )
        let article2 = RemoteLibraryArticle(
            id: "super-ai",
            title: "超级智能正在来临",
            subtitle: nil,
            author: "Alexandr Wang",
            publishedAt: "2026-04-05",
            summary: "前沿观察",
            estimatedMinutes: 8,
            imageCount: 1,
            cover: nil,
            epub: "articles/super-ai.epub",
            webUrl: nil,
            sourceUrl: nil,
            sha256: "hash-article-2",
            fileSize: 1024
        )

        let store = LibraryFavoritesStore(storageURL: tempFile)
        XCTAssertFalse(store.isFavorited(articleID: article1.id, feedURL: feed.feedURL))

        XCTAssertTrue(store.toggle(article: article1, feed: feed))
        XCTAssertTrue(store.toggle(article: article2, feed: feed))
        XCTAssertEqual(store.items.count, 2)
        XCTAssertTrue(store.isFavorited(book: libraryBook))

        // Reload from disk verifies JSON persistence
        let reloaded = LibraryFavoritesStore(storageURL: tempFile)
        XCTAssertEqual(reloaded.items.count, 2)
        XCTAssertTrue(reloaded.isFavorited(articleID: article1.id, feedURL: feed.feedURL))

        // Toggle via Book inside article reader un-favorites cleanly
        XCTAssertFalse(reloaded.toggle(book: libraryBook, matchingFeed: feed))
        XCTAssertEqual(reloaded.items.count, 1)

        // Remove all
        reloaded.removeAll()
        XCTAssertTrue(reloaded.items.isEmpty)
    }

    func testLibraryArticlesGroupedByYearMonth() {
        func makeArticle(id: String, date: String) -> RemoteLibraryArticle {
            RemoteLibraryArticle(
                id: id,
                title: id,
                subtitle: nil,
                author: "Tester",
                publishedAt: date,
                summary: "",
                estimatedMinutes: 5,
                imageCount: 0,
                cover: nil,
                epub: "epubs/\(id).epub",
                webUrl: nil,
                sourceUrl: nil,
                sha256: "hash-\(id)",
                fileSize: 512
            )
        }

        let input = [
            makeArticle(id: "nov-03", date: "2026-11-03"),
            makeArticle(id: "dec-02", date: "2026-12-02"),
            makeArticle(id: "nov-30", date: "2026-11-30"),
            makeArticle(id: "unknown-date", date: "invalid"),
            makeArticle(id: "jan-12", date: "2026-01-12")
        ]

        let groups = LibraryFeedService.groupArticlesByYearMonth(input)
        XCTAssertEqual(groups.map(\.id), ["2026-12", "2026-11", "2026-01", "unknown"])
        XCTAssertEqual(groups.map(\.title), ["2026年12月", "2026年11月", "2026年1月", "其他时间"])
        XCTAssertEqual(groups[1].articles.map(\.id), ["nov-30", "nov-03"])
    }

    func testWiFiTransferServerChunkedResumableAndCancelFlow() async throws {
        let testPort: UInt16 = 18091
        let server = WiFiTransferServer(port: testPort)
        var importedName = ""
        var importedBytes = Data()

        server.start { tempURL, fileName in
            importedName = fileName
            importedBytes = (try? Data(contentsOf: tempURL)) ?? Data()
            return (true, "已分片导入《\(fileName)》")
        }
        defer { server.stop() }

        for _ in 0..<40 {
            if server.isRunning { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(server.isRunning)

        let base = "http://127.0.0.1:\(testPort)"
        let token = server.authToken
        let chunkA = Data(repeating: 0x41, count: 600_000)
        let chunkB = Data(repeating: 0x42, count: 450_000)
        var fullPayload = Data()
        fullPayload.append(chunkA)
        fullPayload.append(chunkB)

        // 1. Init chunked upload
        var initReq = URLRequest(url: URL(string: "\(base)/api/uploads/init")!)
        initReq.httpMethod = "POST"
        initReq.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        initReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        initReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "fileName": "图解密码技术.pdf",
            "fileSize": fullPayload.count,
            "fingerprint": "fp-crypto-pdf-v1",
            "chunkSize": chunkA.count
        ])
        let (initData, initResp) = try await URLSession.shared.data(for: initReq)
        XCTAssertEqual((initResp as? HTTPURLResponse)?.statusCode, 200)
        let initJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: initData) as? [String: Any])
        let uploadId = try XCTUnwrap(initJSON["uploadId"] as? String)
        XCTAssertEqual((initJSON["uploadedOffset"] as? NSNumber)?.intValue, 0)

        // 2. Upload chunk 1
        var put1 = URLRequest(url: URL(string: "\(base)/api/uploads/\(uploadId)/chunk?offset=0")!)
        put1.httpMethod = "PUT"
        put1.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        put1.httpBody = chunkA
        let (_, put1Resp) = try await URLSession.shared.data(for: put1)
        XCTAssertEqual((put1Resp as? HTTPURLResponse)?.statusCode, 200)

        // 3. Re-init with same fingerprint -> verifies server resumes at chunkA.count
        let (resumeData, resumeResp) = try await URLSession.shared.data(for: initReq)
        XCTAssertEqual((resumeResp as? HTTPURLResponse)?.statusCode, 200)
        let resumeJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: resumeData) as? [String: Any])
        XCTAssertEqual(resumeJSON["uploadId"] as? String, uploadId)
        XCTAssertEqual(resumeJSON["resumed"] as? Bool, true)
        XCTAssertEqual((resumeJSON["uploadedOffset"] as? NSNumber)?.intValue, chunkA.count)

        // 4. Upload chunk 2 at resumed offset
        var put2 = URLRequest(url: URL(string: "\(base)/api/uploads/\(uploadId)/chunk?offset=\(chunkA.count)")!)
        put2.httpMethod = "PUT"
        put2.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        put2.httpBody = chunkB
        let (_, put2Resp) = try await URLSession.shared.data(for: put2)
        XCTAssertEqual((put2Resp as? HTTPURLResponse)?.statusCode, 200)

        // 5. Complete upload and verify byte-exact assembly
        var completeReq = URLRequest(url: URL(string: "\(base)/api/uploads/\(uploadId)/complete")!)
        completeReq.httpMethod = "POST"
        completeReq.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        let (doneData, doneResp) = try await URLSession.shared.data(for: completeReq)
        XCTAssertEqual((doneResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(String(decoding: doneData, as: UTF8.self).contains("已分片导入"))
        XCTAssertEqual(importedName, "图解密码技术.pdf")
        XCTAssertEqual(importedBytes, fullPayload)

        // 6. Test cancel cleans up session immediately
        var cancelInitReq = URLRequest(url: URL(string: "\(base)/api/uploads/init")!)
        cancelInitReq.httpMethod = "POST"
        cancelInitReq.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        cancelInitReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        cancelInitReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "fileName": "cancel-me.pdf",
            "fileSize": 1024,
            "fingerprint": "fp-cancel"
        ])
        let (cData, _) = try await URLSession.shared.data(for: cancelInitReq)
        let cJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: cData) as? [String: Any])
        let cancelID = try XCTUnwrap(cJSON["uploadId"] as? String)

        var delReq = URLRequest(url: URL(string: "\(base)/api/uploads/\(cancelID)")!)
        delReq.httpMethod = "DELETE"
        delReq.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        let (_, delResp) = try await URLSession.shared.data(for: delReq)
        XCTAssertEqual((delResp as? HTTPURLResponse)?.statusCode, 200)

        var statusReq = URLRequest(url: URL(string: "\(base)/api/uploads/\(cancelID)/status")!)
        statusReq.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        let (_, statusResp) = try await URLSession.shared.data(for: statusReq)
        XCTAssertEqual((statusResp as? HTTPURLResponse)?.statusCode, 404)
    }

    func testLLMChatServiceThreeProtocolsAndChatStore() throws {
        // 1. OpenAI Chat Completions request + SSE parsing
        let chatProvider = LLMProviderConfig(
            name: "Magpie-ds",
            apiProtocol: .openAIChatCompletions,
            baseURL: "http://127.0.0.1:3425/v1",
            model: "deepseek-v4",
            apiKey: "magpie",
            thinkingMode: .enabled,
            systemPrompt: "你是阅读助手",
            userPromptTemplate: "请简要回答：{$input}"
        )
        let imgAtt = ChatImageAttachment(fileName: "sample.jpg", mimeType: "image/jpeg")
        let userMsg = ChatMessage(role: .user, content: "什么是第一性原理？", attachments: [imgAtt])
        let chatReq = try LLMChatService.buildRequest(
            provider: chatProvider,
            messages: [userMsg],
            stream: true,
            imageBase64Provider: { _ in "AQID" }
        )
        XCTAssertEqual(chatReq.url?.absoluteString, "http://127.0.0.1:3425/v1/chat/completions")
        XCTAssertEqual(chatReq.value(forHTTPHeaderField: "Authorization"), "Bearer magpie")
        let chatBody = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(chatReq.httpBody)) as? [String: Any])
        XCTAssertEqual(chatBody["reasoning_effort"] as? String, "high")

        let chatDelta = LLMChatService.parseSSEPayload(
            #"{"choices":[{"delta":{"content":"你好","reasoning_content":"思考中"}}]}"#,
            protocol: .openAIChatCompletions
        )
        XCTAssertEqual(chatDelta.contentDelta, "你好")
        XCTAssertEqual(chatDelta.reasoningDelta, "思考中")

        // 2. OpenAI Responses request + SSE parsing
        let respProvider = LLMProviderConfig(
            name: "OpenAI-Resp",
            apiProtocol: .openAIResponses,
            baseURL: "https://api.openai.com/v1",
            model: "gpt-5",
            apiKey: "sk-test",
            thinkingMode: .enabled
        )
        let respReq = try LLMChatService.buildRequest(
            provider: respProvider,
            messages: [userMsg],
            stream: true,
            imageBase64Provider: { _ in "AQID" }
        )
        XCTAssertEqual(respReq.url?.absoluteString, "https://api.openai.com/v1/responses")
        let respDelta = LLMChatService.parseSSEPayload(
            #"{"type":"response.output_text.delta","delta":"世界"}"#,
            protocol: .openAIResponses
        )
        XCTAssertEqual(respDelta.contentDelta, "世界")

        // 3. Anthropic Messages request + SSE parsing
        let claudeProvider = LLMProviderConfig(
            name: "Claude",
            apiProtocol: .anthropicMessages,
            baseURL: "https://api.anthropic.com/v1",
            model: "claude-sonnet-4-5",
            apiKey: "sk-ant-test",
            thinkingMode: .disabled
        )
        let claudeReq = try LLMChatService.buildRequest(
            provider: claudeProvider,
            messages: [userMsg],
            stream: true,
            imageBase64Provider: { _ in "AQID" }
        )
        XCTAssertEqual(claudeReq.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(claudeReq.value(forHTTPHeaderField: "x-api-key"), "sk-ant-test")
        XCTAssertEqual(claudeReq.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let claudeDelta = LLMChatService.parseSSEPayload(
            #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Claude回复"}}"#,
            protocol: .anthropicMessages
        )
        XCTAssertEqual(claudeDelta.contentDelta, "Claude回复")

        // 4. ChatStore persistence + QuickNote formatting
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-chat-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ChatStore(baseDirectory: tempDir)
        let p1 = store.addProvider(chatProvider)
        let p2 = store.addProvider(claudeProvider)
        store.moveProviderUp(id: p2.id)
        XCTAssertEqual(store.providers.first?.id, p2.id)

        let conv = store.createConversation()
        store.appendMessage(ChatMessage(role: .user, content: "列出三项今日待办"), to: conv.id)
        store.appendMessage(ChatMessage(role: .assistant, content: "1. 写代码\n2. 跑测试\n3. 发版"), to: conv.id)

        let reloaded = ChatStore(baseDirectory: tempDir)
        XCTAssertEqual(reloaded.providers.count, 2)
        XCTAssertEqual(reloaded.conversations.count, 1)
        let loadedConv = try XCTUnwrap(reloaded.conversations.first)
        XCTAssertEqual(loadedConv.title, "列出三项今日待办")
        XCTAssertTrue(loadedConv.formattedForQuickNote(kind: .idea).contains("写代码"))
        XCTAssertTrue(loadedConv.formattedForQuickNote(kind: .task).contains("写代码"))
        XCTAssertEqual(reloaded.providers.last?.id, p1.id)
    }

    // MARK: - EPUB HTML Charset Normalization Tests

    @MainActor
    func testEPUBCharsetNormalizationFixesUTF8WithoutMetaAndGBK() async throws {
        // 1. UTF-8 HTML without <meta charset> (exact pattern of e-book-拿得起放不下的大唐史.epub)
        let rawNoMetaHTML = """
        <!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd"><html xmlns="http://www.w3.org/1999/xhtml">
        <head>
        <title>Contents</title>
        </head>
        <body>
        <div class="sgc-toc-title">目录</div>
        <p>拿得起放不下的大唐史·壹</p>
        </body>
        </html>
        """
        let normalizedData = try XCTUnwrap(EPUBParser.normalizeHTMLDataToUTF8(Data(rawNoMetaHTML.utf8)))
        let normalizedString = try XCTUnwrap(String(data: normalizedData, encoding: .utf8))
        XCTAssertTrue(normalizedString.contains(#"<meta charset="utf-8" />"#))
        XCTAssertTrue(normalizedString.contains("目录"))

        // Already normalized file should return nil (idempotent, no unnecessary disk write)
        XCTAssertNil(EPUBParser.normalizeHTMLDataToUTF8(normalizedData))

        // 2. Legacy GB18030 HTML with charset=gb2312 is transcoded cleanly to UTF-8
        let gbHTML = "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=gb2312\"></head><body><p>贞观之治与开元盛世</p></body></html>"
        let gb18030Raw = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        let gbData = try XCTUnwrap(gbHTML.data(using: String.Encoding(rawValue: gb18030Raw)))
        let transcodedData = try XCTUnwrap(EPUBParser.normalizeHTMLDataToUTF8(gbData))
        let transcodedString = try XCTUnwrap(String(data: transcodedData, encoding: .utf8))
        XCTAssertTrue(transcodedString.contains("charset=utf-8"))
        XCTAssertTrue(transcodedString.contains("贞观之治与开元盛世"))

        // 3. End-to-end WKWebView.loadFileURL verification on normalized .html file
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-charset-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let chapterURL = tempDir.appendingPathComponent("text00000.html")
        try Data(rawNoMetaHTML.utf8).write(to: chapterURL)
        EPUBParser.normalizeExtractedHTMLCharsets(in: tempDir)

        var lastExcerpt = ""
        let reader = ReflowableWebReaderView(
            source: .epubFile(fileURL: chapterURL, readAccessURL: tempDir),
            previousSource: nil,
            nextSource: nil,
            chapterIndex: 0,
            chapterTitle: "目录",
            initialProgress: 0,
            initialAnchor: nil,
            highlights: [],
            previousHighlights: [],
            nextHighlights: [],
            theme: .sepia,
            fontSize: 18,
            lineHeight: 1.75,
            fontFamily: .system,
            pageTurnMode: .paginated,
            horizontalMargin: 22,
            command: nil,
            onProgressChange: { _, _, _, excerpt in
                lastExcerpt = excerpt
            },
            onToggleChrome: {},
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onSelectionChanged: { _ in },
            onHighlightTapped: { _ in },
            onPullBookmarkOffsetChanged: { _ in },
            onPullBookmarkReleased: { _ in }
        )

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let vc = UIHostingController(rootView: reader)
        window.rootViewController = vc
        window.makeKeyAndVisible()
        vc.view.frame = window.bounds
        vc.view.layoutIfNeeded()

        for _ in 0..<100 {
            if lastExcerpt.contains("目录") || lastExcerpt.contains("大唐史") { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(
            lastExcerpt.contains("目录") || lastExcerpt.contains("大唐史"),
            "Expected clean Chinese UTF-8 rendering in WKWebView, got: \(lastExcerpt)"
        )
    }

    // MARK: - Online Library Subscription & Sync Tests

    func testLibraryFeedURLNormalization() {
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://x-article-translate.zkf15138.workers.dev"),
            "https://x-article-translate.zkf15138.workers.dev/catalog.json"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("x-article-translate.vercel.app/"),
            "https://x-article-translate.vercel.app/catalog.json"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://davidzhanghui.github.io/x-article-translate"),
            "https://davidzhanghui.github.io/x-article-translate/catalog.json"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://example.com/feeds/custom.json"),
            "https://example.com/feeds/custom.json"
        )
        XCTAssertNil(LibraryFeedService.normalizeFeedURL("   "))
    }

    func testLibraryCatalogDecodeAndRelativeURLs() throws {
        let json = """
        {
          "schemaVersion": 1,
          "id": "x-article-translate",
          "title": "X 长文深度研读库",
          "description": "深度长文归档",
          "category": "X 长文",
          "homepage": "https://x-article-translate.zkf15138.workers.dev/",
          "generatedAt": "2026-12-01T08:55:10Z",
          "items": [
            {
              "id": "superintelligence-is-arriving",
              "title": "超级智能正在来临",
              "subtitle": "Superintelligence is Arriving",
              "author": "Alexandr Wang",
              "publishedAt": "2026-11-22",
              "summary": "概要文本",
              "estimatedMinutes": 10,
              "imageCount": 0,
              "cover": "superintelligence-is-arriving/images/cover.jpg",
              "epub": "epubs/superintelligence-is-arriving.epub",
              "webUrl": "superintelligence-is-arriving/superintelligence-is-arriving-zh.html",
              "sourceUrl": "https://x.com/alexandr_wang/status/2124636606959345776",
              "sha256": "abc123",
              "fileSize": 14300
            }
          ]
        }
        """

        let catalog = try LibraryFeedService.decodeCatalog(from: Data(json.utf8))
        XCTAssertEqual(catalog.schemaVersion, 1)
        XCTAssertEqual(catalog.items.count, 1)

        let article = try XCTUnwrap(catalog.items.first)
        let ghCatalogURL = try XCTUnwrap(URL(string: "https://davidzhanghui.github.io/x-article-translate/catalog.json"))
        XCTAssertEqual(
            article.resolvedEPUBURL(relativeTo: ghCatalogURL)?.absoluteString,
            "https://davidzhanghui.github.io/x-article-translate/epubs/superintelligence-is-arriving.epub"
        )
        XCTAssertEqual(
            article.resolvedCoverURL(relativeTo: ghCatalogURL)?.absoluteString,
            "https://davidzhanghui.github.io/x-article-translate/superintelligence-is-arriving/images/cover.jpg"
        )

        let cfCatalogURL = try XCTUnwrap(URL(string: "https://x-article-translate.zkf15138.workers.dev/catalog.json"))
        XCTAssertEqual(
            article.resolvedEPUBURL(relativeTo: cfCatalogURL)?.absoluteString,
            "https://x-article-translate.zkf15138.workers.dev/epubs/superintelligence-is-arriving.epub"
        )
    }

    func testLibraryArticleSyncStateMachine() {
        let feedURL = "https://x-article-translate.zkf15138.workers.dev/catalog.json"
        let article = RemoteLibraryArticle(
            id: "demo-article",
            title: "测试文章",
            subtitle: nil,
            author: "Tester",
            publishedAt: "2026-12-01",
            summary: "摘要",
            estimatedMinutes: 8,
            imageCount: 1,
            cover: nil,
            epub: "epubs/demo-article.epub",
            webUrl: nil,
            sourceUrl: nil,
            sha256: "hash_v2",
            fileSize: 2048
        )

        // 1. Not downloaded
        let stateMissing = LibraryFeedService.syncState(for: article, feedURL: feedURL, localBooks: [])
        if case .notDownloaded = stateMissing {
            // expected
        } else {
            XCTFail("Expected .notDownloaded")
        }

        // 2. Local book matched by sourceArticleID with old hash -> .updateAvailable
        let outdatedBook = Book(
            title: "测试文章",
            author: "Tester",
            format: .epub,
            fileName: "old.epub",
            fileHash: "hash_v1",
            fileSize: 1024,
            category: "X 长文",
            sourceFeedURL: feedURL,
            sourceArticleID: "demo-article"
        )
        let stateOutdated = LibraryFeedService.syncState(for: article, feedURL: feedURL, localBooks: [outdatedBook])
        if case .updateAvailable(let book) = stateOutdated {
            XCTAssertEqual(book.id, outdatedBook.id)
        } else {
            XCTFail("Expected .updateAvailable")
        }

        // 3. Local book matched by hash even without sourceArticleID -> .downloaded
        let manualBook = Book(
            title: "手动导入的同篇文章",
            author: "Tester",
            format: .epub,
            fileName: "manual.epub",
            fileHash: "HASH_V2",
            fileSize: 2048
        )
        let stateSynced = LibraryFeedService.syncState(for: article, feedURL: feedURL, localBooks: [manualBook])
        if case .downloaded(let book) = stateSynced {
            XCTAssertEqual(book.id, manualBook.id)
        } else {
            XCTFail("Expected .downloaded")
        }
    }

    func testLibraryFeedAutoRefreshPolicy() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let dummyData = Data("{}".utf8)

        // Missing cache or lastSyncedAt always refreshes.
        XCTAssertTrue(LibraryFeedService.shouldAutoRefresh(cachedCatalogData: nil, lastSyncedAt: base, now: base))
        XCTAssertTrue(LibraryFeedService.shouldAutoRefresh(cachedCatalogData: dummyData, lastSyncedAt: nil, now: base))

        // Fresh cache within staleInterval skips refresh.
        XCTAssertFalse(
            LibraryFeedService.shouldAutoRefresh(
                cachedCatalogData: dummyData,
                lastSyncedAt: base.addingTimeInterval(-299),
                now: base
            )
        )

        // Stale cache at/after staleInterval triggers refresh.
        XCTAssertTrue(
            LibraryFeedService.shouldAutoRefresh(
                cachedCatalogData: dummyData,
                lastSyncedAt: base.addingTimeInterval(-300),
                now: base
            )
        )

        // Retry cooldown prevents immediate repeated attempts.
        XCTAssertFalse(
            LibraryFeedService.shouldAutoRefresh(
                cachedCatalogData: dummyData,
                lastSyncedAt: base.addingTimeInterval(-600),
                lastAttemptAt: base.addingTimeInterval(-29),
                now: base
            )
        )
        XCTAssertTrue(
            LibraryFeedService.shouldAutoRefresh(
                cachedCatalogData: dummyData,
                lastSyncedAt: base.addingTimeInterval(-600),
                lastAttemptAt: base.addingTimeInterval(-30),
                now: base
            )
        )

        // Clock rollback relative to lastSyncedAt triggers refresh.
        XCTAssertTrue(
            LibraryFeedService.shouldAutoRefresh(
                cachedCatalogData: dummyData,
                lastSyncedAt: base.addingTimeInterval(60),
                now: base
            )
        )
    }

    @MainActor
    func testLibraryFeedFetchForceReloadAndCatalogReplacement() async throws {
        let feedURL = "https://example.com/x-kol-daily/catalog.json"
        let oldJSON = """
        {
          "schemaVersion": 1,
          "id": "x-kol-daily",
          "title": "X KOL 日报",
          "description": "旧清单",
          "category": "KOL 日报",
          "homepage": "https://example.com/x-kol-daily/",
          "generatedAt": "2026-12-04T00:00:00Z",
          "items": [
            {
              "id": "x-kol-daily-2026-12-04",
              "title": "X KOL 日报 · 2026-12-04",
              "author": "david-kol-x-news",
              "publishedAt": "2026-12-04",
              "summary": "旧一期",
              "epub": "2026-12-04/daily.epub",
              "sha256": "oldhash",
              "fileSize": 100
            },
            {
              "id": "x-kol-daily-2026-12-03",
              "title": "X KOL 日报 · 2026-12-03",
              "author": "david-kol-x-news",
              "publishedAt": "2026-12-03",
              "summary": "旧二期",
              "epub": "2026-12-03/daily.epub",
              "sha256": "oldhash2",
              "fileSize": 100
            }
          ]
        }
        """
        let newJSON = """
        {
          "schemaVersion": 1,
          "id": "x-kol-daily",
          "title": "X KOL 日报",
          "description": "最新清单",
          "category": "KOL 日报",
          "homepage": "https://example.com/x-kol-daily/",
          "generatedAt": "2026-12-19T16:27:02Z",
          "items": [
            {
              "id": "x-kol-daily-2026-12-19",
              "title": "X KOL 日报 · 2026-12-19",
              "author": "david-kol-x-news",
              "publishedAt": "2026-12-19",
              "summary": "新一期",
              "epub": "2026-12-19/daily.epub",
              "sha256": "newhash",
              "fileSize": 200
            }
          ]
        }
        """

        let oldData = Data(oldJSON.utf8)
        let newData = Data(newJSON.utf8)
        var capturedIfNoneMatch: [String?] = []

        MockLibraryFeedURLProtocol.requestHandler = { request in
            capturedIfNoneMatch.append(request.value(forHTTPHeaderField: "If-None-Match"))
            let url = try XCTUnwrap(request.url)
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"old-etag\"" {
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 304,
                    httpVersion: nil,
                    headerFields: ["ETag": "\"old-etag\""]
                )!
                return (response, Data())
            }
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["ETag": "\"new-etag\"", "Content-Type": "application/json"]
            )!
            return (response, newData)
        }
        defer { MockLibraryFeedURLProtocol.requestHandler = nil }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockLibraryFeedURLProtocol.self]
        let session = URLSession(configuration: config)

        // 1. Non-forced fetch sends If-None-Match and preserves cache on 304.
        let notModifiedResult = try await LibraryFeedService.fetchRemoteCatalog(
            feedURLString: feedURL,
            etag: "\"old-etag\"",
            cachedData: oldData,
            forceReload: false,
            session: session
        )
        XCTAssertTrue(notModifiedResult.notModified)
        XCTAssertEqual(notModifiedResult.catalog.items.count, 2)
        XCTAssertEqual(capturedIfNoneMatch.last ?? nil, "\"old-etag\"")

        // 2. Forced refresh omits If-None-Match and replaces cached catalog completely.
        let schema = Schema([LibraryFeed.self])
        let modelConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [modelConfig])
        let context = container.mainContext
        let feed = LibraryFeed(
            title: "X KOL 日报",
            feedURL: feedURL,
            etag: "\"old-etag\"",
            lastSyncedAt: Date().addingTimeInterval(-3600),
            cachedCatalogData: oldData
        )
        context.insert(feed)
        try context.save()

        let refreshedCatalog = try await LibraryFeedService.refreshFeed(
            feed,
            modelContext: context,
            forceReload: true,
            session: session
        )
        XCTAssertNil(capturedIfNoneMatch.last ?? nil)
        XCTAssertEqual(refreshedCatalog.items.map(\.id), ["x-kol-daily-2026-12-19"])
        XCTAssertEqual(feed.cachedCatalog?.items.map(\.id), ["x-kol-daily-2026-12-19"])
        XCTAssertEqual(feed.etag, "\"new-etag\"")
        XCTAssertEqual(feed.subtitle, "最新清单")
    }

    func testLibraryFeedNormalizeSupportsAIHOTAndRSS() {
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://aihot.news/daily"),
            AIHOTFeedAdapter.defaultDigestFeedURL
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("aihot.news"),
            AIHOTFeedAdapter.defaultDigestFeedURL
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://aihot.news/api/v1/dailies?include=weekly"),
            "https://aihot.news/api/v1/dailies?include=weekly"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://aihot.news/feed/full.xml"),
            "https://aihot.news/feed/full.xml"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://example.com/blog/rss"),
            "https://example.com/blog/rss"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://example.com/atom.xml"),
            "https://example.com/atom.xml"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("http://10.0.0.1:8090/tok/hot/ithome?rss=true"),
            "http://10.0.0.1:8090/tok/hot/ithome?rss=true"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("http://10.0.0.1:8090/tok/rsshub/hackernews/best"),
            "http://10.0.0.1:8090/tok/rsshub/hackernews/best"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://example.com/news?format=rss"),
            "https://example.com/news?format=rss"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("http://10.0.0.1:8090/tok/wewe/feeds/all.atom"),
            "http://10.0.0.1:8090/tok/wewe/feeds/all.atom"
        )
        XCTAssertEqual(
            LibraryFeedService.normalizeFeedURL("https://hnrss.org/best"),
            "https://hnrss.org/best"
        )
    }

    func testRSSParserHandlesBareAmpersandsAndTitleOnlyItems() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0">
          <channel>
            <title>IT之家</title>
            <link>https://m.ithome.com/rankm/</link>
            <description>R&D 科技热榜</description>
            <item>
              <title><![CDATA[尊界 V800 调查结果公布]]></title>
              <link>https://www.ithome.com/0/104/4376.htm?a=1&b=2</link>
              <guid isPermaLink="false">1044376</guid>
              <pubDate>Sun, 20 Dec 2026 07:33:46 GMT</pubDate>
            </item>
          </channel>
        </rss>
        """
        let catalog = try RSSFeedParser.parse(data: Data(xml.utf8), feedURL: "http://10.0.0.1:8090/tok/hot/ithome?rss=true")
        XCTAssertEqual(catalog.title, "IT之家")
        XCTAssertEqual(catalog.items.count, 1)
        let item = try XCTUnwrap(catalog.items.first)
        XCTAssertEqual(item.title, "尊界 V800 调查结果公布")
        XCTAssertEqual(item.webUrl, "https://www.ithome.com/0/104/4376.htm?a=1&b=2")
        XCTAssertEqual(item.publishedAt, "2026-12-20")
    }

    func testLocalEPUBBuilderRoundTripWithEPUBParser() throws {
        let dirtyHTML = """
        <p>第一段正文<br>换行测试</p>
        <script>alert('xss')</script>
        <p onclick="evil()"><a href="javascript:alert(1)">危险链接</a></p>
        <img src="https://example.com/pic.jpg" alt="示例图片">
        <p><a href="https://example.com/origin">正常链接</a></p>
        """
        let sanitized = LocalEPUBBuilder.sanitizeHTMLFragment(dirtyHTML)
        XCTAssertFalse(sanitized.contains("<script"))
        XCTAssertFalse(sanitized.contains("onclick="))
        XCTAssertFalse(sanitized.contains("javascript:"))
        XCTAssertFalse(sanitized.contains("<img"))
        XCTAssertTrue(sanitized.contains("示例图片"))
        XCTAssertTrue(sanitized.contains("https://example.com/pic.jpg"))
        XCTAssertTrue(sanitized.contains("<br/>"))

        let doc = LocalEPUBDocument(
            identifier: "urn:test:epub:1",
            title: "本地生成测试书",
            subtitle: "副标题",
            author: "AIHOT 测试",
            publishedAt: "2026-12-19",
            sourceLabel: "来源：测试",
            webURL: "https://aihot.news/daily/2026-12-19",
            sourceURL: "https://example.com/source",
            chapters: [
                LocalEPUBChapter(id: "ch1", title: "今日导览", bodyHTML: sanitized),
                LocalEPUBChapter(id: "ch2", title: "模型发布", bodyHTML: "<p>第二章正文 &amp; 内容</p>")
            ]
        )

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-epub-test-\(UUID().uuidString)")
        let epubURL = tempDir.appendingPathComponent("test.epub")
        let extractDir = tempDir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let epubData = try LocalEPUBBuilder.build(document: doc)
        try epubData.write(to: epubURL)

        let parsed = try EPUBParser.parse(epubURL: epubURL, extractDirectory: extractDir)
        XCTAssertEqual(parsed.title, "本地生成测试书")
        XCTAssertEqual(parsed.author, "AIHOT 测试")
        XCTAssertEqual(parsed.spine.count, 2)
        XCTAssertEqual(parsed.toc.map(\.title), ["今日导览", "模型发布"])
        let ch1HTML = try String(contentsOf: parsed.spine[0].fileURL, encoding: .utf8)
        XCTAssertTrue(ch1HTML.contains("第一段正文"))
        XCTAssertFalse(ch1HTML.contains("<img"))
        XCTAssertFalse(ch1HTML.contains("<script"))
    }

    func testRSSAndAtomFeedParser() throws {
        let rssXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">
          <channel>
            <title>AIHOT — 精选全文</title>
            <link>https://aihot.news/</link>
            <description>最新 50 条 AIHOT 精选</description>
            <item>
              <title><![CDATA[Google 发布 Gemini Helium]]></title>
              <link>https://aihot.news/items/abc123</link>
              <description><![CDATA[<p>概要说明</p><p><a href="https://blog.google/gemini">阅读原文</a></p>]]></description>
              <content:encoded><![CDATA[<p>完整正文内容</p><img src="https://pbs.twimg.com/thumb.jpg" alt="配图"><p><a href="https://blog.google/gemini">原文</a></p>]]></content:encoded>
              <category>AI 模型</category>
              <pubDate>Fri, 18 Dec 2026 21:48:25 GMT</pubDate>
              <guid isPermaLink="false">abc123</guid>
              <author>noreply@aihot.news (Google AI)</author>
            </item>
          </channel>
        </rss>
        """

        let rssCatalog = try RSSFeedParser.parse(data: Data(rssXML.utf8), feedURL: "https://aihot.news/feed/full.xml")
        XCTAssertEqual(rssCatalog.title, "AIHOT — 精选全文")
        XCTAssertEqual(rssCatalog.category, "AIHOT")
        XCTAssertEqual(rssCatalog.items.count, 1)
        let rssItem = try XCTUnwrap(rssCatalog.items.first)
        XCTAssertEqual(rssItem.title, "Google 发布 Gemini Helium")
        XCTAssertEqual(rssItem.author, "Google AI")
        XCTAssertEqual(rssItem.categoryTag, "AI 模型")
        XCTAssertEqual(rssItem.webUrl, "https://aihot.news/items/abc123")
        XCTAssertEqual(rssItem.sourceUrl, "https://blog.google/gemini")
        XCTAssertEqual(rssItem.publishedAt, "2026-12-19")
        XCTAssertTrue(rssItem.sha256.hasPrefix("v:rss2:"))
        XCTAssertFalse(rssItem.inlineHTML?.contains("<img") ?? true)

        let epubData = try RSSFeedParser.buildEPUB(for: rssItem, feedTitle: rssCatalog.title)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-rss-test-\(UUID().uuidString)")
        let epubURL = tempDir.appendingPathComponent("rss.epub")
        let extractDir = tempDir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try epubData.write(to: epubURL)
        let parsed = try EPUBParser.parse(epubURL: epubURL, extractDirectory: extractDir)
        XCTAssertEqual(parsed.spine.count, 1)
        XCTAssertEqual(parsed.title, "Google 发布 Gemini Helium")

        let atomXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Example Atom Blog</title>
          <subtitle>技术笔记</subtitle>
          <link href="https://example.com/" rel="alternate"/>
          <entry>
            <id>tag:example.com,2026:1</id>
            <title>Swift 原生解析实践</title>
            <link href="https://example.com/posts/1" rel="alternate"/>
            <updated>2026-12-18T10:00:00Z</updated>
            <author><name>Ada</name></author>
            <category term="Swift"/>
            <content type="html">&lt;p&gt;Atom 正文内容&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let atomCatalog = try RSSFeedParser.parse(data: Data(atomXML.utf8), feedURL: "https://example.com/atom.xml")
        XCTAssertEqual(atomCatalog.title, "Example Atom Blog")
        XCTAssertEqual(atomCatalog.items.count, 1)
        let atomItem = try XCTUnwrap(atomCatalog.items.first)
        XCTAssertEqual(atomItem.author, "Ada")
        XCTAssertEqual(atomItem.sourceUrl, "https://example.com/posts/1")
        XCTAssertEqual(atomItem.categoryTag, "Swift")
    }

    func testAIHOTDigestAdapterAggregationAndDetailEPUB() async throws {
        let dailiesJSON = """
        {"schemaVersion":1,"count":1,"items":[{"date":"2026-12-19","generatedAt":"2026-12-19T00:00:02Z","leadTitle":"Gemini Helium 发布","leadParagraph":"主打低延迟低成本","links":{"aihot":"https://aihot.news/daily/2026-12-19"}}]}
        """
        let weekliesJSON = """
        {"schemaVersion":1,"count":1,"items":[{"week":"2026-W51","periodStart":"2026-12-14","periodEnd":"2026-12-20","generatedAt":"2026-12-20T01:00:00Z","headline":"本周重点回顾","links":{"aihot":"https://aihot.news/weekly/2026-W51"}}]}
        """
        let monthliesJSON = """
        {"schemaVersion":1,"count":1,"items":[{"month":"2026-11","periodStart":"2026-11-01","periodEnd":"2026-11-30","generatedAt":"2026-12-01T01:00:00Z","headline":"十一月 AI 盘点","links":{"aihot":"https://aihot.news/monthly/2026-11"}}]}
        """
        let dailyDetailJSON = """
        {"schemaVersion":1,"report":{"date":"2026-12-19","generatedAt":"2026-12-19T00:00:02Z","windowStart":"2026-12-18T00:00:00Z","windowEnd":"2026-12-19T00:00:00Z","links":{"aihot":"https://aihot.news/daily/2026-12-19"},"lead":{"title":"Gemini Helium 发布","leadParagraph":"主打低延迟低成本"},"highlights":[{"id":"h1","title":"重点看点","summary":"看点摘要","source":{"name":"Google AI"},"links":{"aihot":"https://aihot.news/items/h1","original":"https://blog.google/h1"}}],"sections":[{"label":"模型发布","items":[{"id":"i1","title":"Helium 上线","summary":"输出减少 40%","source":{"name":"Google Blog"},"links":{"aihot":"https://aihot.news/items/i1","original":"https://blog.google/i1"}}]}],"flashes":[{"id":"f1","title":"快讯一条","source":{"name":"Arena"},"links":{"aihot":"https://aihot.news/items/f1","original":"https://x.com/arena/1"},"publishedAt":"2026-12-19T03:00:00Z"}]}}
        """
        let weeklyDetailJSON = """
        {"schemaVersion":1,"report":{"week":"2026-W51","periodStart":"2026-12-14","periodEnd":"2026-12-20","generatedAt":"2026-12-20T01:00:00Z","windowStart":"2026-12-14T00:00:00Z","windowEnd":"2026-12-20T00:00:00Z","links":{"aihot":"https://aihot.news/weekly/2026-W51"},"headline":"本周重点回顾","overview":"本周多模态与 Agent 加速落地。","sections":[{"label":"核心事件","summary":"本周最重要的两件事。","items":[{"id":"w1","title":"事件一","summary":"事件摘要","source":{"name":"OpenAI"},"links":{"aihot":"https://aihot.news/items/w1","original":"https://openai.com/w1"},"publishedAt":"2026-12-18T12:00:00Z"}]}]}}
        """

        MockLibraryFeedURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            let path = url.path
            let body: String
            switch path {
            case "/api/v1/dailies": body = dailiesJSON
            case "/api/v1/weeklies": body = weekliesJSON
            case "/api/v1/monthlies": body = monthliesJSON
            case "/api/v1/dailies/2026-12-19": body = dailyDetailJSON
            case "/api/v1/weeklies/2026-W51": body = weeklyDetailJSON
            default:
                let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (resp, Data(body.utf8))
        }
        defer { MockLibraryFeedURLProtocol.requestHandler = nil }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockLibraryFeedURLProtocol.self]
        let session = URLSession(configuration: config)

        let result = try await LibraryFeedService.fetchRemoteCatalog(
            feedURLString: AIHOTFeedAdapter.defaultDigestFeedURL,
            session: session
        )
        XCTAssertEqual(result.catalog.title, "AIHOT 报刊")
        XCTAssertEqual(result.catalog.items.count, 3)
        XCTAssertEqual(result.catalog.items.map(\.categoryTag), ["周报", "日报", "月报"])

        let dailyArticle = try XCTUnwrap(result.catalog.items.first { $0.categoryTag == "日报" })
        let dailyEPUB = try await AIHOTFeedAdapter.fetchAndBuildEPUB(for: dailyArticle, session: session)

        let weeklyArticle = try XCTUnwrap(result.catalog.items.first { $0.categoryTag == "周报" })
        let weeklyEPUB = try await AIHOTFeedAdapter.fetchAndBuildEPUB(for: weeklyArticle, session: session)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-aihot-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dailyURL = tempDir.appendingPathComponent("daily.epub")
        try dailyEPUB.write(to: dailyURL)
        let parsedDaily = try EPUBParser.parse(epubURL: dailyURL, extractDirectory: tempDir.appendingPathComponent("d-ext"))
        XCTAssertEqual(parsedDaily.spine.count, 3)
        XCTAssertEqual(parsedDaily.toc.map(\.title), ["今日导览", "模型发布", "快讯速览"])
        let dailyOverviewHTML = try String(contentsOf: parsedDaily.spine[0].fileURL, encoding: .utf8)
        XCTAssertTrue(dailyOverviewHTML.contains("el-doc-card el-doc-lead"))
        XCTAssertTrue(dailyOverviewHTML.contains("el-doc-title"))
        XCTAssertTrue(dailyOverviewHTML.contains("el-doc-source"))
        XCTAssertTrue(dailyOverviewHTML.contains("el-doc-body"))
        XCTAssertTrue(dailyOverviewHTML.contains("el-doc-link-aihot"))
        XCTAssertTrue(dailyOverviewHTML.contains("el-doc-link-origin"))
        let dailyFlashHTML = try String(contentsOf: parsedDaily.spine[2].fileURL, encoding: .utf8)
        XCTAssertTrue(dailyFlashHTML.contains("el-doc-flash-list"))
        XCTAssertTrue(dailyArticle.sha256.hasPrefix("v:aihot2:daily:"))

        let weeklyURL = tempDir.appendingPathComponent("weekly.epub")
        try weeklyEPUB.write(to: weeklyURL)
        let parsedWeekly = try EPUBParser.parse(epubURL: weeklyURL, extractDirectory: tempDir.appendingPathComponent("w-ext"))
        XCTAssertEqual(parsedWeekly.spine.count, 2)
        XCTAssertEqual(parsedWeekly.toc.map(\.title), ["本期综述", "核心事件"])
        let weeklySectionHTML = try String(contentsOf: parsedWeekly.spine[1].fileURL, encoding: .utf8)
        XCTAssertTrue(weeklySectionHTML.contains("el-doc-quote"))
        XCTAssertTrue(weeklyArticle.sha256.hasPrefix("v:aihot2:weekly:"))
    }

    func testLibraryDigestBadgeParsing() {
        let daily = RemoteLibraryArticle(
            id: "aihot-daily-2026-12-09",
            title: "AIHOT 日报 · 2026-12-09",
            subtitle: "Nano Banana 3 发布",
            author: "AIHOT 日报",
            publishedAt: "2026-12-09",
            summary: "摘要",
            estimatedMinutes: 6,
            imageCount: 0,
            cover: nil,
            epub: "https://aihot.news/api/v1/dailies/2026-12-09",
            webUrl: nil,
            sourceUrl: nil,
            sha256: "v:aihot2:daily:2026-12-09:t",
            fileSize: 16_000,
            categoryTag: "日报"
        )
        XCTAssertEqual(LibraryDigestBadge.make(for: daily, period: .daily), LibraryDigestBadge(primary: "9", secondary: "12.9"))

        let weekly = RemoteLibraryArticle(
            id: "aihot-weekly-2026-W50",
            title: "AIHOT 周报 · 2026-W50",
            subtitle: "2026-12-07 至 2026-12-13",
            author: "AIHOT 周报",
            publishedAt: "2026-12-13",
            summary: "本周重点",
            estimatedMinutes: 10,
            imageCount: 0,
            cover: nil,
            epub: "https://aihot.news/api/v1/weeklies/2026-W50",
            webUrl: nil,
            sourceUrl: nil,
            sha256: "v:aihot2:weekly:2026-W50:t",
            fileSize: 18_000,
            categoryTag: "周报"
        )
        XCTAssertEqual(LibraryDigestBadge.make(for: weekly, period: .weekly), LibraryDigestBadge(primary: "50", secondary: "12.7 起"))

        let monthly = RemoteLibraryArticle(
            id: "aihot-monthly-2026-11",
            title: "AIHOT 月报 · 2026-11",
            subtitle: "2026-11-01 至 2026-11-30",
            author: "AIHOT 月报",
            publishedAt: "2026-11-30",
            summary: "十一月回顾",
            estimatedMinutes: 15,
            imageCount: 0,
            cover: nil,
            epub: "https://aihot.news/api/v1/monthlies/2026-11",
            webUrl: nil,
            sourceUrl: nil,
            sha256: "v:aihot2:monthly:2026-11:t",
            fileSize: 20_000,
            categoryTag: "月报"
        )
        XCTAssertEqual(LibraryDigestBadge.make(for: monthly, period: .monthly), LibraryDigestBadge(primary: "11月", secondary: "2026"))
    }

    func testReaderBridgeIncludesDocumentSemanticPaletteRules() throws {
        let jsURL = try XCTUnwrap(Bundle.main.url(forResource: "reader_bridge", withExtension: "js"))
        let js = try String(contentsOf: jsURL, encoding: .utf8)
        XCTAssertTrue(js.contains(".el-doc-title"))
        XCTAssertTrue(js.contains(".el-doc-source"))
        XCTAssertTrue(js.contains(".el-doc-body"))
        XCTAssertTrue(js.contains(".el-doc-link-origin"))
        XCTAssertTrue(js.contains("color: ${docTitleHex} !important;"))
        XCTAssertTrue(js.contains("color: ${docSourceHex} !important;"))
        XCTAssertTrue(js.contains("color: ${docBodyHex} !important;"))
    }

    @MainActor
    func testLibraryFeedVersionedSyncStateAndOfflineRSSDownload() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-ver-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let versionStore = LibrarySyncedVersionsStore(storageURL: tempDir.appendingPathComponent("versions.json"))
        let feedURL = "https://example.com/feed.xml"
        let articleV1 = RemoteLibraryArticle(
            id: "rss-test-1",
            title: "测试 RSS 条目",
            subtitle: nil,
            author: "Tester",
            publishedAt: "2026-12-19",
            summary: "摘要内容",
            estimatedMinutes: 1,
            imageCount: 0,
            cover: nil,
            epub: "rss://inline/rss-test-1",
            webUrl: "https://example.com/1",
            sourceUrl: "https://example.com/1",
            sha256: "v:rss:v1hash",
            fileSize: 1024,
            inlineHTML: "<p>版本一正文</p>",
            categoryTag: "测试"
        )

        let schema = Schema([Book.self, Highlight.self, Bookmark.self, LibraryFeed.self])
        let modelConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [modelConfig])
        let context = container.mainContext

        let feed = LibraryFeed(title: "测试 RSS", feedURL: feedURL, categoryName: "RSS 订阅")
        context.insert(feed)

        // 1. Download offline inline RSS article
        let book = try await LibraryFeedService.downloadAndSyncArticle(
            articleV1,
            from: feed,
            existingBook: nil,
            modelContext: context,
            syncedVersionStore: versionStore
        )
        defer { BookImportService.deleteBook(book, modelContext: context) }

        XCTAssertEqual(book.title, "测试 RSS 条目")
        XCTAssertEqual(book.sourceArticleID, "rss-test-1")
        XCTAssertEqual(versionStore.version(articleID: "rss-test-1", feedURL: feedURL), "v:rss:v1hash")

        // 2. Same logical version -> .downloaded
        let stateSame = LibraryFeedService.syncState(
            for: articleV1,
            feedURL: feedURL,
            localBooks: [book],
            syncedVersionLookup: { id, url in versionStore.version(articleID: id, feedURL: url) }
        )
        if case .downloaded(let matched) = stateSame {
            XCTAssertEqual(matched.id, book.id)
        } else {
            XCTFail("Expected .downloaded for matching logical version")
        }

        // 3. Updated logical version -> .updateAvailable
        let articleV2 = RemoteLibraryArticle(
            id: "rss-test-1",
            title: "测试 RSS 条目",
            subtitle: nil,
            author: "Tester",
            publishedAt: "2026-12-19",
            summary: "摘要内容更新",
            estimatedMinutes: 1,
            imageCount: 0,
            cover: nil,
            epub: "rss://inline/rss-test-1",
            webUrl: "https://example.com/1",
            sourceUrl: "https://example.com/1",
            sha256: "v:rss:v2hash",
            fileSize: 1200,
            inlineHTML: "<p>版本二正文</p>",
            categoryTag: "测试"
        )
        let stateUpdated = LibraryFeedService.syncState(
            for: articleV2,
            feedURL: feedURL,
            localBooks: [book],
            syncedVersionLookup: { id, url in versionStore.version(articleID: id, feedURL: url) }
        )
        if case .updateAvailable(let matched) = stateUpdated {
            XCTAssertEqual(matched.id, book.id)
        } else {
            XCTFail("Expected .updateAvailable for changed logical version")
        }

        versionStore.removeAll(feedURL: feedURL)
        XCTAssertNil(versionStore.version(articleID: "rss-test-1", feedURL: feedURL))
    }

    func testGeneratedXArticleEPUBParsing() throws {
        guard let epubPath = ProcessInfo.processInfo.environment["EASYLIB_TEST_XARTICLE_EPUB"],
              !epubPath.isEmpty else {
            throw XCTSkip("Set EASYLIB_TEST_XARTICLE_EPUB to run external EPUB smoke test")
        }
        let epubURL = URL(fileURLWithPath: epubPath)
        guard FileManager.default.fileExists(atPath: epubURL.path) else {
            throw XCTSkip("External EPUB not found at EASYLIB_TEST_XARTICLE_EPUB")
        }

        let extractDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyLibXArticleEPUBTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: extractDir) }

        let parsed = try EPUBParser.parse(epubURL: epubURL, extractDirectory: extractDir)
        XCTAssertEqual(parsed.title, "Claude Code 团队如何做代码审查")
        XCTAssertTrue(parsed.author.contains("Addy Osmani"))
        XCTAssertEqual(parsed.spine.count, 3)
        XCTAssertGreaterThanOrEqual(parsed.toc.count, 3)
        XCTAssertNotNil(parsed.coverImageData)
        XCTAssertGreaterThan(parsed.coverImageData?.count ?? 0, 1000)
    }

    func testChatMarkdownParserAndMermaidBundle() {
        let sample = """
        ## 架构概览

        这里是一段带 `inline` 代码的说明。

        * **第一点**：支持无序列表
        1. 支持有序列表

        > 引用块内容

        | 协议 | 路径 |
        | --- | --- |
        | OpenAI | /chat/completions |
        | Anthropic | /messages |

        ```swift
        let answer = 42
        print("Hello")
        ```

        ```mermaid
        flowchart LR
          A[用户输入] --> B[LLM 引擎]
        ```

        ```mermaid
        graph TD
          X --> Y
        """

        let blocks = ChatMarkdownParser.parse(sample)
        XCTAssertTrue(blocks.contains(where: {
            if case .heading(_, 2, "架构概览") = $0 { return true }
            return false
        }))
        XCTAssertTrue(blocks.contains(where: {
            if case .listItem(_, "•", 0, _) = $0 { return true }
            return false
        }))
        XCTAssertTrue(blocks.contains(where: {
            if case .listItem(_, "1.", 0, "支持有序列表") = $0 { return true }
            return false
        }))
        XCTAssertTrue(blocks.contains(where: {
            if case .blockquote(_, "引用块内容") = $0 { return true }
            return false
        }))
        XCTAssertTrue(blocks.contains(where: {
            if case .table(_, let headers, let rows) = $0 {
                return headers == ["协议", "路径"] && rows.count == 2
            }
            return false
        }))
        XCTAssertTrue(blocks.contains(where: {
            if case .codeBlock(_, "swift", let code, true) = $0 {
                return code.contains("let answer = 42")
            }
            return false
        }))
        XCTAssertTrue(blocks.contains(where: {
            if case .mermaid(_, let code, true) = $0 {
                return code.contains("flowchart LR")
            }
            return false
        }))
        XCTAssertTrue(blocks.contains(where: {
            if case .mermaid(_, let code, false) = $0 {
                return code.contains("graph TD")
            }
            return false
        }), "Unclosed streaming mermaid block should be marked isClosed == false")

        // Verify offline mermaid.min.js and chat_mascot.gif are bundled into EasyLib.app
        let bundleURL = Bundle.main.url(forResource: "mermaid.min", withExtension: "js")
        XCTAssertNotNil(bundleURL, "mermaid.min.js must be packaged in app bundle resources")

        let mascotURL = Bundle.main.url(forResource: "chat_mascot", withExtension: "gif")
        XCTAssertNotNil(mascotURL, "chat_mascot.gif must be packaged in app bundle resources")
        if let mascotURL, let gifData = try? Data(contentsOf: mascotURL),
           let source = CGImageSourceCreateWithData(gifData as CFData, nil) {
            XCTAssertGreaterThan(CGImageSourceGetCount(source), 10, "chat_mascot.gif should contain animated frames")
        } else {
            XCTFail("Failed to decode chat_mascot.gif frames")
        }
    }

    func testChatTokenUsageParsingTitleAnd200kContextCompression() throws {
        // 1. SSE token usage parsing across all 3 protocols
        let openAIUsageDelta = LLMChatService.parseSSEPayload(
            #"{"choices":[],"usage":{"prompt_tokens":1200,"completion_tokens":350,"total_tokens":1550}}"#,
            protocol: .openAIChatCompletions
        )
        XCTAssertEqual(openAIUsageDelta.promptTokens, 1200)
        XCTAssertEqual(openAIUsageDelta.completionTokens, 350)
        XCTAssertEqual(openAIUsageDelta.totalTokens, 1550)

        let responsesDoneDelta = LLMChatService.parseSSEPayload(
            #"{"type":"response.completed","response":{"usage":{"input_tokens":2100,"output_tokens":450,"total_tokens":2550}}}"#,
            protocol: .openAIResponses
        )
        XCTAssertTrue(responsesDoneDelta.isDone)
        XCTAssertEqual(responsesDoneDelta.promptTokens, 2100)
        XCTAssertEqual(responsesDoneDelta.completionTokens, 450)
        XCTAssertEqual(responsesDoneDelta.totalTokens, 2550)

        let anthropicStart = LLMChatService.parseSSEPayload(
            #"{"type":"message_start","message":{"usage":{"input_tokens":800,"cache_read_input_tokens":200}}}"#,
            protocol: .anthropicMessages
        )
        XCTAssertEqual(anthropicStart.promptTokens, 1000)

        let anthropicDelta = LLMChatService.parseSSEPayload(
            #"{"type":"message_delta","usage":{"output_tokens":275}}"#,
            protocol: .anthropicMessages
        )
        XCTAssertEqual(anthropicDelta.completionTokens, 275)

        // 2. Compressed context injection into requests for all 3 protocols
        let sampleMessages = [
            ChatMessage(role: .user, content: "继续分析第二步")
        ]
        for proto in LLMAPIProtocol.allCases {
            let provider = LLMProviderConfig(
                name: "Test",
                apiProtocol: proto,
                baseURL: proto.defaultBaseURL,
                model: "test-model",
                apiKey: "sk-test",
                systemPrompt: "你是助手"
            )
            let req = try LLMChatService.buildRequest(
                provider: provider,
                messages: sampleMessages,
                stream: true,
                compressedContext: "前序结论：采用分片断点续传方案。",
                imageBase64Provider: { _ in nil }
            )
            let bodyStr = String(data: try XCTUnwrap(req.httpBody), encoding: .utf8) ?? ""
            XCTAssertTrue(bodyStr.contains("前序结论：采用分片断点续传方案。"), "Compressed context must be injected for \(proto)")
            if proto == .openAIChatCompletions {
                XCTAssertTrue(bodyStr.contains("include_usage"), "OpenAI streaming request should ask for token usage")
            }
        }

        // 3. 200k-token auto-compression trigger, context slicing, and short title rules
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-ctx-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ChatStore(baseDirectory: tempDir)
        let conv = store.createConversation()
        store.appendMessage(ChatMessage(role: .user, content: "帮我设计一个高并发网关架构，并详细说明限流和熔断方案"), to: conv.id)
        let reply1 = ChatMessage(role: .assistant, content: "以下是网关架构方案……")
        store.appendMessage(reply1, to: conv.id)

        // Simulate API reporting 205,000 prompt tokens on turn 1
        store.updateMessage(
            id: reply1.id,
            in: conv.id,
            content: reply1.content,
            reasoningContent: "",
            tokenUsage: ChatTokenUsage(promptTokens: 205_000, completionTokens: 600, totalTokens: 205_600, isEstimated: false),
            durationSeconds: 3.4,
            persist: true
        )
        store.appendMessage(ChatMessage(role: .user, content: "再补充一下多活容灾细节"), to: conv.id)

        let beforeCompress = try XCTUnwrap(store.conversations.first(where: { $0.id == conv.id }))
        XCTAssertGreaterThan(ChatContextHelper.estimatedActiveContextTokens(for: beforeCompress), ChatContextHelper.autoCompressionThresholdTokens)

        let plan = try XCTUnwrap(ChatContextHelper.compressionPlan(for: beforeCompress))
        XCTAssertFalse(plan.toCompress.isEmpty)
        XCTAssertEqual(plan.newCompressedThroughCount, 1)

        store.applyCompressedContext(
            conversationID: conv.id,
            summary: "核心目标：高并发网关限流与熔断架构。",
            throughMessageCount: plan.newCompressedThroughCount
        )

        let afterCompress = try XCTUnwrap(store.conversations.first(where: { $0.id == conv.id }))
        XCTAssertEqual(afterCompress.compressionCount, 1)
        XCTAssertEqual(afterCompress.compressedContext, "核心目标：高并发网关限流与熔断架构。")
        // Full history stays intact for display, while active context slice carries only post-compression turns
        XCTAssertEqual(afterCompress.messages.count, 3)
        XCTAssertEqual(ChatContextHelper.activeContextMessages(for: afterCompress).count, 2)
        // After compression, active token count drops well below 200k so it doesn't loop
        XCTAssertLessThan(ChatContextHelper.estimatedActiveContextTokens(for: afterCompress), ChatContextHelper.autoCompressionThresholdTokens)

        // LLM short title generation & manual rename protection
        store.applyGeneratedTitle(id: conv.id, title: "「高并发网关架构设计」\n额外说明")
        XCTAssertEqual(store.conversations.first(where: { $0.id == conv.id })?.title, "高并发网关架构设计")

        store.renameConversation(id: conv.id, title: "手动标题")
        store.applyGeneratedTitle(id: conv.id, title: "不应覆盖手动标题")
        XCTAssertEqual(store.conversations.first(where: { $0.id == conv.id })?.title, "手动标题")
    }

    func testChatTXTPDFFileAttachmentExtractionAndPromptInjection() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-fileatt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. TXT attachment
        let txtURL = tempDir.appendingPathComponent("architecture.txt")
        try "第一行：分布式缓存设计\n第二行：多级容灾策略".write(to: txtURL, atomically: true, encoding: .utf8)

        // 2. Real PDF attachment rendered with UIGraphicsPDFRenderer
        let pdfURL = tempDir.appendingPathComponent("summary.pdf")
        let pdfRenderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 300))
        let pdfData = pdfRenderer.pdfData { ctx in
            ctx.beginPage()
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 16)]
            ("EasyLib PDF Report Content" as NSString).draw(at: CGPoint(x: 24, y: 40), withAttributes: attrs)
        }
        try pdfData.write(to: pdfURL)

        let store = ChatStore(baseDirectory: tempDir.appendingPathComponent("store", isDirectory: true))
        let txtAtt = try store.saveFileAttachment(from: txtURL)
        let pdfAtt = try store.saveFileAttachment(from: pdfURL)

        XCTAssertFalse(txtAtt.isPDF)
        XCTAssertTrue(pdfAtt.isPDF)
        XCTAssertEqual(pdfAtt.pageCount, 1)
        XCTAssertTrue(store.loadFileAttachmentText(txtAtt)?.contains("分布式缓存设计") == true)
        XCTAssertTrue(store.loadFileAttachmentText(pdfAtt)?.contains("EasyLib PDF Report Content") == true)

        // Verify document text is injected across all 3 API protocols
        let msg = ChatMessage(role: .user, content: "帮我总结这两份材料", fileAttachments: [txtAtt, pdfAtt])
        for proto in LLMAPIProtocol.allCases {
            let provider = LLMProviderConfig(
                name: "Test",
                apiProtocol: proto,
                baseURL: proto.defaultBaseURL,
                model: "test-model",
                apiKey: "sk-test"
            )
            let req = try LLMChatService.buildRequest(
                provider: provider,
                messages: [msg],
                stream: false,
                imageBase64Provider: { _ in nil },
                fileTextProvider: { store.loadFileAttachmentText($0) }
            )
            let body = String(data: try XCTUnwrap(req.httpBody), encoding: .utf8) ?? ""
            XCTAssertTrue(body.contains("architecture.txt"), "TXT filename should be included for \(proto)")
            XCTAssertTrue(body.contains("分布式缓存设计"), "TXT content should be injected for \(proto)")
            XCTAssertTrue(body.contains("summary.pdf"), "PDF filename should be included for \(proto)")
            XCTAssertTrue(body.contains("EasyLib PDF Report Content"), "PDF content should be injected for \(proto)")
        }
    }

    func testChatSlashCommandsForkCompactAndDualWebSearch() throws {
        // 1. Slash command matching & aliases
        XCTAssertEqual(ChatSlashCommand.matching(input: "/").count, 3)
        XCTAssertEqual(ChatSlashCommand.exactMatch(for: "/clear"), .clear)
        XCTAssertEqual(ChatSlashCommand.exactMatch(for: "/new"), .clear)
        XCTAssertEqual(ChatSlashCommand.exactMatch(for: "/fork"), .fork)
        XCTAssertEqual(ChatSlashCommand.exactMatch(for: "/compact"), .compact)
        XCTAssertNil(ChatSlashCommand.exactMatch(for: "普通消息"))

        // 2. /compact strictly uses existing compressedContext without resending raw older messages, and /fork isolates branches
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-slash-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = ChatStore(baseDirectory: tempDir)

        let conv = store.createConversation(title: "主会话")
        store.appendMessage(ChatMessage(role: .user, content: "原始消息一"), to: conv.id)
        store.appendMessage(ChatMessage(role: .assistant, content: "原始回复一"), to: conv.id)
        store.applyCompressedContext(conversationID: conv.id, summary: "已压缩摘要V1", throughMessageCount: 2)
        store.appendMessage(ChatMessage(role: .user, content: "新增消息二"), to: conv.id)

        let updatedConv = try XCTUnwrap(store.conversations.first(where: { $0.id == conv.id }))
        let compactPayload = try XCTUnwrap(ChatContextHelper.manualCompactPayload(for: updatedConv))
        XCTAssertEqual(compactPayload.existingSummary, "已压缩摘要V1")
        XCTAssertEqual(compactPayload.activeMessages.map(\.content), ["新增消息二"])
        XCTAssertFalse(compactPayload.activeMessages.contains(where: { $0.content.contains("原始消息一") }),
                       "/compact must NOT include already-compressed raw messages")
        XCTAssertEqual(compactPayload.targetCompressedCount, 3)

        // Fork preserves compressed memory + messages independently
        let forked = try XCTUnwrap(store.forkConversation(id: conv.id))
        XCTAssertNotEqual(forked.id, conv.id)
        XCTAssertEqual(forked.compressedContext, "已压缩摘要V1")
        XCTAssertEqual(forked.messages.count, 3)
        XCTAssertTrue(forked.title.contains("分支"))

        // 3. Dual web search modes (DeepSeek Native tools across all 3 protocols + Generic Search context)
        let msg = [ChatMessage(role: .user, content: "DeepSeek V4.1 更新了什么 https://api-docs.deepseek.com/zh-cn/guides/search/")]
        XCTAssertEqual(LLMChatService.extractURLs(from: msg[0].content), ["https://api-docs.deepseek.com/zh-cn/guides/search/"])

        for proto in [LLMAPIProtocol.openAIChatCompletions, .openAIResponses, .anthropicMessages] {
            let provider = LLMProviderConfig(
                name: "DS",
                apiProtocol: proto,
                baseURL: "https://api.deepseek.com/v1",
                model: "deepseek-flash",
                apiKey: "sk-ds"
            )
            XCTAssertTrue(provider.isDeepSeekOfficialEndpoint)
            XCTAssertEqual(store.resolvedWebSearchMode(for: provider), .deepseekNative)

            let nativeReq = try LLMChatService.buildRequest(
                provider: provider,
                messages: msg,
                stream: true,
                enableDeepSeekNativeWebTools: true,
                imageBase64Provider: { _ in nil }
            )
            let nativeBody = String(data: try XCTUnwrap(nativeReq.httpBody), encoding: .utf8) ?? ""
            XCTAssertTrue(nativeBody.contains("deepseek_web_search"), "Native search tool missing for \(proto)")
            XCTAssertTrue(nativeBody.contains("deepseek_read_url"), "Native URL reader tool missing for \(proto)")

            let genericReq = try LLMChatService.buildRequest(
                provider: provider,
                messages: msg,
                stream: true,
                webSearchContext: "[1] DeepSeek 文档 (https://api-docs.deepseek.com)",
                enableDeepSeekNativeWebTools: false,
                imageBase64Provider: { _ in nil }
            )
            let genericBody = String(data: try XCTUnwrap(genericReq.httpBody), encoding: .utf8) ?? ""
            XCTAssertTrue(genericBody.contains("DeepSeek 文档"), "Generic search context missing for \(proto)")
        }

        // Native Anthropic SSE web_search_tool_result & citations_delta parsing
        let searchResultSSE = LLMChatService.parseSSEPayload(
            #"{"type":"content_block_start","content_block":{"type":"web_search_tool_result","content":[{"type":"web_search_result","title":"DeepSeek News","url":"https://api-docs.deepseek.com/news","site_name":"DeepSeek","snippet":"Release"}]}}"#,
            protocol: .anthropicMessages
        )
        XCTAssertEqual(searchResultSSE.webSources.count, 1)
        XCTAssertEqual(searchResultSSE.webSources.first?.url, "https://api-docs.deepseek.com/news")
    }

    func testMarkdownUploadDeepSeekTTSASRAndFullDeletionCleanup() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("easylib-md-audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Markdown (.md) file attachment extraction
        let mdURL = tempDir.appendingPathComponent("design.md")
        try "# 系统设计\n\n- 支持 **Markdown** 文档上传".write(to: mdURL, atomically: true, encoding: .utf8)

        let store = ChatStore(baseDirectory: tempDir.appendingPathComponent("store", isDirectory: true))
        let mdAtt = try store.saveFileAttachment(from: mdURL)
        XCTAssertTrue(mdAtt.isMarkdown)
        XCTAssertFalse(mdAtt.isPDF)
        XCTAssertTrue(store.loadFileAttachmentText(mdAtt)?.contains("系统设计") == true)

        // 2. DeepSeek TTS & ASR request construction + CJK billing-char truncation
        let ttsReq = try DeepSeekAudioService.buildTTSRequest(
            text: "你好 **DeepSeek** 语音合成",
            voice: .tide,
            apiKey: "sk-ds-test",
            baseURL: "https://api.deepseek.com/v1"
        )
        XCTAssertEqual(ttsReq.url?.absoluteString, "https://api.deepseek.com/v1/tools/tts")
        let ttsBody = String(data: try XCTUnwrap(ttsReq.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(ttsBody.contains("\"voice_id\":\"tide\""))
        XCTAssertTrue(ttsBody.contains("\"filter_markdown\":true"))
        XCTAssertTrue(ttsBody.contains("\"format\":\"pcm\""))

        // Streaming PCM -> 44-byte RIFF/WAVE wrapper & 30-minute TTS cache expiration
        let rawPCM = Data(repeating: 0x12, count: 480)
        let wrappedWAV = DeepSeekAudioService.makeWAVData(fromPCM24kMono: rawPCM)
        XCTAssertEqual(wrappedWAV.count, 44 + 480)
        XCTAssertEqual(String(decoding: wrappedWAV.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wrappedWAV.subdata(in: 8..<12), as: UTF8.self), "WAVE")

        let cacheDir = tempDir.appendingPathComponent("tts_ttl_test", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let oldFile = cacheDir.appendingPathComponent("expired.wav")
        let freshFile = cacheDir.appendingPathComponent("fresh.wav")
        try wrappedWAV.write(to: oldFile)
        try wrappedWAV.write(to: freshFile)
        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-(31 * 60))], ofItemAtPath: oldFile.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-(5 * 60))], ofItemAtPath: freshFile.path)

        let purged = DeepSeekAudioService.purgeExpiredTTSCache(in: cacheDir, ttl: DeepSeekAudioService.ttsCacheTTLSeconds, now: now)
        XCTAssertEqual(purged, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshFile.path))

        let longCJK = String(repeating: "测", count: 6000) // 12,000 billing chars > 9,600 cap
        let truncated = DeepSeekAudioService.truncateForTTS(longCJK)
        XCTAssertEqual(truncated.count, 4800)

        let fakeWAV = Data("RIFF\u{24}\u{00}\u{00}\u{00}WAVEfmt ".utf8)
        let asrReq = try DeepSeekAudioService.buildASRMultipartRequest(
            wavData: fakeWAV,
            apiKey: "sk-ds-test",
            baseURL: "https://api.deepseek.com"
        )
        XCTAssertEqual(asrReq.url?.absoluteString, "https://api.deepseek.com/v1/tools/asr")
        XCTAssertTrue((asrReq.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("multipart/form-data; boundary="))
        let asrBody = try XCTUnwrap(asrReq.httpBody)
        XCTAssertTrue(String(decoding: asrBody, as: UTF8.self).contains("name=\"file\""))

        // 3. Full deletion cleanup (extracted text + TTS cache + orphan files)
        let conv = store.createConversation(title: "待删除会话")
        let userMsg = ChatMessage(role: .user, content: "看这份 MD", fileAttachments: [mdAtt])
        let replyMsg = ChatMessage(role: .assistant, content: "已阅读")
        store.appendMessage(userMsg, to: conv.id)
        store.appendMessage(replyMsg, to: conv.id)
        store.markConversationExported(id: conv.id, kind: .idea, contentFingerprint: "fp-idea")
        XCTAssertEqual(store.conversations.first(where: { $0.id == conv.id })?.exportedIdeaFingerprint, "fp-idea")

        let ttsCacheFile = store.ttsCacheDirectoryURL.appendingPathComponent("\(replyMsg.id.uuidString)_stella.wav")
        try fakeWAV.write(to: ttsCacheFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileAttachmentTextURL(for: mdAtt).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ttsCacheFile.path))

        store.deleteConversation(id: conv.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileAttachmentTextURL(for: mdAtt).path),
                       "Deleting conversation must remove extracted file text")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ttsCacheFile.path),
                       "Deleting conversation must remove cached TTS audio")
    }

    func testGenericReActToolSchemasBudget10Search4FetchAndSSEParsing() throws {
        // 1. ReActSearchBudget enforces exact limits: max 10 search + max 4 fetch + dedup
        var budget = ReActSearchBudget()
        XCTAssertEqual(budget.maxSearchCalls, 10)
        XCTAssertEqual(budget.maxFetchCalls, 4)

        for i in 1...10 {
            XCTAssertNil(budget.consumeSearch(query: "query \(i)"), "Search #\(i) should be allowed")
        }
        XCTAssertNotNil(budget.consumeSearch(query: "query 11"), "11th search must be blocked")
        XCTAssertNotNil(budget.consumeSearch(query: "query 1"), "Duplicate search must be blocked")

        for i in 1...4 {
            XCTAssertNil(budget.consumeFetch(url: "https://example.com/p\(i)"), "Fetch #\(i) should be allowed")
        }
        XCTAssertNotNil(budget.consumeFetch(url: "https://example.com/p5"), "5th fetch must be blocked")
        XCTAssertFalse(budget.hasAnyToolBudgetRemaining)

        // 2. Generic ReAct tools & prior tool turns across all 3 protocols
        let msg = [ChatMessage(role: .user, content: "帮我查一下 DeepSeek V4.1 的发布说明")]
        let priorTurn = LLMReActToolTurn(
            assistantText: "",
            assistantReasoning: "",
            toolCalls: [
                LLMCompletedToolCall(id: "call_1", name: "web_search", argumentsJSON: #"{"query":"DeepSeek V4.1"}"#)
            ],
            toolResults: [
                (callID: "call_1", toolName: "web_search", output: "[1] DeepSeek News (https://api-docs.deepseek.com)")
            ]
        )

        for proto in LLMAPIProtocol.allCases {
            let provider = LLMProviderConfig(
                name: "Generic",
                apiProtocol: proto,
                baseURL: proto.defaultBaseURL,
                model: "test-model",
                apiKey: "sk-test"
            )
            let req = try LLMChatService.buildRequest(
                provider: provider,
                messages: msg,
                stream: true,
                enableGenericWebTools: true,
                reactTurns: [priorTurn],
                imageBase64Provider: { _ in nil }
            )
            let body = String(data: try XCTUnwrap(req.httpBody), encoding: .utf8) ?? ""
            XCTAssertTrue(body.contains("\"web_search\""), "Generic web_search tool missing for \(proto)")
            XCTAssertTrue(body.contains("\"web_fetch\""), "Generic web_fetch tool missing for \(proto)")
            XCTAssertTrue(body.contains("call_1"), "ReAct prior tool call ID missing for \(proto)")
            XCTAssertTrue(body.contains("DeepSeek News"), "ReAct prior tool observation missing for \(proto)")
        }

        // 3. Streaming SSE tool_call delta parsing across all 3 protocols
        let openAIDelta = LLMChatService.parseSSEPayload(
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_oai","type":"function","function":{"name":"web_search","arguments":"{\"query\":\"abc\"}"}}]}}]}"#,
            protocol: .openAIChatCompletions
        )
        XCTAssertEqual(openAIDelta.toolCallDeltas.first?.name, "web_search")
        XCTAssertEqual(openAIDelta.toolCallDeltas.first?.id, "call_oai")

        let respAdded = LLMChatService.parseSSEPayload(
            #"{"type":"response.output_item.added","output_index":0,"item":{"type":"function_call","call_id":"call_resp","name":"web_fetch","arguments":""}}"#,
            protocol: .openAIResponses
        )
        XCTAssertEqual(respAdded.toolCallDeltas.first?.name, "web_fetch")
        XCTAssertEqual(respAdded.toolCallDeltas.first?.id, "call_resp")

        let anthStart = LLMChatService.parseSSEPayload(
            #"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_1","name":"web_search","input":{}}}"#,
            protocol: .anthropicMessages
        )
        XCTAssertEqual(anthStart.toolCallDeltas.first?.name, "web_search")
        XCTAssertEqual(anthStart.toolCallDeltas.first?.id, "toolu_1")

        // 4. Auto search mode: only deepseek-flash on official endpoint uses native tools; deepseek-chat uses generic ReAct
        let store = ChatStore(baseDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("easylib-auto-\(UUID().uuidString)", isDirectory: true))
        let dsFlash = LLMProviderConfig(name: "Flash", apiProtocol: .openAIChatCompletions, baseURL: "https://api.deepseek.com/v1", model: "deepseek-flash", apiKey: "sk")
        let dsChat = LLMProviderConfig(name: "Chat", apiProtocol: .openAIChatCompletions, baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat", apiKey: "sk")
        XCTAssertEqual(store.resolvedWebSearchMode(for: dsFlash), .deepseekNative)
        XCTAssertEqual(store.resolvedWebSearchMode(for: dsChat), .genericAPI)

        // 5. Chat Completions native server_tool_event live status & mid-stream error parsing
        let searchStarted = LLMChatService.parseSSEPayload(
            #"{"choices":[{"index":0,"delta":{},"server_tool_event":{"type":"call_started","call":{"action":{"type":"search","queries":["纽约未来7天天气"]}}}}]}"#,
            protocol: .openAIChatCompletions
        )
        XCTAssertTrue(searchStarted.statusText?.contains("纽约未来7天天气") == true)

        let streamErr = LLMChatService.parseSSEPayload(
            #"{"error":{"message":"model does not support deepseek_web_search"}}"#,
            protocol: .openAIChatCompletions
        )
        XCTAssertEqual(streamErr.streamError, "model does not support deepseek_web_search")

        // 6. Reasoning content preserved on assistant tool_calls turn for DeepSeek thinking models
        let thinkingTurn = LLMReActToolTurn(
            assistantText: "",
            assistantReasoning: "先查一下纽约天气",
            toolCalls: [LLMCompletedToolCall(id: "c1", name: "web_search", argumentsJSON: #"{"query":"纽约天气"}"#)],
            toolResults: [(callID: "c1", toolName: "web_search", output: "晴 18C")]
        )
        let reqWithReasoning = try LLMChatService.buildRequest(
            provider: dsChat,
            messages: msg,
            stream: true,
            enableGenericWebTools: true,
            reactTurns: [thinkingTurn],
            imageBase64Provider: { _ in nil }
        )
        let reqBody = String(data: try XCTUnwrap(reqWithReasoning.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(reqBody.contains("reasoning_content"))
        XCTAssertTrue(reqBody.contains("先查一下纽约天气"))
    }

    @MainActor
    func testChatMathRenderProducesImageAndLeavesNoVisibleResidue() async throws {
        let latex1 = "y = ax + b"
        let latex2 = #"\min_{a,b} \sum_{i=1}^n [y_i - (ax_i + b)]^2"#

        async let firstRender = ChatMathRenderService.shared.render(
            latex: latex1,
            displayMode: false,
            fontSize: 16,
            isDark: false
        )
        async let secondRender = ChatMathRenderService.shared.render(
            latex: latex2,
            displayMode: true,
            fontSize: 16,
            isDark: false
        )

        let (image1, image2) = await (firstRender, secondRender)
        let unwrapped1 = try XCTUnwrap(image1, "First formula render returned nil")
        let unwrapped2 = try XCTUnwrap(image2, "Second formula render returned nil")
        XCTAssertGreaterThan(unwrapped1.size.width, 10)
        XCTAssertGreaterThan(unwrapped1.size.height, 10)
        XCTAssertGreaterThan(unwrapped2.size.width, 10)
        XCTAssertGreaterThan(unwrapped2.size.height, 10)

        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        let hostWindow = try XCTUnwrap(windows.first(where: { $0.isKeyWindow }) ?? windows.first)
        let rootView = try XCTUnwrap(hostWindow.rootViewController?.view)

        func collectWebViews(in view: UIView) -> [WKWebView] {
            var result: [WKWebView] = []
            if let webView = view as? WKWebView {
                result.append(webView)
            }
            for subview in view.subviews {
                result.append(contentsOf: collectWebViews(in: subview))
            }
            return result
        }

        let allWebViews = collectWebViews(in: rootView)
        var mathWebViews: [WKWebView] = []
        for webView in allWebViews {
            let hasMathNode = (try? await webView.callAsyncJavaScript(
                "return document.getElementById('math') !== null;",
                arguments: [:],
                in: nil,
                contentWorld: .page
            )) as? Bool
            if hasMathNode == true {
                mathWebViews.append(webView)
            }
        }

        XCTAssertEqual(mathWebViews.count, 2, "Expected 2 KaTeX slot WKWebViews attached under root view")
        for webView in mathWebViews {
            let container = try XCTUnwrap(webView.superview)
            XCTAssertTrue(container !== rootView, "Formula WKWebView must not be inserted directly into rootView")
            XCTAssertTrue(container.clipsToBounds, "Host container must clip subviews")
            XCTAssertEqual(container.frame, .zero, "Host container frame must stay zero-sized")
            XCTAssertTrue(webView.isHidden, "Formula WKWebView must be hidden after render completes")
            XCTAssertEqual(webView.frame, .zero, "Formula WKWebView frame must be reset to zero after render completes")

            let innerHTML = (try? await webView.callAsyncJavaScript(
                "return document.getElementById('math')?.innerHTML ?? '';",
                arguments: [:],
                in: nil,
                contentWorld: .page
            )) as? String
            XCTAssertEqual(innerHTML, "", "KaTeX DOM #math must be cleared after render completes")
        }
    }

    // MARK: - Security, Architecture & Performance Hardening Tests

    func testChatStoreKeychainSecretScrubbingLegacyMigrationAndDebouncedSave() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-sec-chat-\(UUID().uuidString)", isDirectory: true)
        let legacyDir = root.appendingPathComponent("LegacyDocs/AgentChat", isDirectory: true)
        let targetDir = root.appendingPathComponent("AppSupport/AgentChat", isDirectory: true)
        let scopedKeychain = KeychainStore.scoped(for: targetDir)
        defer {
            scopedKeychain.deleteAll()
            try? fm.removeItem(at: root)
        }

        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)

        // 1. Seed legacy plaintext JSON files (simulating pre-upgrade install under Documents/AgentChat)
        let legacyProvider = LLMProviderConfig(
            name: "LegacyProvider",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://api.deepseek.com/v1",
            model: "deepseek-chat",
            apiKey: "sk-legacy-plaintext-secret-999"
        )
        let legacyTools = DeepSeekToolsConfig(apiKey: "sk-tools-plaintext-secret-777")
        try JSONEncoder().encode([legacyProvider]).write(to: legacyDir.appendingPathComponent("llm_providers.json"))
        try JSONEncoder().encode(legacyTools).write(to: legacyDir.appendingPathComponent("deepseek_tools.json"))

        // 2. Migrate directory from Documents -> Application Support
        ChatStore.migrateLegacyDocumentsDirectoryIfNeeded(from: legacyDir, to: targetDir)
        XCTAssertFalse(fm.fileExists(atPath: legacyDir.path), "Legacy Documents/AgentChat directory must be removed after migration")
        XCTAssertTrue(fm.fileExists(atPath: targetDir.appendingPathComponent("llm_providers.json").path))

        // 3. Loading ChatStore migrates plaintext keys into Keychain and scrubs JSON on disk
        let store = ChatStore(baseDirectory: targetDir, keychain: scopedKeychain)
        XCTAssertEqual(store.providers.first?.apiKey, "sk-legacy-plaintext-secret-999")
        XCTAssertEqual(store.deepSeekToolsConfig.apiKey, "sk-tools-plaintext-secret-777")

        let providersJSONText = try String(contentsOf: targetDir.appendingPathComponent("llm_providers.json"), encoding: .utf8)
        let toolsJSONText = try String(contentsOf: targetDir.appendingPathComponent("deepseek_tools.json"), encoding: .utf8)
        XCTAssertFalse(providersJSONText.contains("sk-legacy-plaintext-secret-999"), "API key must NOT remain in llm_providers.json")
        XCTAssertFalse(toolsJSONText.contains("sk-tools-plaintext-secret-777"), "Tools API key must NOT remain in deepseek_tools.json")

        // 4. Reloading restores secrets transparently from Keychain
        let reloaded = ChatStore(baseDirectory: targetDir, keychain: scopedKeychain)
        XCTAssertEqual(reloaded.providers.first?.apiKey, "sk-legacy-plaintext-secret-999")
        XCTAssertEqual(reloaded.deepSeekToolsConfig.apiKey, "sk-tools-plaintext-secret-777")

        // 5. Verify sortedConversations cache & debounced save + flush
        let c1 = reloaded.createConversation(title: "第一会话")
        let c2 = reloaded.createConversation(title: "第二会话")
        reloaded.togglePinConversation(id: c1.id)
        XCTAssertEqual(reloaded.sortedConversations.first?.id, c1.id)
        XCTAssertEqual(reloaded.sortedConversations.last?.id, c2.id)

        let msg = ChatMessage(role: .assistant, content: "初始内容")
        reloaded.appendMessage(msg, to: c1.id)
        reloaded.updateMessage(
            id: msg.id,
            in: c1.id,
            content: "流式防抖更新最终内容",
            reasoningContent: "",
            persist: false,
            debouncedPersist: true
        )
        reloaded.flushPendingSaves()

        let afterFlush = ChatStore(baseDirectory: targetDir, keychain: scopedKeychain)
        let persistedContent = afterFlush.conversations.first(where: { $0.id == c1.id })?.messages.last?.content
        XCTAssertEqual(persistedContent, "流式防抖更新最终内容")

        // 6. Deleting provider removes its secret from Keychain
        afterFlush.deleteProvider(id: legacyProvider.id)
        XCTAssertNil(scopedKeychain.get(account: "provider.\(legacyProvider.id.uuidString)"))
    }

    func testZipArchiveSecurityLimitsAndPrefixBoundary() throws {
        // 1. Sibling directory with matching prefix must NOT pass boundary check
        XCTAssertTrue(ZipArchive.isPath("/tmp/epub_dest/chapter1.xhtml", insideCanonicalDirectory: "/tmp/epub_dest"))
        XCTAssertFalse(ZipArchive.isPath("/tmp/epub_dest_evil/pwn.xhtml", insideCanonicalDirectory: "/tmp/epub_dest"))
        XCTAssertFalse(ZipArchive.isPath("/tmp/epub_dest2/a.txt", insideCanonicalDirectory: "/tmp/epub_dest"))

        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("easylib-zip-sec-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: workDir) }
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)

        // 2. Entry containing ".." path traversal segment must throw invalidEntryPath
        let traversalZip = TestZipBuilder.buildZip(files: [
            ("../escape.txt", Data("evil".utf8), false)
        ])
        let traversalURL = workDir.appendingPathComponent("traversal.zip")
        try traversalZip.write(to: traversalURL)
        XCTAssertThrowsError(
            try ZipArchive.extract(from: traversalURL, to: workDir.appendingPathComponent("out1", isDirectory: true))
        ) { error in
            guard case ZipArchiveError.invalidEntryPath = error else {
                XCTFail("Expected invalidEntryPath, got \(error)")
                return
            }
        }

        // 3. Entry count limit enforcement
        let manyZip = TestZipBuilder.buildZip(files: [
            ("a.txt", Data("1".utf8), false),
            ("b.txt", Data("2".utf8), false),
            ("c.txt", Data("3".utf8), false)
        ])
        let manyURL = workDir.appendingPathComponent("many.zip")
        try manyZip.write(to: manyURL)
        XCTAssertThrowsError(
            try ZipArchive.extract(
                from: manyURL,
                to: workDir.appendingPathComponent("out2", isDirectory: true),
                maxEntries: 2,
                maxTotalBytes: 1024 * 1024,
                maxSingleEntryBytes: 1024 * 1024,
                maxRatio: 200
            )
        ) { error in
            guard case ZipArchiveError.archiveLimitExceeded = error else {
                XCTFail("Expected archiveLimitExceeded for maxEntries, got \(error)")
                return
            }
        }

        // 4. Uncompressed size limit enforcement (deflated repetitive payload)
        let bigPayload = Data(repeating: 0x41, count: 64 * 1024)
        let bombZip = TestZipBuilder.buildZip(files: [
            ("bomb.txt", bigPayload, true)
        ])
        let bombURL = workDir.appendingPathComponent("bomb.zip")
        try bombZip.write(to: bombURL)
        XCTAssertThrowsError(
            try ZipArchive.extract(
                from: bombURL,
                to: workDir.appendingPathComponent("out3", isDirectory: true),
                maxEntries: 100,
                maxTotalBytes: 8 * 1024,
                maxSingleEntryBytes: 8 * 1024,
                maxRatio: 200
            )
        ) { error in
            guard case ZipArchiveError.archiveLimitExceeded = error else {
                XCTFail("Expected archiveLimitExceeded for size cap, got \(error)")
                return
            }
        }
    }

    func testCoverImageCacheMarkdownCacheAndBundledAssets() throws {
        // 1. Verify extracted bundle resources load cleanly
        XCTAssertFalse(ReflowableWebReaderView.bridgeJavaScript.isEmpty, "reader_bridge.js must be bundled and non-empty")
        XCTAssertTrue(ReflowableWebReaderView.bridgeJavaScript.contains("window.EasyLib"))

        // 2. Verify CoverImageCache downsampling and invalidation
        let fm = FileManager.default
        let imgURL = fm.temporaryDirectory.appendingPathComponent("easylib-cover-\(UUID().uuidString).png")
        defer {
            CoverImageCache.shared.invalidate(url: imgURL)
            try? fm.removeItem(at: imgURL)
        }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1200))
        let largeImg = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 1200))
        }
        try XCTUnwrap(largeImg.pngData()).write(to: imgURL)

        let cached1 = try XCTUnwrap(CoverImageCache.shared.image(for: imgURL, maxPixelSize: 300))
        XCTAssertLessThanOrEqual(max(cached1.size.width * cached1.scale, cached1.size.height * cached1.scale), 305)
        let cached2 = try XCTUnwrap(CoverImageCache.shared.image(for: imgURL, maxPixelSize: 300))
        XCTAssertTrue(cached1 === cached2, "Second lookup must hit NSCache instance")
        CoverImageCache.shared.invalidate(url: imgURL, maxPixelSize: 300)

        // 3. Verify ChatMarkdownParser cached result equals direct parse
        let sampleMD = "# 标题\n\n一段正文，包含 **加粗** 和 `code`。\n\n- 列表一\n- 列表二"
        let direct = ChatMarkdownParser.parse(sampleMD)
        let cached = ChatMarkdownParser.parseCached(sampleMD)
        XCTAssertEqual(direct, cached)
    }

    func testModelContainerFactoryRecoversCorruptedStoreWithBackup() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("easylib-store-recovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let corruptedURL = tempDir.appendingPathComponent("corrupted.store")
        try Data("NOT_A_VALID_SQLITE_DATABASE_HEADER_1234567890".utf8).write(to: corruptedURL)

        let result = ModelContainerFactory.makeContainer(storeURL: corruptedURL)
        XCTAssertNotNil(result.recoveryNotice, "Corrupted store should trigger recovery backup and user notice")
        XCTAssertTrue(result.recoveryNotice?.contains("备份") == true)
    }

    // MARK: - iPad Adaptive Layout & Reader Spread Tests

    func testIPadReaderPaginationTwoColumnAndCenteredMargins() {
        // iPad 11" landscape paginated + enabled => two-column spread
        XCTAssertTrue(
            ReaderPaginationHelper.shouldUseTwoColumns(
                viewportWidth: 1194,
                viewportHeight: 834,
                isPaginated: true,
                twoColumnEnabled: true
            )
        )
        // Disabled by user => single column
        XCTAssertFalse(
            ReaderPaginationHelper.shouldUseTwoColumns(
                viewportWidth: 1194,
                viewportHeight: 834,
                isPaginated: true,
                twoColumnEnabled: false
            )
        )
        // Scroll mode never splits into two columns
        XCTAssertFalse(
            ReaderPaginationHelper.shouldUseTwoColumns(
                viewportWidth: 1194,
                viewportHeight: 834,
                isPaginated: false,
                twoColumnEnabled: true
            )
        )
        // iPad portrait or iPhone landscape => single column
        XCTAssertFalse(
            ReaderPaginationHelper.shouldUseTwoColumns(
                viewportWidth: 834,
                viewportHeight: 1194,
                isPaginated: true,
                twoColumnEnabled: true
            )
        )
        XCTAssertFalse(
            ReaderPaginationHelper.shouldUseTwoColumns(
                viewportWidth: 932,
                viewportHeight: 430,
                isPaginated: true,
                twoColumnEnabled: true
            )
        )

        // Two-column symmetrical padding stays in comfortable gutter range (30...46)
        let twoColMargin = ReaderPaginationHelper.effectiveHorizontalMargin(
            baseMargin: 22,
            viewportWidth: 1194,
            viewportHeight: 834,
            isTwoColumn: true
        )
        XCTAssertEqual(twoColMargin, 34)

        // iPad portrait single-column centers readable text (~670pt line width on 834pt => 82pt margin)
        let portraitSingleMargin = ReaderPaginationHelper.effectiveHorizontalMargin(
            baseMargin: 22,
            viewportWidth: 834,
            viewportHeight: 1194,
            isTwoColumn: false
        )
        XCTAssertEqual(portraitSingleMargin, 82)

        // iPad 13" landscape single-column centers readable text (~670pt on 1366pt => 348pt margin)
        let wideSingleMargin = ReaderPaginationHelper.effectiveHorizontalMargin(
            baseMargin: 22,
            viewportWidth: 1366,
            viewportHeight: 1024,
            isTwoColumn: false
        )
        XCTAssertEqual(wideSingleMargin, 348)
    }

    func testIPadAdaptiveLayoutBreakpoints() {
        XCTAssertEqual(WeReadAdaptiveLayout.horizontalPadding(isRegular: false), 16)
        XCTAssertEqual(WeReadAdaptiveLayout.horizontalPadding(isRegular: true), 24)

        XCTAssertFalse(WeReadAdaptiveLayout.shouldUsePersistentChatSidebar(isRegular: false, availableWidth: 1024))
        XCTAssertFalse(WeReadAdaptiveLayout.shouldUsePersistentChatSidebar(isRegular: true, availableWidth: 680))
        XCTAssertTrue(WeReadAdaptiveLayout.shouldUsePersistentChatSidebar(isRegular: true, availableWidth: 960))

        XCTAssertFalse(WeReadAdaptiveLayout.shouldUseMultiColumnCards(isRegular: false, availableWidth: 900))
        XCTAssertFalse(WeReadAdaptiveLayout.shouldUseMultiColumnCards(isRegular: true, availableWidth: 600))
        XCTAssertTrue(WeReadAdaptiveLayout.shouldUseMultiColumnCards(isRegular: true, availableWidth: 820))

        XCTAssertEqual(WeReadAdaptiveLayout.bookshelfGridColumns(isRegular: true).count, 1)
        XCTAssertEqual(WeReadAdaptiveLayout.bookshelfGridColumns(isRegular: false).count, 3)
    }

    func testReaderSettingsWideScreenTwoColumnPersistence() {
        let suiteName = "com.easylib.tests.ipad.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let settings = ReaderSettings(defaults: suite)
        XCTAssertTrue(settings.wideScreenTwoColumn, "Wide-screen two-column should default to enabled")

        settings.wideScreenTwoColumn = false
        let reloaded = ReaderSettings(defaults: suite)
        XCTAssertFalse(reloaded.wideScreenTwoColumn)
    }

    func testVerticalScrollChapterSwipeDetection() {
        // 1. Mid-chapter normal upward scroll must NOT trigger chapter advance
        XCTAssertFalse(
            ReaderPaginationHelper.shouldTriggerVerticalChapterSwipe(
                dragStartOffsetY: 400,
                currentOffsetY: 560,
                maxOffsetY: 1600,
                velocityY: 0.9,
                translationY: -160
            )
        )

        // 2. Pulled clearly past bottom (>= 28pt overscroll) triggers next chapter
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerVerticalChapterSwipe(
                dragStartOffsetY: 1580,
                currentOffsetY: 1632,
                maxOffsetY: 1600,
                velocityY: 0.05,
                translationY: -52
            )
        )

        // 3. Started near bottom and flicked upward triggers even with modest overscroll
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerVerticalChapterSwipe(
                dragStartOffsetY: 1595,
                currentOffsetY: 1608,
                maxOffsetY: 1600,
                velocityY: 0.32,
                translationY: -30
            )
        )

        // 4. Short single-screen chapter (maxOffsetY == 0) advances on deliberate upward swipe
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerVerticalChapterSwipe(
                dragStartOffsetY: 0,
                currentOffsetY: 12,
                maxOffsetY: 0,
                velocityY: 0.25,
                translationY: -48
            )
        )

        // 5. Dragging back downward cancels chapter advance
        XCTAssertFalse(
            ReaderPaginationHelper.shouldTriggerVerticalChapterSwipe(
                dragStartOffsetY: 1600,
                currentOffsetY: 1635,
                maxOffsetY: 1600,
                velocityY: -0.2,
                translationY: 10
            )
        )
    }

    func testLibraryDeletedArticlesStoreDeletePersistAndRestore() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("easylib-deleted-articles-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let deletedURL = tempDir.appendingPathComponent("deleted.json")
        let favURL = tempDir.appendingPathComponent("favs.json")

        let feed1 = LibraryFeed(title: "主源", feedURL: "https://example.com/catalog.json")
        let feed2 = LibraryFeed(title: "镜像源", feedURL: "https://mirror.example.com/catalog.json")

        let art1 = RemoteLibraryArticle(
            id: "article-001",
            title: "第一篇深度长文",
            subtitle: nil,
            author: "作者A",
            publishedAt: "2026-12-01",
            summary: "摘要一",
            estimatedMinutes: 8,
            imageCount: 2,
            cover: nil,
            epub: "a1.epub",
            webUrl: nil,
            sourceUrl: nil,
            sha256: "hash1",
            fileSize: 1024
        )
        let art2 = RemoteLibraryArticle(
            id: "article-002",
            title: "第二篇深度长文",
            subtitle: nil,
            author: "作者B",
            publishedAt: "2026-12-02",
            summary: "摘要二",
            estimatedMinutes: 12,
            imageCount: 3,
            cover: nil,
            epub: "a2.epub",
            webUrl: nil,
            sourceUrl: nil,
            sha256: "hash2",
            fileSize: 2048
        )

        let deletedStore = LibraryDeletedArticlesStore(storageURL: deletedURL)
        let favStore = LibraryFavoritesStore(storageURL: favURL)

        _ = favStore.toggle(article: art1, feed: feed1)
        XCTAssertTrue(favStore.isFavorited(articleID: art1.id, feedURL: feed1.feedURL))

        // Delete article 1 & cancel its favorite
        favStore.remove(articleID: art1.id, feedURL: feed1.feedURL)
        deletedStore.markDeleted(article: art1, feed: feed1)
        deletedStore.markDeleted(article: art2, feed: feed2)

        XCTAssertFalse(favStore.isFavorited(articleID: art1.id, feedURL: feed1.feedURL))
        XCTAssertTrue(deletedStore.isDeleted(articleID: art1.id, feedURL: feed1.feedURL))
        // Same article ID on a mirror feed is also recognized as deleted
        XCTAssertTrue(deletedStore.isDeleted(articleID: art1.id, feedURL: feed2.feedURL))
        XCTAssertEqual(deletedStore.items.count, 2)

        // Reload from disk and verify persistence
        let reloaded = LibraryDeletedArticlesStore(storageURL: deletedURL)
        XCTAssertEqual(reloaded.items.count, 2)
        XCTAssertTrue(reloaded.isDeleted(articleID: art1.id, feedURL: feed1.feedURL))

        // Restore single article
        if let rec1 = reloaded.items.first(where: { $0.articleID == art1.id }) {
            reloaded.restore(id: rec1.id)
        }
        XCTAssertFalse(reloaded.isDeleted(articleID: art1.id, feedURL: feed1.feedURL))
        XCTAssertTrue(reloaded.isDeleted(articleID: art2.id, feedURL: feed2.feedURL))
        XCTAssertEqual(reloaded.items.count, 1)

        // Restore all
        reloaded.restoreAll()
        XCTAssertTrue(reloaded.items.isEmpty)
        XCTAssertFalse(reloaded.isDeleted(articleID: art2.id, feedURL: feed2.feedURL))
    }

    func testClaudeWarmThemeTokensAndDefaults() throws {
        let suiteName = "com.easylib.tests.theme.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let settings = ReaderSettings(defaults: suite)
        XCTAssertEqual(settings.theme, .ivory, "Fresh settings should default to warm cream ivory theme")

        XCTAssertEqual(ReaderTheme.ivory.backgroundHex, "#FAF9F5")
        XCTAssertEqual(ReaderTheme.slate.backgroundHex, "#252320")
        XCTAssertEqual(ReaderTheme.dark.backgroundHex, "#181715")

        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let lightPage = UIColor(WeReadColors.pageBackground).resolvedColor(with: lightTraits)
        let darkPage = UIColor(WeReadColors.pageBackground).resolvedColor(with: darkTraits)
        let lightCard = UIColor(WeReadColors.cardBackground).resolvedColor(with: lightTraits)
        let darkCard = UIColor(WeReadColors.cardBackground).resolvedColor(with: darkTraits)

        XCTAssertNotEqual(lightPage, darkPage)
        XCTAssertNotEqual(lightCard, darkCard)

        let htmlURL = try XCTUnwrap(Bundle.main.url(forResource: "wifi_transfer", withExtension: "html"))
        let html = try String(contentsOf: htmlURL, encoding: .utf8)
        XCTAssertTrue(html.contains("#FAF9F5"))
        XCTAssertTrue(html.contains("#CC785C"))
        XCTAssertFalse(html.contains("#1B87F5"))
    }

    // MARK: - Chat Artifact Preview & Multi-Format Export Tests

    func testChatArtifactDetectionAndParserBlocks() {
        XCTAssertEqual(ChatArtifactKind.detect(language: "html", code: "<div>Hi</div>"), .html)
        XCTAssertEqual(ChatArtifactKind.detect(language: " HTM ", code: "<p>Test</p>"), .html)
        XCTAssertEqual(ChatArtifactKind.detect(language: "xhtml", code: "<html></html>"), .html)
        XCTAssertEqual(ChatArtifactKind.detect(language: "svg", code: "<svg></svg>"), .svg)
        XCTAssertEqual(
            ChatArtifactKind.detect(language: "xml", code: "<svg viewBox=\"0 0 10 10\"></svg>"),
            .svg
        )
        XCTAssertNil(ChatArtifactKind.detect(language: "xml", code: "<root><item>1</item></root>"))
        XCTAssertNil(ChatArtifactKind.detect(language: "swift", code: "let x = 1"))

        let sample = """
        ```html
        <div>Hello</div>
        ```

        ```svg
        <svg viewBox="0 0 20 20"><circle cx="10" cy="10" r="8"/></svg>
        ```

        ```xml
        <svg viewBox="0 0 10 10"><rect width="10" height="10"/></svg>
        ```

        ```xml
        <config><enabled>true</enabled></config>
        ```

        ```html
        <div>Streaming...
        """

        let direct = ChatMarkdownParser.parse(sample)
        let cached = ChatMarkdownParser.parseCached(sample)
        XCTAssertEqual(direct, cached)
        XCTAssertEqual(direct.count, 5)

        if case .artifact(_, .html, let code, true) = direct[0] {
            XCTAssertEqual(code, "<div>Hello</div>")
        } else {
            XCTFail("Expected closed HTML artifact at index 0")
        }

        if case .artifact(_, .svg, _, true) = direct[1] {
        } else {
            XCTFail("Expected closed SVG artifact at index 1")
        }

        if case .artifact(_, .svg, _, true) = direct[2] {
        } else {
            XCTFail("Expected XML containing <svg> to be detected as SVG artifact at index 2")
        }

        if case .codeBlock(_, "xml", _, true) = direct[3] {
        } else {
            XCTFail("Expected plain XML to remain codeBlock at index 3")
        }

        if case .artifact(_, .html, _, false) = direct[4] {
        } else {
            XCTFail("Expected unclosed streaming HTML block at index 4")
        }
    }

    func testChatArtifactFileExtensionAndFileNameSanitization() {
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "html"), "html")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "htm"), "html")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "svg"), "svg")
        XCTAssertEqual(
            ChatArtifactExportService.fileExtension(forLanguage: "xml", code: "<svg></svg>"),
            "svg"
        )
        XCTAssertEqual(
            ChatArtifactExportService.fileExtension(forLanguage: "xml", code: "<plist></plist>"),
            "xml"
        )
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "swift"), "swift")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "python3"), "py")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "javascript"), "js")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "markdown"), "md")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "mermaid"), "mmd")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: ""), "txt")
        XCTAssertEqual(ChatArtifactExportService.fileExtension(forLanguage: "unknown_lang"), "txt")

        let htmlDoc = "<html><head><title>  项目 &amp; 架构   总览  </title></head><body></body></html>"
        XCTAssertEqual(ChatArtifactExportService.extractTitle(fromHTML: htmlDoc), "项目 & 架构 总览")

        let mdDoc = "前言\n## 次级标题\n# **核心** `设计` 文档\n正文"
        XCTAssertEqual(ChatArtifactExportService.extractTitle(fromMarkdown: mdDoc), "核心 设计 文档")

        let sanitized = ChatArtifactExportService.sanitizeFileName("../bad/path:name*?\"<>|\n.txt", fallback: "fallback")
        XCTAssertFalse(sanitized.contains("/"))
        XCTAssertFalse(sanitized.contains(":"))
        XCTAssertFalse(sanitized.contains("*"))
        XCTAssertFalse(sanitized.contains("?"))
        XCTAssertFalse(sanitized.contains("<"))
        XCTAssertFalse(sanitized.contains(">"))
        XCTAssertFalse(sanitized.contains("|"))
        XCTAssertEqual(ChatArtifactExportService.sanitizeFileName("...///...", fallback: "report"), "report")

        let fileName = ChatArtifactExportService.suggestedFileName(
            titleHint: "测试/报告:2026",
            fallbackPrefix: "export",
            fileExtension: "pdf",
            date: Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertTrue(fileName.hasSuffix(".pdf"))
        XCTAssertFalse(fileName.contains("/"))
        XCTAssertFalse(fileName.contains(":"))
    }

    func testChatArtifactPreviewAndMarkdownHTMLGeneration() {
        // HTML fragment wrapping + bridge injection only when non-interactive
        let fragmentPreview = ChatArtifactExportService.buildPreviewHTML(
            kind: .html,
            source: "<div class=\"card\">Hello</div>",
            isDark: false,
            interactive: false
        )
        XCTAssertTrue(fragmentPreview.contains("<!DOCTYPE html>"))
        XCTAssertTrue(fragmentPreview.contains("artifactBridge"))
        XCTAssertTrue(fragmentPreview.contains("<div class=\"card\">Hello</div>"))

        // Complete HTML preservation without bridge in interactive mode
        let fullHTML = "<!DOCTYPE html><html><head><title>Full</title></head><body><h1>Hi</h1></body></html>"
        let interactiveFull = ChatArtifactExportService.buildPreviewHTML(
            kind: .html,
            source: fullHTML,
            isDark: false,
            interactive: true
        )
        XCTAssertTrue(interactiveFull.contains("<title>Full</title>"))
        XCTAssertTrue(interactiveFull.contains("name=\"viewport\""))
        XCTAssertFalse(interactiveFull.contains("artifactBridge"))

        // SVG wrapping + xmlns injection
        let svgRaw = "<svg viewBox=\"0 0 100 100\"><circle cx=\"50\" cy=\"50\" r=\"40\"/></svg>"
        let svgExport = ChatArtifactExportService.buildExportableArtifactText(kind: .svg, source: svgRaw)
        XCTAssertTrue(svgExport.contains("xmlns=\"http://www.w3.org/2000/svg\""))
        let svgPreview = ChatArtifactExportService.buildPreviewHTML(
            kind: .svg,
            source: svgRaw,
            isDark: true,
            interactive: false
        )
        XCTAssertTrue(svgPreview.contains("#svg-stage"))
        XCTAssertTrue(svgPreview.contains("artifactBridge"))

        // Markdown to HTML: tables, lists, code blocks, XSS & javascript: link sanitization
        let md = """
        # 测试报告

        包含 <script>alert(1)</script> 和 [危险链接](javascript:alert(2)) 以及 [安全链接](https://example.com)。

        - 第一项
        - 第二项

        | 列A | 列B |
        | --- | --- |
        | 1 | 2 |

        ```swift
        let v = "<tag>"
        ```
        """
        let mdHTML = ChatArtifactExportService.buildMarkdownHTML(markdown: md, title: "报告 <1>")
        XCTAssertTrue(mdHTML.contains("<title>报告 &lt;1&gt;</title>"))
        XCTAssertTrue(mdHTML.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertFalse(mdHTML.contains("<script>alert(1)</script>"))
        XCTAssertFalse(mdHTML.contains("javascript:alert(2)"))
        XCTAssertTrue(mdHTML.contains("href=\"https://example.com\""))
        XCTAssertTrue(mdHTML.contains("<table><thead><tr><th>列A</th><th>列B</th></tr></thead>"))
        XCTAssertTrue(mdHTML.contains("<ul><li>第一项</li><li>第二项</li></ul>"))
        XCTAssertTrue(mdHTML.contains("&lt;tag&gt;"))

        // Conversation Markdown export
        let conv = ChatConversation(
            title: "技术讨论",
            messages: [
                ChatMessage(role: .user, content: "帮我总结一下"),
                ChatMessage(role: .assistant, content: "好的，核心要点如下。", modelName: "DeepSeek-V3"),
                ChatMessage(role: .assistant, content: "失败消息", isError: true)
            ]
        )
        let convMD = ChatArtifactExportService.buildConversationMarkdown(conv)
        XCTAssertTrue(convMD.contains("# 技术讨论"))
        XCTAssertTrue(convMD.contains("## 我"))
        XCTAssertTrue(convMD.contains("## DeepSeek-V3"))
        XCTAssertTrue(convMD.contains("---"))
        XCTAssertFalse(convMD.contains("失败消息"))
    }

    @MainActor
    func testChatArtifactFileWriteAndPDFRendering() async throws {
        let textURL = try ChatArtifactExportService.writeTextFile("print('hello')", fileName: "demo.py")
        defer { try? FileManager.default.removeItem(at: textURL) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: textURL.path))
        XCTAssertEqual(textURL.pathExtension, "py")
        let readBack = try String(contentsOf: textURL, encoding: .utf8)
        XCTAssertEqual(readBack, "print('hello')")

        let html = ChatArtifactExportService.buildMarkdownHTML(
            markdown: "# PDF 导出测试\n\n这是一段用于验证离屏 `WKWebView` 导出 PDF 能力的内容。",
            title: "PDF 测试"
        )
        let pdfData = try await ChatArtifactExportService.renderPDF(fromHTML: html)
        XCTAssertTrue(pdfData.starts(with: Data("%PDF".utf8)))
        let doc = PDFDocument(data: pdfData)
        XCTAssertNotNil(doc)
        XCTAssertGreaterThanOrEqual(doc?.pageCount ?? 0, 1)
    }

    // MARK: - Vertical Scroll Mode Tests (PDF / TXT / EPUB / Long Article)

    @MainActor
    func testPDFVerticalScrollModeInitialRestoreScaleAndIncrementalAnnotations() {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let pdfData = renderer.pdfData { ctx in
            for idx in 1...15 {
                ctx.beginPage()
                let title = "PDF 第 \(idx) 页测试正文内容" as NSString
                title.draw(
                    at: CGPoint(x: 48, y: 60),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
                )
            }
        }
        guard let doc = PDFDocument(data: pdfData) else {
            XCTFail("Failed to create test PDFDocument")
            return
        }
        XCTAssertEqual(doc.pageCount, 15)

        var reportedPages: [(page: Int, total: Int, excerpt: String)] = []
        let initialHighlights = [
            PDFHighlightPayload(
                id: UUID(),
                pageIndex: 2,
                color: .yellow,
                style: .marker,
                rectsJSON: "[[48,700,120,24]]"
            )
        ]

        let view = PDFReaderEngineView(
            document: doc,
            initialPageIndex: 9,
            highlights: initialHighlights,
            theme: .ivory,
            pageTurnMode: .scroll,
            wideScreenTwoColumn: false,
            command: nil,
            onPageChanged: { pageIdx, total, excerpt in
                reportedPages.append((pageIdx, total, excerpt))
            },
            onToggleChrome: {},
            onSelectionChanged: { _ in },
            onHighlightTapped: { _ in },
            onPullBookmarkOffsetChanged: { _ in },
            onPullBookmarkReleased: { _ in }
        )

        let coordinator = view.makeCoordinator()
        let pdfView = EasyLibPDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        pdfView.autoScales = true
        pdfView.document = doc
        coordinator.pdfView = pdfView
        coordinator.pendingInitialPageIndex = 9
        coordinator.applyDisplayMode(.scroll, twoUpEnabled: false)
        coordinator.applyTheme(.ivory)
        coordinator.syncAnnotations(initialHighlights)

        XCTAssertEqual(pdfView.displayMode, .singlePageContinuous)
        XCTAssertEqual(pdfView.displayDirection, .vertical)
        XCTAssertFalse(pdfView.displaysAsBook)

        let bounds = PDFScrollHelper.resolvedScaleBounds(fitScale: 0.1)
        XCTAssertEqual(bounds.min, 0.25, accuracy: 0.001)
        XCTAssertEqual(bounds.max, 4.0, accuracy: 0.001)

        // First valid layout restores pendingInitialPageIndex (page index 9 => page 10)
        coordinator.handleBoundsChanged(size: CGSize(width: 390, height: 844))
        XCTAssertNil(coordinator.pendingInitialPageIndex)
        if let current = pdfView.currentPage {
            XCTAssertEqual(doc.index(for: current), 9)
        } else {
            XCTFail("Expected currentPage after initial restore")
        }

        // Duplicate page reporting is deduplicated
        let countAfterRestore = reportedPages.count
        coordinator.reportCurrentPage()
        XCTAssertEqual(reportedPages.count, countAfterRestore)

        // Incremental annotation sync tracks only affected pages
        let nextHighlights = [
            PDFHighlightPayload(
                id: UUID(),
                pageIndex: 4,
                color: .green,
                style: .underline,
                rectsJSON: "[[48,680,140,20]]"
            )
        ]
        let pagesToSync = PDFScrollHelper.pagesRequiringAnnotationSync(
            previous: coordinator.annotatedPageIndices,
            next: nextHighlights
        )
        XCTAssertEqual(pagesToSync, Set([2, 4]))

        coordinator.syncAnnotations(nextHighlights)
        XCTAssertEqual(coordinator.annotatedPageIndices, Set([4]))
        XCTAssertTrue((doc.page(at: 2)?.annotations.filter { ($0.userName ?? "").hasPrefix("easylib:") } ?? []).isEmpty)
        XCTAssertEqual(doc.page(at: 4)?.annotations.filter { ($0.userName ?? "").hasPrefix("easylib:") }.count, 1)
    }

    @MainActor
    func testTXTVerticalScrollCachingChromeUpdateAndAnchorRelayout() async throws {
        let p1 = Array(repeating: "江湖夜雨十年灯，且把旧事酿新茶，莫问前路几万里。", count: 4).joined()
        let sampleTXT = """
        第一章 初入江湖
        \(p1)

        第二章 夜雨十年
        \(Array(1...45).map { "第 \($0) 段：\(p1)" }.joined(separator: "\n"))

        第三章 远山如黛
        \(p1)
        """
        let parsed = TXTParser.parse(text: sampleTXT, title: "测试长篇TXT")
        XCTAssertEqual(parsed.chapters.count, 3)

        // O(1) identifier equality check for htmlString sources
        let srcA = ReflowableContentSource.htmlString(html: "<html>A</html>", identifier: "book-ch-1")
        let srcB = ReflowableContentSource.htmlString(html: "<html>B</html>", identifier: "book-ch-1")
        let srcC = ReflowableContentSource.htmlString(html: "<html>A</html>", identifier: "book-ch-2")
        XCTAssertEqual(srcA, srcB)
        XCTAssertNotEqual(srcA, srcC)

        let bridgeJS = ReflowableWebReaderView.bridgeJavaScript
        XCTAssertFalse(bridgeJS.isEmpty)

        let harness = try TestBridgeWebViewHarness(bridgeJS: bridgeJS)
        let ch2HTML = TXTParser.renderChapterHTML(parsed.chapters[1])
        try await harness.loadHTML(ch2HTML)

        let cfg: [String: Any] = [
            "bg": "#FAF9F5",
            "fg": "#141413",
            "muted": "#6C6A64",
            "isDark": false,
            "fontSize": 17,
            "lineHeight": 1.65,
            "fontFamily": "-apple-system, sans-serif",
            "margin": 22,
            "mode": "scroll",
            "columnCount": 1,
            "hasPrevChapter": true,
            "prevChapterTitle": "第一章 初入江湖",
            "hasNextChapter": true,
            "nextChapterTitle": "第三章 远山如黛",
            "isArticle": false,
            "viewportWidth": 390,
            "viewportHeight": 844,
            "topPad": 42,
            "bottomPad": 56,
            "initialProgress": 0.45
        ]
        _ = try await harness.evalJSON("window.EasyLib.configure(\(jsonLiteral(cfg)))")
        try await Task.sleep(for: .milliseconds(80))

        // Verify Warm Editorial theme tokens & bidirectional chapter nav cards
        let inspectResult = try await harness.evalDict("""
        (() => {
          const css = document.getElementById('easylib-injected-style')?.textContent || '';
          const prevTitle = document.querySelector('#easylib-prev-chapter-btn .el-next-title')?.textContent || '';
          const nextTitle = document.querySelector('#easylib-next-chapter-btn .el-next-title')?.textContent || '';
          const y = window.scrollY || 0;
          return { hasWarm: css.includes('#CC785C'), hasBlue: css.includes('#1B87F5'), prevTitle, nextTitle, scrollY: y };
        })()
        """)
        XCTAssertEqual(inspectResult["hasWarm"] as? Bool, true)
        XCTAssertEqual(inspectResult["hasBlue"] as? Bool, false)
        XCTAssertEqual(inspectResult["prevTitle"] as? String, "第一章 初入江湖")
        XCTAssertEqual(inspectResult["nextTitle"] as? String, "第三章 远山如黛")
        let scrollYBefore = (inspectResult["scrollY"] as? Double) ?? 0
        XCTAssertGreaterThan(scrollYBefore, 100)

        // Lightweight updateScrollChrome updates titles without resetting scrollY
        let chromePayload: [String: Any] = [
            "hasPrevChapter": true,
            "prevChapterTitle": "第一章 更新标题",
            "hasNextChapter": true,
            "nextChapterTitle": "第三章 更新标题",
            "isArticle": false
        ]
        let afterChrome = try await harness.evalDict("""
        (() => {
          window.EasyLib.updateScrollChrome(\(jsonLiteral(chromePayload)));
          return {
            scrollY: window.scrollY || 0,
            nextTitle: document.querySelector('#easylib-next-chapter-btn .el-next-title')?.textContent || ''
          };
        })()
        """)
        XCTAssertEqual(afterChrome["nextTitle"] as? String, "第三章 更新标题")
        XCTAssertEqual((afterChrome["scrollY"] as? Double) ?? -1, scrollYBefore, accuracy: 2.0)

        // Changing fontSize via relayout preserves reading position near the same anchor
        var relayoutCfg = cfg
        relayoutCfg["fontSize"] = 22
        relayoutCfg.removeValue(forKey: "initialProgress")
        let afterRelayout = try await harness.evalDict("""
        (() => {
          const m = window.EasyLib.relayout(\(jsonLiteral(relayoutCfg)));
          return { scrollY: window.scrollY || 0, progress: m.progress };
        })()
        """)
        let progressAfter = (afterRelayout["progress"] as? Double) ?? 0
        XCTAssertGreaterThan(progressAfter, 0.25)
        XCTAssertLessThan(progressAfter, 0.70)
    }

    @MainActor
    func testEPUBVerticalScrollTransitionsBoundaryGuardsAndFailureRecovery() async throws {
        // Boundary guards in ReaderPaginationHelper
        XCTAssertFalse(
            ReaderPaginationHelper.shouldTriggerVerticalChapterSwipe(
                dragStartOffsetY: 1580,
                currentOffsetY: 1640,
                maxOffsetY: 1600,
                velocityY: 0.4,
                translationY: -60,
                hasNextChapter: false
            )
        )
        XCTAssertTrue(
            ReaderPaginationHelper.shouldTriggerVerticalPreviousChapterSwipe(
                dragStartOffsetY: 5,
                currentOffsetY: -34,
                velocityY: -0.25,
                translationY: 42,
                hasPreviousChapter: true
            )
        )
        XCTAssertFalse(
            ReaderPaginationHelper.shouldTriggerVerticalPreviousChapterSwipe(
                dragStartOffsetY: 5,
                currentOffsetY: -34,
                velocityY: -0.25,
                translationY: 42,
                hasPreviousChapter: false
            )
        )

        // Build & parse multi-chapter EPUB
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-epub-scroll-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let epubURL = tempDir.appendingPathComponent("scroll.epub")
        let extractDir = tempDir.appendingPathComponent("extracted", isDirectory: true)

        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        let contentOPF = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="BookId">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>EPUB 滚动测试</dc:title></metadata>
          <manifest>
            <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="ch1"/><itemref idref="ch2"/></spine>
        </package>
        """
        let paragraphs = Array(1...30).map { "<p>第 \($0) 段 EPUB 正文，用来测试垂直滚动排版、锚点跳转以及首屏可见摘录提取性能。</p>" }.joined()
        let ch1HTML = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1>第一章</h1>\(paragraphs)</body></html>"
        let ch2HTML = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1>第二章</h1>\(paragraphs)<h2 id=\"sec2\">第二节 目标锚点</h2>\(paragraphs)</body></html>"
        let zipData = TestZipBuilder.buildZip(files: [
            ("mimetype", Data("application/epub+zip".utf8), false),
            ("META-INF/container.xml", Data(containerXML.utf8), true),
            ("OEBPS/content.opf", Data(contentOPF.utf8), true),
            ("OEBPS/ch1.xhtml", Data(ch1HTML.utf8), true),
            ("OEBPS/ch2.xhtml", Data(ch2HTML.utf8), true)
        ])
        try zipData.write(to: epubURL)

        let epub = try EPUBParser.parse(epubURL: epubURL, extractDirectory: extractDir)
        XCTAssertEqual(epub.spine.count, 2)

        let harness = try TestBridgeWebViewHarness(bridgeJS: ReflowableWebReaderView.bridgeJavaScript)
        try await harness.loadFileURL(epub.spine[1].fileURL, readAccessURL: epub.rootDirectory)

        let cfg: [String: Any] = [
            "bg": "#FAF9F5",
            "fg": "#141413",
            "muted": "#6C6A64",
            "isDark": false,
            "fontSize": 18,
            "lineHeight": 1.65,
            "fontFamily": "-apple-system, sans-serif",
            "margin": 22,
            "mode": "scroll",
            "columnCount": 1,
            "hasPrevChapter": true,
            "prevChapterTitle": epub.spine[0].title,
            "hasNextChapter": false,
            "nextChapterTitle": "",
            "isArticle": false,
            "viewportWidth": 390,
            "viewportHeight": 844,
            "topPad": 42,
            "bottomPad": 56,
            "anchor": "sec2"
        ]
        _ = try await harness.evalJSON("window.EasyLib.configure(\(jsonLiteral(cfg)))")
        try await Task.sleep(for: .milliseconds(60))

        let anchorCheck = try await harness.evalDict("""
        (() => {
          const el = document.getElementById('sec2');
          const rect = el ? el.getBoundingClientRect() : null;
          const rep = window.EasyLib.reportProgress(true);
          const caption = document.querySelector('#easylib-scroll-footer .el-end-caption')?.textContent || '';
          return {
            scrollY: window.scrollY || 0,
            topInViewport: rect ? rect.top : -1,
            excerpt: rep.excerpt || '',
            caption
          };
        })()
        """)
        XCTAssertGreaterThan((anchorCheck["scrollY"] as? Double) ?? 0, 200)
        // Target heading sits below topPad (~42..60px) rather than hidden under top HUD
        XCTAssertGreaterThanOrEqual((anchorCheck["topInViewport"] as? Double) ?? -1, 30)
        XCTAssertFalse(((anchorCheck["excerpt"] as? String) ?? "").isEmpty)
        XCTAssertEqual(anchorCheck["caption"] as? String, "— 已读完本书末尾 —")

        // Verify Coordinator failure recovery clears pendingFallbackTransition without locking
        let readerView = ReflowableWebReaderView(
            source: .epubFile(fileURL: epub.spine[0].fileURL, readAccessURL: epub.rootDirectory),
            previousSource: nil,
            nextSource: .epubFile(fileURL: epub.spine[1].fileURL, readAccessURL: epub.rootDirectory),
            chapterIndex: 0,
            chapterTitle: "第一章",
            initialProgress: 0,
            initialAnchor: nil,
            highlights: [],
            previousHighlights: [],
            nextHighlights: [],
            theme: .ivory,
            fontSize: 18,
            lineHeight: 1.65,
            fontFamily: .system,
            pageTurnMode: .scroll,
            horizontalMargin: 22,
            command: nil,
            onProgressChange: { _, _, _, _ in },
            onToggleChrome: {},
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onSelectionChanged: { _ in },
            onHighlightTapped: { _ in },
            onPullBookmarkOffsetChanged: { _ in },
            onPullBookmarkReleased: { _ in }
        )
        let hostView = ReaderWebHostView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = readerView.makeCoordinator()
        coordinator.attachHostView(hostView)
        coordinator.loadActiveContent(source: readerView.source, progress: 0, anchor: nil)

        let snapshot = UIView(frame: hostView.bounds)
        hostView.addSubview(snapshot)
        coordinator.pendingFallbackTransition = ReflowableWebReaderView.PendingFallbackTransition(
            direction: .next,
            snapshot: snapshot,
            initialOverscroll: 32
        )
        coordinator.isTransitioningChapter = true
        hostView.isAnimatingTransition = true

        if let active = coordinator.activeChannel {
            coordinator.channelDidFailNavigation(active, error: NSError(domain: "test", code: -1))
        }
        XCTAssertNil(coordinator.pendingFallbackTransition)
        XCTAssertFalse(coordinator.isTransitioningChapter)
        XCTAssertFalse(hostView.isAnimatingTransition)
        XCTAssertNil(snapshot.superview)
    }

    @MainActor
    func testLongArticleVerticalScrollImageLayoutProgressAndScrubber() async throws {
        XCTAssertTrue(ReaderPaginationHelper.isSingleUnitProgressScrubber(totalUnits: 1, isPDF: false))
        XCTAssertFalse(ReaderPaginationHelper.isSingleUnitProgressScrubber(totalUnits: 3, isPDF: false))
        XCTAssertFalse(ReaderPaginationHelper.isSingleUnitProgressScrubber(totalUnits: 1, isPDF: true))

        let bodyParagraphs = Array(1...50).map {
            "<p>长文第 \($0) 段：深度技术拆解与长图排版在移动阅读器中应保持完整比例、清晰行距与顺滑进度定位。</p>"
        }.joined(separator: "\n")
        let tallSVG = """
        <svg viewBox="0 0 340 1600" width="340" height="1600" xmlns="http://www.w3.org/2000/svg">
          <rect width="340" height="1600" fill="#EFE9DE"/>
          <text x="24" y="80" font-size="22">Tall Architecture Diagram</text>
        </svg>
        """
        let articleHTML = """
        <!DOCTYPE html><html lang="zh-CN"><head><meta charset="UTF-8"><title>长文测试</title></head>
        <body><h1>长文深度阅读</h1>\(bodyParagraphs)\(tallSVG)\(bodyParagraphs)</body></html>
        """

        let harness = try TestBridgeWebViewHarness(bridgeJS: ReflowableWebReaderView.bridgeJavaScript)
        try await harness.loadHTML(articleHTML)

        let cfg: [String: Any] = [
            "bg": "#FAF9F5",
            "fg": "#141413",
            "muted": "#6C6A64",
            "isDark": false,
            "fontSize": 17,
            "lineHeight": 1.7,
            "fontFamily": "-apple-system, sans-serif",
            "margin": 20,
            "mode": "scroll",
            "columnCount": 1,
            "hasPrevChapter": false,
            "prevChapterTitle": "",
            "hasNextChapter": false,
            "nextChapterTitle": "",
            "isArticle": true,
            "viewportWidth": 390,
            "viewportHeight": 844,
            "topPad": 42,
            "bottomPad": 56,
            "initialProgress": 0.0
        ]
        _ = try await harness.evalJSON("window.EasyLib.configure(\(jsonLiteral(cfg)))")
        try await Task.sleep(for: .milliseconds(60))

        let check = try await harness.evalDict("""
        (() => {
          const svg = document.querySelector('#easylib-content svg');
          const rect = svg ? svg.getBoundingClientRect() : null;
          const caption = document.querySelector('#easylib-scroll-footer .el-end-caption')?.textContent || '';
          const seekRes = window.EasyLib.seekToProgress(0.5, false);
          return {
            svgHeight: rect ? rect.height : 0,
            caption,
            seekProgress: seekRes.progress
          };
        })()
        """)
        // Tall illustration must NOT be squashed to viewport height in scroll mode
        XCTAssertGreaterThan((check["svgHeight"] as? Double) ?? 0, 1000)
        XCTAssertEqual(check["caption"] as? String, "— 全文完 —")
        let seekProgress = (check["seekProgress"] as? Double) ?? 0
        XCTAssertEqual(seekProgress, 0.5, accuracy: 0.05)
    }

    func testReaderSettingsDefaultPageTurnModeForPDFAndArticle() {
        let suiteName = "com.easylib.tests.pageturn.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let settings = ReaderSettings(defaults: suite)

        // Default modes: EPUB/TXT -> paginated; PDF & long article -> scroll
        XCTAssertEqual(settings.pageTurnMode(for: .epub, isArticle: false), .paginated)
        XCTAssertEqual(settings.pageTurnMode(for: .txt, isArticle: false), .paginated)
        XCTAssertEqual(settings.pageTurnMode(for: .pdf, isArticle: false), .scroll)
        XCTAssertEqual(settings.pageTurnMode(for: .epub, isArticle: true), .scroll)
        XCTAssertEqual(settings.pageTurnMode(for: .txt, isArticle: true), .scroll)

        // Updating PDF or article mode does not overwrite EPUB/TXT preference, and persists cleanly
        settings.setPageTurnMode(.paginated, for: .pdf, isArticle: false)
        settings.setPageTurnMode(.paginated, for: .epub, isArticle: true)
        settings.setPageTurnMode(.scroll, for: .epub, isArticle: false)

        let reloaded = ReaderSettings(defaults: suite)
        XCTAssertEqual(reloaded.pageTurnMode(for: .pdf, isArticle: false), .paginated)
        XCTAssertEqual(reloaded.pageTurnMode(for: .epub, isArticle: true), .paginated)
        XCTAssertEqual(reloaded.pageTurnMode(for: .epub, isArticle: false), .scroll)
        XCTAssertEqual(reloaded.pageTurnMode(for: .txt, isArticle: false), .scroll)
    }

    func testChatReasoningPresentationThreshold() {
        // Empty & whitespace-only
        XCTAssertEqual(ChatReasoningPresentation.lineCount(for: ""), 0)
        XCTAssertEqual(ChatReasoningPresentation.lineCount(for: "  \n\t\r\n "), 0)
        XCTAssertFalse(ChatReasoningPresentation.shouldPresentInSheet(for: ""))
        XCTAssertFalse(ChatReasoningPresentation.shouldPresentInSheet(for: "  \n\t "))

        // Short single-line & multi-line within thresholds
        XCTAssertFalse(ChatReasoningPresentation.shouldPresentInSheet(for: "先分析需求，再整理结论。"))
        let eightShortLines = (1...8).map { "step \($0)" }.joined(separator: "\n")
        XCTAssertEqual(ChatReasoningPresentation.lineCount(for: eightShortLines), 8)
        XCTAssertFalse(ChatReasoningPresentation.shouldPresentInSheet(for: eightShortLines))

        // Exact character threshold (320 -> inline, 321 -> sheet)
        let exactCharLimit = String(repeating: "a", count: ChatReasoningPresentation.inlineMaxCharacters)
        XCTAssertFalse(ChatReasoningPresentation.shouldPresentInSheet(for: exactCharLimit))
        XCTAssertFalse(ChatReasoningPresentation.shouldPresentInSheet(for: "  \n\(exactCharLimit)\n  "))
        let overCharLimit = String(repeating: "a", count: ChatReasoningPresentation.inlineMaxCharacters + 1)
        XCTAssertTrue(ChatReasoningPresentation.shouldPresentInSheet(for: overCharLimit))

        // Exact line-count threshold (8 -> inline, 9 -> sheet), including CRLF normalization
        let nineShortLinesCRLF = (1...9).map { "line \($0)" }.joined(separator: "\r\n")
        XCTAssertEqual(ChatReasoningPresentation.lineCount(for: nineShortLinesCRLF), 9)
        XCTAssertTrue(ChatReasoningPresentation.shouldPresentInSheet(for: nineShortLinesCRLF))

        // Long multi-paragraph reasoning
        let longReasoning = """
        First paragraph analyzing the problem carefully and listing edge cases.
        Second paragraph comparing candidate algorithms and time complexity.

        - Check boundary 1
        - Check boundary 2
        - Check boundary 3
        - Check boundary 4
        - Check boundary 5
        - Check boundary 6
        """
        XCTAssertTrue(ChatReasoningPresentation.shouldPresentInSheet(for: longReasoning))
    }

    func testChatCodeScrollPolicyThresholds() {
        XCTAssertEqual(ChatCodeScrollPolicy.lineCount(for: ""), 0)
        XCTAssertFalse(ChatCodeScrollPolicy.needsVerticalScroll(for: ""))

        XCTAssertEqual(ChatCodeScrollPolicy.lineCount(for: "print(\"hello\")"), 1)
        XCTAssertFalse(ChatCodeScrollPolicy.needsVerticalScroll(for: "print(\"hello\")"))

        let eighteenLines = (1...ChatCodeScrollPolicy.maxInlineLines).map { "let x\($0) = \($0)" }.joined(separator: "\n")
        XCTAssertEqual(ChatCodeScrollPolicy.lineCount(for: eighteenLines), ChatCodeScrollPolicy.maxInlineLines)
        XCTAssertFalse(ChatCodeScrollPolicy.needsVerticalScroll(for: eighteenLines))

        let nineteenLines = (1...(ChatCodeScrollPolicy.maxInlineLines + 1)).map { "let x\($0) = \($0)" }.joined(separator: "\n")
        XCTAssertEqual(ChatCodeScrollPolicy.lineCount(for: nineteenLines), ChatCodeScrollPolicy.maxInlineLines + 1)
        XCTAssertTrue(ChatCodeScrollPolicy.needsVerticalScroll(for: nineteenLines))

        let nineteenLinesCRLF = (1...19).map { "line \($0)" }.joined(separator: "\r\n")
        XCTAssertEqual(ChatCodeScrollPolicy.lineCount(for: nineteenLinesCRLF), 19)
        XCTAssertTrue(ChatCodeScrollPolicy.needsVerticalScroll(for: nineteenLinesCRLF))

        let sixLinesCR = (1...6).map { "line \($0)" }.joined(separator: "\r")
        XCTAssertEqual(ChatCodeScrollPolicy.lineCount(for: sixLinesCR), 6)
        XCTAssertFalse(ChatCodeScrollPolicy.needsVerticalScroll(for: sixLinesCR))

        let longHTML = (["<!DOCTYPE html>", "<html>", "<body>"] + (1...20).map { "  <p>Row \($0)</p>" } + ["</body>", "</html>"]).joined(separator: "\n")
        XCTAssertEqual(ChatCodeScrollPolicy.lineCount(for: longHTML), 25)
        XCTAssertTrue(ChatCodeScrollPolicy.needsVerticalScroll(for: longHTML))
    }

    @MainActor
    func testMarkdownExportWithKaTeXMathAndPDF() async throws {
        let md = """
        # 1. 黎曼 ζ 函数

        黎曼 ζ 函数最初定义为：

        $$\\zeta(s)=1+\\frac1{2^s}+\\frac1{3^s}+\\frac1{4^s}+\\cdots$$

        当实部 \\(\\operatorname{Re}(s)>1\\) 时级数收敛，在 \\(s=1\\) 处有极点，且 $E=mc^2$。

        \\[
        \\sum_{n=1}^{\\infty} \\frac{1}{n^s} = \\prod_{p} \\frac{1}{1 - p^{-s}}
        \\]

        价格 $100 与行内代码 `$x$` 不应被误判为公式。
        """

        let html = ChatArtifactExportService.buildMarkdownHTML(
            markdown: md,
            title: "公式导出测试",
            isDark: false,
            includeBundledAssets: true
        )

        XCTAssertTrue(html.contains("<div class=\"easylib-math-src\" data-display=\"true\">"))
        XCTAssertTrue(html.contains("<span class=\"easylib-math-src\" data-display=\"false\">\\operatorname{Re}(s)&gt;1</span>"))
        XCTAssertTrue(html.contains("<span class=\"easylib-math-src\" data-display=\"false\">s=1</span>"))
        XCTAssertTrue(html.contains("<span class=\"easylib-math-src\" data-display=\"false\">E=mc^2</span>"))
        XCTAssertTrue(html.contains("价格 $100"))
        XCTAssertTrue(html.contains("<code class=\"inline-code\">$x$</code>"))
        XCTAssertTrue(html.contains("katex.render("))
        XCTAssertTrue(html.contains("data:font/woff2;base64,"))
        XCTAssertFalse(html.contains("format(\"woff2\") format(\"woff2\")"))

        let pdfData = try await ChatArtifactExportService.renderPDF(fromHTML: html)
        XCTAssertTrue(pdfData.starts(with: Data("%PDF".utf8)))
        let doc = PDFDocument(data: pdfData)
        XCTAssertNotNil(doc)
        XCTAssertGreaterThanOrEqual(doc?.pageCount ?? 0, 1)
    }

    func testChatMessageStatsSummaryFormatting() {
        let date = Date(timeIntervalSince1970: 1_765_327_680)
        let usage = ChatTokenUsage(
            promptTokens: 20_187,
            completionTokens: 5_212,
            totalTokens: 25_399,
            isEstimated: false
        )
        let detailed = ChatMessageStatsSummary.make(
            createdAt: date,
            durationSeconds: 120,
            tokenUsage: usage
        )
        XCTAssertTrue(detailed.isExpandable)
        XCTAssertTrue(detailed.compact.contains("2m0s"))
        XCTAssertTrue(detailed.compact.contains("Token 25,399"))
        XCTAssertFalse(detailed.compact.contains("耗时"))
        XCTAssertFalse(detailed.compact.contains("输入"))
        XCTAssertTrue(detailed.full.contains("耗时 2m0s"))
        XCTAssertTrue(detailed.full.contains("输入 20,187 / 输出 5,212"))

        let minimal = ChatMessageStatsSummary.make(
            createdAt: date,
            durationSeconds: nil,
            tokenUsage: nil
        )
        XCTAssertEqual(minimal.compact.count, 11) // MM-dd HH:mm
        XCTAssertEqual(minimal.full.count, 16)    // yyyy-MM-dd HH:mm
        XCTAssertTrue(minimal.isExpandable)
    }

    func testQuickNoteRichContentDetectionAndReplyQuickNotePolicy() {
        // QuickNoteRichContentHelper
        XCTAssertFalse(QuickNoteRichContentHelper.containsRichMarkdown(""))
        XCTAssertFalse(QuickNoteRichContentHelper.containsRichMarkdown("记得明天买牛奶和面包"))
        XCTAssertTrue(QuickNoteRichContentHelper.containsRichMarkdown("## 1. 猜想的表述"))
        XCTAssertTrue(QuickNoteRichContentHelper.containsRichMarkdown("这里满足 \\(S^3\\) 条件"))
        XCTAssertTrue(QuickNoteRichContentHelper.containsRichMarkdown("\\[\nM^3 \\cong S^3\n\\]"))
        XCTAssertTrue(QuickNoteRichContentHelper.containsRichMarkdown("| A | B |\n| --- | --- |\n| 1 | 2 |"))
        XCTAssertTrue(QuickNoteRichContentHelper.containsRichMarkdown("```swift\nlet a = 1\n```"))
        XCTAssertTrue(QuickNoteRichContentHelper.containsRichMarkdown("- 球面\n- 环面"))

        // ChatReplyQuickNotePolicy
        XCTAssertTrue(ChatReplyQuickNotePolicy.canConvertToQuickNote("这是一段普通的总结建议。"))
        XCTAssertTrue(ChatReplyQuickNotePolicy.canConvertToQuickNote("## 结论\n\n- 要点一\n- 要点二\n\n\\(E=mc^2\\)"))
        XCTAssertTrue(ChatReplyQuickNotePolicy.canConvertToQuickNote("```markdown\n# 标题\n```"))

        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote(""))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("<!DOCTYPE html><html><body><h1>Hi</h1></body></html>"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("```html\n<div>hello</div>\n```"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("这是生成的网页：\n\n```html\n<html><body>Hi</body></html>\n```"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("```svg\n<svg viewBox=\"0 0 10 10\"></svg>\n```"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("<?xml version=\"1.0\"?><root/>"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("{\"status\": \"ok\", \"count\": 3}"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("```python\nprint('hello')\n```"))
        XCTAssertFalse(ChatReplyQuickNotePolicy.canConvertToQuickNote("```mermaid\ngraph TD\nA-->B\n```"))
    }

    func testChatStoreSortsConversationsByCreatedAtInsteadOfUpdatedAt() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-chat-sort-\(UUID().uuidString)", isDirectory: true)
        let scopedKeychain = KeychainStore.scoped(for: root)
        let suiteName = "easylib.test.sort.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            scopedKeychain.deleteAll()
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: root)
        }

        let store = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let cOld = store.createConversation(title: "较早会话", createdAt: t0)
        let cNew = store.createConversation(title: "较新会话", createdAt: t0.addingTimeInterval(300))

        // Updating cOld much later must NOT move it ahead of cNew in sortedConversations
        store.appendMessage(ChatMessage(role: .user, content: "继续聊旧会话"), to: cOld.id)
        store.renameConversation(id: cOld.id, title: "较早会话·重命名")

        XCTAssertEqual(store.sortedConversations.map(\.id), [cNew.id, cOld.id])

        // Pinning keeps pinned conversations on top, also sorted by createdAt descending within the pinned group
        store.togglePinConversation(id: cOld.id)
        XCTAssertEqual(store.sortedConversations.map(\.id), [cOld.id, cNew.id])

        let cNewestPinned = store.createConversation(title: "最新置顶", createdAt: t0.addingTimeInterval(600))
        store.togglePinConversation(id: cNewestPinned.id)
        XCTAssertEqual(store.sortedConversations.map(\.id), [cNewestPinned.id, cOld.id, cNew.id])

        let reloaded = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        XCTAssertEqual(reloaded.sortedConversations.map(\.id), [cNewestPinned.id, cOld.id, cNew.id])
    }

    func testChatTabIdleTimeoutCreatesNewConversationAfterOneHour() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-chat-idle-\(UUID().uuidString)", isDirectory: true)
        let scopedKeychain = KeychainStore.scoped(for: root)
        let suiteName = "easylib.test.idle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            scopedKeychain.deleteAll()
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: root)
        }

        let store = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let firstConv = store.createConversation(title: "上一轮对话", createdAt: t0)
        store.appendMessage(ChatMessage(role: .user, content: "帮我总结这本书"), to: firstConv.id)
        store.recordChatTabActivity(at: t0)

        // 1. Within 1 hour -> stay on existing conversation
        let didCreateBeforeOneHour = store.handleChatTabEntered(at: t0.addingTimeInterval(3599))
        XCTAssertFalse(didCreateBeforeOneHour)
        XCTAssertEqual(store.activeConversationID, firstConv.id)
        XCTAssertEqual(store.conversations.count, 1)

        // 2. Over 1 hour while busy -> do not interrupt active generation
        let didCreateWhileBusy = store.handleChatTabEntered(at: t0.addingTimeInterval(3599 + 3600), isBusy: true)
        XCTAssertFalse(didCreateWhileBusy)
        XCTAssertEqual(store.activeConversationID, firstConv.id)
        XCTAssertEqual(store.conversations.count, 1)

        // 3. Over 1 hour when idle -> enters a fresh in-memory draft conversation (not persisted yet)
        let tEnterOverHour = t0.addingTimeInterval(3599 + 3600 + 3601)
        let didCreateAfterOneHour = store.handleChatTabEntered(at: tEnterOverHour, isBusy: false)
        XCTAssertTrue(didCreateAfterOneHour)
        XCTAssertTrue(store.isInDraftConversation)
        XCTAssertEqual(store.conversations.count, 1)
        XCTAssertEqual(store.conversationIndex.count, 1)
        let freshConv = try XCTUnwrap(store.activeConversation)
        XCTAssertNotEqual(freshConv.id, firstConv.id)
        XCTAssertTrue(freshConv.messages.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: store.storageEngine.conversationFileURL(for: freshConv.id).path))

        // 4. Staying on the fresh blank draft after another 2 hours -> do not duplicate blank conversations
        let didDuplicateBlank = store.handleChatTabEntered(at: tEnterOverHour.addingTimeInterval(7200))
        XCTAssertFalse(didDuplicateBlank)
        XCTAssertTrue(store.isInDraftConversation)
        XCTAssertEqual(store.conversations.count, 1)
        XCTAssertEqual(store.activeConversationID, freshConv.id)

        // 5. Cold relaunch within 1 hour restores the last active conversation; over 1 hour enters a draft conversation
        let targetConv = store.createConversation(title: "最近会话", createdAt: tEnterOverHour.addingTimeInterval(7300))
        store.appendMessage(ChatMessage(role: .user, content: "继续聊"), to: targetConv.id)
        let tColdBase = tEnterOverHour.addingTimeInterval(7310)
        store.recordChatTabActivity(at: tColdBase)

        let relaunchedWithinHour = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        XCTAssertEqual(relaunchedWithinHour.activeConversationID, targetConv.id)
        XCTAssertFalse(relaunchedWithinHour.isInDraftConversation)
        XCTAssertFalse(relaunchedWithinHour.handleChatTabEntered(at: tColdBase.addingTimeInterval(1800)))
        XCTAssertEqual(relaunchedWithinHour.activeConversationID, targetConv.id)

        let relaunchedAfterHour = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        XCTAssertEqual(relaunchedAfterHour.activeConversationID, targetConv.id)
        let countBeforeTimeout = relaunchedAfterHour.conversations.count
        XCTAssertTrue(relaunchedAfterHour.handleChatTabEntered(at: tColdBase.addingTimeInterval(1800 + 3601)))
        XCTAssertTrue(relaunchedAfterHour.isInDraftConversation)
        XCTAssertEqual(relaunchedAfterHour.conversations.count, countBeforeTimeout)
        XCTAssertNotEqual(relaunchedAfterHour.activeConversationID, targetConv.id)
        XCTAssertTrue(relaunchedAfterHour.activeConversation?.messages.isEmpty == true)

        // 6. Upgrade fallback: no lastChatTabUsedAt stored, uses latest conversation updatedAt
        let fallbackRoot = fm.temporaryDirectory.appendingPathComponent("easylib-chat-fallback-\(UUID().uuidString)", isDirectory: true)
        let fallbackKeychain = KeychainStore.scoped(for: fallbackRoot)
        let fallbackSuite = "easylib.test.idle.fallback.\(UUID().uuidString)"
        let fallbackDefaults = UserDefaults(suiteName: fallbackSuite)!
        defer {
            fallbackKeychain.deleteAll()
            fallbackDefaults.removePersistentDomain(forName: fallbackSuite)
            try? fm.removeItem(at: fallbackRoot)
        }
        let legacyStore = ChatStore(baseDirectory: fallbackRoot, keychain: fallbackKeychain, userDefaults: fallbackDefaults)
        let oldConv = legacyStore.createConversation(title: "升级前旧会话", createdAt: t0)
        legacyStore.appendMessage(ChatMessage(role: .user, content: "旧消息"), to: oldConv.id)
        // Verify fallback by clearing key via explicit key name and reloading
        fallbackDefaults.removeObject(forKey: "AgentChat.lastChatTabUsedAt")
        let upgradedStore = ChatStore(baseDirectory: fallbackRoot, keychain: fallbackKeychain, userDefaults: fallbackDefaults)
        XCTAssertNil(upgradedStore.lastChatTabUsedAt)
        XCTAssertTrue(upgradedStore.handleChatTabEntered(at: Date().addingTimeInterval(3605)))
        XCTAssertNotEqual(upgradedStore.activeConversationID, oldConv.id)
    }

    func testChatStorageEnginePerConversationLZFSELazyLoadAndLegacyMigration() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-storage-migrate-\(UUID().uuidString)", isDirectory: true)
        let scopedKeychain = KeychainStore.scoped(for: root)
        let suiteName = "easylib.test.storage.migrate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            scopedKeychain.deleteAll()
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        // 1. Seed a legacy single-file chat_conversations.json with 2 rich conversations
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let longBody = String(repeating: "<html><body><h1>量化分析</h1><p>这是一段可以高比例压缩的中文与 HTML 文本。</p></body></html>\n", count: 80)
        let convOlder = ChatConversation(
            id: UUID(),
            title: "早期遗留会话",
            messages: [
                ChatMessage(role: .user, content: "请帮我写一段排版网页", createdAt: t0),
                ChatMessage(role: .assistant, content: longBody, reasoningContent: String(repeating: "思考步骤分析：", count: 60), createdAt: t0.addingTimeInterval(5))
            ],
            createdAt: t0,
            updatedAt: t0.addingTimeInterval(5)
        )
        let convNewer = ChatConversation(
            id: UUID(),
            title: "最新会话",
            messages: [
                ChatMessage(role: .user, content: "你好", createdAt: t0.addingTimeInterval(600)),
                ChatMessage(role: .assistant, content: "你好！很高兴为你服务。", createdAt: t0.addingTimeInterval(605))
            ],
            createdAt: t0.addingTimeInterval(600),
            updatedAt: t0.addingTimeInterval(605)
        )

        let legacyURL = root.appendingPathComponent("chat_conversations.json")
        let legacyData = try JSONEncoder().encode([convOlder, convNewer])
        try legacyData.write(to: legacyURL)

        // 2. Initializing ChatStore migrates to index + per-conversation LZFSE files and deletes legacy JSON
        let store = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        XCTAssertFalse(fm.fileExists(atPath: legacyURL.path), "旧版 chat_conversations.json 迁移完成后应自动清理")
        XCTAssertTrue(fm.fileExists(atPath: store.storageEngine.indexFileURL.path))
        XCTAssertTrue(fm.fileExists(atPath: store.storageEngine.conversationFileURL(for: convOlder.id).path))
        XCTAssertTrue(fm.fileExists(atPath: store.storageEngine.conversationFileURL(for: convNewer.id).path))

        // Verify LZFSE compression ratio significantly shrinks repetitive text
        let olderCompressedBytes = ChatStorageEngine.fileSizeBytes(at: store.storageEngine.conversationFileURL(for: convOlder.id))
        let olderRawBytes = try JSONEncoder().encode(convOlder).count
        XCTAssertGreaterThan(olderCompressedBytes, 0)
        XCTAssertLessThan(olderCompressedBytes, Int64(olderRawBytes / 2), "LZFSE 压缩文件应明显小于原始 JSON")

        // Verify small payload falls back safely and round-trips through ChatLZFSECodec
        let smallData = Data("{\"a\":1}".utf8)
        XCTAssertEqual(ChatLZFSECodec.decompress(ChatLZFSECodec.compress(smallData)), smallData)

        // 3. Re-initializing loads ONLY the index and active conversation lazily
        let reloaded = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        XCTAssertEqual(reloaded.conversationIndex.map(\.id), [convNewer.id, convOlder.id])
        XCTAssertEqual(reloaded.activeConversationID, convNewer.id)
        XCTAssertTrue(reloaded.isConversationLoaded(id: convNewer.id))
        XCTAssertFalse(reloaded.isConversationLoaded(id: convOlder.id), "非当前会话启动时不应提前加载到内存")

        // Filtering index searches without crashing and returns matching entries
        XCTAssertEqual(reloaded.filteredConversationIndex(matching: "量化分析").map(\.id), [convOlder.id])

        // Selecting convOlder loads it on demand and preserves full body
        reloaded.selectConversation(id: convOlder.id)
        XCTAssertTrue(reloaded.isConversationLoaded(id: convOlder.id))
        XCTAssertEqual(reloaded.activeConversation?.messages.last?.content, longBody)
    }

    func testChatStorageExternalizedLargeArtifactsDeduplicationAndCleanup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-storage-blobs-\(UUID().uuidString)", isDirectory: true)
        let scopedKeychain = KeychainStore.scoped(for: root)
        let suiteName = "easylib.test.storage.blobs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            scopedKeychain.deleteAll()
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: root)
        }

        let store = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        let conv = store.createConversation(title: "超大产物测试")

        let hugeHTML = "<!DOCTYPE html><html><body>" + String(repeating: "<section>超长 HTML 内容块 0123456789</section>\n", count: 900) + "</body></html>"
        let hugeReasoning = String(repeating: "深度推理过程文本块 ABCDEFG。\n", count: 1_500)
        XCTAssertGreaterThan(hugeHTML.utf8.count, ChatStorageEngine.externalBlobThresholdBytes)
        XCTAssertGreaterThan(hugeReasoning.utf8.count, ChatStorageEngine.externalBlobThresholdBytes)

        let msg = ChatMessage(role: .assistant, content: hugeHTML, reasoningContent: hugeReasoning)
        store.appendMessage(msg, to: conv.id)

        let blobsDir = store.storageEngine.blobsDirectoryURL
        let blobFilesBeforeFork = try fm.contentsOfDirectory(at: blobsDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(blobFilesBeforeFork.count, 2, "正文与思考超过 32KB 均应独立外置为 Blobs")

        let convFileRaw = try Data(contentsOf: store.storageEngine.conversationFileURL(for: conv.id))
        let convJSON = String(data: try XCTUnwrap(ChatLZFSECodec.decompress(convFileRaw)), encoding: .utf8) ?? ""
        XCTAssertFalse(convJSON.contains("超长 HTML 内容块"), "主会话文件不应内联超大 HTML")

        // Reload and verify transparent restoration from Blobs
        let reloaded = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        let restoredMsg = try XCTUnwrap(reloaded.conversation(id: conv.id)?.messages.first)
        XCTAssertEqual(restoredMsg.content, hugeHTML)
        XCTAssertEqual(restoredMsg.reasoningContent, hugeReasoning)

        // Forking deduplicates identical content-addressed blobs (count stays 2)
        let forked = try XCTUnwrap(reloaded.forkConversation(id: conv.id))
        let blobFilesAfterFork = try fm.contentsOfDirectory(at: blobsDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(blobFilesAfterFork.count, 2, "分叉会话应复用同一份内容寻址 Blobs")

        // Deleting original keeps shared blobs intact for forked conversation
        reloaded.deleteConversation(id: conv.id)
        let blobsAfterDeletingSource = try fm.contentsOfDirectory(at: blobsDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(blobsAfterDeletingSource.count, 2)
        XCTAssertEqual(reloaded.conversation(id: forked.id)?.messages.first?.content, hugeHTML)

        // Deleting the last referencing conversation sweeps all orphaned blobs
        reloaded.deleteConversation(id: forked.id)
        let blobsAfterDeletingAll = try fm.contentsOfDirectory(at: blobsDir, includingPropertiesForKeys: nil)
        XCTAssertTrue(blobsAfterDeletingAll.isEmpty, "最后一个引用会话删除后应彻底回收外置 Blobs")
    }

    func testChatStorageReasoningPruningOldSessionCleanupAndBreakdown() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-storage-prune-\(UUID().uuidString)", isDirectory: true)
        let scopedKeychain = KeychainStore.scoped(for: root)
        let suiteName = "easylib.test.storage.prune.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            scopedKeychain.deleteAll()
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let now = Date()
        let day45Ago = now.addingTimeInterval(-45 * 24 * 60 * 60)
        let day2Ago = now.addingTimeInterval(-2 * 24 * 60 * 60)

        let hugeOldReasoning = String(repeating: "旧会话长思考内容 12345。", count: 2_000)
        let oldUnpinned = ChatConversation(
            id: UUID(),
            title: "45天前普通会话",
            isPinned: false,
            messages: [
                ChatMessage(role: .assistant, content: "保留下来的最终回答", reasoningContent: hugeOldReasoning, createdAt: day45Ago)
            ],
            createdAt: day45Ago,
            updatedAt: day45Ago
        )
        let oldPinned = ChatConversation(
            id: UUID(),
            title: "45天前置顶会话",
            isPinned: true,
            messages: [
                ChatMessage(role: .assistant, content: "置顶回答", reasoningContent: "置顶思考应当受保护", createdAt: day45Ago)
            ],
            createdAt: day45Ago,
            updatedAt: day45Ago
        )
        let recentUnpinned = ChatConversation(
            id: UUID(),
            title: "2天前新会话",
            isPinned: false,
            messages: [
                ChatMessage(role: .assistant, content: "最近回答", reasoningContent: "最近思考不应被30天策略删掉", createdAt: day2Ago)
            ],
            createdAt: day2Ago,
            updatedAt: day2Ago
        )

        let legacyURL = root.appendingPathComponent("chat_conversations.json")
        try JSONEncoder().encode([oldUnpinned, oldPinned, recentUnpinned]).write(to: legacyURL)

        let store = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)

        // Seed a dummy cached TTS file & verify breakdown reports non-zero sizes
        let ttsFile = store.ttsCacheDirectoryURL.appendingPathComponent("\(recentUnpinned.messages[0].id.uuidString)_test.wav")
        try Data(repeating: 0x01, count: 2048).write(to: ttsFile)

        let initialBreakdown = store.storageBreakdown()
        XCTAssertEqual(initialBreakdown.conversationCount, 3)
        XCTAssertEqual(initialBreakdown.pinnedConversationCount, 1)
        XCTAssertEqual(initialBreakdown.reasoningMessageCount, 3)
        XCTAssertEqual(initialBreakdown.externalBlobCount, 1)
        XCTAssertGreaterThan(initialBreakdown.externalBlobsDiskBytes, 0)
        XCTAssertGreaterThan(initialBreakdown.ttsCacheDiskBytes, 0)

        // 1. Prune reasoning older than 30 days (unpinned only) -> clears oldUnpinned reasoning + sweeps its large reasoning blob, keeps reply text
        let prune30Result = store.pruneReasoningContent(olderThanDays: 30, includePinned: false, now: now)
        XCTAssertEqual(prune30Result.affectedConversations, 1)
        XCTAssertEqual(prune30Result.affectedMessages, 1)
        XCTAssertEqual(prune30Result.removedFiles, 1)
        XCTAssertEqual(store.conversation(id: oldUnpinned.id)?.messages.first?.content, "保留下来的最终回答")
        XCTAssertEqual(store.conversation(id: oldUnpinned.id)?.messages.first?.reasoningContent, "")
        XCTAssertEqual(store.conversation(id: oldPinned.id)?.messages.first?.reasoningContent, "置顶思考应当受保护")
        XCTAssertEqual(store.conversation(id: recentUnpinned.id)?.messages.first?.reasoningContent, "最近思考不应被30天策略删掉")

        // 2. Delete unpinned conversations older than 30 days -> removes oldUnpinned, keeps oldPinned and recentUnpinned
        let deleteOldResult = store.deleteUnpinnedConversations(olderThanDays: 30, now: now)
        XCTAssertEqual(deleteOldResult.affectedConversations, 1)
        XCTAssertEqual(Set(store.conversationIndex.map(\.id)), [oldPinned.id, recentUnpinned.id])

        // 3. Clear transient caches -> removes TTS cache file
        let cacheClearResult = store.clearTransientCaches()
        XCTAssertGreaterThanOrEqual(cacheClearResult.removedFiles, 1)
        XCTAssertEqual(store.storageBreakdown().ttsCacheDiskBytes, 0)
    }

    func testDraftNewConversationLazyPersistenceAndLegacyBlankCleanup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-chat-draft-\(UUID().uuidString)", isDirectory: true)
        let scopedKeychain = KeychainStore.scoped(for: root)
        let suiteName = "easylib.test.draft.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            scopedKeychain.deleteAll()
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: root)
        }

        let store = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        let p1 = store.addProvider(LLMProviderConfig(name: "模型 A"))
        let p2 = store.addProvider(LLMProviderConfig(name: "模型 B"))

        // 1. Repeatedly starting new conversations reuses the same in-memory draft without persisting
        let d1 = store.startNewConversation()
        let d2 = store.createConversation()
        let d3 = store.startNewConversation()
        XCTAssertEqual(d1.id, d2.id)
        XCTAssertEqual(d2.id, d3.id)
        XCTAssertTrue(store.isInDraftConversation)
        XCTAssertTrue(store.conversationIndex.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: store.storageEngine.conversationFileURL(for: d1.id).path))
        XCTAssertNil(defaults.string(forKey: "AgentChat.lastActiveConversationID"))

        // 2. Switching provider in draft updates memory only without writing to disk
        store.selectProvider(id: p2.id)
        XCTAssertEqual(store.draftConversation?.providerID, p2.id)
        XCTAssertTrue(store.conversationIndex.isEmpty)

        // 3. Switching to a persisted conversation discards the draft cleanly
        let existing = store.createConversation(title: "已有会话")
        store.appendMessage(ChatMessage(role: .user, content: "历史消息"), to: existing.id)
        let draftBeforeSwitch = store.startNewConversation()
        XCTAssertTrue(store.isInDraftConversation)
        store.selectConversation(id: existing.id)
        XCTAssertFalse(store.isInDraftConversation)
        XCTAssertNil(store.draftConversation)
        XCTAssertEqual(store.conversationIndex.map(\.id), [existing.id])
        XCTAssertNil(store.conversation(id: draftBeforeSwitch.id))

        // 4. Sending the first message materializes the draft with the same ID and persists to disk + index + UserDefaults
        let activeDraft = store.startNewConversation(providerID: p1.id)
        XCTAssertTrue(store.isInDraftConversation)
        store.appendMessage(ChatMessage(role: .user, content: "你好，这是第一条真实消息"), to: activeDraft.id)
        XCTAssertFalse(store.isInDraftConversation)
        XCTAssertNil(store.draftConversation)
        XCTAssertEqual(store.activeConversationID, activeDraft.id)
        XCTAssertEqual(defaults.string(forKey: "AgentChat.lastActiveConversationID"), activeDraft.id.uuidString)
        XCTAssertTrue(store.conversationIndex.contains(where: { $0.id == activeDraft.id }))
        XCTAssertTrue(fm.fileExists(atPath: store.storageEngine.conversationFileURL(for: activeDraft.id).path))

        let reloadedAfterSend = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        let persisted = try XCTUnwrap(reloadedAfterSend.conversation(id: activeDraft.id))
        XCTAssertEqual(persisted.messages.count, 1)
        XCTAssertEqual(persisted.providerID, p1.id)
        XCTAssertEqual(persisted.title, "你好，这是第一条真实消息")

        // 5. Clearing messages on an active persisted conversation deletes it and enters a clean draft
        reloadedAfterSend.clearMessages(in: activeDraft.id)
        XCTAssertTrue(reloadedAfterSend.isInDraftConversation)
        XCTAssertEqual(reloadedAfterSend.draftConversation?.providerID, p1.id)
        XCTAssertFalse(reloadedAfterSend.conversationIndex.contains(where: { $0.id == activeDraft.id }))
        XCTAssertFalse(fm.fileExists(atPath: reloadedAfterSend.storageEngine.conversationFileURL(for: activeDraft.id).path))

        // 6. On load(), legacy persisted blank "新对话" entries are pruned automatically while keeping custom/pinned/non-empty ones
        let blank1 = ChatConversation(title: "新对话", messages: [])
        let blank2 = ChatConversation(title: "新对话", messages: [])
        let pinnedBlank = ChatConversation(title: "新对话", isPinned: true, messages: [])
        let customBlank = ChatConversation(title: "灵感草稿本", messages: [])
        let nonEmpty = ChatConversation(title: "有效对话", messages: [ChatMessage(role: .user, content: "正文")])

        let cleanupRoot = fm.temporaryDirectory.appendingPathComponent("easylib-chat-blank-prune-\(UUID().uuidString)", isDirectory: true)
        let cleanupKeychain = KeychainStore.scoped(for: cleanupRoot)
        let cleanupSuite = "easylib.test.blank.prune.\(UUID().uuidString)"
        let cleanupDefaults = UserDefaults(suiteName: cleanupSuite)!
        defer {
            cleanupKeychain.deleteAll()
            cleanupDefaults.removePersistentDomain(forName: cleanupSuite)
            try? fm.removeItem(at: cleanupRoot)
        }
        try fm.createDirectory(at: cleanupRoot, withIntermediateDirectories: true)
        let engine = ChatStorageEngine(baseDirectory: cleanupRoot)
        let seededEntries = [blank1, blank2, pinnedBlank, customBlank, nonEmpty].map { engine.saveConversation($0) }
        engine.saveIndex(seededEntries)
        cleanupDefaults.set(blank1.id.uuidString, forKey: "AgentChat.lastActiveConversationID")

        let cleanedStore = ChatStore(baseDirectory: cleanupRoot, keychain: cleanupKeychain, userDefaults: cleanupDefaults)
        XCTAssertEqual(
            Set(cleanedStore.conversationIndex.map(\.id)),
            [pinnedBlank.id, customBlank.id, nonEmpty.id]
        )
        XCTAssertFalse(fm.fileExists(atPath: engine.conversationFileURL(for: blank1.id).path))
        XCTAssertFalse(fm.fileExists(atPath: engine.conversationFileURL(for: blank2.id).path))
        XCTAssertTrue(cleanedStore.isInDraftConversation, "上次停留在被清理的旧空白会话时应平滑进入内存草稿态")
    }

    func testGoogleGeminiProtocolRequestAndStreamParsing() throws {
        // 1. Endpoint resolution (OpenCode & Google official, models/ prefix stripping, stream vs non-stream)
        let openCodeGemini = LLMProviderConfig(
            preset: .openCode,
            name: "OpenCode",
            apiProtocol: .googleGemini,
            baseURL: "https://opencode.ai/inference/google/v1beta",
            model: "models/gemini-3.5-flash",
            apiKey: "oc-key",
            thinkingMode: .enabled,
            systemPrompt: "你是严谨助手"
        )
        XCTAssertEqual(
            try LLMChatService.endpointURL(for: openCodeGemini, stream: true).absoluteString,
            "https://opencode.ai/inference/google/v1beta/models/gemini-3.5-flash:streamGenerateContent?alt=sse"
        )
        XCTAssertEqual(
            try LLMChatService.endpointURL(for: openCodeGemini, stream: false).absoluteString,
            "https://opencode.ai/inference/google/v1beta/models/gemini-3.5-flash:generateContent"
        )

        // 2. Request construction: headers, systemInstruction, image inlineData, thinkingConfig, ReAct functionCall/functionResponse
        let img = ChatImageAttachment(fileName: "pic.png", mimeType: "image/png")
        let turn = LLMReActToolTurn(
            assistantText: "",
            assistantReasoning: "",
            toolCalls: [LLMCompletedToolCall(id: "g_call_1", name: "web_search", argumentsJSON: #"{"query":"Swift 6"}"#)],
            toolResults: [(callID: "g_call_1", toolName: "web_search", output: "Swift 6 release notes")]
        )
        let req = try LLMChatService.buildRequest(
            provider: openCodeGemini,
            messages: [
                ChatMessage(role: .user, content: "分析这张图", attachments: [img]),
                ChatMessage(role: .assistant, content: "收到，请补充问题"),
                ChatMessage(role: .user, content: "顺便查下 Swift 6")
            ],
            stream: true,
            enableGenericWebTools: true,
            reactTurns: [turn],
            imageBase64Provider: { _ in "AQID" }
        )
        XCTAssertEqual(req.value(forHTTPHeaderField: "x-goog-api-key"), "oc-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any])
        XCTAssertNotNil(body["systemInstruction"])
        let genCfg = try XCTUnwrap(body["generationConfig"] as? [String: Any])
        XCTAssertEqual((genCfg["thinkingConfig"] as? [String: Any])?["includeThoughts"] as? Bool, true)
        let contents = try XCTUnwrap(body["contents"] as? [[String: Any]])
        XCTAssertEqual(contents.count, 5)
        XCTAssertEqual(contents[1]["role"] as? String, "model")
        let bodyStr = String(data: try XCTUnwrap(req.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(bodyStr.contains("\"inlineData\""))
        XCTAssertTrue(bodyStr.contains("\"functionDeclarations\""))
        XCTAssertTrue(bodyStr.contains("\"functionCall\""))
        XCTAssertTrue(bodyStr.contains("\"functionResponse\""))

        // 3. SSE delta parsing (thought + text + functionCall + usageMetadata + error)
        let thoughtDelta = LLMChatService.parseSSEPayload(
            #"{"candidates":[{"content":{"parts":[{"text":"先推理一下","thought":true},{"text":"最终答案"}],"role":"model"}}],"usageMetadata":{"promptTokenCount":120,"candidatesTokenCount":30,"thoughtsTokenCount":15,"totalTokenCount":165}}"#,
            protocol: .googleGemini
        )
        XCTAssertEqual(thoughtDelta.reasoningDelta, "先推理一下")
        XCTAssertEqual(thoughtDelta.contentDelta, "最终答案")
        XCTAssertEqual(thoughtDelta.promptTokens, 120)
        XCTAssertEqual(thoughtDelta.completionTokens, 45)
        XCTAssertEqual(thoughtDelta.totalTokens, 165)

        let fnDelta = LLMChatService.parseSSEPayload(
            #"{"candidates":[{"content":{"parts":[{"functionCall":{"id":"fc_1","name":"web_fetch","args":{"url":"https://example.com"}}}]}}]}"#,
            protocol: .googleGemini
        )
        XCTAssertEqual(fnDelta.toolCallDeltas.first?.name, "web_fetch")
        XCTAssertEqual(fnDelta.toolCallDeltas.first?.id, "fc_1")
        XCTAssertTrue(fnDelta.toolCallDeltas.first?.argumentsDelta.contains("https://example.com") == true)

        let errDelta = LLMChatService.parseSSEPayload(
            #"{"error":{"code":401,"message":"Invalid credential"}}"#,
            protocol: .googleGemini
        )
        XCTAssertEqual(errDelta.streamError, "Invalid credential")
        XCTAssertTrue(errDelta.isDone)

        // 4. Non-streaming response parsing
        let nonStreamJSON = Data(#"{"candidates":[{"content":{"parts":[{"text":"思考过程","thought":true},{"text":"完整输出"}]}}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":5,"totalTokenCount":15}}"#.utf8)
        let parsed = LLMChatService.parseNonStreamingResponse(nonStreamJSON, protocol: .googleGemini)
        XCTAssertEqual(parsed.content, "完整输出")
        XCTAssertEqual(parsed.reasoning, "思考过程")
        XCTAssertEqual(parsed.usage?.totalTokens, 15)
    }

    func testModelCatalogParsingAndMergeForFourPresets() throws {
        // 1. Command Code parsing: Anthropic vs OpenAI endpoint split + all fetched default unchecked
        let ccJSON = Data("""
        {
          "object": "list",
          "data": [
            {"id": "claude-sonnet-5", "name": "Claude Sonnet 5", "context_length": 1000000, "supported_endpoints": ["/messages"]},
            {"id": "gpt-6.2-sol", "name": "GPT-6.2 Sol", "context_length": 1050000, "supported_endpoints": ["/chat/completions", "/responses"]},
            {"id": "deepseek/deepseek-v4.1-flash", "name": "DeepSeek V4.1 Flash", "context_length": 1048576, "supported_endpoints": ["/chat/completions", "/responses", "/messages"]}
          ]
        }
        """.utf8)
        let ccModels = try LLMModelCatalogService.parseModelsResponse(ccJSON, preset: .commandCode)
        XCTAssertEqual(ccModels.count, 3)
        XCTAssertTrue(ccModels.allSatisfy { !$0.isSelected && !$0.isManual })
        XCTAssertEqual(ccModels[0].apiProtocol, .anthropicMessages)
        XCTAssertEqual(ccModels[0].supportedProtocols, [.anthropicMessages])
        XCTAssertEqual(ccModels[0].formattedContextBadge, "1.0M")
        XCTAssertEqual(ccModels[1].apiProtocol, .openAIChatCompletions)
        XCTAssertEqual(ccModels[1].supportedProtocols, [.openAIChatCompletions, .openAIResponses])
        XCTAssertEqual(ccModels[2].apiProtocol, .openAIChatCompletions)
        XCTAssertEqual(ccModels[2].supportedProtocols.count, 3)

        // 2. OpenCode Zen parsing: filters embeddings/images, maps Gemini interactions->googleGemini with base_url override
        let ocJSON = Data("""
        {
          "object": "list",
          "data": [
            {"id": "gemini-3.5-flash", "name": "Gemini 3.5 Flash", "type": "chat", "family": "gemini-flash", "release_date": "2026-05-19", "limit": {"context": 1048576}, "recommended_api": "interactions", "api": {"generate-content": {"base_url": "https://opencode.ai/inference/google/v1beta"}, "interactions": {"base_url": "https://opencode.ai/inference/google/v1beta"}}},
            {"id": "claude-sonnet-4-6", "name": "Claude Sonnet 4.6", "type": "chat", "family": "claude-sonnet", "release_date": "2026-03-01", "limit": {"context": 1000000}, "recommended_api": "messages", "api": {"messages": {"base_url": "https://opencode.ai/inference/anthropic/v1"}}},
            {"id": "gpt-5.2", "name": "GPT-5.2", "type": "chat", "family": "gpt", "release_date": "2026-04-01", "recommended_api": "responses", "api": {"responses": {"base_url": "https://opencode.ai/inference/openai/v1"}}},
            {"id": "gpt-5.1", "name": "GPT-5.1", "type": "chat", "family": "gpt", "release_date": "2026-01-01", "recommended_api": "responses", "api": {"responses": {"base_url": "https://opencode.ai/inference/openai/v1"}}},
            {"id": "text-embedding-3-small", "name": "Embed", "type": "embedding", "recommended_api": "embeddings", "api": {"embeddings": {"base_url": "https://opencode.ai/inference/openai/v1"}}}
          ]
        }
        """.utf8)
        let ocModels = try LLMModelCatalogService.parseModelsResponse(ocJSON, preset: .openCode)
        XCTAssertEqual(ocModels.map(\.id), ["gemini-3.5-flash", "claude-sonnet-4-6", "gpt-5.2", "gpt-5.1"])
        XCTAssertTrue(ocModels.allSatisfy { !$0.isSelected })
        XCTAssertEqual(ocModels[0].apiProtocol, .googleGemini)
        XCTAssertEqual(ocModels[0].endpointOverrideURL, "https://opencode.ai/inference/google/v1beta")
        XCTAssertEqual(ocModels[1].apiProtocol, .anthropicMessages)
        XCTAssertEqual(ocModels[2].apiProtocol, .openAIResponses)

        let latestPerFamily = LLMModelCatalogService.latestModelsPerFamily(from: ocModels)
        XCTAssertEqual(latestPerFamily.map(\.id), ["gemini-3.5-flash", "claude-sonnet-4-6", "gpt-5.2"])

        // 3. DeepSeek & MiniMax filtering non-chat models (speech/video/hailuo)
        let mmJSON = Data("""
        {
          "data": [
            {"id": "MiniMax-M4"},
            {"id": "speech-2.8-hd"},
            {"id": "MiniMax-Hailuo-2.3"},
            {"id": "MiniMax-H3-Image"}
          ]
        }
        """.utf8)
        let mmModels = try LLMModelCatalogService.parseModelsResponse(mmJSON, preset: .miniMax)
        XCTAssertEqual(mmModels.map(\.id), ["MiniMax-M4"])
        XCTAssertFalse(mmModels[0].isSelected)

        // 4. Merge preserves existing selection, protocol override, and manual models
        var existing = ocModels
        existing[1].isSelected = true // user picked claude-sonnet-4-6
        existing.append(LLMModelConfig(id: "custom-manual-model", displayName: "Manual", apiProtocol: .openAIChatCompletions, isSelected: true, isManual: true))
        let merged = LLMModelCatalogService.mergeFetchedModels(ocModels, into: existing)
        XCTAssertEqual(merged.first(where: { $0.id == "claude-sonnet-4-6" })?.isSelected, true)
        XCTAssertEqual(merged.first(where: { $0.id == "gpt-5.2" })?.isSelected, false)
        XCTAssertNotNil(merged.first(where: { $0.id == "custom-manual-model" && $0.isManual && $0.isSelected }))
    }

    func testProviderLevelSelectionVisibilityAndLegacyMigration() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("easylib-provider-level-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let scopedKeychain = KeychainStore.scoped(for: root)
        let suiteName = "easylib.test.provider.level.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            scopedKeychain.deleteAll()
            defaults.removePersistentDomain(forName: suiteName)
            try? fm.removeItem(at: root)
        }

        // 1. Legacy single-model JSON migrates cleanly into Provider + 1 selected model
        let legacyID = UUID()
        let legacyJSON = """
        [
          {
            "id": "\(legacyID.uuidString)",
            "isEnabled": true,
            "name": "老配置 DeepSeek",
            "apiProtocol": "openai_chat_completions",
            "baseURL": "https://api.deepseek.com/v1",
            "model": "deepseek-chat",
            "apiKey": "sk-legacy-123",
            "thinkingMode": "default",
            "systemPrompt": "",
            "userPromptTemplate": ""
          }
        ]
        """
        try Data(legacyJSON.utf8).write(to: root.appendingPathComponent("llm_providers.json"))

        let store = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        XCTAssertEqual(store.providers.count, 1)
        XCTAssertEqual(store.providers.first?.preset, .deepSeek)
        XCTAssertEqual(store.providers.first?.selectedModels.map(\.id), ["deepseek-chat"])
        XCTAssertEqual(store.selectableProviders.count, 1)
        XCTAssertEqual(store.activeSelection?.model.id, "deepseek-chat")
        XCTAssertEqual(scopedKeychain.get(account: "provider.\(legacyID.uuidString)"), "sk-legacy-123")

        // 2. Provider with 0 selected models MUST NOT appear in selectableProviders (model capsule)
        var ccProvider = LLMProviderConfig.makePreset(.commandCode)
        ccProvider.apiKey = "cc-key"
        ccProvider.models = [
            LLMModelConfig(id: "claude-sonnet-5", displayName: "Claude Sonnet 5", apiProtocol: .anthropicMessages, isSelected: false),
            LLMModelConfig(id: "gpt-6.2-sol", displayName: "GPT-6.2 Sol", apiProtocol: .openAIChatCompletions, isSelected: false)
        ]
        let addedCC = store.addProvider(ccProvider)
        XCTAssertFalse(store.selectableProviders.contains(where: { $0.id == addedCC.id }))

        // Once user checks 2 models, provider appears in selectableProviders and each model resolves to its own protocol & URL
        var updatedCC = addedCC
        updatedCC.models[0].isSelected = true
        updatedCC.models[1].isSelected = true
        store.updateProvider(updatedCC)
        XCTAssertTrue(store.selectableProviders.contains(where: { $0.id == addedCC.id }))

        let claudeReq = updatedCC.resolvedRequestConfig(for: "claude-sonnet-5")
        XCTAssertEqual(claudeReq.apiProtocol, .anthropicMessages)
        XCTAssertEqual(try LLMChatService.endpointURL(for: claudeReq).absoluteString, "https://api.commandcode.ai/provider/v1/messages")

        let gptReq = updatedCC.resolvedRequestConfig(for: "gpt-6.2-sol")
        XCTAssertEqual(gptReq.apiProtocol, .openAIChatCompletions)
        XCTAssertEqual(try LLMChatService.endpointURL(for: gptReq).absoluteString, "https://api.commandcode.ai/provider/v1/chat/completions")

        // 3. Selecting a model persists providerID + modelID on conversation and survives reload
        let conv = store.createConversation(title: "多模型会话")
        store.selectModel(providerID: addedCC.id, modelID: "claude-sonnet-5")
        store.appendMessage(ChatMessage(role: .user, content: "测试多模型记忆"), to: conv.id)

        let reloaded = ChatStore(baseDirectory: root, keychain: scopedKeychain, userDefaults: defaults)
        XCTAssertEqual(reloaded.activeSelection?.provider.id, addedCC.id)
        XCTAssertEqual(reloaded.activeSelection?.model.id, "claude-sonnet-5")
        let persistedConv = try XCTUnwrap(reloaded.conversation(id: conv.id))
        XCTAssertEqual(persistedConv.providerID, addedCC.id)
        XCTAssertEqual(persistedConv.modelID, "claude-sonnet-5")

        // 4. Unchecking all models of a provider removes it from selectableProviders & falls back cleanly
        updatedCC.models[0].isSelected = false
        updatedCC.models[1].isSelected = false
        reloaded.updateProvider(updatedCC)
        XCTAssertFalse(reloaded.selectableProviders.contains(where: { $0.id == addedCC.id }))
        XCTAssertEqual(reloaded.activeSelection?.provider.id, legacyID)
        XCTAssertEqual(reloaded.activeSelection?.model.id, "deepseek-chat")
    }

    private func jsonLiteral(_ dict: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: dict)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

@MainActor
private final class TestBridgeWebViewHarness: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private var navContinuation: CheckedContinuation<Void, Error>?
    private var finished = false

    init(bridgeJS: String) throws {
        let controller = WKUserContentController()
        let script = WKUserScript(source: bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        controller.addUserScript(script)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = controller

        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        super.init()
        self.webView.navigationDelegate = self
    }

    func loadHTML(_ html: String) async throws {
        try await awaitNavigation {
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    func loadFileURL(_ fileURL: URL, readAccessURL: URL) async throws {
        try await awaitNavigation {
            webView.loadFileURL(fileURL, allowingReadAccessTo: readAccessURL)
        }
    }

    func evalDict(_ js: String) async throws -> [String: Any] {
        let raw = try await webView.evaluateJavaScript(js)
        return (raw as? [String: Any]) ?? [:]
    }

    @discardableResult
    func evalJSON(_ js: String) async throws -> Any? {
        try await webView.evaluateJavaScript(js)
    }

    private func awaitNavigation(_ start: () -> Void) async throws {
        finished = false
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            navContinuation = cont
            start()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                self.completeNavigation(with: .failure(NSError(domain: "TestBridge", code: -2)))
            }
        }
    }

    private func completeNavigation(with result: Result<Void, Error>) {
        guard !finished else { return }
        finished = true
        let cont = navContinuation
        navContinuation = nil
        switch result {
        case .success:
            cont?.resume()
        case .failure(let error):
            cont?.resume(throwing: error)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        completeNavigation(with: .success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        completeNavigation(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        completeNavigation(with: .failure(error))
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

private final class MockLibraryFeedURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

extension EasyLibTests {
    @MainActor
    func testReadingProgressCoalescesUpdatesAndCancelsPendingSave() async {
        let book = Book(title: "滚动", format: .txt, fileName: "a", fileHash: "a", fileSize: 1)
        var writes = 0
        var pending: Task<Void, Never>?
        for value in [0.1, 0.4, 0.7] {
            pending = ReaderContainerView.debounceProgressSave(replacing: pending, delay: .milliseconds(10)) {
                writes += 1
                book.progress = value
            }
            XCTAssertEqual(book.progress, 0)
        }
        await pending?.value
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(book.progress, 0.7)

        let stale = ReaderContainerView.debounceProgressSave(replacing: nil, delay: .milliseconds(10)) {
            book.progress = 0.8
        }
        stale.cancel()
        book.progress = 0.9
        await stale.value
        XCTAssertEqual(book.progress, 0.9)
    }
}
