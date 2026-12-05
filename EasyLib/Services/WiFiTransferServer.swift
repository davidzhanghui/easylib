import Foundation
import Network
import Observation
import UIKit

struct WiFiUploadedFile: Identifiable {
    let id = UUID()
    let fileName: String
    let fileSize: Int64
    let statusMessage: String
    let succeeded: Bool
    let timestamp: Date

    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

struct WiFiActiveTransfer: Equatable {
    let uploadId: String?
    let fileName: String
    let receivedBytes: Int64
    let totalBytes: Int64
    let phase: String
    let bytesPerSecond: Double

    init(
        uploadId: String? = nil,
        fileName: String,
        receivedBytes: Int64,
        totalBytes: Int64,
        phase: String,
        bytesPerSecond: Double = 0
    ) {
        self.uploadId = uploadId
        self.fileName = fileName
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
        self.phase = phase
        self.bytesPerSecond = bytesPerSecond
    }

    var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(receivedBytes) / Double(totalBytes), 0), 1)
    }

    var formattedSpeed: String {
        guard bytesPerSecond >= 1024 else { return "" }
        if bytesPerSecond >= 1024 * 1024 {
            return String(format: "%.1f MB/s", bytesPerSecond / (1024 * 1024))
        }
        return String(format: "%.0f KB/s", bytesPerSecond / 1024)
    }

    var estimatedRemainingText: String {
        guard bytesPerSecond >= 1024, totalBytes > receivedBytes else { return "" }
        let seconds = Int(ceil(Double(totalBytes - receivedBytes) / bytesPerSecond))
        if seconds < 1 { return "即将完成" }
        if seconds < 60 { return "剩余 \(seconds) 秒" }
        return "剩余 \(seconds / 60) 分 \(seconds % 60) 秒"
    }

    var summaryText: String {
        let recv = ByteCountFormatter.string(fromByteCount: receivedBytes, countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        let pct = Int((fraction * 100).rounded())
        var parts = ["\(phase) · \(pct)% (\(recv) / \(total))"]
        if !formattedSpeed.isEmpty {
            parts.append(formattedSpeed)
        }
        if !estimatedRemainingText.isEmpty {
            parts.append(estimatedRemainingText)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Chunked Upload Session Store (Resumable + Thread-Safe)

private final class ChunkedUploadRecord {
    let id: String
    let fileName: String
    let totalBytes: Int64
    let fingerprint: String
    let chunkSize: Int
    let tempFileURL: URL
    var fileHandle: FileHandle?
    var receivedBytes: Int64 = 0
    var lastActivityAt: Date = Date()
    var lastProgressReportAt: Date = .distantPast
    var speedEMA: Double = 0
    var lastChunkAt: Date = Date()
    var isCancelled = false
    var isCompleted = false

    init(
        id: String,
        fileName: String,
        totalBytes: Int64,
        fingerprint: String,
        chunkSize: Int,
        tempFileURL: URL,
        fileHandle: FileHandle
    ) {
        self.id = id
        self.fileName = fileName
        self.totalBytes = totalBytes
        self.fingerprint = fingerprint
        self.chunkSize = chunkSize
        self.tempFileURL = tempFileURL
        self.fileHandle = fileHandle
    }

    func closeHandle() {
        try? fileHandle?.close()
        fileHandle = nil
    }
}

private final class ChunkedUploadManager {
    private let lock = NSLock()
    private var recordsByID: [String: ChunkedUploadRecord] = [:]
    private var idByFingerprint: [String: String] = [:]
    private let staleInterval: TimeInterval = 30 * 60

    struct InitResult {
        let uploadId: String
        let uploadedOffset: Int64
        let chunkSize: Int
        let resumed: Bool
    }

    struct StatusSnapshot {
        let uploadId: String
        let fileName: String
        let totalBytes: Int64
        let receivedBytes: Int64
    }

    func initSession(
        fileName: String,
        totalBytes: Int64,
        fingerprint: String,
        preferredChunkSize: Int
    ) throws -> InitResult {
        lock.lock()
        defer { lock.unlock() }

        cleanupStaleLocked(now: Date())

        let safeChunkSize = min(max(preferredChunkSize, 256 * 1024), 4 * 1024 * 1024)

        if !fingerprint.isEmpty,
           let existingID = idByFingerprint[fingerprint],
           let existing = recordsByID[existingID],
           !existing.isCancelled,
           !existing.isCompleted,
           existing.totalBytes == totalBytes,
           FileManager.default.fileExists(atPath: existing.tempFileURL.path) {
            if existing.fileHandle == nil {
                existing.fileHandle = try? FileHandle(forUpdating: existing.tempFileURL)
            }
            if existing.fileHandle != nil {
                existing.lastActivityAt = Date()
                existing.lastChunkAt = Date()
                return InitResult(
                    uploadId: existing.id,
                    uploadedOffset: existing.receivedBytes,
                    chunkSize: existing.chunkSize,
                    resumed: existing.receivedBytes > 0
                )
            }
        }

        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-chunk-\(id)")
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forUpdating: url) else {
            throw NSError(
                domain: "WiFiTransferServer",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: "手机临时文件创建失败，请检查存储空间"]
            )
        }

        let record = ChunkedUploadRecord(
            id: id,
            fileName: fileName,
            totalBytes: totalBytes,
            fingerprint: fingerprint,
            chunkSize: safeChunkSize,
            tempFileURL: url,
            fileHandle: handle
        )
        recordsByID[id] = record
        if !fingerprint.isEmpty {
            idByFingerprint[fingerprint] = id
        }
        return InitResult(
            uploadId: id,
            uploadedOffset: 0,
            chunkSize: safeChunkSize,
            resumed: false
        )
    }

    func status(for uploadId: String) -> StatusSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let record = recordsByID[uploadId], !record.isCancelled else { return nil }
        record.lastActivityAt = Date()
        return StatusSnapshot(
            uploadId: record.id,
            fileName: record.fileName,
            totalBytes: record.totalBytes,
            receivedBytes: record.receivedBytes
        )
    }

    func writeChunk(
        uploadId: String,
        offset: Int64,
        data: Data
    ) throws -> (receivedBytes: Int64, totalBytes: Int64, fileName: String, speed: Double, shouldReport: Bool) {
        lock.lock()
        defer { lock.unlock() }

        guard let record = recordsByID[uploadId], !record.isCancelled, !record.isCompleted else {
            throw NSError(
                domain: "WiFiTransferServer",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "上传会话不存在或已取消"]
            )
        }
        guard offset >= 0, offset <= record.totalBytes else {
            throw NSError(
                domain: "WiFiTransferServer",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "分片偏移量无效"]
            )
        }
        if record.fileHandle == nil {
            record.fileHandle = try FileHandle(forUpdating: record.tempFileURL)
        }
        guard let handle = record.fileHandle else {
            throw NSError(
                domain: "WiFiTransferServer",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: "写入手机存储失败"]
            )
        }

        let remaining = max(record.totalBytes - offset, 0)
        let writeSlice = Int64(data.count) > remaining ? data.prefix(Int(remaining)) : data
        if !writeSlice.isEmpty {
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: writeSlice)
        }

        let now = Date()
        let dt = max(now.timeIntervalSince(record.lastChunkAt), 0.01)
        let instantSpeed = Double(writeSlice.count) / dt
        if record.speedEMA <= 0 {
            record.speedEMA = instantSpeed
        } else {
            record.speedEMA = record.speedEMA * 0.65 + instantSpeed * 0.35
        }
        record.lastChunkAt = now
        record.lastActivityAt = now
        record.receivedBytes = max(record.receivedBytes, offset + Int64(writeSlice.count))

        let shouldReport = now.timeIntervalSince(record.lastProgressReportAt) >= 0.12
            || record.receivedBytes >= record.totalBytes
        if shouldReport {
            record.lastProgressReportAt = now
        }

        return (record.receivedBytes, record.totalBytes, record.fileName, record.speedEMA, shouldReport)
    }

    enum CompleteOutcome {
        case ready(url: URL, fileName: String, totalBytes: Int64)
        case incomplete(receivedBytes: Int64, totalBytes: Int64)
        case notFound
    }

    func prepareComplete(uploadId: String) -> CompleteOutcome {
        lock.lock()
        defer { lock.unlock() }

        guard let record = recordsByID[uploadId], !record.isCancelled else {
            return .notFound
        }
        if record.receivedBytes < record.totalBytes {
            return .incomplete(receivedBytes: record.receivedBytes, totalBytes: record.totalBytes)
        }
        record.isCompleted = true
        record.closeHandle()
        recordsByID.removeValue(forKey: uploadId)
        if !record.fingerprint.isEmpty && idByFingerprint[record.fingerprint] == uploadId {
            idByFingerprint.removeValue(forKey: record.fingerprint)
        }
        return .ready(url: record.tempFileURL, fileName: record.fileName, totalBytes: record.totalBytes)
    }

    @discardableResult
    func cancel(uploadId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let record = recordsByID.removeValue(forKey: uploadId) else { return false }
        record.isCancelled = true
        record.closeHandle()
        if !record.fingerprint.isEmpty && idByFingerprint[record.fingerprint] == uploadId {
            idByFingerprint.removeValue(forKey: record.fingerprint)
        }
        try? FileManager.default.removeItem(at: record.tempFileURL)
        return true
    }

    func cancelAll() {
        lock.lock()
        defer { lock.unlock() }
        for record in recordsByID.values {
            record.isCancelled = true
            record.closeHandle()
            try? FileManager.default.removeItem(at: record.tempFileURL)
        }
        recordsByID.removeAll()
        idByFingerprint.removeAll()
    }

    private func cleanupStaleLocked(now: Date) {
        let expiredIDs = recordsByID.values
            .filter { now.timeIntervalSince($0.lastActivityAt) > staleInterval }
            .map(\.id)
        for id in expiredIDs {
            if let rec = recordsByID.removeValue(forKey: id) {
                rec.closeHandle()
                if !rec.fingerprint.isEmpty && idByFingerprint[rec.fingerprint] == id {
                    idByFingerprint.removeValue(forKey: rec.fingerprint)
                }
                try? FileManager.default.removeItem(at: rec.tempFileURL)
            }
        }
    }
}

// MARK: - WiFiTransferServer

@Observable
final class WiFiTransferServer {
    private(set) var isRunning = false
    private(set) var serverURLString = ""
    private(set) var statusError: String?
    private(set) var activeTransfer: WiFiActiveTransfer?
    private(set) var uploadedLogs: [WiFiUploadedFile] = []

    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.easylib.wifi-listener", qos: .userInitiated)
    private let sessionRegistryLock = NSLock()
    private var activeSessions: [ObjectIdentifier: HTTPConnectionSession] = [:]
    private let chunkManager = ChunkedUploadManager()
    private let port: UInt16
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    private var onFileReceived: ((URL, String) async -> (Bool, String))?
    private var onBackupRequested: (() async throws -> (fileName: String, data: Data))?

    init(port: UInt16 = 8089) {
        self.port = port
    }

    func start(
        onFileReceived: @escaping (URL, String) async -> (Bool, String),
        onBackupRequested: (() async throws -> (fileName: String, data: Data))? = nil
    ) {
        stop()
        self.onFileReceived = onFileReceived
        self.onBackupRequested = onBackupRequested
        self.statusError = nil
        self.activeTransfer = nil

        do {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            tcpOptions.enableKeepalive = true
            tcpOptions.keepaliveIdle = 15
            tcpOptions.keepaliveInterval = 5
            tcpOptions.keepaliveCount = 3

            let parameters = NWParameters(tls: nil, tcp: tcpOptions)
            parameters.allowLocalEndpointReuse = true
            // Disable AWDL peer-to-peer radio hopping so standard LAN Wi-Fi sustains full throughput.
            parameters.includePeerToPeer = false

            let listener = try NWListener(using: parameters, on: nwPort)
            listener.service = NWListener.Service(name: "EasyLib", type: "_http._tcp")
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self.isRunning = true
                        let actualPort = listener.port?.rawValue ?? self.port
                        let ip = Self.localWiFiIPAddress() ?? "127.0.0.1"
                        self.serverURLString = "http://\(ip):\(actualPort)"
                        self.statusError = nil
                    case .failed(let error):
                        self.isRunning = false
                        self.statusError = "服务启动失败：\(error.localizedDescription)"
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            listener.start(queue: listenerQueue)
        } catch {
            statusError = "无法创建局域网监听：\(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil

        sessionRegistryLock.lock()
        let sessions = Array(activeSessions.values)
        activeSessions.removeAll()
        sessionRegistryLock.unlock()

        for session in sessions {
            session.cancel()
        }
        chunkManager.cancelAll()
        endBackgroundKeepAlive()

        isRunning = false
        serverURLString = ""
        activeTransfer = nil
    }

    @MainActor
    func cancelActiveTransfer() {
        if let uploadId = activeTransfer?.uploadId {
            chunkManager.cancel(uploadId: uploadId)
        } else {
            chunkManager.cancelAll()
        }
        activeTransfer = nil
        endBackgroundKeepAlive()
    }

    private func beginBackgroundKeepAlive() {
        Task { @MainActor [weak self] in
            guard let self, self.backgroundTaskID == .invalid else { return }
            self.backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "EasyLibWiFiTransfer") { [weak self] in
                Task { @MainActor in
                    self?.endBackgroundKeepAlive()
                }
            }
        }
    }

    private func endBackgroundKeepAlive() {
        Task { @MainActor [weak self] in
            guard let self, self.backgroundTaskID != .invalid else { return }
            UIApplication.shared.endBackgroundTask(self.backgroundTaskID)
            self.backgroundTaskID = .invalid
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        let connQueue = DispatchQueue(
            label: "com.easylib.wifi-conn.\(UUID().uuidString.prefix(8))",
            qos: .userInitiated
        )
        let session = HTTPConnectionSession(
            connection: connection,
            queue: connQueue,
            chunkManager: chunkManager,
            onProgress: { [weak self] transfer in
                guard let self else { return }
                if transfer != nil {
                    self.beginBackgroundKeepAlive()
                } else {
                    self.endBackgroundKeepAlive()
                }
                Task { @MainActor in
                    self.activeTransfer = transfer
                }
            },
            onUploadComplete: { [weak self] tempURL, fileName, fileSize in
                guard let self, let handler = self.onFileReceived else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return (false, "服务未就绪")
                }
                await MainActor.run {
                    self.activeTransfer = WiFiActiveTransfer(
                        uploadId: nil,
                        fileName: fileName,
                        receivedBytes: fileSize,
                        totalBytes: max(fileSize, 1),
                        phase: fileName.lowercased().hasSuffix(".json") ? "正在恢复备份数据" : "手机解析入库中",
                        bytesPerSecond: 0
                    )
                }
                let result = await handler(tempURL, fileName)
                await MainActor.run {
                    self.activeTransfer = nil
                    self.uploadedLogs.insert(
                        WiFiUploadedFile(
                            fileName: fileName,
                            fileSize: fileSize,
                            statusMessage: result.1,
                            succeeded: result.0,
                            timestamp: Date()
                        ),
                        at: 0
                    )
                }
                self.endBackgroundKeepAlive()
                try? FileManager.default.removeItem(at: tempURL)
                return result
            },
            onBackupDownload: { [weak self] in
                guard let self, let provider = self.onBackupRequested else { return nil }
                return try await provider()
            },
            onFinished: { [weak self] finishedSession in
                guard let self else { return }
                self.sessionRegistryLock.lock()
                self.activeSessions.removeValue(forKey: ObjectIdentifier(finishedSession))
                self.sessionRegistryLock.unlock()
            }
        )

        sessionRegistryLock.lock()
        activeSessions[ObjectIdentifier(session)] = session
        sessionRegistryLock.unlock()

        session.start()
    }

    static func localWiFiIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackIP: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback && addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = getnameinfo(
                    interface.ifa_addr,
                    socklen_t(interface.ifa_addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if rc == 0 {
                    let address = String(cString: hostname)
                    if name == "en0" {
                        return address
                    }
                    if name.hasPrefix("en") && !address.hasPrefix("169.254.") {
                        fallbackIP = address
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return fallbackIP
    }
}

// MARK: - HTTP/1.1 Keep-Alive + Streaming Connection Session

private final class HTTPConnectionSession {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let chunkManager: ChunkedUploadManager
    private let onProgress: (WiFiActiveTransfer?) -> Void
    private let onUploadComplete: (URL, String, Int64) async -> (Bool, String)
    private let onBackupDownload: () async throws -> (fileName: String, data: Data)?
    private let onFinished: (HTTPConnectionSession) -> Void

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

    // Body handling mode for current request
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
        chunkManager: ChunkedUploadManager,
        onProgress: @escaping (WiFiActiveTransfer?) -> Void,
        onUploadComplete: @escaping (URL, String, Int64) async -> (Bool, String),
        onBackupDownload: @escaping () async throws -> (fileName: String, data: Data)?,
        onFinished: @escaping (HTTPConnectionSession) -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.chunkManager = chunkManager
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

    /// Returns true if we should continue reading the request body; false if response has been dispatched.
    private func beginRequestRoute() -> Bool {
        if method == "OPTIONS" {
            sendBinaryResponse(status: "204 No Content", contentType: "text/plain; charset=utf-8", data: Data())
            return false
        }

        // Health ping (fast keep-alive)
        if method == "GET" && routePath == "/health" {
            sendJSON(status: "200 OK", object: ["ok": true, "protocol": "chunked-v2"])
            return false
        }

        if method == "GET" && routePath == "/favicon.ico" {
            sendBinaryResponse(status: "204 No Content", contentType: "image/x-icon", data: Data())
            return false
        }

        // Backup download
        if method == "GET" && routePath.hasPrefix("/backup") {
            isProcessingAsyncRequest = true
            Task {
                do {
                    if let payload = try await onBackupDownload() {
                        queue.async {
                            self.sendBinaryResponse(
                                status: "200 OK",
                                contentType: "application/json; charset=utf-8",
                                data: payload.data,
                                extraHeaders: ["Content-Disposition: attachment; filename=\"\(payload.fileName)\""]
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

        // Web UI landing page
        if method == "GET" && (routePath == "/" || routePath == "/index.html") {
            sendResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Self.uploadPageHTML)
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
        if method == "POST", let uploadId = extractUploadID(from: routePath, suffix: "/complete") {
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

        // Legacy single-shot upload (kept 100% compatible with curl / existing unit tests)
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
            let fileName = rawName.removingPercentEncoding ?? rawName
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("easylib-upload-\(UUID().uuidString)")
            guard FileManager.default.createFile(atPath: tempURL.path, contents: nil),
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
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, PUT, DELETE, OPTIONS",
            "Access-Control-Allow-Headers: X-Filename, Content-Type",
            "Cache-Control: no-store",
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

    // MARK: - Modern Resumable Chunked Web Client UI

    private static let uploadPageHTML = #"""
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <meta name="color-scheme" content="light dark" />
      <title>轻阅 EasyLib · Wi-Fi 传书</title>
      <style>
        :root {
          --bg: #F4F6FA;
          --card: #FFFFFF;
          --surface: #F7F8FB;
          --surface-2: #EEF1F7;
          --text: #181C24;
          --muted: #646D7A;
          --subtle: #8C95A3;
          --border: #E5E9F0;
          --accent: #1B87F5;
          --accent-hover: #1373D9;
          --accent-soft: rgba(27, 135, 245, 0.10);
          --ok: #16A34A;
          --ok-soft: rgba(22, 163, 74, 0.12);
          --warn: #D97706;
          --warn-soft: rgba(217, 119, 6, 0.12);
          --err: #DC2626;
          --err-soft: rgba(220, 38, 38, 0.10);
          --shadow: 0 14px 36px rgba(15, 23, 42, 0.08);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #111318;
            --card: #1A1D24;
            --surface: #222630;
            --surface-2: #2B303C;
            --text: #F2F5FA;
            --muted: #A4AEBE;
            --subtle: #7B8596;
            --border: #2C313D;
            --accent: #4DA3FF;
            --accent-hover: #6EB5FF;
            --accent-soft: rgba(77, 163, 255, 0.14);
            --ok: #22C55E;
            --ok-soft: rgba(34, 197, 94, 0.15);
            --warn: #F59E0B;
            --warn-soft: rgba(245, 158, 11, 0.15);
            --err: #F87171;
            --err-soft: rgba(248, 113, 113, 0.14);
            --shadow: 0 18px 44px rgba(0, 0, 0, 0.42);
          }
        }
        * { box-sizing: border-box; }
        body {
          margin: 0;
          font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "SF Pro Text", "Helvetica Neue", sans-serif;
          background: var(--bg);
          color: var(--text);
          min-height: 100vh;
          display: flex;
          align-items: flex-start;
          justify-content: center;
          padding: 32px 18px 48px;
          -webkit-font-smoothing: antialiased;
        }
        .card {
          width: 100%;
          max-width: 660px;
          background: var(--card);
          border: 1px solid var(--border);
          border-radius: 22px;
          padding: 28px;
          box-shadow: var(--shadow);
        }
        .header {
          display: flex;
          align-items: flex-start;
          justify-content: space-between;
          gap: 12px;
          margin-bottom: 10px;
        }
        h1 { margin: 0; font-size: 22px; letter-spacing: -0.02em; }
        .conn-pill {
          display: inline-flex;
          align-items: center;
          gap: 6px;
          padding: 5px 10px;
          border-radius: 999px;
          font-size: 12px;
          font-weight: 600;
          background: var(--ok-soft);
          color: var(--ok);
          white-space: nowrap;
        }
        .conn-pill.offline {
          background: var(--err-soft);
          color: var(--err);
        }
        .conn-dot {
          width: 7px;
          height: 7px;
          border-radius: 50%;
          background: currentColor;
        }
        .sub {
          color: var(--muted);
          font-size: 13.5px;
          line-height: 1.55;
          margin: 0 0 18px;
        }
        .backup-bar {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 12px;
          padding: 11px 14px;
          margin-bottom: 18px;
          border-radius: 12px;
          background: var(--surface);
          border: 1px solid var(--border);
          font-size: 13px;
          color: var(--muted);
        }
        .backup-link {
          display: inline-flex;
          align-items: center;
          gap: 5px;
          text-decoration: none;
          padding: 6px 12px;
          border-radius: 8px;
          background: var(--accent);
          color: #FFFFFF;
          font-weight: 600;
          font-size: 12px;
          white-space: nowrap;
          transition: background 0.15s ease;
        }
        .backup-link:hover { background: var(--accent-hover); }
        .dropzone {
          border: 2px dashed var(--accent);
          border-radius: 16px;
          padding: 34px 20px;
          text-align: center;
          background: var(--accent-soft);
          cursor: pointer;
          transition: transform 0.18s ease, background 0.18s ease, border-color 0.18s ease;
        }
        .dropzone.dragover {
          transform: scale(1.01);
          background: rgba(27, 135, 245, 0.18);
        }
        .dropzone .icon { font-size: 36px; margin-bottom: 8px; }
        .dropzone .title { font-weight: 600; font-size: 15.5px; color: var(--accent); }
        .dropzone .hint { font-size: 12.5px; color: var(--muted); margin-top: 6px; }
        #fileInput { display: none; }

        .summary-bar {
          display: none;
          margin-top: 18px;
          padding: 12px 14px;
          border-radius: 12px;
          background: var(--surface);
          border: 1px solid var(--border);
          align-items: center;
          justify-content: space-between;
          gap: 12px;
          flex-wrap: wrap;
        }
        .summary-bar.show { display: flex; }
        .summary-text { font-size: 12.5px; color: var(--muted); font-variant-numeric: tabular-nums; }
        .summary-text strong { color: var(--text); }
        .summary-actions { display: flex; gap: 8px; }

        .list { margin-top: 14px; display: flex; flex-direction: column; gap: 10px; }
        .item {
          padding: 13px 15px;
          border-radius: 14px;
          background: var(--surface);
          border: 1px solid var(--border);
          display: flex;
          flex-direction: column;
          gap: 8px;
          transition: border-color 0.15s ease;
        }
        .item.active { border-color: var(--accent); }
        .row-top {
          display: flex;
          justify-content: space-between;
          align-items: flex-start;
          gap: 10px;
        }
        .file-head {
          display: flex;
          align-items: flex-start;
          gap: 10px;
          min-width: 0;
          flex: 1;
        }
        .ext-badge {
          font-size: 10px;
          font-weight: 700;
          letter-spacing: 0.04em;
          padding: 3px 6px;
          border-radius: 6px;
          color: #fff;
          background: #64748B;
          margin-top: 2px;
          flex-shrink: 0;
        }
        .ext-epub { background: #2563EB; }
        .ext-pdf { background: #DC2626; }
        .ext-txt { background: #059669; }
        .ext-json { background: #7C3AED; }
        .meta { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 3px; }
        .name {
          font-size: 14px;
          font-weight: 600;
          color: var(--text);
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
        }
        .size-line {
          font-size: 12px;
          color: var(--subtle);
          font-variant-numeric: tabular-nums;
          display: flex;
          align-items: center;
          flex-wrap: wrap;
          gap: 6px;
        }
        .speed-tag {
          color: var(--accent);
          font-weight: 600;
        }
        .actions {
          display: flex;
          align-items: center;
          gap: 6px;
          flex-shrink: 0;
        }
        .status {
          font-size: 12.5px;
          font-weight: 600;
          white-space: nowrap;
          font-variant-numeric: tabular-nums;
        }
        .status.ok { color: var(--ok); }
        .status.err { color: var(--err); }
        .status.cancel { color: var(--subtle); }
        .status.paused { color: var(--warn); }
        .status.loading { color: var(--accent); }
        .btn {
          border: none;
          border-radius: 8px;
          padding: 5px 10px;
          font-size: 12px;
          font-weight: 600;
          cursor: pointer;
          font-family: inherit;
          transition: opacity 0.15s ease, background 0.15s ease;
        }
        .btn:disabled { opacity: 0.45; cursor: not-allowed; }
        .btn-ghost { background: var(--surface-2); color: var(--muted); }
        .btn-ghost:hover { color: var(--text); }
        .btn-primary { background: var(--accent-soft); color: var(--accent); }
        .btn-primary:hover { background: rgba(27, 135, 245, 0.2); }
        .bar-bg {
          height: 5px;
          border-radius: 3px;
          background: var(--surface-2);
          overflow: hidden;
        }
        .bar-fill {
          height: 100%;
          width: 0%;
          background: var(--accent);
          transition: width 0.12s linear;
        }
        .bar-fill.ok { background: var(--ok); }
        .bar-fill.err { background: var(--err); }
        .bar-fill.paused { background: var(--warn); }
        .bar-fill.cancel { background: var(--subtle); }
        .reason {
          font-size: 12px;
          line-height: 1.5;
          padding: 8px 10px;
          border-radius: 8px;
          background: var(--err-soft);
          color: var(--err);
          display: none;
        }
        .reason.show { display: block; }
        @media (max-width: 560px) {
          .card { padding: 20px 16px; }
          .backup-bar { flex-direction: column; align-items: stretch; }
          .backup-link { justify-content: center; }
        }
      </style>
    </head>
    <body>
      <div class="card">
        <div class="header">
          <h1>轻阅 EasyLib · Wi-Fi 传书</h1>
          <div id="connPill" class="conn-pill">
            <span class="conn-dot"></span>
            <span id="connText">局域网直连</span>
          </div>
        </div>
        <p class="sub">采用高速分片与断点续传协议，支持大体积 PDF / EPUB / TXT 稳定导入，也支持拖入 .json 备份自动恢复进度与笔记。</p>
        <div class="backup-bar">
          <span>需要将手机的阅读进度、笔记与速记备份到电脑？</span>
          <a class="backup-link" href="/backup">⬇ 下载备份 (.json)</a>
        </div>
        <div id="dropzone" class="dropzone">
          <div class="icon">📚</div>
          <div class="title">点击选择文件 或 拖拽文件到此处</div>
          <div class="hint">支持多选与断点续传 · EPUB / PDF / TXT / 备份 JSON</div>
        </div>
        <input id="fileInput" type="file" multiple accept=".epub,.pdf,.txt,.json" />

        <div id="summaryBar" class="summary-bar">
          <div id="summaryText" class="summary-text"></div>
          <div class="summary-actions">
            <button id="retryAllBtn" class="btn btn-primary" style="display:none;">重试失败</button>
            <button id="clearDoneBtn" class="btn btn-ghost" style="display:none;">清理已完成</button>
          </div>
        </div>

        <div id="list" class="list"></div>
      </div>

      <script>
        const dropzone = document.getElementById('dropzone');
        const input = document.getElementById('fileInput');
        const listEl = document.getElementById('list');
        const summaryBar = document.getElementById('summaryBar');
        const summaryText = document.getElementById('summaryText');
        const retryAllBtn = document.getElementById('retryAllBtn');
        const clearDoneBtn = document.getElementById('clearDoneBtn');
        const connPill = document.getElementById('connPill');
        const connText = document.getElementById('connText');

        const tasks = [];
        const queue = [];
        let isRunningQueue = false;
        let isServerOnline = true;

        // Heartbeat health check every 5s
        async function pingHealth() {
          const ctrl = new AbortController();
          const timer = setTimeout(() => ctrl.abort(), 3500);
          const t0 = performance.now();
          try {
            const res = await fetch('/health', { cache: 'no-store', signal: ctrl.signal });
            if (res.ok) {
              const rtt = Math.max(1, Math.round(performance.now() - t0));
              isServerOnline = true;
              connPill.classList.remove('offline');
              connText.textContent = '已连接 · ' + rtt + 'ms';
            } else {
              throw new Error('HTTP ' + res.status);
            }
          } catch {
            isServerOnline = false;
            connPill.classList.add('offline');
            connText.textContent = '连接断开（请保持手机在传书页）';
          } finally {
            clearTimeout(timer);
          }
        }
        pingHealth();
        setInterval(pingHealth, 5000);

        dropzone.addEventListener('click', () => input.click());
        dropzone.addEventListener('dragover', (e) => { e.preventDefault(); dropzone.classList.add('dragover'); });
        dropzone.addEventListener('dragleave', () => dropzone.classList.remove('dragover'));
        dropzone.addEventListener('drop', (e) => {
          e.preventDefault();
          dropzone.classList.remove('dragover');
          enqueueFiles(e.dataTransfer.files);
        });
        input.addEventListener('change', (e) => {
          enqueueFiles(e.target.files);
          input.value = '';
        });

        retryAllBtn.addEventListener('click', () => {
          for (const t of tasks) {
            if (t.state === 'failed' || t.state === 'cancelled' || t.state === 'paused') {
              resumeOrRetryTask(t);
            }
          }
        });

        clearDoneBtn.addEventListener('click', () => {
          for (let i = tasks.length - 1; i >= 0; i--) {
            if (tasks[i].state === 'done' || tasks[i].state === 'cancelled') {
              tasks[i].row.remove();
              tasks.splice(i, 1);
            }
          }
          updateSummary();
        });

        function formatBytes(bytes) {
          if (!bytes || bytes <= 0) return '0 B';
          if (bytes < 1024) return bytes + ' B';
          if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
          if (bytes < 1024 * 1024 * 1024) return (bytes / (1024 * 1024)).toFixed(2) + ' MB';
          return (bytes / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
        }

        function formatSpeed(bps) {
          if (!bps || bps < 1024) return '';
          if (bps >= 1024 * 1024) return (bps / (1024 * 1024)).toFixed(1) + ' MB/s';
          return Math.round(bps / 1024) + ' KB/s';
        }

        function formatETA(remBytes, bps) {
          if (!bps || bps < 1024 || remBytes <= 0) return '';
          const sec = Math.ceil(remBytes / bps);
          if (sec < 1) return '即将完成';
          if (sec < 60) return '剩余 ' + sec + ' 秒';
          return '剩余 ' + Math.floor(sec / 60) + ' 分 ' + (sec % 60) + ' 秒';
        }

        function pickChunkSize(fileSize) {
          if (fileSize <= 4 * 1024 * 1024) return fileSize;
          if (fileSize <= 40 * 1024 * 1024) return 2 * 1024 * 1024;
          return 4 * 1024 * 1024;
        }

        function fileExt(name) {
          const idx = name.lastIndexOf('.');
          return idx >= 0 ? name.slice(idx + 1).toLowerCase() : 'file';
        }

        function fileFingerprint(file) {
          return file.name + '|' + file.size + '|' + (file.lastModified || 0);
        }

        function updateSummary() {
          if (tasks.length === 0) {
            summaryBar.classList.remove('show');
            return;
          }
          summaryBar.classList.add('show');
          const done = tasks.filter(t => t.state === 'done').length;
          const failed = tasks.filter(t => t.state === 'failed').length;
          const active = tasks.find(t => t.state === 'uploading' || t.state === 'importing');
          const parts = ['共 <strong>' + tasks.length + '</strong> 个文件', '已完成 <strong>' + done + '</strong>'];
          if (failed > 0) parts.push('失败 <strong style="color:var(--err)">' + failed + '</strong>');
          if (active && active.speedEMA > 1024) {
            parts.push('<span class="speed-tag">' + formatSpeed(active.speedEMA) + '</span>');
          }
          summaryText.innerHTML = parts.join(' · ');
          retryAllBtn.style.display = failed > 0 ? 'inline-block' : 'none';
          const clearable = tasks.some(t => t.state === 'done' || t.state === 'cancelled');
          clearDoneBtn.style.display = clearable ? 'inline-block' : 'none';
        }

        function createTask(file) {
          const row = document.createElement('div');
          row.className = 'item';

          const ext = fileExt(file.name);
          const extClass = ['epub', 'pdf', 'txt', 'json'].includes(ext) ? ('ext-' + ext) : '';

          row.innerHTML = `
            <div class="row-top">
              <div class="file-head">
                <span class="ext-badge ${extClass}">${ext.toUpperCase().slice(0, 4)}</span>
                <div class="meta">
                  <div class="name"></div>
                  <div class="size-line"></div>
                </div>
              </div>
              <div class="actions">
                <span class="status loading">等待上传</span>
                <button class="btn btn-ghost btn-pause">暂停</button>
                <button class="btn btn-primary btn-resume" style="display:none;">继续</button>
                <button class="btn btn-ghost btn-cancel">取消</button>
              </div>
            </div>
            <div class="bar-bg"><div class="bar-fill"></div></div>
            <div class="reason"></div>
          `;

          const nameEl = row.querySelector('.name');
          nameEl.title = file.name;
          nameEl.textContent = file.name;

          const sizeLine = row.querySelector('.size-line');
          sizeLine.textContent = '大小：' + formatBytes(file.size);

          const statusEl = row.querySelector('.status');
          const pauseBtn = row.querySelector('.btn-pause');
          const resumeBtn = row.querySelector('.btn-resume');
          const cancelBtn = row.querySelector('.btn-cancel');
          const barFill = row.querySelector('.bar-fill');
          const reasonEl = row.querySelector('.reason');

          listEl.prepend(row);

          const task = {
            file,
            fingerprint: fileFingerprint(file),
            chunkSize: pickChunkSize(file.size),
            uploadId: null,
            uploadedOffset: 0,
            speedEMA: 0,
            state: 'queued', // queued | uploading | paused | importing | done | failed | cancelled
            activeAbort: null,
            row,
            sizeLine,
            statusEl,
            pauseBtn,
            resumeBtn,
            cancelBtn,
            barFill,
            reasonEl
          };

          pauseBtn.addEventListener('click', () => {
            if (task.state === 'uploading' || task.state === 'queued') {
              task.state = 'paused';
              if (task.activeAbort) task.activeAbort();
              const idx = queue.indexOf(task);
              if (idx >= 0) queue.splice(idx, 1);
              renderTaskState(task);
            }
          });

          resumeBtn.addEventListener('click', () => {
            resumeOrRetryTask(task);
          });

          cancelBtn.addEventListener('click', async () => {
            const oldUploadId = task.uploadId;
            task.state = 'cancelled';
            task.uploadId = null;
            task.uploadedOffset = 0;
            if (task.activeAbort) task.activeAbort();
            const idx = queue.indexOf(task);
            if (idx >= 0) queue.splice(idx, 1);
            renderTaskState(task);
            if (oldUploadId) {
              try { await fetch('/api/uploads/' + encodeURIComponent(oldUploadId), { method: 'DELETE' }); } catch {}
            }
          });

          tasks.unshift(task);
          updateSummary();
          return task;
        }

        function renderTaskState(task, detailMsg) {
          task.row.classList.toggle('active', task.state === 'uploading' || task.state === 'importing');
          task.reasonEl.className = 'reason';
          task.reasonEl.textContent = '';

          const pct = task.file.size > 0
            ? Math.min(Math.round((task.uploadedOffset / task.file.size) * 100), 100)
            : 0;

          switch (task.state) {
            case 'queued':
              task.statusEl.className = 'status loading';
              task.statusEl.textContent = task.uploadedOffset > 0 ? ('等待续传 ' + pct + '%') : '等待上传';
              task.barFill.className = 'bar-fill';
              task.barFill.style.width = pct + '%';
              task.pauseBtn.style.display = 'inline-block';
              task.resumeBtn.style.display = 'none';
              task.cancelBtn.style.display = 'inline-block';
              break;
            case 'uploading':
              task.statusEl.className = 'status loading';
              task.statusEl.textContent = detailMsg || ('上传中 ' + pct + '%');
              task.barFill.className = 'bar-fill';
              task.barFill.style.width = pct + '%';
              task.pauseBtn.style.display = 'inline-block';
              task.resumeBtn.style.display = 'none';
              task.cancelBtn.style.display = 'inline-block';
              break;
            case 'paused':
              task.statusEl.className = 'status paused';
              task.statusEl.textContent = '已暂停 ' + pct + '%';
              task.barFill.className = 'bar-fill paused';
              task.barFill.style.width = pct + '%';
              task.pauseBtn.style.display = 'none';
              task.resumeBtn.textContent = '继续';
              task.resumeBtn.style.display = 'inline-block';
              task.cancelBtn.style.display = 'inline-block';
              break;
            case 'importing':
              task.statusEl.className = 'status loading';
              task.statusEl.textContent = '手机解析入库中…';
              task.barFill.className = 'bar-fill';
              task.barFill.style.width = '100%';
              task.pauseBtn.style.display = 'none';
              task.resumeBtn.style.display = 'none';
              task.cancelBtn.style.display = 'none';
              break;
            case 'done':
              task.statusEl.className = 'status ok';
              task.statusEl.textContent = detailMsg || '已导入';
              task.barFill.className = 'bar-fill ok';
              task.barFill.style.width = '100%';
              task.sizeLine.textContent = '大小：' + formatBytes(task.file.size);
              task.pauseBtn.style.display = 'none';
              task.resumeBtn.style.display = 'none';
              task.cancelBtn.style.display = 'none';
              break;
            case 'failed':
              task.statusEl.className = 'status err';
              task.statusEl.textContent = task.uploadedOffset > 0 ? ('中断于 ' + pct + '%') : '上传失败';
              task.barFill.className = 'bar-fill err';
              task.pauseBtn.style.display = 'none';
              task.resumeBtn.textContent = task.uploadedOffset > 0 ? '断点续传' : '重试';
              task.resumeBtn.style.display = 'inline-block';
              task.cancelBtn.style.display = 'inline-block';
              if (detailMsg) {
                task.reasonEl.textContent = '失败原因：' + detailMsg;
                task.reasonEl.className = 'reason show';
              }
              break;
            case 'cancelled':
              task.statusEl.className = 'status cancel';
              task.statusEl.textContent = '已取消';
              task.barFill.className = 'bar-fill cancel';
              task.barFill.style.width = '0%';
              task.sizeLine.textContent = '大小：' + formatBytes(task.file.size);
              task.pauseBtn.style.display = 'none';
              task.resumeBtn.textContent = '重新上传';
              task.resumeBtn.style.display = 'inline-block';
              task.cancelBtn.style.display = 'none';
              break;
          }
          updateSummary();
        }

        function resumeOrRetryTask(task) {
          if (task.state === 'uploading' || task.state === 'importing' || task.state === 'queued') return;
          task.state = 'queued';
          task.speedEMA = 0;
          renderTaskState(task);
          queue.push(task);
          runQueue();
        }

        function enqueueFiles(fileList) {
          for (const file of Array.from(fileList)) {
            const task = createTask(file);
            if (file.size === 0) {
              task.state = 'failed';
              renderTaskState(task, '文件为空（0 字节），无法导入');
              continue;
            }
            queue.push(task);
          }
          runQueue();
        }

        async function runQueue() {
          if (isRunningQueue) return;
          isRunningQueue = true;
          while (queue.length > 0) {
            const task = queue.shift();
            if (task.state !== 'queued') continue;
            await uploadTaskResumable(task);
          }
          isRunningQueue = false;
          updateSummary();
        }

        function sleep(ms) {
          return new Promise(r => setTimeout(r, ms));
        }

        async function apiJson(url, options = {}, timeoutMs = 15000) {
          const ctrl = new AbortController();
          const timer = setTimeout(() => ctrl.abort(), timeoutMs);
          try {
            const res = await fetch(url, { ...options, signal: ctrl.signal });
            let data = {};
            try { data = await res.json(); } catch {}
            return { ok: res.ok, status: res.status, data };
          } finally {
            clearTimeout(timer);
          }
        }

        function sendChunkWithWatchdog(task, offset, blob) {
          return new Promise((resolve, reject) => {
            const xhr = new XMLHttpRequest();
            const url = '/api/uploads/' + encodeURIComponent(task.uploadId) + '/chunk?offset=' + offset;
            xhr.open('PUT', url, true);
            xhr.setRequestHeader('Content-Type', 'application/octet-stream');

            let settled = false;
            let lastActivity = Date.now();
            let lastLoaded = 0;
            let lastTickAt = performance.now();

            const watchdog = setInterval(() => {
              if (Date.now() - lastActivity > 14000) {
                finishReject(new Error('STALL_TIMEOUT'));
                try { xhr.abort(); } catch {}
              }
            }, 1000);

            function cleanup() {
              clearInterval(watchdog);
              if (task.activeAbort === abortFn) task.activeAbort = null;
            }

            function finishResolve(val) {
              if (settled) return;
              settled = true;
              cleanup();
              resolve(val);
            }

            function finishReject(err) {
              if (settled) return;
              settled = true;
              cleanup();
              reject(err);
            }

            const abortFn = () => {
              try { xhr.abort(); } catch {}
              finishReject(new Error('USER_ABORT'));
            };
            task.activeAbort = abortFn;

            xhr.upload.onprogress = (e) => {
              lastActivity = Date.now();
              const now = performance.now();
              const deltaBytes = Math.max(e.loaded - lastLoaded, 0);
              const dt = (now - lastTickAt) / 1000;
              if (dt >= 0.15 && deltaBytes > 0) {
                const inst = deltaBytes / dt;
                task.speedEMA = task.speedEMA > 0 ? (task.speedEMA * 0.65 + inst * 0.35) : inst;
                lastLoaded = e.loaded;
                lastTickAt = now;
              }
              const approxTotal = Math.min(offset + e.loaded, task.file.size);
              const pct = Math.min(Math.round((approxTotal / task.file.size) * 100), 99);
              task.barFill.style.width = pct + '%';
              task.statusEl.textContent = '上传中 ' + pct + '%';
              const spd = formatSpeed(task.speedEMA);
              const eta = formatETA(task.file.size - approxTotal, task.speedEMA);
              const extra = [spd ? '<span class="speed-tag">' + spd + '</span>' : '', eta].filter(Boolean).join(' · ');
              task.sizeLine.innerHTML = formatBytes(approxTotal) + ' / ' + formatBytes(task.file.size) + ' (' + pct + '%)' + (extra ? ' · ' + extra : '');
              updateSummary();
            };

            xhr.onload = () => {
              let data = {};
              try { data = JSON.parse(xhr.responseText); } catch {}
              if (xhr.status >= 200 && xhr.status < 300 && data.ok) {
                finishResolve(data);
              } else {
                const msg = data.message || ('HTTP ' + xhr.status);
                const err = new Error(msg);
                err.httpStatus = xhr.status;
                finishReject(err);
              }
            };

            xhr.onerror = () => finishReject(new Error('NETWORK_ERROR'));
            xhr.onabort = () => finishReject(new Error('USER_ABORT'));
            xhr.send(blob);
          });
        }

        async function uploadTaskResumable(task) {
          task.state = 'uploading';
          renderTaskState(task);

          // Step 1: Init or resume upload session on phone
          let initRes;
          try {
            initRes = await apiJson('/api/uploads/init', {
              method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({
                fileName: task.file.name,
                fileSize: task.file.size,
                fingerprint: task.fingerprint,
                chunkSize: task.chunkSize
              })
            }, 15000);
          } catch (e) {
            if (task.state === 'uploading') {
              task.state = 'failed';
              renderTaskState(task, '无法连接手机服务，请确认同一 Wi-Fi 且未开启局域网代理');
            }
            return;
          }

          if (!initRes.ok || !initRes.data.ok) {
            if (task.state === 'uploading') {
              task.state = 'failed';
              renderTaskState(task, initRes.data.message || ('初始化失败（HTTP ' + initRes.status + '）'));
            }
            return;
          }

          task.uploadId = initRes.data.uploadId;
          task.uploadedOffset = Number(initRes.data.uploadedOffset || 0);
          task.chunkSize = Number(initRes.data.chunkSize || task.chunkSize);

          if (task.uploadedOffset > 0) {
            const pct = Math.min(Math.round((task.uploadedOffset / task.file.size) * 100), 99);
            task.barFill.style.width = pct + '%';
            task.statusEl.textContent = '断点续传 ' + pct + '%';
          }

          // Step 2: Stream chunks sequentially with automatic exponential backoff retries
          while (task.uploadedOffset < task.file.size) {
            if (task.state !== 'uploading') return;

            const start = task.uploadedOffset;
            const end = Math.min(start + task.chunkSize, task.file.size);
            const slice = task.file.slice(start, end);

            let chunkDone = false;
            const maxRetries = 3;
            let lastErr = null;

            for (let attempt = 0; attempt <= maxRetries; attempt++) {
              if (task.state !== 'uploading') return;
              try {
                const resp = await sendChunkWithWatchdog(task, start, slice);
                task.uploadedOffset = Math.max(Number(resp.receivedBytes || end), end);
                chunkDone = true;
                break;
              } catch (err) {
                if (task.state !== 'uploading' || err.message === 'USER_ABORT') {
                  return;
                }
                lastErr = err;
                if (err.httpStatus === 404) {
                  // Session gone on phone (e.g. restarted) -> reset offset to allow clean retry
                  task.uploadId = null;
                  task.uploadedOffset = 0;
                  break;
                }
                if (attempt < maxRetries) {
                  const delayMs = [500, 1500, 3000][attempt] || 3000;
                  task.statusEl.textContent = '网络波动，重连中 (' + (attempt + 1) + '/' + maxRetries + ')…';
                  await sleep(delayMs);
                  if (task.state !== 'uploading') return;
                  // Sync true persisted offset from phone before retrying
                  try {
                    const st = await apiJson('/api/uploads/' + encodeURIComponent(task.uploadId) + '/status', {}, 6000);
                    if (st.ok && st.data.ok && Number(st.data.receivedBytes) >= end) {
                      task.uploadedOffset = Number(st.data.receivedBytes);
                      chunkDone = true;
                      break;
                    }
                  } catch {}
                }
              }
            }

            if (!chunkDone) {
              if (task.state === 'uploading') {
                task.state = 'failed';
                const friendly = lastErr && lastErr.message === 'STALL_TIMEOUT'
                  ? '分片传输超时停滞，已保存当前断点，点击「断点续传」即可继续'
                  : (lastErr && lastErr.message === 'NETWORK_ERROR'
                    ? '局域网连接中断，请保持手机亮屏停留在传书页后点击「断点续传」'
                    : (lastErr ? lastErr.message : '未知传输错误'));
                renderTaskState(task, friendly);
              }
              return;
            }
          }

          if (task.state !== 'uploading') return;

          // Step 3: Finalize & trigger on-device book parsing/import
          task.state = 'importing';
          renderTaskState(task);
          try {
            const doneRes = await apiJson(
              '/api/uploads/' + encodeURIComponent(task.uploadId) + '/complete',
              { method: 'POST' },
              120000
            );
            if (doneRes.ok && doneRes.data.ok) {
              task.state = 'done';
              task.uploadId = null;
              renderTaskState(task, doneRes.data.message || '已导入书架');
            } else {
              task.state = 'failed';
              renderTaskState(task, doneRes.data.message || ('导入失败（HTTP ' + doneRes.status + '）'));
            }
          } catch {
            task.state = 'failed';
            renderTaskState(task, '手机解析入库超时或连接断开，请检查书架是否已出现该书');
          }
        }
      </script>
    </body>
    </html>
    """#
}
