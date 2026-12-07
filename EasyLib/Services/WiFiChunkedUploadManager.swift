import Foundation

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

final class WiFiChunkedUploadManager {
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

    enum CompleteOutcome {
        case ready(url: URL, fileName: String, totalBytes: Int64)
        case incomplete(receivedBytes: Int64, totalBytes: Int64)
        case notFound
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

        let safeFileName = Self.sanitizeFileName(fileName)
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
        guard FileManager.default.createFile(
            atPath: url.path,
            contents: nil,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        ),
              let handle = try? FileHandle(forUpdating: url) else {
            throw NSError(
                domain: "WiFiTransferServer",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: "手机临时文件创建失败，请检查存储空间"]
            )
        }

        let record = ChunkedUploadRecord(
            id: id,
            fileName: safeFileName,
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

    static func sanitizeFileName(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        let base = (normalized as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isNewline && $0 != "\0" }
        if base.isEmpty || base == "." || base == ".." {
            return "book.txt"
        }
        return base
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
