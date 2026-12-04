// BinaryBinoTests.swift
// Unit tests for the pure logic: ARM64 decoder, entropy, hex parsing, format detection,
// string extraction, and the permission guardrail. Runs in the iOS Simulator with no extra packages.

import XCTest  // Apple's test framework: provides XCTestCase and the XCTAssert family.
import SwiftUI  // FileDocument configuration types, used by the document round-trip tests.
import UniformTypeIdentifiers  // UTType, used to check export content types.
import UIKit  // UIPasteboard, used by the clipboard tests.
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

    /// Name of the private UserDefaults suite used only by these tests. It is separate from the app's own store.
    private let suiteName = "BinaryBinoTests.guardrail"
    /// The private store the tests save switches into.
    var defaults: UserDefaults!

    /// Runs before each test: create an empty private store, so every test starts with all switches at their default (ON).
    override func setUp() {
        // Call the superclass setup, as XCTest requires.
        super.setUp()
        // Open the private suite and wipe anything a previous run left behind.
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// Runs after each test: wipe the private store so nothing carries over to the next test.
    override func tearDown() {
        // Remove the suite contents again.
        defaults.removePersistentDomain(forName: suiteName)
        // Drop the reference.
        defaults = nil
        // Call the superclass teardown, as XCTest requires.
        super.tearDown()
    }

    /// Builds a guardrail that saves into the test's private store instead of the app's store.
    private func makeManager() -> GuardrailManager {
        // Pass the private suite to the initializer.
        GuardrailManager(defaults: defaults)
    }

    /// Switches saved by one guardrail must be read back by a new guardrail using the same store (persistence works).
    func testSwitchesPersistAcrossInstances() {
        // First guardrail turns the WRITE switch off; the change is saved immediately by its didSet.
        let first = makeManager()
        first.canWriteExports = false
        // A second guardrail on the same store loads the saved value.
        let second = makeManager()
        XCTAssertFalse(second.canWriteExports)
    }

    /// Changing a switch in a test must not change the app's real store (the bug this test guards against).
    func testTestsDoNotTouchAppDefaults() {
        // The key name the app uses for the MODIFY switch (kept as a literal because the key enum is private).
        let appKey = "guard.canModifyEntries"
        // Remember what the app's store holds right now.
        let before = UserDefaults.standard.object(forKey: appKey) as? Bool
        // Flip the switch on a test guardrail.
        let guardrails = makeManager()
        guardrails.canModifyEntries = false
        // The app's store must be exactly as it was.
        XCTAssertEqual(UserDefaults.standard.object(forKey: appKey) as? Bool, before)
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
        let guardrails = makeManager()
        XCTAssertTrue(guardrails.request(.importBinary))
        XCTAssertEqual(guardrails.auditLog.last?.allowed, true)
    }

    /// With the MODIFY switch off, a patch is blocked and the block is still logged.
    func testRequestBlockedWhenSwitchOff() {
        let guardrails = makeManager()
        guardrails.canModifyEntries = false
        XCTAssertFalse(guardrails.request(.saveEdits))
        XCTAssertEqual(guardrails.auditLog.last?.allowed, false)
        XCTAssertEqual(guardrails.auditLog.last?.permission, .modify)
    }

    /// Every request appends one entry, whether allowed or blocked, so the log is complete.
    func testEveryRequestIsLogged() {
        let guardrails = makeManager()
        guardrails.canWriteExports = false
        _ = guardrails.request(.importBinary)   // allowed
        _ = guardrails.request(.exportReport)   // blocked
        XCTAssertEqual(guardrails.auditLog.count, 2)
    }
}


// MARK: - Feature tests: payload classification, archive reading, and the opening rules

/// Fixture bytes made by the system `zip` and `gzip` tools, so the tests run against real DEFLATE data.
enum Fixtures {
    /// A ZIP holding `program.bin` (a 128-byte ELF-style program) and `readme.txt` (460 bytes of text).
    static let zipBinaryAndText = Data(base64Encoded: "UEsDBBQAAgAIAIOeg10ALVfQewAAAIAAAAALAAAAcHJvZ3JhbS5iaW6rd/VxY2JkZEAAOzDZvubiNwXXrP4tN5k1fIum73nIbRBaNf/IS2GL2KblZz5KO6R2rb/yU9kjd9L2O2zaAaWz9j/hM46oXXT8jZh1Quuq81/knDN6N11nVPMumLrrPqdecMXcQ88FzaIblp56L2mX3LH20ndFt+wJWwFQSwMEFAACAAgAg56DXeBs5dEeAAAAzAEAAAoAAAByZWFkbWUudHh0y0jNyclXSCvKz1VIVChJrShRSMvMSeXKGBUeesIAUEsBAh4DFAACAAgAg56DXQAtV9B7AAAAgAAAAAsAAAAAAAAAAAAAAKSBAAAAAHByb2dyYW0uYmluUEsBAh4DFAACAAgAg56DXeBs5dEeAAAAzAEAAAoAAAAAAAAAAQAAAKSBpAAAAHJlYWRtZS50eHRQSwUGAAAAAAIAAgBxAAAA6gAAAAAA")!
    /// A ZIP holding only `readme.txt`.
    static let zipTextOnly = Data(base64Encoded: "UEsDBBQAAgAIAIOeg13gbOXRHgAAAMwBAAAKAAAAcmVhZG1lLnR4dMtIzcnJV0grys9VSFQoSa0oUUjLzEnlyhgVHnrCAFBLAQIeAxQAAgAIAIOeg13gbOXRHgAAAMwBAAAKAAAAAAAAAAEAAACkgQAAAAByZWFkbWUudHh0UEsFBgAAAAABAAEAOAAAAEYAAAAAAA==")!
    /// A gzip file holding the same 128-byte program.
    static let gzipProgram = Data(base64Encoded: "H4sIAAAAAAACA6t39XFjYmRkQAA7MNm+5uI3Bdes/i03mTV8i6bvechtEFo1/8hLYYvYpuVnPko7pHatv/JT2SN30vY7bNoBpbP2P+EzjqhddPyNmHVC66rzX+ScM3o3XWdU8y6Yuus+p15wxdxDzwXNohuWnnovaZfcsfbSd0W37AlbAQAtV9CAAAAA")!

    /// The exact 128-byte program stored inside the fixtures: ELF magic, e_machine = x86-64, then a fixed pattern.
    static func program() -> Data {
        // Start with 128 zero bytes.
        var bytes = [UInt8](repeating: 0, count: 128)
        // ELF magic, 64-bit, little-endian, version 1.
        bytes[0] = 0x7F; bytes[1] = 0x45; bytes[2] = 0x4C; bytes[3] = 0x46
        bytes[4] = 2; bytes[5] = 1; bytes[6] = 1
        // e_machine = x86-64 (0x3E) at offset 18.
        bytes[18] = 0x3E
        // The same fixed pattern the fixture generator wrote.
        for i in 24..<128 { bytes[i] = UInt8((i * 37) % 251) }
        return Data(bytes)
    }

    /// The text inside `readme.txt`.
    static let readmeText = String(repeating: "hello from a text file\n", count: 20)
}

/// Tests for telling binaries, archives, text and pictures apart from their first bytes.
final class PayloadClassifierTests: XCTestCase {

    /// An ELF header is recognised as an executable.
    func testELFIsExecutable() {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0] = 0x7F; bytes[1] = 0x45; bytes[2] = 0x4C; bytes[3] = 0x46
        XCTAssertEqual(BinaryAnalyzer.classify(Data(bytes)), .executable(.elf))
    }

    /// A 64-bit little-endian Mach-O header is recognised as a Mach-O executable.
    func testMachOIsExecutable() {
        XCTAssertEqual(BinaryAnalyzer.classify(Data([0xCF, 0xFA, 0xED, 0xFE] + [UInt8](repeating: 0, count: 60))), .executable(.machO))
    }

    /// A universal (fat) Mach-O header is recognised as a fat executable.
    func testFatMachOIsExecutable() {
        XCTAssertEqual(BinaryAnalyzer.classify(Data([0xCA, 0xFE, 0xBA, 0xBE] + [UInt8](repeating: 0, count: 60))), .executable(.fatMachO))
    }

    /// An MZ header whose PE offset points at a real "PE\0\0" signature is a Windows executable.
    func testPEWithSignatureIsExecutable() {
        var bytes = [UInt8](repeating: 0, count: 0x100)
        bytes[0] = 0x4D; bytes[1] = 0x5A
        bytes[0x3C] = 0x40                       // e_lfanew: the PE header starts at 0x40
        bytes[0x40] = 0x50; bytes[0x41] = 0x45   // "PE"
        XCTAssertEqual(BinaryAnalyzer.classify(Data(bytes)), .executable(.pe))
    }

    /// An MZ header without the PE signature is not called a PE file.
    func testMZWithoutPESignatureIsNotPE() {
        var bytes = [UInt8](repeating: 0, count: 0x100)
        bytes[0] = 0x4D; bytes[1] = 0x5A
        bytes[0x3C] = 0x40
        XCTAssertEqual(BinaryAnalyzer.classify(Data(bytes)), .unknownData)
    }

    /// PNG and JPEG headers are pictures, so they are media and not opened.
    func testPicturesAreMedia() {
        XCTAssertEqual(BinaryAnalyzer.classify(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])), .media)
        XCTAssertEqual(BinaryAnalyzer.classify(Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 0x4A, 0x46])), .media)
    }

    /// Plain readable text is text, however long.
    func testPlainTextIsText() {
        let text = String(repeating: "This is a readable line of text.\n", count: 50)
        XCTAssertEqual(BinaryAnalyzer.classify(Data(text.utf8)), .text)
    }

    /// Bytes with NUL values and no known header are binary data (raw firmware, extensionless programs).
    func testRawBinaryIsUnknownData() {
        XCTAssertEqual(BinaryAnalyzer.classify(Data([0x00, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0x00, 0xFF])), .unknownData)
    }

    /// ZIP and gzip headers are archives, which the app opens to find the binary inside.
    func testArchiveSignatures() {
        XCTAssertEqual(BinaryAnalyzer.classify(Fixtures.zipBinaryAndText), .zipArchive)
        XCTAssertEqual(BinaryAnalyzer.classify(Fixtures.gzipProgram), .gzipArchive)
    }
}

/// Tests for reading ZIP and gzip containers with Apple's Compression framework.
final class ArchiveReaderTests: XCTestCase {

    /// A ZIP with a binary and a text file returns both, with exact bytes.
    func testZipReturnsEveryFile() throws {
        let entries = try ArchiveReader.entries(in: Fixtures.zipBinaryAndText)
        XCTAssertEqual(Set(entries.map { $0.name }), ["program.bin", "readme.txt"])
        let program = try XCTUnwrap(entries.first { $0.name == "program.bin" })
        XCTAssertEqual(program.data, Fixtures.program())
        let readme = try XCTUnwrap(entries.first { $0.name == "readme.txt" })
        XCTAssertEqual(String(decoding: readme.data, as: UTF8.self), Fixtures.readmeText)
    }

    /// A ZIP holding only text still lists its file; the opening rules decide what to do with it.
    func testTextOnlyZip() throws {
        let entries = try ArchiveReader.entries(in: Fixtures.zipTextOnly)
        XCTAssertEqual(entries.map { $0.name }, ["readme.txt"])
    }

    /// A gzip file expands to exactly one file with the original bytes.
    func testGzipExpandsToOneFile() throws {
        let entries = try ArchiveReader.entries(in: Fixtures.gzipProgram)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].data, Fixtures.program())
    }

    /// Data that is neither ZIP nor gzip is refused with `notAnArchive`.
    func testNonArchiveIsRefused() {
        do {
            _ = try ArchiveReader.entries(in: Data("plain text".utf8))
            XCTFail("expected notAnArchive")
        } catch ArchiveError.notAnArchive {
            // Expected.
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    /// A ZIP cut short cannot be read and must throw instead of crashing.
    func testTruncatedZipThrows() {
        XCTAssertThrowsError(try ArchiveReader.entries(in: Fixtures.zipBinaryAndText.prefix(200)))
    }
}

/// Tests for the opening rules: binaries open directly, archives give up their binary, everything else is refused.
@MainActor
final class OpeningRulesTests: XCTestCase {

    /// A binary opens directly, with no notice.
    func testBinaryOpensDirectly() {
        let workbench = Workbench()
        let program = Fixtures.program()
        workbench.openPayload(program, name: "prog.bin")
        XCTAssertEqual(workbench.data, program)
        XCTAssertEqual(workbench.fileName, "prog.bin")
        XCTAssertNil(workbench.lastMessage)
    }

    /// Text is refused: nothing is loaded and the notice says why.
    func testTextIsRefused() {
        let workbench = Workbench()
        workbench.openPayload(Data(String(repeating: "just words\n", count: 40).utf8), name: "notes.txt")
        XCTAssertNil(workbench.data)
        XCTAssertTrue(workbench.lastMessage?.contains("not a binary") ?? false)
    }

    /// A picture is refused in the same way.
    func testPictureIsRefused() {
        let workbench = Workbench()
        workbench.openPayload(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0]), name: "photo.png")
        XCTAssertNil(workbench.data)
        XCTAssertTrue(workbench.lastMessage?.contains("not a binary") ?? false)
    }

    /// A ZIP with a binary and a text file opens the binary only, and the text is never loaded.
    func testZipOpensOnlyTheBinary() {
        let workbench = Workbench()
        workbench.openPayload(Fixtures.zipBinaryAndText, name: "bundle.zip")
        XCTAssertEqual(workbench.data, Fixtures.program())
        XCTAssertEqual(workbench.fileName, "program.bin (from bundle.zip)")
        XCTAssertNil(workbench.lastMessage)
    }

    /// A ZIP with only text is refused with a notice that says it holds no binary.
    func testZipWithOnlyTextIsRefused() {
        let workbench = Workbench()
        workbench.openPayload(Fixtures.zipTextOnly, name: "docs.zip")
        XCTAssertNil(workbench.data)
        XCTAssertTrue(workbench.lastMessage?.contains("holds no binary") ?? false)
    }

    /// A gzip file opens the binary it holds.
    func testGzipOpensTheBinary() {
        let workbench = Workbench()
        workbench.openPayload(Fixtures.gzipProgram, name: "prog.bin.gz")
        XCTAssertEqual(workbench.data, Fixtures.program())
    }

    /// A damaged archive is reported as damaged and nothing is loaded.
    func testDamagedArchiveReportsError() {
        let workbench = Workbench()
        workbench.openPayload(Fixtures.zipBinaryAndText.prefix(200), name: "broken.zip")
        XCTAssertNil(workbench.data)
        XCTAssertTrue(workbench.lastMessage?.contains("broken.zip") ?? false)
    }
}

/// Tests for the analyzer's report, string limits and entropy on known inputs.
final class AnalyzerReportTests: XCTestCase {

    /// SHA-256 of "abc" is the standard published value.
    func testSHA256OfKnownInput() {
        let report = BinaryAnalyzer.analyze(Data("abc".utf8), fileName: "abc.txt")
        XCTAssertEqual(report.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// 10,000 bytes split into 4 KB blocks gives three blocks.
    func testEntropyBlockCount() {
        let report = BinaryAnalyzer.analyze(Data(repeating: 0x41, count: 10_000), fileName: "x")
        XCTAssertEqual(report.blocks.count, 3)
    }

    /// A PE32+ header is reported as 64-bit x86-64.
    func testPE64ReportsX8664() {
        var bytes = [UInt8](repeating: 0, count: 0x100)
        bytes[0] = 0x4D; bytes[1] = 0x5A
        bytes[0x3C] = 0x40
        bytes[0x40] = 0x50; bytes[0x41] = 0x45
        bytes[0x44] = 0x64; bytes[0x45] = 0x86   // COFF machine 0x8664 (x86-64), little-endian
        bytes[0x58] = 0x0B; bytes[0x59] = 0x02   // optional header magic 0x020B (PE32+)
        let report = BinaryAnalyzer.analyze(Data(bytes), fileName: "tool.exe")
        XCTAssertEqual(report.header.format, .pe)
        XCTAssertEqual(report.header.cpu, .x86_64)
        XCTAssertEqual(report.header.bitness, "64-bit")
    }

    /// A string limit of 2 returns exactly two strings even when more exist.
    func testStringLimitIsRespected() {
        let hits = BinaryAnalyzer.extractStrings(Data("aaaa\0bbbb\0cccc\0dddd".utf8), minLength: 4, utf16: false, limit: 2)
        XCTAssertEqual(hits.count, 2)
    }

    /// Two equally common byte values give exactly one bit of entropy per byte.
    func testEntropyOfTwoEqualSymbols() {
        let data = Data((0..<4096).map { $0 % 2 == 0 ? UInt8(0) : UInt8(1) })
        XCTAssertEqual(BinaryAnalyzer.shannonEntropy(data, range: 0..<4096), 1.0, accuracy: 1e-9)
    }
}

// MARK: - Coverage: ARM64 windows, x86 hints, header branches, archive hints, readers

/// Tests for the analyzer paths the first pass did not reach: the ARM64 window walker, the x86
/// prefix and opcode hints, each per-format header branch, the archive name hints, the byte
/// readers' bounds, and the `id` values the list views use. Each test covers one behaviour.
final class BinaryAnalyzerCoverageTests: XCTestCase {

    // MARK: Helpers

    /// Builds a zero-filled buffer and writes the given byte runs at their offsets.
    /// The default 64 bytes is the smallest size `detectFormat` accepts, so header tests can share it.
    private func blob(size: Int = 64, _ writes: [Int: [UInt8]] = [:]) -> Data {
        // Start with `size` zero bytes so every header offset we read is inside the buffer.
        var bytes = [UInt8](repeating: 0, count: size)
        // Copy each run into place: the key is the starting offset, the value is the bytes to write.
        for (offset, run) in writes {
            // Write byte by byte so each run lands at its own position.
            for (i, value) in run.enumerated() {
                bytes[offset + i] = value
            }
        }
        // Wrap the finished buffer as Data for the analyzer.
        return Data(bytes)
    }

    /// Builds a PE image: "MZ" at 0, e_lfanew = 0x80, "PE\0\0" at 0x80, the COFF Machine at 0x84,
    /// and the optional-header magic at 0x98 (0x10B = PE32, 0x20B = PE32+).
    private func peBlob(machine: [UInt8], optionalMagic: [UInt8] = [0x0B, 0x01]) -> Data {
        // 256 bytes so the optional header magic at 0x98 is inside the buffer.
        return blob(size: 256, [
            0: [0x4D, 0x5A],          // DOS "MZ" signature
            0x3C: [0x80, 0, 0, 0],    // e_lfanew = 0x80, little-endian
            0x80: [0x50, 0x45, 0, 0], // "PE\0\0" signature
            0x84: machine,            // COFF Machine field
            0x98: optionalMagic,      // PE32 or PE32+ optional header magic
        ])
    }

    /// Three known little-endian ARM64 words: RET, NOP and B +8.
    private var arm64Program: Data {
        // Each word is four bytes, least significant byte first.
        return Data([
            0xC0, 0x03, 0x5F, 0xD6,   // RET   = 0xD65F03C0
            0x1F, 0x20, 0x03, 0xD5,   // NOP   = 0xD503201F
            0x02, 0x00, 0x00, 0x14,   // B +8  = 0x14000002
        ])
    }

    // MARK: Mach-O header branches

    /// Big-endian 64-bit Mach-O: the magic FE ED FA CF means every field is read most-significant byte first.
    func testBigEndianMachOReadsCPUAndFiletype() {
        // Build the header bytes for a big-endian 64-bit executable on ARM64.
        let data = blob([
            0: [0xFE, 0xED, 0xFA, 0xCF],   // big-endian 64-bit Mach-O magic
            4: [0x01, 0x00, 0x00, 0x0C],   // cputype ARM64 (0x0100000C) stored big-endian
            12: [0x00, 0x00, 0x00, 0x02],  // filetype 2 = MH_EXECUTE, big-endian
        ])
        // Parse the header as a Mach-O.
        let info = BinaryAnalyzer.parseHeader(data, format: .machO)
        // The byte order must be reported as big-endian.
        XCTAssertEqual(info.endianness, .big)
        // Byte 3 holds CF, so the image is 64-bit.
        XCTAssertEqual(info.bitness, "64-bit")
        // The big-endian cputype decodes to ARM64.
        XCTAssertEqual(info.cpu, .arm64)
        // The filetype note names the executable.
        XCTAssertEqual(info.notes, ["filetype: executable"])
    }

    /// Little-endian 32-bit Mach-O (CE FA ED FE): reports 32-bit, little-endian, ARMv7, and the dylib filetype.
    func testLittleEndian32BitMachOReadsArmv7AndDylib() {
        // Header bytes for a little-endian 32-bit dylib built for ARMv7.
        let data = blob([
            0: [0xCE, 0xFA, 0xED, 0xFE],   // little-endian 32-bit Mach-O magic
            4: [0x0C, 0x00, 0x00, 0x00],   // cputype ARM (0x0C), little-endian
            12: [0x06, 0x00, 0x00, 0x00],  // filetype 6 = MH_DYLIB
        ])
        // Parse the header.
        let info = BinaryAnalyzer.parseHeader(data, format: .machO)
        // Byte 3 is FE, so this is the 32-bit form.
        XCTAssertEqual(info.bitness, "32-bit")
        // The magic is CE, so the byte order is little-endian.
        XCTAssertEqual(info.endianness, .little)
        // The 32-bit ARM cputype maps to ARMv7.
        XCTAssertEqual(info.cpu, .armv7)
        // The filetype note names the dylib.
        XCTAssertEqual(info.notes, ["filetype: dylib"])
    }

    /// Each Mach-O cputype in the table maps to its CPU; x86 and x86_64 use different constants.
    func testMachOCPUTableMapsX86Variants() {
        // Each row: the little-endian cputype bytes and the CPU it should decode to.
        let rows: [([UInt8], CPUArch)] = [
            ([0x07, 0x00, 0x00, 0x00], .x86),     // CPU_TYPE_X86 = 0x00000007
            ([0x07, 0x00, 0x00, 0x01], .x86_64),  // CPU_TYPE_X86_64 = 0x01000007
        ]
        // Check every row against a little-endian 64-bit header.
        for (cpuBytes, wantCPU) in rows {
            let data = blob([0: [0xCF, 0xFA, 0xED, 0xFE], 4: cpuBytes])
            XCTAssertEqual(BinaryAnalyzer.parseHeader(data, format: .machO).cpu, wantCPU, "cputype bytes \(cpuBytes)")
        }
    }

    /// A cputype and filetype the tables do not name are kept as raw numbers in the notes, not dropped.
    func testUnknownMachOCPUAndFiletypeAreNoted() {
        // cputype 0x99 is not in the table; filetype 0 is not a named MH_* value.
        let data = blob([0: [0xCF, 0xFA, 0xED, 0xFE], 4: [0x99, 0x00, 0x00, 0x00]])
        // Parse the header.
        let info = BinaryAnalyzer.parseHeader(data, format: .machO)
        // The CPU stays unknown because nothing matched.
        XCTAssertEqual(info.cpu, .unknown)
        // Both unknown values appear in the notes, in the order the parser reads them.
        XCTAssertEqual(info.notes, ["cputype 0x99", "filetype: other (0)"])
    }

    // MARK: Fat (universal) header

    /// A fat header is always big-endian and reports how many architecture slices it holds.
    func testFatHeaderCountsArchitectureSlices() {
        // Fat magic CA FE BA BE, then nfat_arch = 3 stored big-endian at offset 4.
        let data = blob([0: [0xCA, 0xFE, 0xBA, 0xBE], 4: [0x00, 0x00, 0x00, 0x03]])
        // Parse the header.
        let info = BinaryAnalyzer.parseHeader(data, format: .fatMachO)
        // Fat headers are big-endian regardless of the host.
        XCTAssertEqual(info.endianness, .big)
        // Several architectures means no single bitness applies.
        XCTAssertEqual(info.bitness, "multi")
        // The slice count is shown to the analyst.
        XCTAssertEqual(info.notes, ["architectures in fat header: 3"])
    }

    // MARK: ELF header branches

    /// Each e_machine value in the ELF table maps to its CPU (little-endian, 64-bit).
    func testELFMachineTableMapsEachCPU() {
        // Each row: the e_machine byte (little-endian in the low byte) and the expected CPU.
        let rows: [(UInt8, CPUArch)] = [
            (0x03, .x86),     // EM_386
            (0x3E, .x86_64),  // EM_X86_64
            (0x28, .armv7),   // EM_ARM
            (0xB7, .arm64),   // EM_AARCH64
        ]
        // Build each ELF header and check the decoded CPU.
        for (machine, wantCPU) in rows {
            // ELF magic, EI_CLASS 2 (64-bit), EI_DATA 1 (little-endian), then e_machine at byte 18.
            let data = blob([0: [0x7F, 0x45, 0x4C, 0x46], 4: [0x02, 0x01], 18: [machine, 0x00]])
            XCTAssertEqual(BinaryAnalyzer.parseHeader(data, format: .elf).cpu, wantCPU, "e_machine 0x\(String(machine, radix: 16))")
        }
    }

    /// A big-endian 32-bit ELF reads its class, byte order, machine and type with big-endian rules.
    func testBigEndian32BitELFReadsMachineAndType() {
        // EI_CLASS 1 (32-bit), EI_DATA 2 (big-endian), e_type 3 at byte 16 and e_machine 0x28 at byte 18, both big-endian.
        let data = blob([0: [0x7F, 0x45, 0x4C, 0x46], 4: [0x01, 0x02], 16: [0x00, 0x03], 18: [0x00, 0x28]])
        // Parse the header.
        let info = BinaryAnalyzer.parseHeader(data, format: .elf)
        // EI_CLASS 1 means 32-bit.
        XCTAssertEqual(info.bitness, "32-bit")
        // EI_DATA 2 means big-endian.
        XCTAssertEqual(info.endianness, .big)
        // Big-endian e_machine 0x28 is ARM.
        XCTAssertEqual(info.cpu, .armv7)
        // Big-endian e_type 3 is a shared object.
        XCTAssertEqual(info.notes, ["type: shared object"])
    }

    /// An e_machine and e_type the tables do not name are kept as raw values in the notes.
    func testUnknownELFMachineAndTypeAreNoted() {
        // e_machine 0xF3 is RISC-V, which the table does not name; e_type 9 is not an ET_* value.
        let data = blob([0: [0x7F, 0x45, 0x4C, 0x46], 4: [0x02, 0x01], 16: [0x09, 0x00], 18: [0xF3, 0x00]])
        // Parse the header.
        let info = BinaryAnalyzer.parseHeader(data, format: .elf)
        // Nothing matched, so the CPU stays unknown.
        XCTAssertEqual(info.cpu, .unknown)
        // Both raw values appear in the notes.
        XCTAssertEqual(info.notes, ["e_machine 0xf3", "type: other"])
    }

    // MARK: PE header branches

    /// Each COFF Machine value in the table maps to its CPU.
    func testPEMachineTableMapsEachCPU() {
        // Each row: the little-endian COFF Machine bytes and the expected CPU.
        let rows: [([UInt8], CPUArch)] = [
            ([0x4C, 0x01], .x86),     // IMAGE_FILE_MACHINE_I386 = 0x014C
            ([0x64, 0x86], .x86_64),  // IMAGE_FILE_MACHINE_AMD64 = 0x8664
            ([0xC4, 0x01], .armv7),   // IMAGE_FILE_MACHINE_ARMNT = 0x01C4
            ([0x64, 0xAA], .arm64),   // IMAGE_FILE_MACHINE_ARM64 = 0xAA64
        ]
        // Build each PE image and check the decoded CPU.
        for (machine, wantCPU) in rows {
            let info = BinaryAnalyzer.parseHeader(peBlob(machine: machine), format: .pe)
            XCTAssertEqual(info.cpu, wantCPU, "machine bytes \(machine)")
        }
    }

    /// The optional-header magic decides the bitness: 0x10B is PE32 (32-bit), 0x20B is PE32+ (64-bit).
    func testPEOptionalHeaderMagicSetsBitness() {
        // PE32 magic 0x10B, stored little-endian as 0B 01.
        let pe32 = BinaryAnalyzer.parseHeader(peBlob(machine: [0x4C, 0x01], optionalMagic: [0x0B, 0x01]), format: .pe)
        // PE32+ magic 0x20B, stored little-endian as 0B 02.
        let pe32Plus = BinaryAnalyzer.parseHeader(peBlob(machine: [0x4C, 0x01], optionalMagic: [0x0B, 0x02]), format: .pe)
        // The first image is the 32-bit form.
        XCTAssertEqual(pe32.bitness, "32-bit")
        // The second image is the 64-bit form.
        XCTAssertEqual(pe32Plus.bitness, "64-bit")
        // PE headers are always little-endian.
        XCTAssertEqual(pe32.endianness, .little)
    }

    /// An unknown COFF Machine value is kept as a raw hex note.
    func testUnknownPEMachineIsNoted() {
        // Machine 0x1234 is not in the table.
        let info = BinaryAnalyzer.parseHeader(peBlob(machine: [0x34, 0x12]), format: .pe)
        // Nothing matched, so the CPU stays unknown.
        XCTAssertEqual(info.cpu, .unknown)
        // The raw machine value is shown in the notes.
        XCTAssertEqual(info.notes, ["Machine 0x1234"])
    }

    /// An e_lfanew that points past the end of the file must not crash; the header fields stay at their defaults.
    func testPEWithUnreadableHeaderLeavesDefaults() {
        // 128 bytes, with e_lfanew = 0x1000, which is far beyond the buffer.
        var bytes = [UInt8](repeating: 0, count: 128)
        // "MZ" signature.
        bytes[0] = 0x4D
        bytes[1] = 0x5A
        // e_lfanew = 0x1000 stored little-endian.
        bytes[0x3C] = 0x00
        bytes[0x3D] = 0x10
        // Parse the header; this must return without trapping.
        let info = BinaryAnalyzer.parseHeader(Data(bytes), format: .pe)
        // The COFF machine could not be read, so the CPU stays unknown.
        XCTAssertEqual(info.cpu, .unknown)
        // The optional header could not be read, so the bitness falls back to 32-bit.
        XCTAssertEqual(info.bitness, "32-bit")
        // No notes were produced, because nothing was decoded.
        XCTAssertTrue(info.notes.isEmpty)
    }

    // MARK: ZIP and raw header notes

    /// A ZIP header tells the analyst where the package contents live.
    func testZipHeaderPointsAtPackageContents() {
        // A ZIP local-file signature in the first four bytes.
        let info = BinaryAnalyzer.parseHeader(blob([0: [0x50, 0x4B, 0x03, 0x04]]), format: .zipArchive)
        // The single note names the IPA and APK locations.
        XCTAssertEqual(info.notes, ["ZIP container: look for Payload/ (IPA) or classes.dex (APK) inside"])
    }

    /// A raw blob with no magic gets a note pointing the analyst at entropy and strings.
    func testRawHeaderSaysNoMagicWasFound() {
        // An all-zero buffer has no known magic.
        let info = BinaryAnalyzer.parseHeader(blob(), format: .raw)
        // The note tells the analyst which tools to use instead.
        XCTAssertEqual(info.notes, ["No known magic: use the entropy strip and strings to decide"])
    }

    // MARK: Archive name hints from the file extension

    /// A ZIP whose name ends in .ipa is hinted as an iOS app bundle; the extension is lowercased first.
    func testIPAExtensionSuggestsIOSBundle() {
        // A 64-byte ZIP named with an upper-case extension.
        let report = BinaryAnalyzer.analyze(blob([0: [0x50, 0x4B, 0x03, 0x04]]), fileName: "Game.IPA")
        // The extension hint is appended after the ZIP note, so it is the last note.
        XCTAssertEqual(report.header.notes.last, "extension .ipa suggests an iOS app bundle")
    }

    /// A ZIP named .apk is hinted as an Android package.
    func testAPKExtensionSuggestsAndroidPackage() {
        // A 64-byte ZIP named with an .apk extension.
        let report = BinaryAnalyzer.analyze(blob([0: [0x50, 0x4B, 0x03, 0x04]]), fileName: "app.apk")
        // The hint names the Android package.
        XCTAssertEqual(report.header.notes.last, "extension .apk suggests an Android package")
    }

    /// Any other ZIP extension is hinted as a generic archive.
    func testOtherZipExtensionSuggestsGenericArchive() {
        // A 64-byte ZIP named with a .jar extension.
        let report = BinaryAnalyzer.analyze(blob([0: [0x50, 0x4B, 0x03, 0x04]]), fileName: "lib.jar")
        // The hint falls back to the generic wording.
        XCTAssertEqual(report.header.notes.last, "extension .jar suggests a generic archive")
    }

    /// A ZIP with no extension gets only its header note, with no extension hint added.
    func testZipWithoutExtensionAddsNoHint() {
        // A 64-byte ZIP named without any extension.
        let report = BinaryAnalyzer.analyze(blob([0: [0x50, 0x4B, 0x03, 0x04]]), fileName: "archive")
        // Only the ZIP container note is present.
        XCTAssertEqual(report.header.notes.count, 1)
        // And none of the notes is an extension hint.
        XCTAssertFalse(report.header.notes.contains { $0.hasPrefix("extension") })
    }

    /// The extension hint applies only to ZIP archives; an ELF named .ipa gets no such hint.
    func testExtensionHintIsIgnoredForNonArchives() {
        // A 64-byte ELF named with the .ipa extension.
        let report = BinaryAnalyzer.analyze(blob([0: [0x7F, 0x45, 0x4C, 0x46], 4: [0x02, 0x01]]), fileName: "tool.ipa")
        // No note starts with the extension wording.
        XCTAssertFalse(report.header.notes.contains { $0.hasPrefix("extension") })
    }

    // MARK: Format detection bounds

    /// A file shorter than 64 bytes is raw even when it starts with the ELF magic.
    func testShortFileIsRawEvenWithELFMagic() {
        // Only eight bytes, which is too short for a header.
        let data = Data([0x7F, 0x45, 0x4C, 0x46, 0, 0, 0, 0])
        XCTAssertEqual(BinaryAnalyzer.detectFormat(data), .raw)
    }

    /// An MZ file whose e_lfanew points far past the end is raw, not PE, and must not trap.
    func testPEWithOutOfRangeHeaderOffsetIsRaw() {
        // 128 bytes with the MZ signature.
        var bytes = [UInt8](repeating: 0, count: 128)
        bytes[0] = 0x4D
        bytes[1] = 0x5A
        // e_lfanew = 0xFFFFFF00 stored little-endian: far beyond the buffer.
        bytes[0x3C] = 0x00
        bytes[0x3D] = 0xFF
        bytes[0x3E] = 0xFF
        bytes[0x3F] = 0xFF
        XCTAssertEqual(BinaryAnalyzer.detectFormat(Data(bytes)), .raw)
    }

    // MARK: Byte readers

    /// The readers refuse any read that would run past either end of the data.
    func testReadersReturnNilOutOfRange() {
        // Four bytes, so a 32-bit read is only possible at offset 0 and a 16-bit read at 0 through 2.
        let data = Data([0x01, 0x02, 0x03, 0x04])
        // A negative offset is refused.
        XCTAssertNil(BinaryAnalyzer.readU32(data, at: -1, littleEndian: true))
        // Offset 1 would need bytes 1 through 4, and byte 4 does not exist.
        XCTAssertNil(BinaryAnalyzer.readU32(data, at: 1, littleEndian: true))
        // Offset 3 would need bytes 3 and 4 for a 16-bit read, and byte 4 does not exist.
        XCTAssertNil(BinaryAnalyzer.readU16(data, at: 3, littleEndian: true))
        // A negative offset is refused for 16-bit reads too.
        XCTAssertNil(BinaryAnalyzer.readU16(data, at: -2, littleEndian: false))
    }

    /// The readers honour the requested byte order.
    func testReadersRespectByteOrder() {
        // The bytes 01 02 03 04 in file order.
        let data = Data([0x01, 0x02, 0x03, 0x04])
        // Little-endian: the first byte is the least significant.
        XCTAssertEqual(BinaryAnalyzer.readU32(data, at: 0, littleEndian: true), 0x0403_0201)
        // Big-endian: the first byte is the most significant.
        XCTAssertEqual(BinaryAnalyzer.readU32(data, at: 0, littleEndian: false), 0x0102_0304)
        // 16-bit little-endian reads the first two bytes with the first as least significant.
        XCTAssertEqual(BinaryAnalyzer.readU16(data, at: 0, littleEndian: true), 0x0201)
        // 16-bit big-endian reads them the other way round.
        XCTAssertEqual(BinaryAnalyzer.readU16(data, at: 0, littleEndian: false), 0x0102)
    }

    // MARK: ARM64 window walker

    /// Consecutive words decode in order, each with its own file offset and raw word value.
    func testWindowDecodesConsecutiveWords() {
        // Decode the first three words of the known program.
        let out = BinaryAnalyzer.decodeArm64Window(arm64Program, start: 0, count: 3)
        // Each instruction starts four bytes after the previous one.
        XCTAssertEqual(out.map { $0.offset }, [0, 4, 8])
        // The raw words are preserved for the analyst to see.
        XCTAssertEqual(out.map { $0.word }, [0xD65F_03C0, 0xD503_201F, 0x1400_0002])
        // And each word decodes to its mnemonic.
        XCTAssertEqual(out.map { $0.mnemonic }, ["ret", "nop", "b"])
    }

    /// The window stops at `count` even when more whole words follow.
    func testWindowStopsAtCount() {
        // Ask for two of the three available words.
        let out = BinaryAnalyzer.decodeArm64Window(arm64Program, start: 0, count: 2)
        // Exactly two instructions come back.
        XCTAssertEqual(out.count, 2)
    }

    /// The window stops at the end of the data and ignores a trailing partial word.
    func testWindowStopsAtEndOfDataIgnoringPartialWord() {
        // Ten bytes hold two whole words plus two stray bytes.
        let data = Data(arm64Program.prefix(10))
        // Ask for far more instructions than exist.
        let out = BinaryAnalyzer.decodeArm64Window(data, start: 0, count: 10)
        // Only the two whole words decode; the partial tail is skipped.
        XCTAssertEqual(out.count, 2)
    }

    /// A window can start mid-program, and an empty, negative or out-of-range start gives an empty result.
    func testWindowStartsMidProgramAndHandlesEdges() {
        // Starting at byte 4 skips the first word.
        let mid = BinaryAnalyzer.decodeArm64Window(arm64Program, start: 4, count: 10)
        // The remaining two words keep their original offsets.
        XCTAssertEqual(mid.map { $0.offset }, [4, 8])
        // A count of zero asks for nothing.
        XCTAssertTrue(BinaryAnalyzer.decodeArm64Window(arm64Program, start: 0, count: 0).isEmpty)
        // A start exactly at the end leaves no whole word to read.
        XCTAssertTrue(BinaryAnalyzer.decodeArm64Window(arm64Program, start: 12, count: 5).isEmpty)
        // A negative start is refused.
        XCTAssertTrue(BinaryAnalyzer.decodeArm64Window(arm64Program, start: -4, count: 5).isEmpty)
    }

    // MARK: x86 hints

    /// An offset outside the data gets a plain explanation, never a crash.
    func testX86HintForOutOfRangeOffset() {
        // One-byte buffer.
        let data = Data([0x90])
        // Past the end.
        XCTAssertEqual(X86Hints.hint(data, at: 1), "offset out of range")
        // Before the start.
        XCTAssertEqual(X86Hints.hint(data, at: -1), "offset out of range")
    }

    /// Single-byte opcodes are named; unknown ones show their raw byte.
    func testX86OneByteOpcodeNames() {
        // Each row: the bytes at the instruction, and the expected description.
        let rows: [([UInt8], String)] = [
            ([0x90], "NOP"),
            ([0xC3], "RET"),
            ([0xC2, 0x08, 0x00], "RET imm16"),
            ([0xCC], "INT3 (breakpoint)"),
            ([0xE8, 0x00, 0x00, 0x00, 0x00], "CALL rel32"),
            ([0xE9, 0x00, 0x00, 0x00, 0x00], "JMP rel32"),
            ([0xEB, 0x00], "JMP rel8"),
            ([0x50], "PUSH reg"),
            ([0x57], "PUSH reg"),
            ([0x58], "POP reg"),
            ([0x5F], "POP reg"),
            ([0x31, 0xC0], "opcode 0x31"),   // XOR is not in the table, so only the byte is shown
        ]
        // Check each row at offset 0.
        for (bytes, want) in rows {
            XCTAssertEqual(X86Hints.hint(Data(bytes), at: 0), want, "bytes \(bytes)")
        }
    }

    /// Two-byte opcodes behind the 0x0F escape are named, and a missing second byte reads as zero.
    func testX86TwoByteOpcodeNames() {
        // Each row: the bytes at the instruction, and the expected description.
        let rows: [([UInt8], String)] = [
            ([0x0F, 0x05], "SYSCALL"),
            ([0x0F, 0x0B], "UD2 (undefined instruction)"),
            ([0x0F, 0x85, 0x00, 0x00, 0x00, 0x00], "Jcc rel32 (conditional jump)"),
            ([0x0F, 0xA2], "two-byte opcode 0F A2"),
            ([0x0F], "two-byte opcode 0F 00"),   // escape byte at the very end: the second byte is missing
        ]
        // Check each row at offset 0.
        for (bytes, want) in rows {
            XCTAssertEqual(X86Hints.hint(Data(bytes), at: 0), want, "bytes \(bytes)")
        }
    }

    /// The 0xFF group chooses CALL or JMP from the ModRM reg field (bits 5 to 3); a missing ModRM reads as zero.
    func testX86FFGroupUsesModRMRegField() {
        // Each row: the bytes at the instruction, and the expected description.
        let rows: [([UInt8], String)] = [
            ([0xFF, 0x10], "CALL r/m (indirect)"),    // ModRM 0x10: reg field 2
            ([0xFF, 0x20], "JMP r/m (indirect)"),     // ModRM 0x20: reg field 4
            ([0xFF, 0x00], "group FF instruction"),   // ModRM 0x00: reg field 0 (INC)
            ([0xFF], "group FF instruction"),         // no ModRM byte at all
        ]
        // Check each row at offset 0.
        for (bytes, want) in rows {
            XCTAssertEqual(X86Hints.hint(Data(bytes), at: 0), want, "bytes \(bytes)")
        }
    }

    /// Prefixes are named in front of the opcode and joined with " + ".
    func testX86PrefixesAreNamedBeforeOpcode() {
        // Each row: the bytes at the instruction, and the expected description.
        let rows: [([UInt8], String)] = [
            ([0xF0, 0x0F, 0x0B], "LOCK + UD2 (undefined instruction)"),
            ([0x66, 0x90], "operand-size + NOP"),
            ([0x67, 0xC3], "address-size + RET"),
            ([0xF2, 0xE8, 0x00, 0x00, 0x00, 0x00], "REPNE + CALL rel32"),
            ([0xF3, 0xC3], "REP + RET"),
            ([0x64, 0x2E, 0x90], "segment + segment + NOP"),
            ([0x48, 0x90], "REX (x86_64) / INC-DEC (x86) + NOP"),
        ]
        // Check each row at offset 0.
        for (bytes, want) in rows {
            XCTAssertEqual(X86Hints.hint(Data(bytes), at: 0), want, "bytes \(bytes)")
        }
    }

    /// Bytes that are only prefixes leave no opcode, and the hint says so.
    func testX86PrefixOnlyHasNoOpcode() {
        // Two prefixes and nothing after them.
        XCTAssertEqual(X86Hints.hint(Data([0x66, 0xF3]), at: 0), "prefixes only")
    }

    /// The prefix scan stops after 15 bytes, the x86 maximum, so a 16th byte is read as the opcode.
    func testX86PrefixScanStopsAtFifteenBytes() {
        // Fifteen operand-size prefixes, then a NOP as the sixteenth byte.
        let data = Data(Array(repeating: UInt8(0x66), count: 15) + [0x90])
        // The scan names the fifteen prefixes and then reads the NOP as the opcode.
        let want = Array(repeating: "operand-size", count: 15).joined(separator: " + ") + " + NOP"
        XCTAssertEqual(X86Hints.hint(data, at: 0), want)
    }

    /// Starting the hint in the middle of a buffer reads from that offset, not from the start.
    func testX86HintHonoursOffset() {
        // The first byte is a NOP, but the hint starts at byte 1, which is a second NOP.
        XCTAssertEqual(X86Hints.hint(Data([0xC3, 0x90]), at: 1), "NOP")
    }

    // MARK: Identifiers used by the list views

    /// Each row type identifies itself by its file offset, so SwiftUI can track rows across updates.
    func testRowIdentifiersAreTheirOffsets() {
        // 8192 zero bytes give two entropy blocks, starting at offsets 0 and 4096.
        let blocks = BinaryAnalyzer.entropyMap(Data(repeating: 0, count: 8192))
        XCTAssertEqual(blocks.map { $0.id }, [0, 4096])
        // "hello" is at offset 0 and "world!" at offset 6, separated by a NUL byte.
        let strings = BinaryAnalyzer.extractStrings(Data("hello\0world!".utf8), minLength: 4, utf16: false, limit: 10)
        XCTAssertEqual(strings.map { $0.id }, [0, 6])
        // A decoded word at offset 4 identifies as 4.
        let words = BinaryAnalyzer.decodeArm64Window(arm64Program, start: 4, count: 1)
        XCTAssertEqual(words.map { $0.id }, [4])
    }
}

// MARK: - Coverage: Workbench logic (permission gates, loading, patches, notes, exports)

/// Tests for the shared workbench state. Each test builds its own Workbench with a private
/// permission store, so no test touches the app's saved switches. The clipboard tests write
/// to the simulator's general pasteboard and clear it afterwards.
@MainActor
final class WorkbenchTests: XCTestCase {

    // MARK: Setup and helpers

    /// Name of the private permission store used by this class.
    private let suiteName = "BinaryBinoTests.Workbench"
    /// Handle to the private store, opened in setUp.
    private var defaults: UserDefaults!
    /// Temporary folders created by tests, removed in tearDown.
    private var tempFolders: [URL] = []

    /// Runs before each test: open an empty private store so every switch starts ON.
    override func setUp() {
        // Call the superclass setup, as XCTest requires.
        super.setUp()
        // Open the private suite and wipe anything a previous run left behind.
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// Runs after each test: delete temporary files and clear the private store.
    override func tearDown() {
        // Remove each temporary folder with everything inside it.
        for folder in tempFolders {
            try? FileManager.default.removeItem(at: folder)
        }
        tempFolders = []
        // Wipe the private store again so nothing carries over.
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        // Call the superclass teardown, as XCTest requires.
        super.tearDown()
    }

    /// Builds a Workbench whose permission switches live in the private store.
    private func makeWorkbench() -> Workbench {
        // Inject a guardrail that reads and writes only the private suite.
        Workbench(guardrails: GuardrailManager(defaults: defaults))
    }

    /// Writes bytes to a unique file inside a unique temporary folder and returns its URL.
    private func tempFile(named name: String, bytes: Data) -> URL {
        // A fresh folder per call so two files with the same name never collide.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Create the folder; a failure here means the test environment is broken, so stop.
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Remember the folder so tearDown removes it.
        tempFolders.append(folder)
        // Write the bytes into the file.
        let url = folder.appendingPathComponent(name)
        try! bytes.write(to: url)
        // Hand the URL back to the test.
        return url
    }

    /// Polls a condition on the main actor until it holds or the timeout passes. Returns whether it held.
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        // The moment after which we give up.
        let deadline = Date().addingTimeInterval(timeout)
        // Keep checking until the condition is true.
        while !condition() {
            // Stop waiting once the deadline has passed.
            if Date() >= deadline { return false }
            // Sleep 10 ms so the background tasks can finish without spinning the CPU.
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        // The condition held.
        return true
    }

    // MARK: Permission gates

    /// Each gate refuses its action when its switch is off, shows the matching notice, and changes nothing.
    func testEachGateRefusesWhenItsSwitchIsOff() {
        // READ-gated actions: start with READ off.
        let read = makeWorkbench()
        read.guardrails.canReadFiles = false
        // A Share Sheet file must not be read.
        read.handleOpenURL(tempFile(named: "a.bin", bytes: Fixtures.program()))
        XCTAssertEqual(read.lastMessage, "Blocked: Read permission is off (Share Sheet).")
        XCTAssertNil(read.data)
        // Pasting a file must not touch the clipboard.
        read.pasteFile()
        XCTAssertEqual(read.lastMessage, "Blocked: Read permission is off (paste file).")
        // Pasting hex must not read the clipboard either.
        read.pasteHex()
        XCTAssertEqual(read.lastMessage, "Blocked: Read permission is off (clipboard).")
        XCTAssertNil(read.data)

        // MODIFY-gated actions: stage a patch first, then turn MODIFY off so the commit is the blocked step.
        let modify = makeWorkbench()
        modify.load(data: Fixtures.program(), name: "p.bin")
        modify.stagePatch(offset: 0, hexValue: "90")
        modify.guardrails.canModifyEntries = false
        // Committing the staged patch must be refused and leave the staging area alone.
        modify.saveEdits()
        XCTAssertEqual(modify.lastMessage, "Blocked: Modify permission is off (Read-Only Forensic Mode).")
        XCTAssertTrue(modify.patches.isEmpty)
        XCTAssertEqual(modify.stagedPatches, [0: 0x90])
        // Staging a new patch is refused too.
        modify.stagePatch(offset: 1, hexValue: "11")
        XCTAssertEqual(modify.stagedPatches, [0: 0x90])
        // Adding a note is refused.
        modify.addNote(offset: 0, text: "blocked")
        XCTAssertTrue(modify.notes.isEmpty)

        // WRITE-gated actions: WRITE off.
        let write = makeWorkbench()
        write.load(data: Fixtures.program(), name: "p.bin")
        write.guardrails.canWriteExports = false
        // Exporting the patched binary is refused and opens no save dialog.
        write.exportPatched()
        XCTAssertEqual(write.lastMessage, "Blocked: Write permission is off.")
        XCTAssertNil(write.pendingExport)
        XCTAssertFalse(write.showExporter)
        // Exporting the report is refused the same way.
        write.exportReport()
        XCTAssertEqual(write.lastMessage, "Blocked: Write permission is off.")
        XCTAssertNil(write.pendingExport)
    }

    /// The Workbench checks the permission matrix it was given, not a hidden default one.
    func testWorkbenchUsesInjectedGuardrails() {
        // A matrix in the private store, with READ turned off.
        let guardrails = GuardrailManager(defaults: defaults)
        guardrails.canReadFiles = false
        // Hand it to the Workbench.
        let wb = Workbench(guardrails: guardrails)
        // The Workbench must hold the same object, so its gates see the same switches.
        XCTAssertTrue(wb.guardrails === guardrails)
        // And the READ block from that matrix applies: a paste is refused.
        wb.pasteFile()
        XCTAssertEqual(wb.lastMessage, "Blocked: Read permission is off (paste file).")
    }

    // MARK: Importing and opening files

    /// A picker failure is reported with its message and loads nothing.
    func testFailedImportReportsTheError() {
        let wb = makeWorkbench()
        // Simulate the picker returning an error.
        wb.handleImport(.failure(CocoaError(.fileReadNoSuchFile)))
        // The notice starts with the import prefix.
        XCTAssertTrue(wb.lastMessage?.hasPrefix("Import failed: ") ?? false)
        XCTAssertNil(wb.data)
    }

    /// An empty selection means the user picked nothing: no notice and no load.
    func testEmptyImportSelectionDoesNothing() {
        let wb = makeWorkbench()
        wb.handleImport(.success([]))
        XCTAssertNil(wb.lastMessage)
        XCTAssertNil(wb.data)
    }

    /// A picked file is read and loaded under its own name.
    func testImportedFileIsLoadedByName() {
        let wb = makeWorkbench()
        // Put a real ELF on disk and hand its URL to the importer.
        let url = tempFile(named: "tool.bin", bytes: Fixtures.program())
        wb.handleImport(.success([url]))
        // The bytes and name match the file.
        XCTAssertEqual(wb.fileName, "tool.bin")
        XCTAssertEqual(wb.data, Fixtures.program())
    }

    /// A Share Sheet file is read and loaded the same way.
    func testSharedFileIsLoadedByName() {
        let wb = makeWorkbench()
        let url = tempFile(named: "shared.bin", bytes: Fixtures.program())
        wb.handleOpenURL(url)
        XCTAssertEqual(wb.fileName, "shared.bin")
        XCTAssertEqual(wb.data, Fixtures.program())
    }

    /// A Share Sheet file that cannot be read reports a read failure and loads nothing.
    func testMissingSharedFileReportsReadFailure() {
        let wb = makeWorkbench()
        // A path that does not exist.
        wb.handleOpenURL(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString).bin"))
        // The notice starts with the read prefix.
        XCTAssertTrue(wb.lastMessage?.hasPrefix("Read failed: ") ?? false)
        XCTAssertNil(wb.data)
    }

    /// A plain binary opens directly under the name it was given.
    func testBinaryPayloadOpensDirectly() {
        let wb = makeWorkbench()
        wb.openPayload(Fixtures.program(), name: "tool")
        XCTAssertEqual(wb.fileName, "tool")
        XCTAssertEqual(wb.data, Fixtures.program())
        XCTAssertNil(wb.lastMessage)
    }

    /// Text is refused with a notice that says why, and nothing is loaded.
    func testTextPayloadIsRefused() {
        let wb = makeWorkbench()
        wb.openPayload(Data(Fixtures.readmeText.utf8), name: "notes.txt")
        XCTAssertEqual(wb.lastMessage, "notes.txt is not a binary. BinaryBino opens executables, firmware and archives that contain them, not text or pictures.")
        XCTAssertNil(wb.data)
    }

    /// Pictures are refused by the same rule as text. The PNG signature is enough to classify them.
    func testPicturePayloadIsRefused() {
        let wb = makeWorkbench()
        // The eight-byte PNG signature followed by padding.
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + [UInt8](repeating: 0, count: 64))
        wb.openPayload(png, name: "photo.png")
        XCTAssertEqual(wb.lastMessage, "photo.png is not a binary. BinaryBino opens executables, firmware and archives that contain them, not text or pictures.")
        XCTAssertNil(wb.data)
    }

    /// An archive holding one binary and one text file opens the binary, named after the archive, with no notice.
    func testArchiveOpensItsOnlyBinary() {
        let wb = makeWorkbench()
        wb.openPayload(Fixtures.zipBinaryAndText, name: "bundle.zip")
        // The program inside is the one that loads.
        XCTAssertEqual(wb.data, Fixtures.program())
        // The name records which archive it came from.
        XCTAssertTrue(wb.fileName.hasSuffix("(from bundle.zip)"))
        // Only one candidate, so there is no "holds N binaries" notice.
        XCTAssertNil(wb.lastMessage)
    }

    /// A gzip file is unpacked and its program is loaded.
    func testGzipOpensTheProgram() {
        let wb = makeWorkbench()
        wb.openPayload(Fixtures.gzipProgram, name: "tool.gz")
        XCTAssertEqual(wb.data, Fixtures.program())
        XCTAssertTrue(wb.fileName.hasSuffix("(from tool.gz)"))
    }

    /// An archive with only text inside is refused with its own notice.
    func testArchiveWithOnlyTextIsRefused() {
        let wb = makeWorkbench()
        wb.openPayload(Fixtures.zipTextOnly, name: "docs.zip")
        XCTAssertEqual(wb.lastMessage, "docs.zip holds no binary. It contains only text or pictures, so BinaryBino did not open it.")
        XCTAssertNil(wb.data)
    }

    /// A damaged archive reports the archive error under the file's name.
    func testDamagedArchiveReportsItsError() {
        let wb = makeWorkbench()
        // The ZIP signature followed by zeros: the directory cannot be read.
        let broken = Data([0x50, 0x4B, 0x03, 0x04] + [UInt8](repeating: 0, count: 60))
        wb.openPayload(broken, name: "broken.zip")
        XCTAssertTrue(wb.lastMessage?.hasPrefix("broken.zip: ") ?? false)
        XCTAssertNil(wb.data)
    }

    // MARK: Clipboard

    /// Hex text on the clipboard becomes a loaded binary named "clipboard-hex".
    func testPasteHexLoadsClipboardBytes() {
        let wb = makeWorkbench()
        // Put spaced hex on the clipboard; the parser accepts spaces between bytes.
        UIPasteboard.general.string = "90 1f"
        wb.pasteHex()
        XCTAssertEqual(wb.data, Data([0x90, 0x1F]))
        XCTAssertEqual(wb.fileName, "clipboard-hex")
        // Leave the clipboard empty again.
        UIPasteboard.general.string = nil
    }

    /// Clipboard text that is not hex, or no text at all, is refused with the same notice.
    func testPasteHexRefusesBadOrMissingText() {
        let wb = makeWorkbench()
        // Text that is not hex digits.
        UIPasteboard.general.string = "zz"
        wb.pasteHex()
        XCTAssertEqual(wb.lastMessage, "Clipboard does not contain even-length hex.")
        XCTAssertNil(wb.data)
        // An empty clipboard.
        UIPasteboard.general.string = nil
        wb.pasteHex()
        XCTAssertEqual(wb.lastMessage, "Clipboard does not contain even-length hex.")
        XCTAssertNil(wb.data)
    }

    // MARK: Loading and state

    /// Loading a file stores its bytes and name, starts triage, and the report arrives in the background.
    func testLoadStoresBytesAndTriageArrives() async {
        let wb = makeWorkbench()
        wb.load(data: Fixtures.program(), name: "tool")
        XCTAssertEqual(wb.fileName, "tool")
        XCTAssertEqual(wb.data, Fixtures.program())
        // Triage runs off the main thread, so wait for the report to arrive.
        let arrived = await waitUntil { wb.report != nil }
        XCTAssertTrue(arrived)
        XCTAssertEqual(wb.report?.byteCount, 128)
        XCTAssertEqual(wb.report?.header.format, .elf)
    }

    /// Loading a new file clears everything that belonged to the previous one.
    func testLoadClearsThePreviousFileState() {
        let wb = makeWorkbench()
        // Build up state for the old file.
        wb.load(data: Data([1, 2, 3, 4, 5, 6, 7, 8]), name: "old")
        wb.patches[0] = 0xAA
        wb.stagedPatches[1] = 0xBB
        wb.addNote(offset: 0, text: "old note")
        // Load the new file.
        wb.load(data: Fixtures.program(), name: "new")
        // Every piece of per-file state is cleared.
        XCTAssertEqual(wb.fileName, "new")
        XCTAssertTrue(wb.patches.isEmpty)
        XCTAssertTrue(wb.stagedPatches.isEmpty)
        XCTAssertTrue(wb.notes.isEmpty)
        XCTAssertNil(wb.report)
    }

    /// Reading a byte prefers a committed patch, then the file's byte, and gives zero outside the file.
    func testByteReadsPatchThenOriginalThenZero() {
        let wb = makeWorkbench()
        wb.load(data: Data([0x10, 0x20, 0x30]), name: "t")
        // Commit a patch at offset 1.
        wb.patches[1] = 0xAA
        // Offset 0 has no patch, so the file's byte is returned.
        XCTAssertEqual(wb.byte(at: 0), 0x10)
        // Offset 1 is patched, so the patch wins.
        XCTAssertEqual(wb.byte(at: 1), 0xAA)
        // Offset 99 is outside the file, so zero comes back instead of a crash.
        XCTAssertEqual(wb.byte(at: 99), 0)
        // A negative offset is also outside the file, so zero comes back.
        XCTAssertEqual(wb.byte(at: -1), 0)
    }

    /// With nothing loaded every byte reads as zero, and nothing reports as patched.
    func testEmptyWorkbenchReadsZeroAndReportsNoPatches() {
        let wb = makeWorkbench()
        XCTAssertEqual(wb.byte(at: 0), 0)
        XCTAssertFalse(wb.isPatched(0))
    }

    /// Only offsets with a committed patch report as patched, which drives the orange colouring.
    func testIsPatchedReportsOnlyCommittedOffsets() {
        let wb = makeWorkbench()
        wb.load(data: Data([0x10, 0x20]), name: "t")
        wb.patches[1] = 0x99
        XCTAssertTrue(wb.isPatched(1))
        XCTAssertFalse(wb.isPatched(0))
    }

    /// The patched output applies patches inside the file, ignores any beyond the end, and leaves the original alone.
    func testPatchedDataAppliesPatchesInsideTheFileOnly() {
        let wb = makeWorkbench()
        // Nothing loaded means there is nothing to export.
        XCTAssertNil(wb.patchedData())
        wb.load(data: Data([0x10, 0x20, 0x30]), name: "t")
        wb.patches[2] = 0xEE
        // Beyond the end: must be skipped, not crash.
        wb.patches[500] = 0xFF
        XCTAssertEqual(wb.patchedData(), Data([0x10, 0x20, 0xEE]))
        // The loaded original is unchanged, because patching happens on a copy.
        XCTAssertEqual(wb.data, Data([0x10, 0x20, 0x30]))
    }

    // MARK: Staging, saving and notes

    /// Staged patches are validated, kept out of the file until saved, and then committed and cleared.
    func testStagingValidatesInputAndSaveCommits() {
        let wb = makeWorkbench()
        wb.load(data: Data([0x00, 0x00, 0x00, 0x00]), name: "t")
        // A valid byte inside the file is staged; spaces around it are trimmed.
        wb.stagePatch(offset: 1, hexValue: " 1f ")
        XCTAssertEqual(wb.stagedPatches, [1: 0x1F])
        // Nothing is applied until the edits are saved.
        XCTAssertTrue(wb.patches.isEmpty)
        // Text that is not hex is refused.
        wb.stagePatch(offset: 2, hexValue: "zz")
        XCTAssertEqual(wb.lastMessage, "Enter one byte as two hex digits inside the file.")
        // Three digits do not fit one byte, so they are refused.
        wb.stagePatch(offset: 2, hexValue: "100")
        XCTAssertEqual(wb.stagedPatches, [1: 0x1F])
        // An offset at or past the end is refused.
        wb.stagePatch(offset: 4, hexValue: "90")
        XCTAssertEqual(wb.stagedPatches, [1: 0x1F])
        // A negative offset is refused.
        wb.stagePatch(offset: -1, hexValue: "90")
        XCTAssertEqual(wb.stagedPatches, [1: 0x1F])
        // Saving commits the staged change and clears the staging area.
        wb.saveEdits()
        XCTAssertEqual(wb.patches, [1: 0x1F])
        XCTAssertTrue(wb.stagedPatches.isEmpty)
        XCTAssertEqual(wb.byte(at: 1), 0x1F)
    }

    /// A note keeps its trimmed text and offset; a note that is only whitespace is ignored.
    func testAddNoteTrimsAndIgnoresBlankText() {
        let wb = makeWorkbench()
        // Whitespace only: nothing is added.
        wb.addNote(offset: 16, text: "   ")
        XCTAssertTrue(wb.notes.isEmpty)
        // Surrounding whitespace and newlines are removed from real text.
        wb.addNote(offset: 16, text: "  entry point  \n")
        XCTAssertEqual(wb.notes.count, 1)
        XCTAssertEqual(wb.notes.first?.offset, 16)
        XCTAssertEqual(wb.notes.first?.text, "entry point")
    }

    // MARK: Strings

    /// Changing the minimum string length re-runs the scan, so the list follows the setting.
    func testStringsFollowTheMinimumLength() async {
        let wb = makeWorkbench()
        // Two words separated by a NUL byte are two strings, each five characters long.
        wb.load(data: Data("hello\0world".utf8), name: "t")
        let found = await waitUntil { wb.strings.count == 2 }
        XCTAssertTrue(found)
        // Raise the minimum above both words; the scan re-runs and the list empties.
        wb.minStringLength = 6
        let cleared = await waitUntil { wb.strings.isEmpty }
        XCTAssertTrue(cleared)
    }

    /// Switching to UTF-16 mode finds wide strings that the ASCII scan cannot see.
    func testUTF16ModeFindsWideStrings() async {
        let wb = makeWorkbench()
        // "hello" stored as UTF-16LE: each letter is followed by a zero byte.
        let wide = Data("hello".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        wb.load(data: wide, name: "wide")
        // Switch the mode on and re-scan.
        wb.utf16Strings = true
        wb.refreshStrings()
        let found = await waitUntil { wb.strings.map { $0.text } == ["hello"] }
        XCTAssertTrue(found)
    }

    /// Refreshing with nothing loaded clears the strings immediately.
    func testRefreshWithNothingLoadedClearsStrings() {
        let wb = makeWorkbench()
        wb.refreshStrings()
        XCTAssertTrue(wb.strings.isEmpty)
    }

    /// A scan that finishes after a newer one has started must not overwrite the newer result.
    func testOlderScanDoesNotOverwriteNewerSettings() async {
        let wb = makeWorkbench()
        // The load starts a scan at the default minimum of four, which would find two strings.
        wb.load(data: Data("hello\0world".utf8), name: "t")
        // Change the minimum at once, which starts a newer scan that finds nothing.
        wb.minStringLength = 20
        // Give both background scans time to finish.
        try? await Task.sleep(nanoseconds: 300_000_000)
        // The newer, empty result must be the one that stays.
        XCTAssertTrue(wb.strings.isEmpty)
    }

    // MARK: Exports and the triage report

    /// Exporting the patched binary with nothing loaded gives a clear notice and opens no dialog.
    func testExportPatchedNeedsALoadedBinary() {
        let wb = makeWorkbench()
        wb.exportPatched()
        XCTAssertEqual(wb.lastMessage, "Nothing to export: load a binary first.")
        XCTAssertNil(wb.pendingExport)
        XCTAssertFalse(wb.showExporter)
    }

    /// The patched export carries the patched bytes, the "patched-" name, and the binary type, and opens the dialog.
    func testExportPatchedCarriesPatchedBytes() {
        let wb = makeWorkbench()
        wb.load(data: Data([0x10, 0x20]), name: "tool")
        wb.patches[0] = 0x90
        wb.exportPatched()
        XCTAssertEqual(wb.pendingExport?.data, Data([0x90, 0x20]))
        XCTAssertEqual(wb.pendingExport?.name, "patched-tool")
        XCTAssertEqual(wb.pendingExport?.type, UTType.data)
        XCTAssertTrue(wb.showExporter)
        // The document the exporter writes carries the same bytes.
        XCTAssertEqual(wb.exportDocument?.data, Data([0x90, 0x20]))
    }

    /// With nothing pending there is no document to export.
    func testExportDocumentIsNilWhenNothingIsPending() {
        XCTAssertNil(makeWorkbench().exportDocument)
    }

    /// The report export needs triage to have finished first.
    func testExportReportNeedsTriageFirst() {
        let wb = makeWorkbench()
        wb.exportReport()
        XCTAssertEqual(wb.lastMessage, "No triage report yet.")
        XCTAssertNil(wb.pendingExport)
    }

    /// The triage report is plain text with the file facts, header facts, edit counts and notes.
    func testExportReportWritesTheTriageText() {
        let wb = makeWorkbench()
        // Set the report directly so the test does not depend on background timing.
        wb.report = BinaryAnalyzer.analyze(Fixtures.program(), fileName: "tool")
        // The report's name comes from the workbench's file name, which load() normally sets; set it here to match.
        wb.fileName = "tool"
        wb.patches[0] = 0x90
        wb.addNote(offset: 16, text: "entry")
        wb.exportReport()
        // The file is named after the binary and typed as plain text.
        XCTAssertEqual(wb.pendingExport?.name, "tool-triage.txt")
        XCTAssertEqual(wb.pendingExport?.type, UTType.plainText)
        // Read the exported text back.
        let text = String(decoding: wb.pendingExport?.data ?? Data(), as: UTF8.self)
        // The opening lines hold the title, file name and size.
        XCTAssertTrue(text.hasPrefix("Binary triage report\nfile: tool\nbytes: 128\n"))
        // The header facts come from the ELF we built: 64-bit x86_64 with a hash and a magic preview.
        XCTAssertTrue(text.contains("format: ELF (Linux/Android)"))
        XCTAssertTrue(text.contains("cpu: x86_64 (AMD64)"))
        XCTAssertTrue(text.contains("sha256: "))
        XCTAssertTrue(text.contains("magic: "))
        // Entropy is shown with three decimals out of 8.
        XCTAssertTrue(text.contains("entropy: "))
        XCTAssertTrue(text.contains(" / 8.0"))
        // One patch and one analyst note are counted.
        XCTAssertTrue(text.contains("patched bytes: 1"))
        XCTAssertTrue(text.contains("analyst notes: 1"))
        // The note line shows its offset as eight hex digits, then the text.
        XCTAssertTrue(text.contains("  0x00000010  entry"))
    }

    // MARK: Document wrapper

    /// The document keeps the bytes it was given and advertises the types it reads and writes.
    /// SwiftUI's read and write configuration types have no public initializers, so the
    /// file-wrapper paths are not reachable from unit tests and are covered by manual export only.
    func testBinaryDocumentHoldsBytesAndAdvertisesTypes() {
        // Build a document from the known ELF bytes.
        let doc = BinaryDocument(data: Fixtures.program())
        // The document must keep exactly those bytes.
        XCTAssertEqual(doc.data, Fixtures.program())
        // Binaries are written as raw data.
        XCTAssertTrue(BinaryDocument.writableContentTypes.contains(.data))
        // Triage reports are written as plain text, so plain text must be an allowed type.
        XCTAssertTrue(BinaryDocument.writableContentTypes.contains(.plainText))
        // The only type the app reads back is raw data.
        XCTAssertEqual(BinaryDocument.readableContentTypes, [.data])
    }
}
