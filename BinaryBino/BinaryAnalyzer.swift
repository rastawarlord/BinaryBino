// BinaryAnalyzer.swift
// Pure-Swift static analysis: magic-byte format detection, header parsing, SHA-256,
// Shannon entropy, a streaming strings extractor, hex-paste parsing and a small
// 32-bit ARM64 (AArch64) bitmask decoder plus x86 prefix/opcode hints.
// Frameworks: Foundation (Data, URL, math, formatting) and CryptoKit (SHA256). No third-party code.
//
// Byte-order note: every `Data` value in this file is created by us or by Data(contentsOf:),
// so its valid indices always start at 0. Indexing with `data[offset]` is therefore safe.

import Foundation  // Data, URL, String(format:), log2 (math), String.radix conversions
import CryptoKit   // SHA256: Apple's built-in hash, hardware accelerated on iPhone chips

// MARK: - Shared value types

/// File formats we can recognise from their first bytes ("magic numbers").
enum BinaryFormat: String, Sendable {
    /// Single-architecture Mach-O image (iOS apps, macOS binaries, dylibs).
    case machO = "Mach-O (iOS/macOS)"
    /// Fat / universal Mach-O: several architectures packed into one file.
    case fatMachO = "Mach-O universal (fat)"
    /// ELF executable or shared object (Linux and Android native code).
    case elf = "ELF (Linux/Android)"
    /// Portable Executable / COFF (Windows .exe and .dll).
    case pe = "PE/COFF (Windows)"
    /// ZIP container: .ipa (iOS app), .apk (Android app), .jar and others.
    case zipArchive = "ZIP archive (.ipa/.apk/.jar)"
    /// Nothing recognised: treat as raw firmware or an unknown blob.
    case raw = "Raw / unknown blob"
}

/// Byte order used by multi-byte integers in the file.
enum Endianness: String, Sendable {
    /// Least significant byte first (x86, ARM in LE mode, iPhone).
    case little = "little-endian"
    /// Most significant byte first (network order, some old PowerPC images).
    case big = "big-endian"
    /// Not meaningful for this format (for example a raw blob).
    case notApplicable = "n/a"
}

/// CPU instruction sets we label. Anything unrecognised becomes `.unknown`.
enum CPUArch: String, Sendable {
    /// 64-bit ARM (AArch64): iPhones, Apple silicon, modern Android.
    case arm64 = "ARM64 / AArch64"
    /// 32-bit ARM (ARMv7 / Thumb-2): older iPhones and Android devices.
    case armv7 = "ARMv7 (32-bit ARM)"
    /// 32-bit Intel/AMD x86.
    case x86 = "x86 (i386)"
    /// 64-bit Intel/AMD x86 (AMD64).
    case x86_64 = "x86_64 (AMD64)"
    /// Architecture not recognised by this tool.
    case unknown = "Unknown"
}

/// Everything the header parser learned about a file.
struct HeaderInfo: Sendable {
    /// Which container/executable format the magic bytes indicated.
    var format: BinaryFormat
    /// Target instruction set, if the header names one.
    var cpu: CPUArch = .unknown
    /// Human-readable word width ("32-bit", "64-bit", "multi", "n/a").
    var bitness: String = "n/a"
    /// Byte order of multi-byte fields in the header.
    var endianness: Endianness = .notApplicable
    /// The first 16 bytes as hex, for visual inspection in the UI.
    var magicHex: String = ""
    /// Extra facts (file type, machine number, hints) shown as bullet points.
    var notes: [String] = []
}

/// One fixed-size slice of the file and its entropy.
struct EntropyBlock: Identifiable, Sendable {
    /// Where this block starts in the file, in bytes.
    let offset: Int
    /// Shannon entropy in bits per byte: 0.0 = one repeated byte, 8.0 = perfectly random.
    let value: Double
    /// Identity for SwiftUI: blocks never overlap, so the start offset is unique.
    var id: Int { offset }
}

/// A printable string found by the strings extractor.
struct FoundString: Identifiable, Sendable {
    /// Byte offset of the first character in the file.
    let offset: Int
    /// The decoded text.
    let text: String
    /// true when the run was UTF-16LE (every other byte is 0x00), false for ASCII.
    let isUTF16: Bool
    /// Identity for SwiftUI: one scan reports each offset at most once.
    var id: Int { offset }
}

/// Complete triage result for one file. Built once when a file is loaded.
struct TriageReport: Sendable {
    /// Original file name (or "clipboard-hex").
    let fileName: String
    /// Total size in bytes.
    let byteCount: Int
    /// SHA-256 digest as 64 lowercase hex characters.
    let sha256: String
    /// Parsed header facts.
    let header: HeaderInfo
    /// Entropy of the whole file.
    let overallEntropy: Double
    /// Entropy per 4 KB block, used for the strip chart.
    let blocks: [EntropyBlock]
}

/// One decoded 32-bit ARM64 instruction.
struct Arm64Decoded: Identifiable, Sendable {
    /// File offset of the instruction (also used as address for branch maths).
    let offset: Int
    /// The raw 32-bit encoding.
    let word: UInt32
    /// Mnemonic such as "bl", "ret", "add".
    let mnemonic: String
    /// Operand text such as "x0, x1, #0x10".
    let operands: String
    /// Identity for SwiftUI: one instruction per offset.
    var id: Int { offset }
}

// MARK: - Main analyzer

/// Namespace for all static analysis functions. An enum with no cases cannot be instantiated,
/// which makes it a clean "module of functions".
enum BinaryAnalyzer {

    /// Entropy block size: 4096 bytes (one memory page). Small enough to localise packed sections.
    static let entropyBlockSize = 4096

    // MARK: Byte readers (bounds-checked, endianness-aware)

    /// Reads an unsigned 32-bit integer at `offset`. Returns nil instead of crashing when out of range.
    /// - Parameters:
    ///   - data: the file bytes.
    ///   - offset: byte position of the first of the four bytes.
    ///   - littleEndian: true = least significant byte first.
    static func readU32(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt32? {
        // Bounds check: reading past the end of Data would trap, so refuse instead.
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        // Widen each byte to UInt32 BEFORE shifting, so high bits are not lost.
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        // Little-endian: byte 0 is least significant. Big-endian: byte 0 is most significant.
        if littleEndian {
            return (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
        } else {
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        }
    }

    /// Reads an unsigned 16-bit integer at `offset`. Returns nil when out of range.
    /// - Parameters: same meaning as `readU32`, but two bytes long.
    static func readU16(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt16? {
        // Bounds check for two bytes.
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        // Widen to UInt16 before shifting.
        let b0 = UInt16(data[offset])
        let b1 = UInt16(data[offset + 1])
        // Pick the byte order.
        return littleEndian ? (b1 << 8) | b0 : (b0 << 8) | b1
    }

    // MARK: Format detection

    /// Identifies the container format from the first bytes (the "magic number").
    /// - Parameter data: the complete file.
    /// - Returns: the detected format, or `.raw` if nothing matches.
    static func detectFormat(_ data: Data) -> BinaryFormat {
        // Anything shorter than 64 bytes cannot be a meaningful header, so call it raw.
        guard data.count >= 64 else { return .raw }
        // Copy the first four bytes into a small array so they are easy to compare.
        let magic = [data[0], data[1], data[2], data[3]]
        // Compare against known magic values (hex = raw byte values in file order).
        switch magic {
        // Mach-O 64-bit, little-endian (bytes CF FA ED FE). Used by all modern iOS/macOS code.
        case [0xCF, 0xFA, 0xED, 0xFE]:
            return .machO
        // Mach-O 32-bit, little-endian (bytes CE FA ED FE). Legacy iOS 32-bit images.
        case [0xCE, 0xFA, 0xED, 0xFE]:
            return .machO
        // Mach-O big-endian variants (FE ED FA CF / FE ED FA CE). Rare, kept for completeness.
        case [0xFE, 0xED, 0xFA, 0xCF], [0xFE, 0xED, 0xFA, 0xCE]:
            return .machO
        // Fat/universal header (CA FE BA BE). Caveat: Java .class files share these bytes.
        case [0xCA, 0xFE, 0xBA, 0xBE]:
            return .fatMachO
        // ELF: 0x7F followed by the letters E, L, F.
        case [0x7F, 0x45, 0x4C, 0x46]:
            return .elf
        // ZIP local-file header: "PK" 0x03 0x04. IPA and APK files are ZIP archives.
        case [0x50, 0x4B, 0x03, 0x04]:
            return .zipArchive
        default:
            // No direct match: fall through to the PE check below.
            break
        }
        // PE check: starts with "MZ" (DOS stub) ...
        if magic[0] == 0x4D, magic[1] == 0x5A,
           // ... and the DOS header's e_lfanew field (offset 0x3C) points at a "PE\0\0" signature.
           let peOffset = readU32(data, at: 0x3C, littleEndian: true) {
            /// Convert the 32-bit offset to Int for indexing.
            let pe = Int(peOffset)
            // Check the four signature bytes are inside the file and equal 'P' 'E' 0 0.
            if pe >= 0, pe + 4 <= data.count,
               data[pe] == 0x50, data[pe + 1] == 0x45, data[pe + 2] == 0, data[pe + 3] == 0 {
                return .pe
            }
        }
        // Nothing matched: treat as raw firmware or an unknown blob.
        return .raw
    }

    /// Fills in the header facts for the detected format.
    /// - Parameters:
    ///   - data: the complete file.
    ///   - format: the format returned by `detectFormat`.
    /// - Returns: a `HeaderInfo` with architecture, bitness, endianness and notes.
    static func parseHeader(_ data: Data, format: BinaryFormat) -> HeaderInfo {
        // Start with the format and the first 16 bytes for display; other fields are filled per format.
        var info = HeaderInfo(format: format, magicHex: hexPreview(data, count: 16))
        // Branch on the format to decode its specific header layout.
        switch format {

        case .machO:
            // Byte 0 tells byte order: CF or CE means the file is little-endian.
            let littleEndian = data[0] == 0xCF || data[0] == 0xCE
            // Store the endianness for the UI.
            info.endianness = littleEndian ? .little : .big
            // 64-bit magic has CF somewhere in the first or last byte (depends on byte order).
            info.bitness = (data[0] == 0xCF || data[3] == 0xCF) ? "64-bit" : "32-bit"
            // cputype is a 32-bit field at byte offset 4, read with the file's byte order.
            if let cpuType = readU32(data, at: 4, littleEndian: littleEndian) {
                // Map the Mach-O CPU type constants to our enum.
                switch cpuType {
                case 0x0100_000C: info.cpu = .arm64      // CPU_TYPE_ARM64 (ARM + 64-bit ABI flag)
                case 0x0000_000C: info.cpu = .armv7      // CPU_TYPE_ARM (32-bit)
                case 0x0100_0007: info.cpu = .x86_64     // CPU_TYPE_X86_64
                case 0x0000_0007: info.cpu = .x86        // CPU_TYPE_X86
                default: info.notes.append("cputype 0x" + String(cpuType, radix: 16))
                }
            }
            // filetype is a 32-bit field at byte offset 12: what kind of Mach-O image this is.
            if let fileType = readU32(data, at: 12, littleEndian: littleEndian) {
                // Lookup table of the common MH_* filetype values.
                let names: [UInt32: String] = [1: "object", 2: "executable", 6: "dylib", 8: "bundle", 11: "kernel extension"]
                // Append the name, or the raw number if unknown.
                info.notes.append("filetype: " + (names[fileType] ?? "other (\(fileType))"))
            }

        case .fatMachO:
            // Fat headers are always big-endian, even on little-endian machines.
            info.endianness = .big
            // Several architectures are inside, so no single bitness applies.
            info.bitness = "multi"
            // nfat_arch: number of architecture slices, a big-endian 32-bit field at offset 4.
            if let count = readU32(data, at: 4, littleEndian: false) {
                info.notes.append("architectures in fat header: \(count)")
            }

        case .elf:
            // EI_CLASS at byte 4: 1 = 32-bit, 2 = 64-bit.
            info.bitness = data[4] == 2 ? "64-bit" : "32-bit"
            // EI_DATA at byte 5: 1 = little-endian, 2 = big-endian.
            let littleEndian = data[5] == 1
            // Save the endianness for display.
            info.endianness = littleEndian ? .little : .big
            // e_machine is a 16-bit field at byte 18: which CPU the file targets.
            if let machine = readU16(data, at: 18, littleEndian: littleEndian) {
                // Map the ELF machine numbers (EM_*) to our CPU enum.
                switch machine {
                case 0x03: info.cpu = .x86          // EM_386
                case 0x3E: info.cpu = .x86_64       // EM_X86_64
                case 0x28: info.cpu = .armv7        // EM_ARM (32-bit ARM, common on Android)
                case 0xB7: info.cpu = .arm64        // EM_AARCH64
                default: info.notes.append("e_machine 0x" + String(machine, radix: 16))
                }
            }
            // e_type is a 16-bit field at byte 16: relocatable, executable, shared object, or core.
            if let eType = readU16(data, at: 16, littleEndian: littleEndian) {
                // Lookup of the ET_* values.
                let names: [UInt16: String] = [1: "relocatable", 2: "executable", 3: "shared object", 4: "core dump"]
                // Append the readable name.
                info.notes.append("type: " + (names[eType] ?? "other"))
            }

        case .pe:
            // PE headers are always little-endian.
            info.endianness = .little
            // e_lfanew (offset 0x3C) points to the "PE\0\0" signature; default to 0 if unreadable.
            let peOffset = Int(readU32(data, at: 0x3C, littleEndian: true) ?? 0)
            // The COFF header starts 4 bytes after the signature; its first field is Machine (16-bit).
            if let machine = readU16(data, at: peOffset + 4, littleEndian: true) {
                // Map the IMAGE_FILE_MACHINE_* values.
                switch machine {
                case 0x014C: info.cpu = .x86        // IMAGE_FILE_MACHINE_I386
                case 0x8664: info.cpu = .x86_64     // IMAGE_FILE_MACHINE_AMD64
                case 0x01C4: info.cpu = .armv7      // IMAGE_FILE_MACHINE_ARMNT (ARM Thumb-2)
                case 0xAA64: info.cpu = .arm64      // IMAGE_FILE_MACHINE_ARM64
                default: info.notes.append("Machine 0x" + String(machine, radix: 16))
                }
            }
            // The optional header magic sits 24 bytes after the signature: 0x10B = PE32, 0x20B = PE32+ (64-bit).
            info.bitness = readU16(data, at: peOffset + 24, littleEndian: true) == 0x20B ? "64-bit" : "32-bit"

        case .zipArchive:
            // A ZIP has no CPU of its own; point the analyst at the contents instead.
            info.notes.append("ZIP container: look for Payload/ (IPA) or classes.dex (APK) inside")

        case .raw:
            // No magic means entropy and strings are the main clues.
            info.notes.append("No known magic: use the entropy strip and strings to decide")
        }
        // Return the completed header record.
        return info
    }

    // MARK: Hashing and entropy

    /// Computes the SHA-256 digest of the whole file as lowercase hex.
    /// - Parameter data: the file bytes.
    static func sha256Hex(_ data: Data) -> String {
        // One-shot hash: CryptoKit reads the whole Data and returns a 32-byte digest.
        let digest = SHA256.hash(data: data)
        // Turn each byte into two hex characters and join them into one string.
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Returns the first `count` bytes as space-separated uppercase hex, e.g. "7F 45 4C 46".
    /// - Parameters:
    ///   - data: the file bytes.
    ///   - count: how many leading bytes to show.
    static func hexPreview(_ data: Data, count: Int) -> String {
        // prefix(n) takes at most n bytes, so short files do not crash.
        data.prefix(count).map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// Shannon entropy of a byte range: H = -sum(p * log2(p)) over all byte values.
    /// - Parameters:
    ///   - data: the file bytes.
    ///   - range: which bytes to measure.
    /// - Returns: entropy in bits per byte, from 0.0 to 8.0.
    static func shannonEntropy(_ data: Data, range: Range<Int>) -> Double {
        // Frequency table: one counter for each of the 256 possible byte values.
        var counts = [Int](repeating: 0, count: 256)
        // Count every byte in the range. The UInt8 value is used directly as an index 0...255.
        for i in range {
            counts[Int(data[i])] += 1
        }
        // Number of bytes measured, as Double for the division below.
        let total = Double(range.count)
        // An empty range has no entropy; return 0 instead of dividing by zero.
        guard total > 0 else { return 0 }
        // Running sum of the entropy terms.
        var h = 0.0
        // Only byte values that actually occur contribute (log2(0) is undefined).
        for c in counts where c > 0 {
            // Probability of this byte value in the range.
            let p = Double(c) / total
            // Each value adds -p*log2(p); the minus sign makes the total positive.
            h -= p * log2(p)
        }
        // Result is in bits per byte.
        return h
    }

    /// Splits the file into 4 KB blocks and computes the entropy of each.
    /// - Parameter data: the file bytes.
    /// - Returns: one `EntropyBlock` per block, in file order.
    static func entropyMap(_ data: Data) -> [EntropyBlock] {
        // Output array; each element is small (two numbers), so memory stays low even for big files.
        var blocks: [EntropyBlock] = []
        // Start of the current block.
        var start = 0
        // Walk the file one block at a time.
        while start < data.count {
            // The last block may be shorter than 4 KB, so clamp its end to the file size.
            let end = min(start + entropyBlockSize, data.count)
            // Measure this block and store the result with its offset.
            blocks.append(EntropyBlock(offset: start, value: shannonEntropy(data, range: start..<end)))
            // Move to the next block.
            start = end
        }
        // Return the full strip.
        return blocks
    }

    // MARK: Strings

    /// Streams through the bytes and returns printable runs of at least `minLength` characters.
    /// It never copies the whole file: it reads one byte at a time and only builds Strings for matches.
    /// - Parameters:
    ///   - data: the file bytes.
    ///   - minLength: shortest run to keep (for example 4).
    ///   - utf16: false = ASCII (1 byte per char); true = UTF-16LE (char byte followed by 0x00).
    ///   - limit: maximum number of results, to protect memory on huge files.
    static func extractStrings(_ data: Data, minLength: Int, utf16: Bool, limit: Int) -> [FoundString] {
        // Results accumulate here.
        var results: [FoundString] = []
        // Distance in bytes between two characters: 1 for ASCII, 2 for UTF-16LE.
        let step = utf16 ? 2 : 1
        // Start offset of the run we are currently inside; -1 means "not inside a run".
        var runStart = -1
        // Current scan position.
        var index = 0

        // Converts a finished run [start, end) into a FoundString if it is long enough.
        // Nested function: it captures `results`, `minLength`, `utf16`, `limit` and `step` from the outer scope.
        func flush(_ start: Int, _ end: Int) {
            // Number of characters in the run (bytes divided by bytes-per-character).
            let chars = (end - start) / step
            // Drop runs that are too short or once the result cap is reached.
            guard chars >= minLength, results.count < limit else { return }
            // Collect only the character bytes (for UTF-16 skip the 0x00 high bytes).
            var bytes: [UInt8] = []
            // Pre-size the buffer to avoid repeated reallocations.
            bytes.reserveCapacity(chars)
            // Index walker for the run.
            var i = start
            // Step over the run one character at a time.
            while i < end {
                // Keep the low byte of each character (printable ASCII lives in that byte).
                bytes.append(data[i])
                // Jump to the next character.
                i += step
            }
            // Decode as UTF-8: printable ASCII is a valid subset of UTF-8, so this is always safe.
            let text = String(decoding: bytes, as: UTF8.self)
            // Store the match with its file offset.
            results.append(FoundString(offset: start, text: text, isUTF16: utf16))
        }

        // Main scan loop: stop at end of file or when the result cap is reached.
        while index < data.count && results.count < limit {
            // Decide whether a printable character starts at `index`.
            let isCharHere: Bool
            if utf16 {
                // UTF-16LE: the char byte must be printable AND the next byte must be 0x00.
                isCharHere = index + 1 < data.count && data[index + 1] == 0 && isPrintable(data[index])
            } else {
                // ASCII: the single byte must be printable.
                isCharHere = isPrintable(data[index])
            }
            if isCharHere {
                // Start a new run if we are not already inside one.
                if runStart < 0 { runStart = index }
            } else if runStart >= 0 {
                // The run just ended at `index`: emit it and reset.
                flush(runStart, index)
                runStart = -1
            }
            // Advance by one character (1 byte for ASCII, 2 bytes for UTF-16).
            index += step
        }
        // If the file ended while still inside a run, emit that final run (clamped to file size).
        if runStart >= 0 { flush(runStart, min(index, data.count)) }
        // Return the matches in file order.
        return results
    }

    /// True for printable 7-bit ASCII: space (0x20) through tilde (0x7E).
    /// - Parameter b: one byte.
    static func isPrintable(_ b: UInt8) -> Bool {
        // ClosedRange check is a single comparison pair; the compiler optimises it well.
        return (0x20...0x7E).contains(b)
    }

    // MARK: Hex paste parsing

    /// Converts pasted hex text (for example "7F 45 4C 46" or "7f454c46") into raw bytes.
    /// Non-hex characters such as spaces, newlines and colons are ignored.
    /// - Parameter text: the clipboard string.
    /// - Returns: the bytes, or nil if there is no usable, even-length hex content.
    static func parseHex(_ text: String) -> Data? {
        // Keep only characters that are hex digits (0-9, a-f, A-F).
        let digits = text.filter { $0.isHexDigit }
        // Each byte needs exactly two hex digits, so the count must be non-zero and even.
        guard !digits.isEmpty, digits.count % 2 == 0 else { return nil }
        // Output buffer.
        var bytes: [UInt8] = []
        // Pre-size for the expected number of bytes.
        bytes.reserveCapacity(digits.count / 2)
        // Walk the digit string two characters at a time.
        var idx = digits.startIndex
        while idx < digits.endIndex {
            // The index two characters further on marks the end of this pair.
            let next = digits.index(idx, offsetBy: 2)
            // Parse the pair as a base-16 number; fails only if something is wrong with the pair.
            guard let byte = UInt8(digits[idx..<next], radix: 16) else { return nil }
            // Save the decoded byte.
            bytes.append(byte)
            // Continue from the pair's end.
            idx = next
        }
        // Wrap the bytes in Data for the rest of the app.
        return Data(bytes)
    }

    // MARK: Top-level triage

    /// Runs every header and entropy check and packages the result. Call from a background task for large files.
    /// - Parameters:
    ///   - data: the file bytes.
    ///   - fileName: display name; its extension is used as a hint for archives.
    /// - Returns: a complete `TriageReport`.
    static func analyze(_ data: Data, fileName: String) -> TriageReport {
        // Identify the format from the magic bytes.
        let format = detectFormat(data)
        // Parse the header for that format.
        var header = parseHeader(data, format: format)
        // The file extension is an extra clue for ZIP-based packages.
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        // Only add the hint for archives that have an extension.
        if format == .zipArchive, !ext.isEmpty {
            // Name the likely package type from the extension.
            let kind = ext == "ipa" ? "an iOS app bundle" : (ext == "apk" ? "an Android package" : "a generic archive")
            header.notes.append("extension .\(ext) suggests \(kind)")
        }
        // Package everything into one report value.
        return TriageReport(
            fileName: fileName,                                              // display name
            byteCount: data.count,                                           // size in bytes
            sha256: sha256Hex(data),                                         // digest
            header: header,                                                  // header facts
            overallEntropy: shannonEntropy(data, range: 0..<data.count),     // whole-file entropy
            blocks: entropyMap(data)                                         // per-block strip
        )
    }

    // MARK: ARM64 window decoding

    /// Decodes consecutive 32-bit ARM64 words starting at `start`.
    /// Branch targets are shown as FILE offsets; add the image's load address to get virtual addresses.
    /// - Parameters:
    ///   - data: the file bytes.
    ///   - start: first byte offset (should be a multiple of 4 for real code).
    ///   - count: how many instructions to decode.
    static func decodeArm64Window(_ data: Data, start: Int, count: Int) -> [Arm64Decoded] {
        // Output list.
        var out: [Arm64Decoded] = []
        // Current instruction offset.
        var off = start
        // Keep going until we have `count` instructions or run out of bytes.
        while out.count < count && off >= 0 && off + 4 <= data.count {
            // ARM64 instructions are always 4 bytes and stored little-endian on iOS/Android.
            let word = readU32(data, at: off, littleEndian: true) ?? 0
            // Decode the word into a mnemonic and operand text.
            let (mnemonic, operands) = Arm64Decoder.decode(word, address: UInt64(off))
            // Save the decoded instruction.
            out.append(Arm64Decoded(offset: off, word: word, mnemonic: mnemonic, operands: operands))
            // Each instruction is 4 bytes, so the next one starts 4 bytes later.
            off += 4
        }
        // Return the decoded list.
        return out
    }
}

// MARK: - ARM64 decoder

/// Lightweight decoder for common fixed-width 32-bit AArch64 encodings.
/// It uses bit masks: `word & mask == pattern` checks whether the fixed bits of an encoding match.
enum Arm64Decoder {

    /// Decodes one 32-bit instruction.
    /// - Parameters:
    ///   - w: the 32-bit instruction word, already assembled in little-endian order.
    ///   - address: the instruction's address, used to compute branch targets.
    /// - Returns: (mnemonic, operands). Unknown encodings return "(unknown)" plus the raw word.
    static func decode(_ w: UInt32, address: UInt64) -> (String, String) {
        // Exact encodings come first, because looser bit masks below could also match them.
        // NOP: the fixed encoding D503201F.
        if w == 0xD503_201F {
            return ("nop", "")
        }
        // RET Xn: fixed bits 0xD65F0000 with the register number Rn in bits 9..5. Mask keeps only fixed bits.
        if (w & 0xFFFF_FC1F) == 0xD65F_0000 {
            // Extract Rn from bits 9..5.
            let rn = Int((w >> 5) & 0x1F)
            // RET with no operand means "return via X30" (the link register), the common case.
            return ("ret", rn == 30 ? "" : reg(rn, is64: true))
        }
        // SVC #imm16: supervisor call (syscall). imm16 lives in bits 20..5.
        if (w & 0xFFE0_001F) == 0xD400_0001 {
            // Extract the 16-bit immediate and show it in hex.
            return ("svc", "#0x" + String((w >> 5) & 0xFFFF, radix: 16))
        }
        // The top six bits select the major instruction group. Switch on them directly.
        switch w >> 26 {
        // 000101: B (unconditional branch, no link).
        case 0b000101:
            return ("b", branchTarget(w, address: address))
        // 100101: BL (branch with link: saves return address in X30). Typical for function calls.
        case 0b100101:
            return ("bl", branchTarget(w, address: address))
        default:
            // Not a branch: keep checking other patterns below.
            break
        }
        // MOV register is an alias of ORR Rd, XZR, Rm. The fixed bits are 0x2A0003E0 (32-bit) or 0xAA0003E0 (64-bit).
        // The sf bit (31) is masked out so one comparison covers both widths.
        if (w & 0x7FE0_FFE0) == 0x2A00_03E0 {
            // sf bit: 1 = 64-bit X registers, 0 = 32-bit W registers.
            let is64 = (w >> 31) == 1
            // Rd is bits 4..0, Rm is bits 20..16.
            let rd = Int(w & 0x1F)
            let rm = Int((w >> 16) & 0x1F)
            return ("mov", reg(rd, is64: is64) + ", " + reg(rm, is64: is64))
        }
        // MOVZ Rd, #imm16{, LSL #shift}: fixed bits 0x52800000 / 0xD2800000. Mask out sf (31) and hw (22..21).
        if (w & 0x7F80_0000) == 0x5280_0000 {
            // sf bit selects the register width.
            let is64 = (w >> 31) == 1
            // hw selects which 16-bit lane is written: shift = hw * 16.
            let hw = (w >> 21) & 0x3
            // The 16-bit immediate sits in bits 20..5.
            let imm16 = (w >> 5) & 0xFFFF
            // Build "x0, #0x1234".
            var text = reg(Int(w & 0x1F), is64: is64) + ", #0x" + String(imm16, radix: 16)
            // Only mention a shift when it is non-zero.
            if hw != 0 {
                text += ", lsl #\(hw * 16)"
            }
            return ("movz", text)
        }
        // ADD/SUB (immediate): bits 28..23 equal 100010.
        if (w >> 23) & 0x3F == 0b100010 {
            // sf: width of the registers.
            let is64 = (w >> 31) == 1
            // op: 1 = SUB, 0 = ADD.
            let isSub = (w >> 30) & 1 == 1
            // S: 1 = also set condition flags (ADDS/SUBS).
            let setsFlags = (w >> 29) & 1 == 1
            // 12-bit immediate in bits 21..10.
            var imm = Int((w >> 10) & 0xFFF)
            // sh: when set, the immediate is shifted left by 12 bits.
            if (w >> 22) & 1 == 1 {
                imm <<= 12
            }
            // Source register Rn: bits 9..5.
            let rn = Int((w >> 5) & 0x1F)
            // Destination register Rd: bits 4..0.
            let rd = Int(w & 0x1F)
            // Immediate as hex text.
            let immText = "#0x" + String(imm, radix: 16)
            // CMP is SUBS with destination XZR (register 31): print the friendlier alias.
            if isSub && setsFlags && rd == 31 {
                return ("cmp", reg(rn, is64: is64, allowSP: true) + ", " + immText)
            }
            // Choose "add"/"sub" and add an "s" when flags are set.
            let base = isSub ? "sub" : "add"
            let name = setsFlags ? base + "s" : base
            // Register 31 means SP here unless flags are set (then it means XZR).
            return (name, reg(rd, is64: is64, allowSP: !setsFlags) + ", " + reg(rn, is64: is64, allowSP: true) + ", " + immText)
        }
        // Nothing matched: show the raw word so the analyst can look it up manually.
        return ("(unknown)", String(format: ".word 0x%08X", w))
    }

    /// Formats a register number as its ARM64 name.
    /// - Parameters:
    ///   - n: register number 0...31.
    ///   - is64: true for X registers, false for W registers.
    ///   - allowSP: true when register 31 means the stack pointer, false when it means the zero register.
    static func reg(_ n: Int, is64: Bool, allowSP: Bool = false) -> String {
        // Register 31 is special: it is either the stack pointer (SP) or the zero register (XZR/WZR).
        if n == 31 {
            if allowSP {
                return is64 ? "sp" : "wsp"
            }
            return is64 ? "xzr" : "wzr"
        }
        // Normal registers: prefix "x" for 64-bit or "w" for 32-bit, followed by the number.
        return (is64 ? "x" : "w") + String(n)
    }

    /// Computes the destination of a B or BL instruction.
    /// The 26-bit immediate is a signed count of 4-byte instructions relative to this instruction.
    /// - Parameters:
    ///   - w: the instruction word.
    ///   - address: this instruction's address.
    /// - Returns: hex text of the target address.
    static func branchTarget(_ w: UInt32, address: UInt64) -> String {
        // Keep the low 26 bits, move them to the top of a 32-bit value, then arithmetic-shift back down.
        // The arithmetic shift copies the sign bit, which sign-extends the 26-bit number.
        let imm = Int32(bitPattern: (w & 0x03FF_FFFF) << 6) >> 6
        // Each offset unit is one 4-byte instruction, so multiply by 4 to get bytes.
        let delta = Int64(imm) * 4
        // Add the signed byte delta to the current address (wrapping arithmetic avoids traps).
        let target = UInt64(bitPattern: Int64(bitPattern: address) &+ delta)
        // Show the target as hex.
        return "0x" + String(target, radix: 16)
    }
}

// MARK: - x86 hints

/// Very small x86 / x86_64 hint generator. Full x86 decoding is variable-length and large,
/// so this only names common prefixes and the first opcode byte.
enum X86Hints {

    /// Describes the instruction at `offset` in plain words.
    /// - Parameters:
    ///   - data: the file bytes.
    ///   - offset: where the instruction starts.
    /// - Returns: text such as "LOCK + two-byte opcode 0F 0B", or an explanation if out of range.
    static func hint(_ data: Data, at offset: Int) -> String {
        // Bounds check.
        guard offset >= 0, offset < data.count else { return "offset out of range" }
        // x86 instructions are at most 15 bytes, so never look further than that.
        let end = min(offset + 15, data.count)
        // Current position while stepping over prefixes.
        var i = offset
        // Names of prefixes found in front of the opcode.
        var prefixes: [String] = []
        // Consume prefix bytes one by one.
        while i < end {
            // The candidate byte.
            let b = data[i]
            // Look up what this byte means as a prefix; empty string = not a prefix.
            let name: String
            switch b {
            case 0x66: name = "operand-size"                      // switches 16/32-bit operand size
            case 0x67: name = "address-size"                      // switches address size
            case 0xF0: name = "LOCK"                              // atomic memory access
            case 0xF2: name = "REPNE"                             // repeat prefix / SSE2 selector
            case 0xF3: name = "REP"                               // repeat prefix / SSE selector
            case 0x2E, 0x36, 0x3E, 0x26, 0x64, 0x65: name = "segment" // segment overrides
            case 0x40...0x4F: name = "REX (x86_64) / INC-DEC (x86)"   // REX in 64-bit mode
            default: name = ""                                    // not a prefix: stop
            }
            // An empty name means the byte is the opcode, so leave the loop.
            if name.isEmpty { break }
            // Record the prefix and move on.
            prefixes.append(name)
            i += 1
        }
        // If only prefixes were present there is no opcode to describe.
        guard i < data.count else { return "prefixes only" }
        // The opcode byte itself.
        let op = data[i]
        // The description we will build for the opcode.
        let desc: String
        // Major one-byte opcodes.
        switch op {
        case 0x90: desc = "NOP"
        case 0xC3: desc = "RET"
        case 0xC2: desc = "RET imm16"
        case 0xCC: desc = "INT3 (breakpoint)"
        case 0xE8: desc = "CALL rel32"
        case 0xE9: desc = "JMP rel32"
        case 0xEB: desc = "JMP rel8"
        case 0x50...0x57: desc = "PUSH reg"
        case 0x58...0x5F: desc = "POP reg"
        case 0x0F:
            // 0x0F escapes to two-byte opcodes; read the second byte if it exists.
            let second: UInt8 = (i + 1 < data.count) ? data[i + 1] : 0
            // Common two-byte opcodes.
            switch second {
            case 0x05: desc = "SYSCALL"
            case 0x0B: desc = "UD2 (undefined instruction)"
            case 0x80...0x8F: desc = "Jcc rel32 (conditional jump)"
            default: desc = String(format: "two-byte opcode 0F %02X", second)
            }
        case 0xFF:
            // For FF, the ModRM byte's reg field (bits 5..3) chooses the operation.
            let modrm: UInt8 = (i + 1 < data.count) ? data[i + 1] : 0
            switch (modrm >> 3) & 0x7 {
            case 2: desc = "CALL r/m (indirect)"
            case 4: desc = "JMP r/m (indirect)"
            default: desc = "group FF instruction"
            }
        default:
            // Anything else: just show the opcode byte.
            desc = String(format: "opcode 0x%02X", op)
        }
        // Join prefixes and opcode description with " + ".
        return (prefixes + [desc]).joined(separator: " + ")
    }
}
