import Foundation
import Network

// MARK: - HTTP/1.1 Keep-Alive + Streaming Connection Session

final class WiFiHTTPConnectionSession {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let chunkManager: WiFiChunkedUploadManager
    private let expectedAuthToken: String
    private let onProgress: (WiFiActiveTransfer?) -> Void
    private let onUploadComplete: (URL, String, Int64) async -> (Bool, String)
    private let onBackupDownload: () async throws -> (fileName: String, data: Data)?
    private let onFinished: (WiFiHTTPConnectionSession) -> Void

    private var idleTimer: DispatchSourceTimer?
    private let idleTimeoutSeconds: Int = 35
    private var isClosed = false

    // Per-request state (reset cleanly after every keep-alive request)
    private var incomingBuffer = Data()
    private var headersParsed = false
    private var method = ""
    private var rawPath = ""
    private var routePath = ""
    private var queryItems: [String: String] = [:]
    private var headers: [String: String] = [:]
    private var expectedContentLength: Int64 = 0
    private var receivedBodyBytes: Int64 = 0
    private var shouldKeepAlive = true
    private var isProcessingAsyncRequest = false

    private enum BodyMode {
        case none
        case inMemory(Data)
        case legacyUpload(tempURL: URL, fileHandle: FileHandle, fileName: String, startedAt: Date, lastReportAt: Date)
        case chunkUpload(uploadId: String, offset: Int64, buffer: Data)
    }
    private var bodyMode: BodyMode = .none

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        chunkManager: WiFiChunkedUploadManager,
        authToken: String,
        onProgress: @escaping (WiFiActiveTransfer?) -> Void,
        onUploadComplete: @escaping (URL, String, Int64) async -> (Bool, String),
        onBackupDownload: @escaping () async throws -> (fileName: String, data: Data)?,
        onFinished: @escaping (WiFiHTTPConnectionSession) -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.chunkManager = chunkManager
        self.expectedAuthToken = authToken
        self.onProgress = onProgress
        self.onUploadComplete = onUploadComplete
        self.onBackupDownload = onBackupDownload
        self.onFinished = onFinished
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled:
                self.closeConnection()
            default:
                break
            }
        }
        connection.start(queue: queue)
        resetIdleTimer()
        receiveNextChunk()
    }

    func cancel() {
        queue.async { [weak self] in
            self?.closeConnection()
        }
    }

    private func resetIdleTimer() {
        idleTimer?.cancel()
        guard !isClosed else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(idleTimeoutSeconds))
        timer.setEventHandler { [weak self] in
            self?.closeConnection()
        }
        timer.resume()
        idleTimer = timer
    }

    private func resetRequestState() {
        cleanupCurrentBodyResources()
        headersParsed = false
        method = ""
        rawPath = ""
        routePath = ""
        queryItems = [:]
        headers = [:]
        expectedContentLength = 0
        receivedBodyBytes = 0
        shouldKeepAlive = true
        isProcessingAsyncRequest = false
        bodyMode = .none
    }

    private func cleanupCurrentBodyResources() {
        if case .legacyUpload(let url, let handle, _, _, _) = bodyMode {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            onProgress(nil)
        }
        bodyMode = .none
    }

    private func receiveNextChunk() {
        guard !isClosed, !isProcessingAsyncRequest else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            self.resetIdleTimer()

            if let data, !data.isEmpty {
                self.incomingBuffer.append(data)
                self.drainBuffer(connectionEOF: isComplete || error != nil)
            } else if isComplete || error != nil {
                if self.headersParsed && self.receivedBodyBytes >= self.expectedContentLength {
                    self.completeCurrentRequestBody()
                } else {
                    self.closeConnection()
                }
            } else {
                self.receiveNextChunk()
            }
        }
    }

    private func drainBuffer(connectionEOF: Bool) {
        guard !isClosed, !isProcessingAsyncRequest else { return }

        if !headersParsed {
            let delimiter = Data("\r\n\r\n".utf8)
            guard let range = incomingBuffer.range(of: delimiter) else {
                if incomingBuffer.count > 65536 {
                    shouldKeepAlive = false
                    sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "请求头过大"])
                    return
                }
                if connectionEOF {
                    closeConnection()
                } else {
                    receiveNextChunk()
                }
                return
            }

            let headerData = Data(incomingBuffer[incomingBuffer.startIndex..<range.lowerBound])
            incomingBuffer = Data(incomingBuffer[range.upperBound...])
            parseHeaders(headerData)
            headersParsed = true

            if !beginRequestRoute() {
                return
            }
        }

        if headersParsed && !isProcessingAsyncRequest {
            let remainingNeeded = max(expectedContentLength - receivedBodyBytes, 0)
            if remainingNeeded > 0 && !incomingBuffer.isEmpty {
                let takeCount = Int(min(Int64(incomingBuffer.count), remainingNeeded))
                let slice = Data(incomingBuffer.prefix(takeCount))
                incomingBuffer = Data(incomingBuffer.dropFirst(takeCount))
                if !consumeBodySlice(slice) {
                    return
                }
            }

            if receivedBodyBytes >= expectedContentLength {
                completeCurrentRequestBody()
            } else if connectionEOF {
                closeConnection()
            } else {
                receiveNextChunk()
            }
        }
    }

    private func parseHeaders(_ data: Data) {
        let headerString = String(decoding: data, as: UTF8.self)
        let lines = headerString.components(separatedBy: "\r\n")
        if let requestLine = lines.first {
            let parts = requestLine.split(separator: " ")
            if parts.count >= 2 {
                method = String(parts[0]).uppercased()
                rawPath = String(parts[1])
                if let qIdx = rawPath.firstIndex(of: "?") {
                    routePath = String(rawPath[..<qIdx])
                    let queryStr = String(rawPath[rawPath.index(after: qIdx)...])
                    for pair in queryStr.split(separator: "&") {
                        let kv = pair.split(separator: "=", maxSplits: 1)
                        let key = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                        let val = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
                        queryItems[key] = val
                    }
                } else {
                    routePath = rawPath
                }
            }
        }

        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        expectedContentLength = Int64(headers["content-length"] ?? "0") ?? 0
        let connHeader = headers["connection"]?.lowercased() ?? ""
        shouldKeepAlive = connHeader != "close"
    }

    private func isAuthorizedRequest() -> Bool {
        guard !expectedAuthToken.isEmpty else { return false }
        let provided = headers["x-auth-token"] ?? queryItems["token"] ?? ""
        return Self.constantTimeEquals(provided, expectedAuthToken)
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= (aBytes[i] ^ bBytes[i])
        }
        return diff == 0
    }

    private func rejectUnauthorized() -> Bool {
        shouldKeepAlive = false
        sendJSON(
            status: "401 Unauthorized",
            object: ["ok": false, "message": "访问凭证无效，请使用手机页面提供的完整链接或输入 6 位访问码"]
        )
        return false
    }

    /// Returns true if we should continue reading the request body; false if response has been dispatched.
    private func beginRequestRoute() -> Bool {
        if method == "GET" && routePath == "/favicon.ico" {
            sendBinaryResponse(status: "204 No Content", contentType: "image/x-icon", data: Data())
            return false
        }

        // Static Web UI landing page (contains no user data; prompts for PIN if ?token= is absent/invalid)
        if method == "GET" && (routePath == "/" || routePath == "/index.html") {
            sendResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Self.uploadPageHTML)
            return false
        }

        // Every API, health check, upload, and backup endpoint requires the one-time session PIN/token.
        guard isAuthorizedRequest() else {
            return rejectUnauthorized()
        }

        // Health ping (fast keep-alive + token verification)
        if method == "GET" && routePath == "/health" {
            sendJSON(status: "200 OK", object: ["ok": true, "protocol": "chunked-v2"])
            return false
        }

        // Backup download (explicitly protected by one-time token)
        if method == "GET" && routePath.hasPrefix("/backup") {
            isProcessingAsyncRequest = true
            Task {
                do {
                    if let payload = try await onBackupDownload() {
                        let safeName = WiFiChunkedUploadManager.sanitizeFileName(payload.fileName)
                        queue.async {
                            self.sendBinaryResponse(
                                status: "200 OK",
                                contentType: "application/json; charset=utf-8",
                                data: payload.data,
                                extraHeaders: ["Content-Disposition: attachment; filename=\"\(safeName)\""]
                            )
                        }
                    } else {
                        queue.async {
                            self.sendResponse(status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: "Backup unavailable")
                        }
                    }
                } catch {
                    queue.async {
                        self.sendResponse(status: "500 Internal Server Error", contentType: "text/plain; charset=utf-8", body: error.localizedDescription)
                    }
                }
            }
            return false
        }

        // Chunked Upload API v2:
        // 1. POST /api/uploads/init
        if method == "POST" && routePath == "/api/uploads/init" {
            if expectedContentLength > 65536 {
                sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "初始化请求过大"])
                return false
            }
            bodyMode = .inMemory(Data())
            return true
        }

        // 2. GET /api/uploads/<id>/status
        if method == "GET", let uploadId = extractUploadID(from: routePath, suffix: "/status") {
            if let snap = chunkManager.status(for: uploadId) {
                sendJSON(status: "200 OK", object: [
                    "ok": true,
                    "uploadId": snap.uploadId,
                    "fileName": snap.fileName,
                    "totalBytes": snap.totalBytes,
                    "receivedBytes": snap.receivedBytes
                ])
            } else {
                sendJSON(status: "404 Not Found", object: ["ok": false, "message": "上传会话不存在或已过期"])
            }
            return false
        }

        // 3. PUT /api/uploads/<id>/chunk?offset=N
        if method == "PUT", let uploadId = extractUploadID(from: routePath, suffix: "/chunk") {
            if headers["expect"]?.lowercased() == "100-continue" {
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
            }
            guard let offsetStr = queryItems["offset"], let offset = Int64(offsetStr), offset >= 0 else {
                shouldKeepAlive = false
                sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "缺少有效的 offset 参数"])
                return false
            }
            if expectedContentLength > 16 * 1024 * 1024 {
                shouldKeepAlive = false
                sendJSON(status: "413 Payload Too Large", object: ["ok": false, "message": "单个分片过大"])
                return false
            }
            var prealloc = Data()
            prealloc.reserveCapacity(Int(min(expectedContentLength, 4 * 1024 * 1024)))
            bodyMode = .chunkUpload(uploadId: uploadId, offset: offset, buffer: prealloc)
            return true
        }

        // 4. POST /api/uploads/<id>/complete
        if method == "POST", extractUploadID(from: routePath, suffix: "/complete") != nil {
            bodyMode = .inMemory(Data())
            return true
        }

        // 5. DELETE /api/uploads/<id>
        if method == "DELETE", let uploadId = extractUploadID(from: routePath, suffix: "") {
            let removed = chunkManager.cancel(uploadId: uploadId)
            onProgress(nil)
            sendJSON(status: "200 OK", object: ["ok": true, "cancelled": removed])
            return false
        }

        // Legacy single-shot upload (authenticated, compatible with curl / unit tests)
        if method == "POST" && routePath.hasPrefix("/upload") {
            if headers["expect"]?.lowercased() == "100-continue" {
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
            }
            guard headers["content-length"] != nil else {
                shouldKeepAlive = false
                sendJSON(status: "411 Length Required", object: ["ok": false, "message": "缺少 Content-Length 请求头"])
                return false
            }
            if expectedContentLength <= 0 {
                sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "文件为空（0 字节），无法导入"])
                return false
            }
            let rawName = headers["x-filename"] ?? "book.txt"
            let decodedName = rawName.removingPercentEncoding ?? rawName
            let fileName = WiFiChunkedUploadManager.sanitizeFileName(decodedName)
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("easylib-upload-\(UUID().uuidString)")
            guard FileManager.default.createFile(
                atPath: tempURL.path,
                contents: nil,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            ),
                  let handle = try? FileHandle(forWritingTo: tempURL) else {
                shouldKeepAlive = false
                sendJSON(status: "500 Internal Server Error", object: ["ok": false, "message": "手机临时文件创建失败，请检查存储空间"])
                return false
            }
            bodyMode = .legacyUpload(
                tempURL: tempURL,
                fileHandle: handle,
                fileName: fileName,
                startedAt: Date(),
                lastReportAt: .distantPast
            )
            return true
        }

        sendResponse(status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: "Not Found")
        return false
    }

    private func extractUploadID(from path: String, suffix: String) -> String? {
        let prefix = "/api/uploads/"
        guard path.hasPrefix(prefix), path.hasSuffix(suffix) else { return nil }
        let start = path.index(path.startIndex, offsetBy: prefix.count)
        let end = path.index(path.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let candidate = String(path[start..<end])
        guard !candidate.isEmpty, !candidate.contains("/") else { return nil }
        return candidate
    }

    private func consumeBodySlice(_ slice: Data) -> Bool {
        receivedBodyBytes += Int64(slice.count)
        switch bodyMode {
        case .none:
            return true
        case .inMemory(var buf):
            buf.append(slice)
            bodyMode = .inMemory(buf)
            return true
        case .chunkUpload(let uploadId, let offset, var buf):
            buf.append(slice)
            bodyMode = .chunkUpload(uploadId: uploadId, offset: offset, buffer: buf)
            return true
        case .legacyUpload(let tempURL, let handle, let fileName, let startedAt, var lastReportAt):
            do {
                try handle.write(contentsOf: slice)
            } catch {
                shouldKeepAlive = false
                cleanupCurrentBodyResources()
                sendJSON(status: "507 Insufficient Storage", object: ["ok": false, "message": "写入手机存储失败，请检查手机剩余空间"])
                return false
            }
            let now = Date()
            if now.timeIntervalSince(lastReportAt) >= 0.15 || receivedBodyBytes >= expectedContentLength {
                lastReportAt = now
                let elapsed = max(now.timeIntervalSince(startedAt), 0.05)
                let speed = Double(receivedBodyBytes) / elapsed
                onProgress(
                    WiFiActiveTransfer(
                        uploadId: nil,
                        fileName: fileName,
                        receivedBytes: receivedBodyBytes,
                        totalBytes: expectedContentLength,
                        phase: "正在接收",
                        bytesPerSecond: speed
                    )
                )
            }
            bodyMode = .legacyUpload(
                tempURL: tempURL,
                fileHandle: handle,
                fileName: fileName,
                startedAt: startedAt,
                lastReportAt: lastReportAt
            )
            return true
        }
    }

    private func completeCurrentRequestBody() {
        switch bodyMode {
        case .none:
            sendResponse(status: "200 OK", contentType: "text/plain; charset=utf-8", body: "OK")

        case .inMemory(let data):
            if method == "POST" && routePath == "/api/uploads/init" {
                handleInitUpload(bodyData: data)
            } else if method == "POST", let uploadId = extractUploadID(from: routePath, suffix: "/complete") {
                handleCompleteChunkedUpload(uploadId: uploadId)
            } else {
                sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "无效请求"])
            }

        case .chunkUpload(let uploadId, let offset, let data):
            bodyMode = .none
            do {
                let res = try chunkManager.writeChunk(uploadId: uploadId, offset: offset, data: data)
                if res.shouldReport {
                    onProgress(
                        WiFiActiveTransfer(
                            uploadId: uploadId,
                            fileName: res.fileName,
                            receivedBytes: res.receivedBytes,
                            totalBytes: res.totalBytes,
                            phase: "高速接收中",
                            bytesPerSecond: res.speed
                        )
                    )
                }
                sendJSON(status: "200 OK", object: [
                    "ok": true,
                    "receivedBytes": res.receivedBytes,
                    "totalBytes": res.totalBytes
                ])
            } catch {
                let nsErr = error as NSError
                let status: String
                switch nsErr.code {
                case 404: status = "404 Not Found"
                case 400: status = "400 Bad Request"
                default: status = "500 Internal Server Error"
                }
                sendJSON(status: status, object: ["ok": false, "message": error.localizedDescription])
            }

        case .legacyUpload(let tempURL, let handle, let fileName, _, _):
            try? handle.close()
            let totalBytes = receivedBodyBytes
            bodyMode = .none
            isProcessingAsyncRequest = true
            Task {
                let (ok, message) = await onUploadComplete(tempURL, fileName, totalBytes)
                queue.async {
                    self.sendJSON(
                        status: ok ? "200 OK" : "400 Bad Request",
                        object: ["ok": ok, "message": message]
                    )
                }
            }
        }
    }

    private func handleInitUpload(bodyData: Data) {
        bodyMode = .none
        guard let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
            sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "无效的 JSON 参数"])
            return
        }
        let fileName = (json["fileName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fileSize = (json["fileSize"] as? NSNumber)?.int64Value ?? 0
        let fingerprint = json["fingerprint"] as? String ?? ""
        let preferredChunk = (json["chunkSize"] as? NSNumber)?.intValue ?? (2 * 1024 * 1024)

        guard !fileName.isEmpty else {
            sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "缺少文件名"])
            return
        }
        guard fileSize > 0 else {
            sendJSON(status: "400 Bad Request", object: ["ok": false, "message": "文件为空（0 字节），无法导入"])
            return
        }

        do {
            let initRes = try chunkManager.initSession(
                fileName: fileName,
                totalBytes: fileSize,
                fingerprint: fingerprint,
                preferredChunkSize: preferredChunk
            )
            sendJSON(status: "200 OK", object: [
                "ok": true,
                "uploadId": initRes.uploadId,
                "uploadedOffset": initRes.uploadedOffset,
                "chunkSize": initRes.chunkSize,
                "resumed": initRes.resumed
            ])
        } catch {
            sendJSON(status: "500 Internal Server Error", object: ["ok": false, "message": error.localizedDescription])
        }
    }

    private func handleCompleteChunkedUpload(uploadId: String) {
        bodyMode = .none
        switch chunkManager.prepareComplete(uploadId: uploadId) {
        case .notFound:
            sendJSON(status: "404 Not Found", object: ["ok": false, "message": "上传会话不存在或已取消"])
        case .incomplete(let received, let total):
            sendJSON(status: "409 Conflict", object: [
                "ok": false,
                "message": "文件尚未传输完整（\(received)/\(total)），请继续上传剩余分片",
                "receivedBytes": received,
                "totalBytes": total
            ])
        case .ready(let url, let fileName, let totalBytes):
            isProcessingAsyncRequest = true
            Task {
                let (ok, message) = await onUploadComplete(url, fileName, totalBytes)
                queue.async {
                    self.sendJSON(
                        status: ok ? "200 OK" : "400 Bad Request",
                        object: ["ok": ok, "message": message]
                    )
                }
            }
        }
    }

    private func sendJSON(status: String, object: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{\"ok\":false}".utf8)
        sendBinaryResponse(status: status, contentType: "application/json; charset=utf-8", data: data)
    }

    private func sendResponse(status: String, contentType: String, body: String) {
        sendBinaryResponse(status: status, contentType: contentType, data: Data(body.utf8))
    }

    private func sendBinaryResponse(
        status: String,
        contentType: String,
        data bodyData: Data,
        extraHeaders: [String] = []
    ) {
        guard !isClosed else { return }
        let keepAlive = shouldKeepAlive
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(bodyData.count)",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "X-Frame-Options: DENY",
            "Referrer-Policy: no-referrer",
            keepAlive ? "Connection: keep-alive" : "Connection: close"
        ]
        if keepAlive {
            headerLines.append("Keep-Alive: timeout=\(idleTimeoutSeconds)")
        }
        headerLines.append(contentsOf: extraHeaders)

        var responseData = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        responseData.append(bodyData)

        connection.send(content: responseData, completion: .contentProcessed { [weak self] error in
            guard let self, !self.isClosed else { return }
            self.resetIdleTimer()
            if error != nil || !keepAlive {
                self.closeConnection()
            } else {
                self.resetRequestState()
                if !self.incomingBuffer.isEmpty {
                    self.drainBuffer(connectionEOF: false)
                } else {
                    self.receiveNextChunk()
                }
            }
        })
    }

    private func closeConnection() {
        guard !isClosed else { return }
        isClosed = true
        idleTimer?.cancel()
        idleTimer = nil
        cleanupCurrentBodyResources()
        connection.cancel()
        onFinished(self)
    }

    // MARK: - Bundled Web Client UI Loader

    private static let uploadPageHTML: String = {
        if let url = Bundle.main.url(forResource: "wifi_transfer", withExtension: "html"),
           let html = try? String(contentsOf: url, encoding: .utf8),
           !html.isEmpty {
            return html
        }
        return """
        <!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><title>轻阅 EasyLib · Wi-Fi 传书</title></head>
        <body><h1>轻阅 EasyLib · Wi-Fi 传书</h1><p>未找到前端页面资源 wifi_transfer.html。</p></body></html>
        """
    }()
}
