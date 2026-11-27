import Compression
import Foundation

enum ZipArchiveError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case invalidEntryPath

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

    static func extract(from archiveURL: URL, to destinationURL: URL) throws {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let entries = try parseEntries(in: data)
        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        let canonicalDestination = destinationURL.standardizedFileURL.path

        for entry in entries {
            let cleanRelative = entry.path
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

            guard !cleanRelative.isEmpty else { continue }
            guard !cleanRelative.contains("..") else { continue }

            let targetURL = destinationURL.appendingPathComponent(cleanRelative).standardizedFileURL
            guard targetURL.path.hasPrefix(canonicalDestination) else {
                throw ZipArchiveError.invalidEntryPath
            }

            if entry.isDirectory {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fileData = try extractEntryData(entry, from: data)
            try fileData.write(to: targetURL, options: .atomic)
        }
    }

    static func listEntries(in archiveURL: URL) throws -> [ZipEntry] {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        return try parseEntries(in: data)
    }

    private static func parseEntries(in data: Data) throws -> [ZipEntry] {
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

    private static func extractEntryData(_ entry: ZipEntry, from data: Data) throws -> Data {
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
            return payload
        case 8:
            if entry.uncompressedSize == 0 && payload.isEmpty {
                return Data()
            }
            return try decompressRawDeflate(payload, expectedSize: entry.uncompressedSize)
        default:
            throw ZipArchiveError.unsupportedCompression(entry.compressionMethod)
        }
    }

    static func decompressRawDeflate(_ compressed: Data, expectedSize: Int = 0) throws -> Data {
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
            output.reserveCapacity(min(expectedSize, 16 * 1024 * 1024))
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
