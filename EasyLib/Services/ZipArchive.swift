import Compression
import Foundation

enum ZipArchiveError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case invalidEntryPath
    case archiveLimitExceeded(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "无效的 ZIP / EPUB 压缩包"
        case .unsupportedCompression(let method):
            return "不支持的压缩算法 (\(method))"
        case .decompressionFailed:
            return "EPUB 内容解压失败"
        case .invalidEntryPath:
            return "压缩包内包含非法文件路径"
        case .archiveLimitExceeded(let reason):
            return "压缩包超出安全限制：\(reason)"
        }
    }
}

struct ZipEntry {
    let path: String
    let compressionMethod: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
    let isDirectory: Bool
}

enum ZipArchive {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let centralHeaderSignature: UInt32 = 0x02014b50
    private static let localHeaderSignature: UInt32 = 0x04034b50

    /// Defensive extraction limits to prevent zip-bomb memory/disk exhaustion.
    static let maxEntryCount: Int = 20_000
    static let maxTotalUncompressedBytes: Int64 = 2 * 1024 * 1024 * 1024 // 2 GB
    static let maxSingleEntryUncompressedBytes: Int64 = 512 * 1024 * 1024 // 512 MB
    static let maxCompressionRatio: Double = 200.0
    /// Compression-ratio check is only applied above this threshold so tiny sparse HTML/CSS files never false-positive.
    static let compressionRatioMinBytes: Int = 1 * 1024 * 1024 // 1 MB

    static func extract(from archiveURL: URL, to destinationURL: URL) throws {
        try extract(
            from: archiveURL,
            to: destinationURL,
            maxEntries: maxEntryCount,
            maxTotalBytes: maxTotalUncompressedBytes,
            maxSingleEntryBytes: maxSingleEntryUncompressedBytes,
            maxRatio: maxCompressionRatio
        )
    }

    static func extract(
        from archiveURL: URL,
        to destinationURL: URL,
        maxEntries: Int,
        maxTotalBytes: Int64,
        maxSingleEntryBytes: Int64,
        maxRatio: Double
    ) throws {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let entries = try parseEntries(in: data, maxEntries: maxEntries)
        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        let canonicalDestination = destinationURL.standardizedFileURL.path
        let canonicalPrefix = canonicalDestination.hasSuffix("/")
            ? canonicalDestination
            : canonicalDestination + "/"

        var totalExtractedBytes: Int64 = 0

        for entry in entries {
            let cleanRelative = entry.path
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

            guard !cleanRelative.isEmpty else { continue }
            let pathSegments = cleanRelative.split(separator: "/", omittingEmptySubsequences: false)
            guard !pathSegments.contains("..") else {
                throw ZipArchiveError.invalidEntryPath
            }

            let targetURL = destinationURL.appendingPathComponent(cleanRelative).standardizedFileURL
            guard isPath(targetURL.path, insideCanonicalDirectory: canonicalDestination, canonicalPrefix: canonicalPrefix) else {
                throw ZipArchiveError.invalidEntryPath
            }

            if entry.isDirectory {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            let remainingBudget = maxTotalBytes - totalExtractedBytes
            guard remainingBudget >= 0 else {
                throw ZipArchiveError.archiveLimitExceeded("总解压大小超出上限")
            }
            let entryHardLimit = min(maxSingleEntryBytes, remainingBudget)

            if Int64(entry.uncompressedSize) > entryHardLimit {
                throw ZipArchiveError.archiveLimitExceeded("单文件或总解压大小超出上限")
            }
            if entry.uncompressedSize > compressionRatioMinBytes, entry.compressedSize > 0 {
                let declaredRatio = Double(entry.uncompressedSize) / Double(entry.compressedSize)
                if declaredRatio > maxRatio {
                    throw ZipArchiveError.archiveLimitExceeded("压缩比异常 (\(Int(declaredRatio))x)")
                }
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fileData = try extractEntryData(
                entry,
                from: data,
                maxOutputBytes: Int(min(entryHardLimit, Int64(Int.max))),
                maxRatio: maxRatio
            )
            totalExtractedBytes += Int64(fileData.count)
            if totalExtractedBytes > maxTotalBytes {
                throw ZipArchiveError.archiveLimitExceeded("总解压大小超出上限")
            }
            try fileData.write(to: targetURL, options: .atomic)
        }
    }

    static func isPath(
        _ candidatePath: String,
        insideCanonicalDirectory canonicalDestination: String,
        canonicalPrefix: String? = nil
    ) -> Bool {
        let prefix = canonicalPrefix ?? (canonicalDestination.hasSuffix("/") ? canonicalDestination : canonicalDestination + "/")
        return candidatePath == canonicalDestination || candidatePath.hasPrefix(prefix)
    }

    static func listEntries(in archiveURL: URL) throws -> [ZipEntry] {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        return try parseEntries(in: data, maxEntries: maxEntryCount)
    }

    private static func parseEntries(in data: Data, maxEntries: Int) throws -> [ZipEntry] {
        guard data.count >= 22 else {
            throw ZipArchiveError.invalidArchive
        }

        let maxSearchLength = min(data.count, 65557)
        let minOffset = data.count - maxSearchLength
        var eocdOffset: Int?

        var cursor = data.count - 22
        while cursor >= minOffset {
            if readUInt32LE(data, at: cursor) == eocdSignature {
                eocdOffset = cursor
                break
            }
            cursor -= 1
        }

        guard let eocd = eocdOffset else {
            throw ZipArchiveError.invalidArchive
        }

        let entryCount = Int(readUInt16LE(data, at: eocd + 10))
        guard entryCount <= maxEntries else {
            throw ZipArchiveError.archiveLimitExceeded("条目数量过多 (\(entryCount))")
        }
        let centralDirSize = Int(readUInt32LE(data, at: eocd + 12))
        let centralDirOffset = Int(readUInt32LE(data, at: eocd + 16))

        guard centralDirOffset >= 0, centralDirOffset + centralDirSize <= data.count else {
            throw ZipArchiveError.invalidArchive
        }

        var entries: [ZipEntry] = []
        entries.reserveCapacity(entryCount)

        var offset = centralDirOffset
        for _ in 0..<entryCount {
            guard offset + 46 <= data.count,
                  readUInt32LE(data, at: offset) == centralHeaderSignature else {
                throw ZipArchiveError.invalidArchive
            }

            let flags = readUInt16LE(data, at: offset + 8)
            let method = readUInt16LE(data, at: offset + 10)
            let compressedSize = Int(readUInt32LE(data, at: offset + 20))
            let uncompressedSize = Int(readUInt32LE(data, at: offset + 24))
            let nameLength = Int(readUInt16LE(data, at: offset + 28))
            let extraLength = Int(readUInt16LE(data, at: offset + 30))
            let commentLength = Int(readUInt16LE(data, at: offset + 32))
            let localHeaderOffset = Int(readUInt32LE(data, at: offset + 42))

            let nameStart = offset + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd <= data.count else {
                throw ZipArchiveError.invalidArchive
            }

            let nameData = data.subdata(in: nameStart..<nameEnd)
            let isUTF8 = (flags & 0x0800) != 0
            let name = decodeFileName(nameData, preferUTF8: isUTF8)
            let isDir = name.hasSuffix("/")

            entries.append(
                ZipEntry(
                    path: name,
                    compressionMethod: method,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localHeaderOffset,
                    isDirectory: isDir
                )
            )

            offset = nameEnd + extraLength + commentLength
        }

        return entries
    }

    private static func extractEntryData(
        _ entry: ZipEntry,
        from data: Data,
        maxOutputBytes: Int,
        maxRatio: Double
    ) throws -> Data {
        let localOffset = entry.localHeaderOffset
        guard localOffset + 30 <= data.count,
              readUInt32LE(data, at: localOffset) == localHeaderSignature else {
            throw ZipArchiveError.invalidArchive
        }

        let nameLength = Int(readUInt16LE(data, at: localOffset + 26))
        let extraLength = Int(readUInt16LE(data, at: localOffset + 28))
        let dataStart = localOffset + 30 + nameLength + extraLength
        let dataEnd = dataStart + entry.compressedSize

        guard dataStart >= 0, dataEnd <= data.count else {
            throw ZipArchiveError.invalidArchive
        }

        let payload = data.subdata(in: dataStart..<dataEnd)

        switch entry.compressionMethod {
        case 0:
            guard payload.count <= maxOutputBytes else {
                throw ZipArchiveError.archiveLimitExceeded("文件大小超出上限")
            }
            return payload
        case 8:
            if entry.uncompressedSize == 0 && payload.isEmpty {
                return Data()
            }
            let output = try decompressRawDeflate(
                payload,
                expectedSize: entry.uncompressedSize,
                maxOutputBytes: maxOutputBytes
            )
            if output.count > compressionRatioMinBytes, payload.count > 0 {
                let actualRatio = Double(output.count) / Double(payload.count)
                if actualRatio > maxRatio {
                    throw ZipArchiveError.archiveLimitExceeded("解压膨胀比异常 (\(Int(actualRatio))x)")
                }
            }
            return output
        default:
            throw ZipArchiveError.unsupportedCompression(entry.compressionMethod)
        }
    }

    static func decompressRawDeflate(
        _ compressed: Data,
        expectedSize: Int = 0,
        maxOutputBytes: Int = Int(maxSingleEntryUncompressedBytes)
    ) throws -> Data {
        if compressed.isEmpty { return Data() }

        let dummyPointer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummyPointer.deallocate() }

        var stream = compression_stream(
            dst_ptr: dummyPointer,
            dst_size: 0,
            src_ptr: UnsafePointer(dummyPointer),
            src_size: 0,
            state: nil
        )

        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipArchiveError.decompressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65536
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        if expectedSize > 0 {
            output.reserveCapacity(min(min(expectedSize, maxOutputBytes), 16 * 1024 * 1024))
        }

        try compressed.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                throw ZipArchiveError.decompressionFailed
            }

            stream.src_ptr = baseAddress
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize

                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        throw ZipArchiveError.archiveLimitExceeded("解压输出超出单文件上限")
                    }
                    output.append(dstBuffer, count: produced)
                }

                if status == COMPRESSION_STATUS_END {
                    break
                } else if status == COMPRESSION_STATUS_OK {
                    if produced == 0 && stream.src_size == 0 {
                        break
                    }
                } else {
                    throw ZipArchiveError.decompressionFailed
                }
            }
        }

        return output
    }

    private static func decodeFileName(_ data: Data, preferUTF8: Bool) -> String {
        if preferUTF8, let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gbEncoding)) {
            return gb
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
