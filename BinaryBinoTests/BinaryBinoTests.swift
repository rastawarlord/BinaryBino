// BinaryBinoTests.swift
// Unit tests for the pure logic: ARM64 decoder, entropy, hex parsing, format detection,
// string extraction, and the permission guardrail. Runs in the iOS Simulator with no extra packages.

import XCTest  // Apple's test framework: provides XCTestCase and the XCTAssert family.
@testable import BinaryBino  // Gives the tests access to internal types (BinaryAnalyzer, GuardrailManager, ...).

/// Groups the analyzer tests in one class so Xcode lists them together in the Test navigator.
final class BinaryAnalyzerTests: XCTestCase {

    // MARK: - ARM64 decoder

    /// Checks each known 32-bit ARM64 word against the expected mnemonic and operand text.
    /// Encodings are the real little-endian instruction words; addresses are the instruction's own offset.
    func testArm64DecoderKnownWords() {
        /// Each row: (encoded word, address, expected mnemonic, expected operand text).
        let cases: [(UInt32, UInt64, String, String)] = [
            (0x9400_0001, 0, "bl", "0x4"),            // BL +4 bytes from address 0
            (0x97FF_FFFF, 8, "bl", "0x4"),            // BL imm26 = -1 (-4 bytes) from address 8: sign extension
            (0x1400_0002, 0, "b", "0x8"),             // B +8 bytes
            (0xD65F_03C0, 0, "ret", ""),              // RET (uses x30)
            (0xD503_201F, 0, "nop", ""),              // NOP
            (0xAA01_03E0, 0, "mov", "x0, x1"),        // MOV x0, x1
            (0x9100_0400, 0, "add", "x0, x0, #0x1"),  // ADD x0, x0, #1
            (0xD100_43FF, 0, "sub", "sp, sp, #0x10"), // SUB sp, sp, #16
            (0x5280_0020, 0, "movz", "w0, #0x1"),     // MOVZ w0, #1
            (0xD400_0001, 0, "svc", "#0x0"),          // SVC #0
        ]
        // Check every row; XCTest reports each failing row with its word for quick diagnosis.
        for (word, address, wantName, wantOps) in cases {
            // Ask the decoder for the mnemonic and operands of this word at this address.
            let (name, ops) = Arm64Decoder.decode(word, address: address)
            // Compare the mnemonic exactly, and the operands by containment (branches print a target, not a fixed string).
            XCTAssertEqual(name, wantName, String(format: "mnemonic for 0x%08X", word))
            if wantOps.isEmpty {
                // No operands expected: the decoder must return an empty operand string.
                XCTAssertTrue(ops.isEmpty, String(format: "operands for 0x%08X", word))
            } else {
                // Operands expected: the decoder output must contain the expected text.
                XCTAssertTrue(ops.contains(wantOps), "operands '\(ops)' for 0x\(String(word, radix: 16))")
            }
        }
    }

    // MARK: - Entropy

    /// An all-zero block has no randomness, so Shannon entropy must be exactly 0.
    func testEntropyOfZeroBlockIsZero() {
        // 4096 zero bytes: one symbol with probability 1, so H = 0.
        let zeros = Data(count: 4096)
        XCTAssertEqual(BinaryAnalyzer.shannonEntropy(zeros, range: 0..<4096), 0.0, accuracy: 1e-9)
    }

    /// 256 distinct byte values, each once, is the maximum: H = log2(256) = 8 bits per byte.
    func testEntropyOfAllByteValuesIsEight() {
        // Build the sequence 0x00 ... 0xFF.
        let allBytes = Data((0..<256).map { UInt8($0) })
        XCTAssertEqual(BinaryAnalyzer.shannonEntropy(allBytes, range: 0..<256), 8.0, accuracy: 1e-9)
    }

    // MARK: - Hex paste parsing

    /// Spaces between hex pairs must be ignored and the result decoded to raw bytes.
    func testParseHexAcceptsSpacedInput() {
        // Parse the ELF magic written with spaces.
        let parsed = BinaryAnalyzer.parseHex("7f 45 4c 46")
        // Expect the four bytes 7F 45 4C 46.
        XCTAssertEqual(parsed.map { Array($0) }, [0x7F, 0x45, 0x4C, 0x46])
    }

    /// An odd number of hex digits cannot form whole bytes, so parsing must fail with nil.
    func testParseHexRejectsOddLength() {
        XCTAssertNil(BinaryAnalyzer.parseHex("abc"))
    }

    // MARK: - Format detection

    /// A 64-byte blob starting with the ELF magic and e_machine = AArch64 must be detected as ELF.
    func testDetectsELFAndReadsArm64() {
        // Start with the ELF magic 7F 'E' 'L' 'F', then EI_CLASS=2 (64-bit), EI_DATA=1 (little-endian), EI_VERSION=1.
        var elf = Data([0x7F, 0x45, 0x4C, 0x46, 2, 1] + [UInt8](repeating: 0, count: 58))
        // e_machine lives at bytes 18..19; 0xB7 is AArch64.
        elf[18] = 0xB7
        // Detect the format from the magic bytes.
        let format = BinaryAnalyzer.detectFormat(elf)
        XCTAssertEqual(format, .elf)
        // Parse the header and check the CPU, bitness, and endianness fields.
        let header = BinaryAnalyzer.parseHeader(elf, format: format)
        XCTAssertEqual(header.cpu, .arm64)
        XCTAssertEqual(header.bitness, "64-bit")
    }

    // MARK: - Strings

    /// ASCII extraction must return "Hello" and skip the UTF-16 "World" (which has no ASCII runs of 4+).
    func testExtractsAsciiStrings() {
        // Bytes: padding, "Hello", padding, then "World" encoded as UTF-16LE.
        var blob = Data([0, 0, 0x48, 0x65, 0x6C, 0x6C, 0x6F, 0, 0, 0])
        blob.append(contentsOf: [0x57, 0, 0x6F, 0, 0x72, 0, 0x6C, 0, 0x64, 0])
        // Run the ASCII extractor with a minimum length of 4.
        let hits = BinaryAnalyzer.extractStrings(blob, minLength: 4, utf16: false, limit: 100)
        XCTAssertEqual(hits.map { $0.text }, ["Hello"])
    }

    /// UTF-16LE extraction must return "World" and ignore the ASCII "Hello".
    func testExtractsUtf16Strings() {
        // Same blob as above.
        var blob = Data([0, 0, 0x48, 0x65, 0x6C, 0x6C, 0x6F, 0, 0, 0])
        blob.append(contentsOf: [0x57, 0, 0x6F, 0, 0x72, 0, 0x6C, 0, 0x64, 0])
        // Run the UTF-16LE extractor with a minimum length of 4.
        let hits = BinaryAnalyzer.extractStrings(blob, minLength: 4, utf16: true, limit: 100)
        XCTAssertEqual(hits.map { $0.text }, ["World"])
    }
}

/// Tests for the permission switches and the audit log.
/// The guardrail stores its switches in UserDefaults, so each test resets them first.
@MainActor
final class GuardrailManagerTests: XCTestCase {

    /// Runs before each test: return all three switches to ON so tests start from a known state.
    override func setUp() {
        // Call the superclass setup, as XCTest requires.
        super.setUp()
        // Create a fresh guardrail; it reads the saved switches, so set them back to on.
        let guardrails = GuardrailManager()
        guardrails.canReadFiles = true
        guardrails.canModifyEntries = true
        guardrails.canWriteExports = true
    }

    /// Each guarded action must be governed by exactly the family the spec assigns it.
    func testActionsMapToPermissionFamilies() {
        XCTAssertEqual(GuardedAction.importBinary.permission, .read)
        XCTAssertEqual(GuardedAction.pasteHex.permission, .read)
        XCTAssertEqual(GuardedAction.stagePatch.permission, .modify)
        XCTAssertEqual(GuardedAction.addNote.permission, .modify)
        XCTAssertEqual(GuardedAction.exportBinary.permission, .write)
        XCTAssertEqual(GuardedAction.exportReport.permission, .write)
    }

    /// With every switch on, a request is allowed and the decision is logged as allowed.
    func testRequestAllowedWhenSwitchOn() {
        let guardrails = GuardrailManager()
        XCTAssertTrue(guardrails.request(.importBinary))
        XCTAssertEqual(guardrails.auditLog.last?.allowed, true)
    }

    /// With the MODIFY switch off, a patch is blocked and the block is still logged.
    func testRequestBlockedWhenSwitchOff() {
        let guardrails = GuardrailManager()
        guardrails.canModifyEntries = false
        XCTAssertFalse(guardrails.request(.saveEdits))
        XCTAssertEqual(guardrails.auditLog.last?.allowed, false)
        XCTAssertEqual(guardrails.auditLog.last?.permission, .modify)
    }

    /// Every request appends one entry, whether allowed or blocked, so the log is complete.
    func testEveryRequestIsLogged() {
        let guardrails = GuardrailManager()
        guardrails.canWriteExports = false
        _ = guardrails.request(.importBinary)   // allowed
        _ = guardrails.request(.exportReport)   // blocked
        XCTAssertEqual(guardrails.auditLog.count, 2)
    }
}
