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
        XCTAssertEqual(reimportedBook.highlights.first?.note, "开篇名场面")
        XCTAssertEqual(reimportedBook.bookmarks.first?.excerpt, "叶凡抬头望天")

        // 4. Re-running restore must be idempotent (zero duplicate highlights, bookmarks, sessions, or quick notes)
        let secondRestore = try BackupService.restoreBackup(from: backupData, modelContext: dstContext)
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

        for proto in LLMAPIProtocol.allCases {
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
