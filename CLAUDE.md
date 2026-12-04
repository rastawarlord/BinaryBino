> **MANDATORY SESSION STARTUP PROTOCOL:** Read this entire file before generating any code, architectural advice, or file edits inside `BinaryBino/`. Every rule and example below governs this repository.

---

## 1. Project Identity & Mission
* **Project Name:** `BinaryBino`
* **Platform:** Native iOS (iPhone) built in Xcode, deployed directly via personal Apple ID sideloading (no App Store distribution overhead).
* **Purpose:** An ultra-lightweight, zero-dependency, interactive **Binary Analysis & Triage Workbench** supporting cross-OS compiled binaries (Mach-O, ELF, PE/COFF, firmware blobs) and multi-architecture inspection (ARM64/AArch64, ARMv7, x86, x86_64).
* **Core Pillars:**
  1. **Minimal Storage Footprint:** Every line of code and asset must keep the compiled `.ipa` tiny for iPhones with limited free storage.
  2. **Zero External Dependencies:** Only 100% free, native Apple SDKs (`SwiftUI`, `Foundation`, `UniformTypeIdentifiers`, `CryptoKit`). Never import third-party packages (no Capstone, no CocoaPods, no SwiftPM packages).
  3. **Unrestricted Runtime Guardrails:** The user controls **Read**, **Modify**, and **Write/Export** permissions via instant toggles with **zero biometric/Face ID/passcode friction**.
  4. **Minimalist Adaptive UI:** Default dark-mode utility aesthetic with a seamless manual toggle for Light Mode and System Mode.
  5. **Verbose Line-by-Line Documentation:** Every single line of code must be commented explaining *what* it does and *why* it exists so the author can study the codebase later.
  6. **Free or Open-Source Resources Only:** Every resource used in this project (tools, packages, SDKs, skills, fonts, icons, images, models, MCP servers, hosted services) must be free, MIT licensed, or open source. Check the license before adding anything. Paid, premium, closed-source, or unclear-license resources need the user's approval first. Never buy credits, upgrade a plan, or add a payment method to unlock a resource.

---

## 2. Folder & File Architecture (`BinaryBino/`)
Keep the project flat and minimal—avoid deep folder nesting or boilerplate protocols:
```text
BinaryBino/
├── CLAUDE.md                  # THIS FILE (Session rules & 30+ coding examples)
├── BinaryBinoApp.swift        # App entry point, Scene setup, global theme injection
├── GuardrailManager.swift     # Unrestricted Read/Modify/Write state & Audit Log
├── BinaryAnalyzer.swift       # Pure-Swift magic bytes, entropy, strings, ARM64 bitmask decoder
├── ContentView.swift          # Root TabView & Theme Switcher (Dark / Light / System)
├── TriageView.swift           # File import, magic-byte header summary, SHA-256, entropy bars
├── HexDisasmView.swift        # Paginated hex dump, inline byte patcher, ARM64 decoder, strings
└── Info.plist                 # UTType.data / UTType.item document support for extensionless binaries
```

---

## 3. Mandatory Coding Rules & 32 Concrete Examples

### A. Verbose Line-by-Line Documentation Rules
Every declaration, property, control-flow branch, bitmask, and SwiftUI modifier must explain **both mechanics and intent**.

#### Example 1: Verbose Property Commenting
```swift
// Stores the user's runtime permission to import or paste external binary data.
// Defaults to `true` so the user can immediately load files on launch,
// while allowing instant one-tap lockdown into an isolated state at any time.
var canReadFiles: Bool = true
```

#### Example 2: Verbose Function Docstring + Line-by-Line Body
```swift
/// Computes the SHA-256 cryptographic digest of raw binary bytes.
/// - Parameter data: The raw `Data` buffer loaded from the target executable.
/// - Returns: A lowercase 64-character hexadecimal fingerprint string used to identify the sample.
func computeSHA256(for data: Data) -> String {
    // Invoke Apple's native CryptoKit SHA256 hasher to avoid importing external crypto libraries.
    let digest = SHA256.hash(data: data)
    // Map each of the 32 raw digest bytes into a zero-padded 2-digit lowercase hex string and join them.
    return digest.map { String(format: "%02x", $0) }.joined()
}
```

#### Example 3: Explaining Magic Numbers & Offsets
```swift
// Verify the buffer has at least 4 bytes before reading the magic header;
// attempting to read 4 bytes from a 0-to-3 byte file would trigger an out-of-bounds crash.
guard data.count >= 4 else { return "Truncated / Empty (< 4 bytes)" }
```

#### Example 4: Explaining SwiftUI View Modifiers
```swift
Text(offsetHexString)
    // Force a fixed-width monospaced font so hexadecimal memory addresses align vertically in columns.
    .font(.system(.caption, design: .monospaced))
    // Use semantic secondary label color so text stays readable in both Dark Mode and Light Mode.
    .foregroundStyle(.secondary)
```

---

### B. Zero-Dependency & Minimal Footprint Rules
Never add external packages, custom fonts, heavy icon packs, or CoreData/SwiftData schemas if lightweight in-memory structs or `UserDefaults` suffice.

#### Example 5: Forbidden Dependency Check
```swift
// ❌ NEVER DO THIS:
// import Capstone
// import SwiftHEXColors

// ✅ ALWAYS DO THIS (100% Native Apple Frameworks):
import SwiftUI
import Foundation
import UniformTypeIdentifiers
import CryptoKit
```

#### Example 6: Memory-Mapped File Reading (Low RAM & Storage Overhead)
```swift
// Load the binary using `.mappedIfSafe` so iOS maps the file via virtual memory
// instead of duplicating the entire executable inside physical RAM on older iPhones.
let fileData = try Data(contentsOf: securityScopedURL, options: .mappedIfSafe)
```

#### Example 7: Windowed / Paginated Hex Slicing (Preventing UI Lag on Large Binaries)
```swift
// Slice only the visible 512-byte page window rather than rendering a 50MB binary all at once,
// keeping SwiftUI memory usage near zero even when inspecting large iOS/macOS Mach-O binaries.
let safeEnd = min(currentOffset + 512, binaryData.count)
let pageSlice = binaryData[currentOffset..<safeEnd]
```

#### Example 8: Lightweight `@Observable` State Instead of Heavy Combine Boilerplate
```swift
// Use Swift's native `@Observable` macro (iOS 17+) to eliminate verbose `@Published` wrappers
// and `ObservableObject` overhead while keeping binary size minimal.
@Observable
final class GuardrailManager {
    var canReadFiles: Bool = true
    var canModifyEntries: Bool = true
    var canWriteExports: Bool = true
}
```

---

### C. Unrestricted Runtime Permission Matrix & Audit Logging
The user must be able to toggle **Read**, **Modify**, and **Write** at any time without Face ID, Touch ID, or confirmation dialogs.

#### Example 9: Unrestricted Permission Toggle UI
```swift
// Bind directly to `guardrails.canModifyEntries` with zero authentication gates or alerts,
// letting the analyst switch between Read-Only Forensic Mode and Patch Mode instantaneously.
Toggle("Allow Modify & Hex Patching", isOn: $guardrails.canModifyEntries)
    .tint(.blue)
```

#### Example 10: Gating File Import Behind `canReadFiles`
```swift
// Check the runtime Read permission before presenting the system file picker.
func requestFileImport() {
    // If the user disabled Read access, log the blocked attempt and abort immediately.
    guard guardrails.canReadFiles else {
        guardrails.record(action: .read, detail: "Blocked file import (Read disabled)", allowed: false)
        return
    }
    // Permission is active; log the approved action and trigger the SwiftUI `.fileImporter`.
    guardrails.record(action: .read, detail: "Opened system file importer", allowed: true)
    isImportingFile = true
}
```

#### Example 11: Gating Hex Byte-Patching Behind `canModifyEntries`
```swift
// Attempt to overwrite a single byte at a target offset in the loaded binary buffer.
func patchByte(at offset: Int, newValue: UInt8) {
    // Enforce Read-Only Forensic Mode whenever `canModifyEntries` is toggled off.
    guard guardrails.canModifyEntries else {
        guardrails.record(action: .modify, detail: String(format: "Blocked patch at 0x%X", offset), allowed: false)
        return
    }
    // Verify offset bounds before mutating the byte array to guarantee memory safety.
    guard offset >= 0 && offset < mutableBytes.count else { return }
    let oldValue = mutableBytes[offset]
    mutableBytes[offset] = newValue
    guardrails.record(action: .modify, detail: String(format: "Patched 0x%X: %02X -> %02X", offset, oldValue, newValue), allowed: true)
}
```

#### Example 12: Gating Analyst Notes/Bookmarks Behind `canModifyEntries`
```swift
// Prevent adding or editing analyst annotations when Modify permission is off.
func addBookmark(offset: Int, note: String) {
    guard guardrails.canModifyEntries else {
        guardrails.record(action: .modify, detail: "Blocked bookmark creation", allowed: false)
        return
    }
    bookmarks.append(BinaryBookmark(offset: offset, note: note))
    guardrails.record(action: .modify, detail: String(format: "Added note at 0x%X", offset), allowed: true)
}
```

#### Example 13: Gating Binary & Report Export Behind `canWriteExports`
```swift
// Gate outbound file exports (patched binaries or JSON triage reports) behind `canWriteExports`.
func triggerExport() {
    guard guardrails.canWriteExports else {
        guardrails.record(action: .write, detail: "Blocked outbound file export", allowed: false)
        return
    }
    guardrails.record(action: .write, detail: "Prepared file for sandbox export", allowed: true)
    isExportingFile = true
}
```

#### Example 14: Lightweight Immutable Audit Log Entry Struct
```swift
// Represents a single tamper-evident event in the session console.
struct AuditEntry: Identifiable {
    // Unique identifier required for SwiftUI `List` diffing without extra overhead.
    let id = UUID()
    // Exact timestamp when the Read, Modify, or Write check occurred.
    let timestamp: Date = Date()
    // Category of I/O operation ("READ", "MODIFY", or "WRITE").
    let category: String
    // Human-readable description of the target offset, file, or action.
    let detail: String
    // Indicates whether the guardrail allowed (`true`) or blocked (`false`) the operation.
    let allowed: Bool
}
```

---

### D. Cross-OS & Multi-Architecture Binary Parsing (Pure Swift)
Always read multi-byte integers safely without unaligned memory pointer crashes (`load(as:)` on unaligned `Data` slices can trap on ARM64 iPhones—always assemble bytes via bit-shifting!).

#### Example 15: Alignment-Safe 32-Bit Little-Endian & Big-Endian Readers
```swift
// Read a 32-bit unsigned integer in Little-Endian byte order using explicit bit shifts
// rather than unsafe raw pointer casts, preventing alignment faults on ARM64 iOS devices.
func readUInt32LE(from data: Data, at offset: Int) -> UInt32? {
    guard offset >= 0, offset + 4 <= data.count else { return nil }
    let b0 = UInt32(data[data.startIndex + offset])
    let b1 = UInt32(data[data.startIndex + offset + 1]) << 8
    let b2 = UInt32(data[data.startIndex + offset + 2]) << 16
    let b3 = UInt32(data[data.startIndex + offset + 3]) << 24
    return b0 | b1 | b2 | b3
}

// Read a 32-bit unsigned integer in Big-Endian (network/reverse-magic) byte order.
func readUInt32BE(from data: Data, at offset: Int) -> UInt32? {
    guard offset >= 0, offset + 4 <= data.count else { return nil }
    let b0 = UInt32(data[data.startIndex + offset]) << 24
    let b1 = UInt32(data[data.startIndex + offset + 1]) << 16
    let b2 = UInt32(data[data.startIndex + offset + 2]) << 8
    let b3 = UInt32(data[data.startIndex + offset + 3])
    return b0 | b1 | b2 | b3
}
```

#### Example 16: Mach-O (iOS / macOS) & Universal Fat Binary Detection
```swift
// Detect Apple Mach-O 64-bit, 32-bit, and Universal Fat headers by checking the first 4 bytes.
switch magicBE {
case 0xFEEDFACF: return ("Mach-O 64-bit", "Big-Endian")
case 0xCFFAEDFE: return ("Mach-O 64-bit", "Little-Endian (iOS/macOS)")
case 0xFEEDFACE: return ("Mach-O 32-bit", "Big-Endian")
case 0xCEFAEDFE: return ("Mach-O 32-bit", "Little-Endian")
case 0xCAFEBABE, 0xBEBAFECA: return ("Mach-O Universal Fat", "Multi-Arch Container")
default: break
}
```

#### Example 17: Mach-O CPU Type Identification (ARM64 vs x86_64)
```swift
// Parse `cputype` at offset 4 of a Little-Endian Mach-O header to distinguish Apple Silicon/iOS from Intel.
if let cpuType = readUInt32LE(from: data, at: 4) {
    switch cpuType {
    case 0x0100000C: return "ARM64 / AArch64" // CPU_TYPE_ARM64 (0x0C | CPU_ARCH_ABI64)
    case 0x0000000C: return "ARMv7 (32-bit)"  // CPU_TYPE_ARM
    case 0x01000007: return "x86_64 (64-bit)" // CPU_TYPE_X86_64
    case 0x00000007: return "x86 (32-bit)"    // CPU_TYPE_I386
    default: return String(format: "Unknown Mach-O CPU (0x%08X)", cpuType)
    }
}
```

#### Example 18: ELF (Linux / Android / Embedded) Header & Architecture Parser
```swift
// Check for the 4-byte ELF magic signature: 0x7F 'E' 'L' 'F' (0x7F454C46).
if magicBE == 0x7F454C46, data.count >= 20 {
    // Byte 4 (EI_CLASS): 1 = 32-bit, 2 = 64-bit.
    let bitness = data[data.startIndex + 4] == 2 ? "64-bit" : "32-bit"
    // Byte 5 (EI_DATA): 1 = Little-Endian, 2 = Big-Endian.
    let isLE = data[data.startIndex + 5] == 1
    // Bytes 18..19 (`e_machine`): identifies target CPU architecture.
    let machine = isLE
        ? UInt16(data[data.startIndex + 18]) | (UInt16(data[data.startIndex + 19]) << 8)
        : (UInt16(data[data.startIndex + 18]) << 8) | UInt16(data[data.startIndex + 19])
    switch machine {
    case 0xB7: return "ELF \(bitness) — AArch64 (ARM64)"
    case 0x28: return "ELF \(bitness) — ARM (32-bit)"
    case 0x3E: return "ELF \(bitness) — x86_64"
    case 0x03: return "ELF \(bitness) — x86"
    case 0xF3: return "ELF \(bitness) — RISC-V"
    default: return String(format: "ELF %@ — Machine 0x%04X", bitness, machine)
    }
}
```

#### Example 19: PE/COFF (Windows `.exe` / `.dll` / `.sys`) Header & Architecture Parser
```swift
// Check for the DOS 'MZ' signature (0x4D5A) at byte offset 0.
if (magicBE >> 16) == 0x4D5A, let peOffset = readUInt32LE(from: data, at: 0x3C) {
    let idx = Int(peOffset)
    // Verify 'PE\0\0' signature (0x50450000) at `e_lfanew` and read the 2-byte COFF Machine field.
    if readUInt32BE(from: data, at: idx) == 0x50450000, idx + 6 <= data.count {
        let machine = UInt16(data[data.startIndex + idx + 4]) | (UInt16(data[data.startIndex + idx + 5]) << 8)
        switch machine {
        case 0xAA64: return "Windows PE — ARM64"
        case 0x01C0, 0x01C4: return "Windows PE — ARMv7"
        case 0x8664: return "Windows PE — x86_64"
        case 0x014C: return "Windows PE — x86 (32-bit)"
        default: return String(format: "Windows PE — Machine 0x%04X", machine)
        }
    }
}
```

#### Example 20: Archive & Container Detection (`.ipa`, `.apk`, `.jar`, `.zip`, `ar`)
```swift
// Identify ZIP-based mobile packages (iOS .ipa, Android .apk) via 'PK\x03\x04' (0x504B0304).
if magicBE == 0x504B0304 {
    return "ZIP Archive (.ipa / .apk / .jar)"
}
```

---

### E. Lightweight Pure-Swift ARM64 Decoder & Entropy Engine

#### Example 21: Pure-Swift 32-Bit Fixed-Width ARM64 Instruction Decoder
```swift
/// Decodes common 32-bit Little-Endian ARM64 instructions using bitmasks (zero external libraries).
func decodeARM64Instruction(_ word: UInt32) -> String {
    // 0xD503201F is the canonical ARM64 NOP encoding.
    if word == 0xD503201F { return "NOP" }
    // 0xD65F03C0 is `RET` (branch to link register X30).
    if word == 0xD65F03C0 { return "RET" }
    // Mask top 6 bits (`0xFC000000`): `0x14000000` is unconditional `B`, `0x94000000` is `BL`.
    let op6 = word & 0xFC000000
    if op6 == 0x14000000 { return "B <imm26>" }
    if op6 == 0x94000000 { return "BL <imm26>" }
    // Mask bits 31..24 (`0xFF000000`): `0xD4000001` (with low bits) indicates `SVC` supervisor syscall.
    if (word & 0xFFE0001F) == 0xD4000001 {
        let imm16 = (word >> 5) & 0xFFFF
        return String(format: "SVC #0x%X", imm16)
    }
    // Mask bits 30..23 (`0x7F800000`): `0x52800000` is `MOVZ` (move wide with zero).
    if (word & 0x7F800000) == 0x52800000 {
        let rd = word & 0x1F
        let imm16 = (word >> 5) & 0xFFFF
        return String(format: "MOVZ X%d, #0x%X", rd, imm16)
    }
    // Fallback for unmapped opcodes so the analyst still sees the raw 32-bit instruction word.
    return String(format: ".word 0x%08X", word)
}
```

#### Example 22: Pure-Swift Shannon Entropy Calculator ($0.0 \to 8.0$)
```swift
/// Calculates Shannon entropy (bits per byte) to detect encryption, compression, or packing.
func calculateEntropy(for slice: Data) -> Double {
    guard !slice.isEmpty else { return 0.0 }
    // Allocate a fixed 256-slot frequency table on the stack (zero heap allocations).
    var counts = [Int](repeating: 0, count: 256)
    for byte in slice {
        counts[Int(byte)] += 1
    }
    let total = Double(slice.count)
    var entropy = 0.0
    for count in counts where count > 0 {
        let p = Double(count) / total
        // Apply H = -SUM(p * log2(p))
        entropy -= p * log2(p)
    }
    return entropy
}
```

#### Example 23: Streaming Printable ASCII String Extractor
```swift
/// Extracts printable ASCII sequences (`0x20...0x7E`) of at least `minLength` characters.
func extractStrings(from data: Data, minLength: Int = 5, maxResults: Int = 500) -> [String] {
    var results: [String] = []
    var currentBytes: [UInt8] = []
    for byte in data {
        // Check if byte falls inside the printable ASCII range (space through tilde).
        if byte >= 0x20 && byte <= 0x7E {
            currentBytes.append(byte)
        } else {
            if currentBytes.count >= minLength, let str = String(bytes: currentBytes, encoding: .ascii) {
                results.append(str)
                if results.count >= maxResults { break }
            }
            currentBytes.removeAll(keepingCapacity: true)
        }
    }
    return results
}
```

---

### F. Minimalist Adaptive Dark/Light UI & iOS File Ingestion

#### Example 24: In-App Theme Enum (`System` / `Dark` / `Light`)
```swift
// Defines the user's explicit appearance preference, defaulting to `.dark` for low-glare triage.
enum AppThemeMode: String, CaseIterable, Identifiable {
    case dark = "Dark"
    case light = "Light"
    case system = "System"
    var id: String { rawValue }
    // Maps the selection to SwiftUI's optional `ColorScheme` modifier (`nil` follows iOS system setting).
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}
```

#### Example 25: Semantic Adaptive Colors (Zero Hardcoded Light/Dark Conflicts)
```swift
// Wrap cards in semantic system backgrounds and 1px hairline borders so the UI automatically
// shifts between deep obsidian in Dark Mode and clean paper-white in Light Mode.
VStack(alignment: .leading, spacing: 8) {
    content
}
.padding(12)
.background(Color(.secondarySystemBackground))
.clipShape(RoundedRectangle(cornerRadius: 8))
.overlay(
    RoundedRectangle(cornerRadius: 8)
        .stroke(Color(.separator), lineWidth: 0.5)
)
```

#### Example 26: Accepting Extensionless & Arbitrary Binaries in `.fileImporter`
```swift
// Pass `[.data, .item]` so iOS allows selecting extensionless Mach-O/ELF binaries,
// `.bin` firmware dumps, `.exe` PE files, and `.dylib`/`.so` shared libraries.
.fileImporter(
    isPresented: $isImportingFile,
    allowedContentTypes: [.data, .item],
    allowsMultipleSelection: false
) { result in
    handleImportedFile(result)
}
```

#### Example 27: Safe Security-Scoped Bookmark Access (`defer` Cleanup)
```swift
// Request temporary sandbox access to a file chosen outside the app container.
guard url.startAccessingSecurityScopedResource() else { return }
// Always release the security-scoped resource when the scope exits to prevent kernel resource leaks.
defer { url.stopAccessingSecurityScopedResource() }
```

#### Example 28: `FileDocument` Wrapper for Exporting Patched Binaries or JSON Reports
```swift
// Lightweight `FileDocument` conformance enabling native `.fileExporter` without third-party code.
struct BinaryExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var payload: Data
    init(payload: Data) { self.payload = payload }
    init(configuration: ReadConfiguration) throws {
        self.payload = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: payload)
    }
}
```

#### Example 29: Receiving Binaries via AirDrop / iOS Share Sheet (`onOpenURL`)
```swift
// Handle incoming files sent to `BinaryBino` via AirDrop or the iOS Files "Share -> Open in BinaryBino" menu.
.onOpenURL { incomingURL in
    // Respect the user's runtime Read guardrail even for external AirDrop launches.
    guard guardrails.canReadFiles else {
        guardrails.record(action: .read, detail: "Blocked AirDrop/OpenURL (Read disabled)", allowed: false)
        return
    }
    loadBinary(from: incomingURL)
}
```

#### Example 30: `Info.plist` Configuration for Receiving Any Binary on iPhone
```xml
<!-- Add to Info.plist so iOS registers BinaryBino as a handler for arbitrary binary files -->
<key>CFBundleDocumentTypes</key>
<array>
    <dict>
        <key>CFBundleTypeName</key>
        <string>Compiled Binary or Raw Data</string>
        <key>LSHandlerRank</key>
        <string>Alternate</string>
        <key>LSItemContentTypes</key>
        <array>
            <string>public.data</string>
            <string>public.item</string>
            <string>public.executable</string>
        </array>
    </dict>
</array>
<key>LSSupportsOpeningDocumentsInPlace</key>
<true/>
```

#### Example 31: Compact Single-Line Hex Row Formatter
```swift
// Format 8 bytes per row (`00000000: 7F 45 4C 46 02 01 01 00 | .ELF....`) so it fits cleanly
// on a narrow iPhone portrait screen without horizontal scrolling or text wrapping.
func formatCompactHexRow(offset: Int, bytes: ArraySlice<UInt8>) -> String {
    let addr = String(format: "%08X", offset)
    let hexPart = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    let asciiPart = bytes.map { ($0 >= 0x20 && $0 <= 0x7E) ? String(UnicodeScalar($0)) : "." }.joined()
    return "\(addr): \(hexPart.padding(toLength: 23, withPad: " ", startingAt: 0)) | \(asciiPart)"
}
```

#### Example 32: Clean Deallocation When Closing a Binary Sample
```swift
// Explicitly clear loaded byte buffers when the user closes a sample to immediately free RAM.
func unloadCurrentSample() {
    mutableBytes.removeAll(keepingCapacity: false)
    extractedStrings.removeAll(keepingCapacity: false)
    bookmarks.removeAll(keepingCapacity: false)
    analysisSummary = nil
}
```

---

## 4. Checklist Before Submitting Any Response
Before finishing any turn in this workspace, verify:
- [ ] Zero third-party libraries or paid services were suggested or imported.
- [ ] Every single line of Swift code has a clear, explanatory comment (`//` or `///`).
- [ ] Read, Modify, and Write actions are gated by `GuardrailManager` with **no** Face ID/biometric prompts.
- [ ] UI uses semantic colors and supports instant switching between **Dark**, **Light**, and **System** modes.
- [ ] Multi-byte binary reads use safe bit-shifting (no unaligned pointer crashes on ARM64).
