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
