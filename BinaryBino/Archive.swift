// Archive.swift
// Decides whether an opened file is a binary, and opens ZIP and gzip containers to find the binary inside.
// Frameworks: Foundation (Data, String) and Compression (Apple's built-in DEFLATE decoder). No third-party code.

import Foundation   // Data, String, LocalizedError
import Compression  // compression_decode_buffer with COMPRESSION_ZLIB (raw DEFLATE, the format ZIP and gzip use)

/// What kind of content a file holds, decided only from its first bytes (never from its file name).
enum PayloadKind: Equatable {
    /// A program the analyzer understands. The associated value is its format (ELF, PE, Mach-O, fat Mach-O).
    case executable(BinaryFormat)
    /// A ZIP container (.zip, .ipa, .apk, .jar). It may hold a binary, so it gets opened.
    case zipArchive
    /// A gzip container (.gz). It holds one compressed file, so it gets opened.
    case gzipArchive
    /// Human-readable text (source code, logs, JSON). BinaryBino does not open these.
    case text
    /// A picture or document (PNG, JPEG, GIF, PDF). BinaryBino does not open these.
    case media
    /// Bytes that are not text and not a known format: raw firmware, or an extensionless binary. Analyzed as a binary.
    case unknownData
}

/// One file taken out of an archive.
struct ArchiveEntry {
    /// The path of the file inside the archive, for example "Payload/App.app/App".
    let name: String
    /// The file's uncompressed bytes.
    let data: Data
}

/// Errors the archive reader can report. Each case says what was wrong with the file.
enum ArchiveError: LocalizedError {
    /// The bytes do not start with a ZIP or gzip signature.
    case notAnArchive
    /// The archive structure is broken (bad offsets, sizes or signatures).
    case corrupt(String)
    /// The archive uses a compression method this reader does not support.
    case unsupportedMethod(UInt16)
    /// The archive would expand to more than the safety limit.
    case tooLarge

    /// The message shown to the user in the Notice alert.
    var errorDescription: String? {
        // Pick the text for each failure.
        switch self {
        case .notAnArchive:
            return "The file is not a ZIP or gzip archive."
        case .corrupt(let reason):
            return "The archive is damaged: \(reason)."
        case .unsupportedMethod(let method):
            return "The archive uses compression method \(method), which BinaryBino cannot read yet."
        case .tooLarge:
            return "The archive would expand to more than 256 MB, so it was not opened."
        }
    }
}

extension BinaryAnalyzer {
    /// Classifies a file by its first bytes so the app knows whether to analyze it, open it as an archive, or refuse it.
    /// - Parameter data: the whole file.
    /// - Returns: the kind of content the file holds.
    static func classify(_ data: Data) -> PayloadKind {
        // Copy the bytes into an array so indexes start at 0 no matter how the Data was sliced.
        let b = [UInt8](data)
        // Need at least four bytes to read any signature.
        guard b.count >= 4 else { return .text }
        // ZIP local file header: "PK\x03\x04".
        if b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04 { return .zipArchive }
        // gzip header: 0x1F 0x8B.
        if b[0] == 0x1F && b[1] == 0x8B { return .gzipArchive }
        // ELF: 0x7F 'E' 'L' 'F'.
        if b[0] == 0x7F && b[1] == 0x45 && b[2] == 0x4C && b[3] == 0x46 { return .executable(.elf) }
        // Mach-O headers in both byte orders (32-bit and 64-bit), and the fat (universal) header.
        let macho: [[UInt8]] = [[0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xFE, 0xED, 0xFA, 0xCF], [0xFE, 0xED, 0xFA, 0xCE]]
        if macho.contains(Array(b[0..<4])) { return .executable(.machO) }
        if b[0] == 0xCA && b[1] == 0xFE && b[2] == 0xBA && b[3] == 0xBE { return .executable(.fatMachO) }
        // PE: "MZ" at the start and "PE\0\0" at the offset stored at 0x3C.
        if b[0] == 0x4D && b[1] == 0x5A && b.count > 0x40 {
            // Read the little-endian offset of the PE header.
            let peOffset = Int(b[0x3C]) | (Int(b[0x3D]) << 8) | (Int(b[0x3E]) << 16) | (Int(b[0x3F]) << 24)
            // Confirm the PE signature is really there before calling it a PE file.
            if peOffset + 4 <= b.count && b[peOffset] == 0x50 && b[peOffset + 1] == 0x45 && b[peOffset + 2] == 0 && b[peOffset + 3] == 0 {
                return .executable(.pe)
            }
        }
        // Pictures and PDFs: PNG, JPEG, GIF, PDF.
        if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47)
            || (b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF)
            || (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38)
            || (b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46) {
            return .media
        }
        // Look at the first 4 KB. Text has no NUL bytes and almost every byte is printable.
        let sample = b.prefix(4096)
        // Count the bytes a text file would contain: tab, line feed, carriage return and printable ASCII.
        var printable = 0
        // Track whether any NUL byte appears, which is almost never in text.
        var sawNul = false
        // Walk the sample once.
        for byte in sample {
            // A NUL byte means binary data.
            if byte == 0 { sawNul = true }
            // Count bytes that appear in text.
            if byte == 0x09 || byte == 0x0A || byte == 0x0D || (byte >= 0x20 && byte <= 0x7E) {
                printable += 1
            }
        }
        // Treat the sample as text when there is no NUL and at least 95% of bytes are text-like.
        if !sawNul && Double(printable) / Double(sample.count) >= 0.95 {
            return .text
        }
        // Anything else is binary data we can still analyze (raw firmware, extensionless programs).
        return .unknownData
    }
}

/// Opens ZIP and gzip containers and returns the files inside. Uses only Apple frameworks.
enum ArchiveReader {
    /// Largest total output the reader will produce, so a tiny crafted file cannot exhaust memory.
    static let maxTotalBytes = 256 * 1024 * 1024

    /// Returns every regular file inside a ZIP or gzip container.
    /// - Parameter data: the whole archive file.
    /// - Throws: `ArchiveError` when the file is not an archive or is damaged.
    static func entries(in data: Data) throws -> [ArchiveEntry] {
        // Copy the bytes so every index starts at 0.
        let b = [UInt8](data)
        // ZIP starts with a local file header signature.
        if u32(b, 0) == 0x04034B50 {
            return try zipEntries(b)
        }
        // gzip starts with 0x1F 0x8B.
        if b.count >= 2 && b[0] == 0x1F && b[1] == 0x8B {
            return [try gunzip(b)]
        }
        // Neither signature matched.
        throw ArchiveError.notAnArchive
    }

    // MARK: - ZIP

    /// Reads every file listed in a ZIP's central directory (the authoritative index at the end of the file).
    /// - Parameter d: the archive bytes.
    /// - Returns: the regular files (directories and encrypted entries are skipped).
    private static func zipEntries(_ d: [UInt8]) throws -> [ArchiveEntry] {
        // The end-of-central-directory record is at least 22 bytes and sits in the last 64 KB (the comment can be that long).
        guard d.count >= 22 else { throw ArchiveError.corrupt("file is too short") }
        // Search backwards for its signature 0x06054B50.
        var eocd = -1
        // Lowest offset we are willing to search.
        let lowest = max(0, d.count - 22 - 65535)
        // Start at the last place a 22-byte record can begin.
        var i = d.count - 22
        // Walk backwards until we find the signature or run out of range.
        while i >= lowest {
            // Compare four bytes at this position.
            if u32(d, i) == 0x06054B50 {
                eocd = i
                break
            }
            // Move one byte earlier.
            i -= 1
        }
        // No end record means this is not a usable ZIP.
        guard eocd >= 0 else { throw ArchiveError.corrupt("no central directory found") }
        // Number of files listed in the central directory.
        let count = Int(u16(d, eocd + 10))
        // Byte offset of the central directory from the start of the file.
        let cdOffset = Int(u32(d, eocd + 16))
        // Collected files.
        var result: [ArchiveEntry] = []
        // Running total of expanded bytes, checked against the safety limit.
        var total = 0
        // Position of the current central directory record.
        var p = cdOffset
        // Read each listed file.
        for _ in 0..<count {
            // Each central directory record is at least 46 bytes and starts with its own signature.
            guard p + 46 <= d.count, u32(d, p) == 0x02014B50 else { throw ArchiveError.corrupt("central directory entry missing") }
            // General-purpose flags: bit 0 set means the entry is encrypted, which we cannot read.
            let flags = u16(d, p + 8)
            // Compression method: 0 = stored, 8 = DEFLATE.
            let method = u16(d, p + 10)
            // Size of the compressed bytes.
            let packedSize = Int(u32(d, p + 20))
            // Size after decompression.
            let unpackedSize = Int(u32(d, p + 24))
            // Length of the file name, extra field and comment that follow the fixed header.
            let nameLen = Int(u16(d, p + 28))
            let extraLen = Int(u16(d, p + 30))
            let commentLen = Int(u16(d, p + 32))
            // Where this file's local header sits in the archive.
            let localOffset = Int(u32(d, p + 42))
            // Make sure the name fits inside the file before reading it.
            guard p + 46 + nameLen <= d.count else { throw ArchiveError.corrupt("file name runs past the end") }
            // The name as text (invalid UTF-8 is replaced, not fatal).
            let name = String(decoding: d[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            // Move to the next central directory record, past this one's name, extra field and comment.
            p += 46 + nameLen + extraLen + commentLen
            // Directories end with "/" and hold no data; skip them.
            if name.hasSuffix("/") { continue }
            // Skip encrypted entries: their bytes are not usable without a password.
            if flags & 0x0001 != 0 { continue }
            // Add this file to the running total and stop if the archive expands too far.
            total += unpackedSize
            guard total <= maxTotalBytes else { throw ArchiveError.tooLarge }
            // The local header repeats the name and extra lengths, which can differ from the central directory's, so read them again.
            guard localOffset + 30 <= d.count, u32(d, localOffset) == 0x04034B50 else { throw ArchiveError.corrupt("local header missing for \(name)") }
            let localNameLen = Int(u16(d, localOffset + 26))
            let localExtraLen = Int(u16(d, localOffset + 28))
            // Where the file's compressed bytes start.
            let start = localOffset + 30 + localNameLen + localExtraLen
            // Make sure the compressed bytes fit inside the file.
            guard start + packedSize <= d.count else { throw ArchiveError.corrupt("data for \(name) runs past the end") }
            // Take the compressed bytes for this file.
            let packed = Array(d[start..<(start + packedSize)])
            // Decompress according to the method.
            let output: [UInt8]
            switch method {
            case 0:
                // Stored: the bytes are already the file.
                output = packed
            case 8:
                // DEFLATE: expand with Apple's decoder.
                output = try inflate(packed, expectedSize: unpackedSize)
            default:
                // Any other method (for example BZIP2 or LZMA) is not supported yet.
                throw ArchiveError.unsupportedMethod(method)
            }
            // Keep this file.
            result.append(ArchiveEntry(name: name, data: Data(output)))
        }
        // Return every file we kept.
        return result
    }

    // MARK: - gzip

    /// Opens a gzip file, which holds exactly one compressed file.
    /// - Parameter d: the gzip bytes.
    /// - Returns: the single decompressed file. Its name is empty when gzip stored no name.
    private static func gunzip(_ d: [UInt8]) throws -> ArchiveEntry {
        // The header is at least 10 bytes and the trailer is 8 bytes; the method byte must be 8 (DEFLATE).
        guard d.count >= 18, d[2] == 8 else { throw ArchiveError.corrupt("gzip header is not DEFLATE") }
        // Header flags say which optional fields follow.
        let flags = d[3]
        // The fixed header ends at byte 10.
        var p = 10
        // FEXTRA: a 2-byte length followed by that many bytes.
        if flags & 0x04 != 0 {
            let extra = Int(u16(d, p))
            p += 2 + extra
        }
        // FNAME: the original file name, ended by a zero byte.
        var name = ""
        if flags & 0x08 != 0 {
            // Remember where the name starts.
            let start = p
            // Advance to the terminating zero.
            while p < d.count && d[p] != 0 { p += 1 }
            // Read the name.
            name = String(decoding: d[start..<min(p, d.count)], as: UTF8.self)
            // Skip the zero byte.
            p += 1
        }
        // FCOMMENT: another zero-terminated string we do not need.
        if flags & 0x10 != 0 {
            while p < d.count && d[p] != 0 { p += 1 }
            p += 1
        }
        // FHCRC: a 2-byte header checksum we do not check.
        if flags & 0x02 != 0 { p += 2 }
        // The last 4 bytes hold the original size (modulo 2^32); the 8-byte trailer is CRC32 then size.
        guard p < d.count - 8 else { throw ArchiveError.corrupt("gzip body is empty or missing") }
        let size = Int(u32(d, d.count - 4))
        // Refuse outputs over the safety limit before decompressing.
        guard size <= maxTotalBytes else { throw ArchiveError.tooLarge }
        // The compressed body sits between the header and the 8-byte trailer.
        let body = Array(d[p..<(d.count - 8)])
        // Expand it.
        let output = try inflate(body, expectedSize: size)
        // Return the single file.
        return ArchiveEntry(name: name, data: Data(output))
    }

    // MARK: - DEFLATE and byte helpers

    /// Expands raw DEFLATE bytes with Apple's built-in decoder.
    /// - Parameters:
    ///   - packed: the compressed bytes.
    ///   - expectedSize: the output size the archive promised.
    /// - Returns: the expanded bytes.
    private static func inflate(_ packed: [UInt8], expectedSize: Int) throws -> [UInt8] {
        // An empty file compresses to nothing; return it without calling the decoder.
        if expectedSize == 0 { return [] }
        // Nothing to decode from.
        guard !packed.isEmpty else { throw ArchiveError.corrupt("compressed data is missing") }
        // Reserve exactly the promised output size.
        var output = [UInt8](repeating: 0, count: expectedSize)
        // Decode into the reserved buffer. The result is the number of bytes written, or 0 on failure.
        let written: Int = packed.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst -> Int in
                // Take the raw base addresses safely; an empty buffer yields "nothing written" instead of a crash.
                guard let dstBase = dst.baseAddress, let srcBase = src.baseAddress else { return 0 }
                // Decode with Apple's Compression framework (raw DEFLATE) into the reserved buffer.
                return compression_decode_buffer(dstBase, dst.count, srcBase, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        // Zero bytes written means the stream was not valid DEFLATE.
        guard written > 0 else { throw ArchiveError.corrupt("could not decompress an entry") }
        // Keep only the bytes that were actually written.
        return Array(output.prefix(written))
    }

    /// Reads a 16-bit little-endian value with bit shifts, returning 0 if it lies outside the array.
    private static func u16(_ d: [UInt8], _ i: Int) -> UInt16 {
        // Out-of-range reads return 0 instead of crashing; the callers check sizes separately.
        guard i >= 0, i + 2 <= d.count else { return 0 }
        // Combine the two bytes, low byte first.
        return UInt16(d[i]) | (UInt16(d[i + 1]) << 8)
    }

    /// Reads a 32-bit little-endian value with bit shifts, returning 0 if it lies outside the array.
    private static func u32(_ d: [UInt8], _ i: Int) -> UInt32 {
        // Out-of-range reads return 0 instead of crashing.
        guard i >= 0, i + 4 <= d.count else { return 0 }
        // Combine the four bytes, low byte first.
        return UInt32(d[i]) | (UInt32(d[i + 1]) << 8) | (UInt32(d[i + 2]) << 16) | (UInt32(d[i + 3]) << 24)
    }
}
