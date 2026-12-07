import Foundation
import Network
import Observation
import Security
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

// MARK: - WiFiTransferServer

@Observable
final class WiFiTransferServer {
    private(set) var isRunning = false
    private(set) var baseURLString = ""
    private(set) var serverURLString = ""
    private(set) var authToken = ""
    private(set) var statusError: String?
    private(set) var activeTransfer: WiFiActiveTransfer?
    private(set) var uploadedLogs: [WiFiUploadedFile] = []

    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.easylib.wifi-listener", qos: .userInitiated)
    private let sessionRegistryLock = NSLock()
    private var activeSessions: [ObjectIdentifier: WiFiHTTPConnectionSession] = [:]
    private let chunkManager = WiFiChunkedUploadManager()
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
        self.authToken = Self.generateOneTimePIN()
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

            let currentToken = self.authToken
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self.isRunning = true
                        let actualPort = listener.port?.rawValue ?? self.port
                        let ip = Self.localWiFiIPAddress() ?? "127.0.0.1"
                        let base = "http://\(ip):\(actualPort)"
                        self.baseURLString = base
                        self.serverURLString = "\(base)/?token=\(currentToken)"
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
        baseURLString = ""
        serverURLString = ""
        authToken = ""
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
        let session = WiFiHTTPConnectionSession(
            connection: connection,
            queue: connQueue,
            chunkManager: chunkManager,
            authToken: authToken,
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

    private static func generateOneTimePIN() -> String {
        var raw: UInt32 = 0
        let status = SecRandomCopyBytes(kSecRandomDefault, MemoryLayout<UInt32>.size, &raw)
        let value = status == errSecSuccess ? raw : UInt32.random(in: 0..<1_000_000)
        return String(format: "%06u", value % 1_000_000)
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
