import Foundation
import Network
import Observation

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
    let fileName: String
    let receivedBytes: Int64
    let totalBytes: Int64
    let phase: String

    var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(receivedBytes) / Double(totalBytes), 0), 1)
    }

    var summaryText: String {
        let recv = ByteCountFormatter.string(fromByteCount: receivedBytes, countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        let pct = Int((fraction * 100).rounded())
        return "\(phase) · \(pct)% (\(recv) / \(total))"
    }
}

@Observable
final class WiFiTransferServer {
    private(set) var isRunning = false
    private(set) var serverURLString = ""
    private(set) var statusError: String?
    private(set) var activeTransfer: WiFiActiveTransfer?
    private(set) var uploadedLogs: [WiFiUploadedFile] = []

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.easylib.wifi-server", qos: .userInitiated)
    private let port: UInt16 = 8089
    private var activeSessions: [ObjectIdentifier: HTTPConnectionSession] = [:]
    private var onFileReceived: ((URL, String) async -> (Bool, String))?
    private var onBackupRequested: (() async throws -> (fileName: String, data: Data))?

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
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.includePeerToPeer = true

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

            listener.start(queue: queue)
        } catch {
            statusError = "无法创建局域网监听：\(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        queue.async { [weak self] in
            guard let self else { return }
            for session in self.activeSessions.values {
                session.cancel()
            }
            self.activeSessions.removeAll()
        }
        isRunning = false
        serverURLString = ""
        activeTransfer = nil
    }

    private func handleConnection(_ connection: NWConnection) {
        let session = HTTPConnectionSession(
            connection: connection,
            queue: queue,
            onProgress: { [weak self] transfer in
                Task { @MainActor in
                    self?.activeTransfer = transfer
                }
            },
            onUpload: { [weak self] tempURL, fileName, fileSize in
                guard let self, let handler = self.onFileReceived else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return (false, "服务未就绪")
                }
                await MainActor.run {
                    self.activeTransfer = WiFiActiveTransfer(
                        fileName: fileName,
                        receivedBytes: fileSize,
                        totalBytes: max(fileSize, 1),
                        phase: fileName.lowercased().hasSuffix(".json") ? "正在恢复备份数据" : "手机解析入库中"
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
                try? FileManager.default.removeItem(at: tempURL)
                return result
            },
            onBackupDownload: { [weak self] in
                guard let self, let provider = self.onBackupRequested else { return nil }
                return try await provider()
            },
            onFinished: { [weak self] finishedSession in
                guard let self else { return }
                self.activeSessions.removeValue(forKey: ObjectIdentifier(finishedSession))
            }
        )

        activeSessions[ObjectIdentifier(session)] = session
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

private final class HTTPConnectionSession {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let onProgress: (WiFiActiveTransfer?) -> Void
    private let onUpload: (URL, String, Int64) async -> (Bool, String)
    private let onBackupDownload: () async throws -> (fileName: String, data: Data)?
    private let onFinished: (HTTPConnectionSession) -> Void

    private var headerBuffer = Data()
    private var headersParsed = false
    private var method = ""
    private var path = ""
    private var headers: [String: String] = [:]
    private var expectedContentLength: Int64 = 0
    private var receivedBodyBytes: Int64 = 0
    private var lastReportedPercent = -1
    private var decodedUploadName = "book.txt"
    private var tempFileURL: URL?
    private var fileHandle: FileHandle?
    private var hasFinalizedUpload = false
    private var isClosed = false

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        onProgress: @escaping (WiFiActiveTransfer?) -> Void,
        onUpload: @escaping (URL, String, Int64) async -> (Bool, String),
        onBackupDownload: @escaping () async throws -> (fileName: String, data: Data)?,
        onFinished: @escaping (HTTPConnectionSession) -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.onProgress = onProgress
        self.onUpload = onUpload
        self.onBackupDownload = onBackupDownload
        self.onFinished = onFinished
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled:
                if self.headersParsed && self.method == "POST" && !self.hasFinalizedUpload {
                    self.onProgress(nil)
                }
                self.finish(cleanupTemp: true)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveNextChunk()
    }

    func cancel() {
        finish(cleanupTemp: true)
    }

    private func receiveNextChunk() {
        guard !isClosed, !hasFinalizedUpload else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data, !data.isEmpty {
                self.processIncoming(data, isComplete: isComplete)
            } else if isComplete || error != nil {
                if self.headersParsed && self.method == "POST" && !self.hasFinalizedUpload {
                    if self.expectedContentLength == 0 || self.receivedBodyBytes >= self.expectedContentLength {
                        self.finalizeUpload()
                    } else {
                        self.onProgress(nil)
                        self.finish(cleanupTemp: true)
                    }
                } else {
                    self.finish(cleanupTemp: true)
                }
            } else {
                self.receiveNextChunk()
            }
        }
    }

    private func processIncoming(_ chunk: Data, isComplete: Bool) {
        if !headersParsed {
            headerBuffer.append(chunk)
            let delimiter = Data("\r\n\r\n".utf8)
            guard let range = headerBuffer.range(of: delimiter) else {
                if headerBuffer.count > 65536 {
                    sendResponse(status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: #"{"ok":false,"message":"请求头过大"}"#)
                    return
                }
                if isComplete {
                    finish(cleanupTemp: true)
                } else {
                    receiveNextChunk()
                }
                return
            }

            let headerData = headerBuffer.subdata(in: 0..<range.lowerBound)
            let remainder = headerBuffer.subdata(in: range.upperBound..<headerBuffer.count)
            headerBuffer.removeAll(keepingCapacity: false)

            parseHeaders(headerData)
            headersParsed = true

            if method == "OPTIONS" {
                sendResponse(status: "204 No Content", contentType: "text/plain; charset=utf-8", body: "")
                return
            }

            if method == "GET" {
                if path == "/health" {
                    sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: #"{"ok":true}"#)
                } else if path == "/favicon.ico" {
                    sendResponse(status: "204 No Content", contentType: "image/x-icon", body: "")
                } else if path.hasPrefix("/backup") {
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
                } else {
                    sendResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Self.uploadPageHTML)
                }
                return
            }

            if method == "POST", path.hasPrefix("/upload") {
                if headers["expect"]?.lowercased() == "100-continue" {
                    connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                }
                let rawName = headers["x-filename"] ?? "book.txt"
                decodedUploadName = rawName.removingPercentEncoding ?? rawName

                guard headers["content-length"] != nil else {
                    sendResponse(status: "411 Length Required", contentType: "application/json; charset=utf-8", body: #"{"ok":false,"message":"缺少 Content-Length 请求头"}"#)
                    return
                }
                if expectedContentLength <= 0 {
                    sendResponse(status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: #"{"ok":false,"message":"文件为空（0 字节），无法导入"}"#)
                    return
                }

                guard prepareTempFile() else {
                    sendResponse(status: "500 Internal Server Error", contentType: "application/json; charset=utf-8", body: #"{"ok":false,"message":"手机临时文件创建失败，请检查存储空间"}"#)
                    return
                }
                appendBody(remainder)
                if receivedBodyBytes >= expectedContentLength {
                    finalizeUpload()
                } else if isComplete {
                    onProgress(nil)
                    finish(cleanupTemp: true)
                } else {
                    receiveNextChunk()
                }
                return
            }

            sendResponse(status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: "Not Found")
        } else {
            appendBody(chunk)
            if receivedBodyBytes >= expectedContentLength {
                finalizeUpload()
            } else if isComplete {
                onProgress(nil)
                finish(cleanupTemp: true)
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
                path = String(parts[1])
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
    }

    private func prepareTempFile() -> Bool {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-upload-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else {
            return false
        }
        tempFileURL = url
        fileHandle = handle
        return true
    }

    private func appendBody(_ data: Data) {
        guard !data.isEmpty else { return }
        let remaining = max(expectedContentLength - receivedBodyBytes, 0)
        let slice = Int64(data.count) > remaining ? data.prefix(Int(remaining)) : data
        if !slice.isEmpty {
            do {
                try fileHandle?.write(contentsOf: slice)
            } catch {
                onProgress(nil)
                sendResponse(
                    status: "507 Insufficient Storage",
                    contentType: "application/json; charset=utf-8",
                    body: #"{"ok":false,"message":"写入手机存储失败，请检查手机剩余空间"}"#
                )
                return
            }
            receivedBodyBytes += Int64(slice.count)

            if expectedContentLength > 0 {
                let pct = min(Int(Double(receivedBodyBytes) / Double(expectedContentLength) * 100.0), 100)
                if pct >= lastReportedPercent + 3 || pct == 100 {
                    lastReportedPercent = pct
                    onProgress(
                        WiFiActiveTransfer(
                            fileName: decodedUploadName,
                            receivedBytes: receivedBodyBytes,
                            totalBytes: expectedContentLength,
                            phase: "正在接收"
                        )
                    )
                }
            }
        }
    }

    private func finalizeUpload() {
        guard !hasFinalizedUpload else { return }
        hasFinalizedUpload = true

        try? fileHandle?.close()
        fileHandle = nil

        guard let url = tempFileURL else {
            onProgress(nil)
            sendResponse(status: "500 Internal Server Error", contentType: "application/json; charset=utf-8", body: #"{"ok":false,"message":"临时文件丢失"}"#)
            return
        }
        tempFileURL = nil
        let fileName = decodedUploadName
        let totalBytes = receivedBodyBytes

        Task {
            let (ok, message) = await onUpload(url, fileName, totalBytes)
            let escaped = message
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: " ")
            let json = #"{"ok":\#(ok ? "true" : "false"),"message":"\#(escaped)"}"#
            queue.async {
                self.sendResponse(
                    status: ok ? "200 OK" : "400 Bad Request",
                    contentType: "application/json; charset=utf-8",
                    body: json
                )
            }
        }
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
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(bodyData.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Headers: X-Filename, Content-Type",
            "Connection: close"
        ]
        headerLines.append(contentsOf: extraHeaders)
        var responseData = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        responseData.append(bodyData)

        connection.send(content: responseData, completion: .contentProcessed { [weak self] _ in
            self?.finish(cleanupTemp: false)
        })
    }

    private func finish(cleanupTemp: Bool) {
        guard !isClosed else { return }
        isClosed = true
        try? fileHandle?.close()
        fileHandle = nil
        if cleanupTemp, let url = tempFileURL {
            try? FileManager.default.removeItem(at: url)
            tempFileURL = nil
        }
        connection.cancel()
        onFinished(self)
    }

    private static let uploadPageHTML = """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <title>轻阅 EasyLib · Wi-Fi 传书</title>
      <style>
        * { box-sizing: border-box; }
        body {
          margin: 0;
          font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
          background: #F5F7FA;
          color: #1F2329;
          min-height: 100vh;
          display: flex;
          align-items: center;
          justify-content: center;
          padding: 24px;
        }
        .card {
          width: 100%;
          max-width: 600px;
          background: #FFFFFF;
          border-radius: 20px;
          padding: 32px;
          box-shadow: 0 12px 32px rgba(20, 30, 50, 0.08);
        }
        h1 { margin: 0 0 8px; font-size: 24px; }
        .sub { color: #646A73; font-size: 14px; margin: 0 0 24px; }
        .dropzone {
          border: 2px dashed #1B87F5;
          border-radius: 16px;
          padding: 40px 20px;
          text-align: center;
          background: #F2F8FF;
          cursor: pointer;
          transition: all 0.2s ease;
        }
        .dropzone.dragover {
          background: #E1F0FF;
          transform: scale(1.01);
        }
        .dropzone .icon { font-size: 40px; margin-bottom: 10px; }
        .dropzone .title { font-weight: 600; font-size: 16px; color: #1B87F5; }
        .dropzone .hint { font-size: 13px; color: #646A73; margin-top: 6px; }
        #fileInput { display: none; }
        .list { margin-top: 22px; display: flex; flex-direction: column; gap: 12px; }
        .item {
          padding: 14px 16px;
          border-radius: 14px;
          background: #F7F8FA;
          display: flex;
          flex-direction: column;
          gap: 8px;
        }
        .row-top {
          display: flex;
          justify-content: space-between;
          align-items: flex-start;
          gap: 12px;
        }
        .meta {
          min-width: 0;
          flex: 1;
          display: flex;
          flex-direction: column;
          gap: 3px;
        }
        .name {
          font-size: 14px;
          font-weight: 600;
          color: #1F2329;
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
        }
        .size-line {
          font-size: 12px;
          color: #86909C;
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .actions {
          display: flex;
          align-items: center;
          gap: 8px;
          flex-shrink: 0;
        }
        .status {
          font-size: 13px;
          font-weight: 500;
          white-space: nowrap;
        }
        .status.ok { color: #1F9D55; }
        .status.err { color: #E03E3E; }
        .status.cancel { color: #86909C; }
        .status.loading { color: #1B87F5; }
        .btn {
          border: none;
          border-radius: 8px;
          padding: 4px 10px;
          font-size: 12px;
          font-weight: 500;
          cursor: pointer;
          transition: background 0.15s ease;
        }
        .btn-cancel {
          background: #E8ECF2;
          color: #4E5969;
        }
        .btn-cancel:hover { background: #DCE2EC; }
        .btn-retry {
          background: #E8F3FF;
          color: #1B87F5;
        }
        .btn-retry:hover { background: #D4E8FF; }
        .bar-bg {
          height: 5px;
          border-radius: 3px;
          background: #E5E8EE;
          overflow: hidden;
        }
        .bar-fill {
          height: 100%;
          width: 0%;
          background: #1B87F5;
          transition: width 0.15s ease;
        }
        .bar-fill.ok { background: #1F9D55; }
        .bar-fill.err { background: #E03E3E; }
        .bar-fill.cancel { background: #C9CDD4; }
        .reason {
          font-size: 12px;
          line-height: 1.5;
          padding: 8px 10px;
          border-radius: 8px;
          background: #FFF2F0;
          color: #CF1322;
          border: 1px solid #FFCCC7;
          display: none;
        }
        .reason.show { display: block; }
        .backup-bar {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 12px;
          padding: 12px 14px;
          margin-bottom: 18px;
          border-radius: 12px;
          background: #F7F8FA;
          font-size: 13px;
          color: #4E5969;
        }
        .backup-link {
          display: inline-block;
          text-decoration: none;
          padding: 6px 12px;
          border-radius: 8px;
          background: #1B87F5;
          color: #FFFFFF;
          font-weight: 600;
          font-size: 12px;
          white-space: nowrap;
        }
        .backup-link:hover { background: #1474D8; }
      </style>
    </head>
    <body>
      <div class="card">
        <h1>轻阅 EasyLib · Wi-Fi 传书</h1>
        <p class="sub">拖拽 EPUB、PDF、TXT 自动导入书架；拖入 .json 备份文件可自动恢复阅读进度、笔记、书签与阅读时长。</p>
        <div class="backup-bar">
          <span>需要将当前手机的进度与笔记备份到电脑？</span>
          <a class="backup-link" href="/backup">⬇ 下载备份 (.json)</a>
        </div>
        <div id="dropzone" class="dropzone">
          <div class="icon">📚</div>
          <div class="title">点击选择文件 或 拖拽文件到此处</div>
          <div class="hint">支持多选 · EPUB / PDF / TXT / 备份 JSON</div>
        </div>
        <input id="fileInput" type="file" multiple accept=".epub,.pdf,.txt,.json" />
        <div id="list" class="list"></div>
      </div>
      <script>
        const dropzone = document.getElementById('dropzone');
        const input = document.getElementById('fileInput');
        const list = document.getElementById('list');
        const uploadQueue = [];
        let isUploading = false;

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

        function formatBytes(bytes) {
          if (bytes === 0) return '0 B';
          if (bytes < 1024) return bytes + ' B';
          if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
          if (bytes < 1024 * 1024 * 1024) return (bytes / (1024 * 1024)).toFixed(2) + ' MB';
          return (bytes / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
        }

        function createTaskItem(file) {
          const row = document.createElement('div');
          row.className = 'item';

          const top = document.createElement('div');
          top.className = 'row-top';

          const meta = document.createElement('div');
          meta.className = 'meta';

          const nameEl = document.createElement('div');
          nameEl.className = 'name';
          nameEl.title = file.name;
          nameEl.textContent = file.name;

          const sizeLine = document.createElement('div');
          sizeLine.className = 'size-line';
          sizeLine.textContent = '大小：' + formatBytes(file.size);

          meta.appendChild(nameEl);
          meta.appendChild(sizeLine);

          const actions = document.createElement('div');
          actions.className = 'actions';

          const statusEl = document.createElement('span');
          statusEl.className = 'status loading';
          statusEl.textContent = '等待上传';

          const cancelBtn = document.createElement('button');
          cancelBtn.className = 'btn btn-cancel';
          cancelBtn.textContent = '取消';

          const retryBtn = document.createElement('button');
          retryBtn.className = 'btn btn-retry';
          retryBtn.textContent = '重试';
          retryBtn.style.display = 'none';

          actions.appendChild(statusEl);
          actions.appendChild(cancelBtn);
          actions.appendChild(retryBtn);

          top.appendChild(meta);
          top.appendChild(actions);

          const barBg = document.createElement('div');
          barBg.className = 'bar-bg';
          const barFill = document.createElement('div');
          barFill.className = 'bar-fill';
          barBg.appendChild(barFill);

          const reasonEl = document.createElement('div');
          reasonEl.className = 'reason';

          row.appendChild(top);
          row.appendChild(barBg);
          row.appendChild(reasonEl);
          list.prepend(row);

          const task = {
            file,
            sizeLine,
            statusEl,
            cancelBtn,
            retryBtn,
            barFill,
            reasonEl,
            xhr: null,
            cancelled: false
          };

          cancelBtn.addEventListener('click', () => {
            task.cancelled = true;
            if (task.xhr) {
              task.xhr.abort();
            } else {
              const idx = uploadQueue.indexOf(task);
              if (idx >= 0) uploadQueue.splice(idx, 1);
              markCancelled(task);
            }
          });

          retryBtn.addEventListener('click', () => {
            task.cancelled = false;
            task.xhr = null;
            task.reasonEl.className = 'reason';
            task.reasonEl.textContent = '';
            task.barFill.className = 'bar-fill';
            task.barFill.style.width = '0%';
            task.statusEl.className = 'status loading';
            task.statusEl.textContent = '等待上传';
            task.sizeLine.textContent = '大小：' + formatBytes(file.size);
            task.cancelBtn.style.display = 'inline-block';
            task.retryBtn.style.display = 'none';
            uploadQueue.push(task);
            processQueue();
          });

          return task;
        }

        function markCancelled(task) {
          task.statusEl.className = 'status cancel';
          task.statusEl.textContent = '已取消';
          task.barFill.className = 'bar-fill cancel';
          task.cancelBtn.style.display = 'none';
          task.retryBtn.style.display = 'inline-block';
          task.sizeLine.textContent = '大小：' + formatBytes(task.file.size);
        }

        function markFailed(task, reason) {
          task.statusEl.className = 'status err';
          task.statusEl.textContent = '上传失败';
          task.barFill.className = 'bar-fill err';
          task.cancelBtn.style.display = 'none';
          task.retryBtn.style.display = 'inline-block';
          task.reasonEl.textContent = '失败原因：' + reason;
          task.reasonEl.className = 'reason show';
        }

        function enqueueFiles(files) {
          for (const file of Array.from(files)) {
            const task = createTaskItem(file);
            if (file.size === 0) {
              markFailed(task, '文件为空（0 字节），无法导入');
              continue;
            }
            uploadQueue.push(task);
          }
          processQueue();
        }

        async function processQueue() {
          if (isUploading) return;
          isUploading = true;
          while (uploadQueue.length > 0) {
            const task = uploadQueue.shift();
            if (!task.cancelled) {
              await uploadOne(task);
            }
          }
          isUploading = false;
        }

        function uploadOne(task) {
          return new Promise((resolve) => {
            const xhr = new XMLHttpRequest();
            task.xhr = xhr;
            xhr.open('POST', '/upload', true);
            xhr.timeout = 180000;
            xhr.setRequestHeader('X-Filename', encodeURIComponent(task.file.name));

            xhr.upload.onprogress = (e) => {
              if (e.lengthComputable && e.total > 0) {
                const pct = Math.min(Math.round((e.loaded / e.total) * 100), 100);
                task.barFill.style.width = pct + '%';
                task.sizeLine.textContent = formatBytes(e.loaded) + ' / ' + formatBytes(e.total) + ' (' + pct + '%)';
                task.statusEl.textContent = pct < 100 ? ('上传中 ' + pct + '%') : '手机解析入库中...';
              }
            };

            xhr.onload = () => {
              task.xhr = null;
              let msg = xhr.status === 200 ? '已导入' : ('服务器返回错误（HTTP ' + xhr.status + '）');
              let ok = xhr.status === 200;
              try {
                const data = JSON.parse(xhr.responseText);
                ok = !!data.ok;
                if (data.message) msg = data.message;
              } catch (e) {}

              if (ok) {
                task.barFill.style.width = '100%';
                task.barFill.className = 'bar-fill ok';
                task.statusEl.className = 'status ok';
                task.statusEl.textContent = msg;
                task.sizeLine.textContent = '大小：' + formatBytes(task.file.size);
                task.cancelBtn.style.display = 'none';
                task.retryBtn.style.display = 'none';
              } else {
                markFailed(task, msg);
              }
              resolve();
            };

            xhr.onabort = () => {
              task.xhr = null;
              markCancelled(task);
              resolve();
            };

            xhr.onerror = () => {
              task.xhr = null;
              markFailed(task, '网络连接已中断，请确认手机与电脑在同一 Wi-Fi 且停留在传书页');
              resolve();
            };

            xhr.ontimeout = () => {
              task.xhr = null;
              markFailed(task, '传输超时（超过 3 分钟），请检查局域网连接后重试');
              resolve();
            };

            task.statusEl.textContent = '上传中 0%';
            xhr.send(task.file);
          });
        }
      </script>
    </body>
    </html>
    """
}
