// ContentView.swift
// The whole UI: a TabView with four screens (Triage, Hex & ARM64, Permissions, Audit Log),
// the shared `Workbench` state object, the theme (dark/light) helpers and the file document type
// used by fileExporter. Frameworks: SwiftUI, Foundation, UniformTypeIdentifiers, UIKit (pasteboard and
// dynamic colours). Every guarded operation goes through `GuardrailManager.request(_:)` first.

import SwiftUI                // Views, state, Canvas, TabView, fileImporter/fileExporter
import Observation            // @Observable macro for the Workbench class
import UniformTypeIdentifiers // UTType: content types for the importer, exporter and document
import UIKit                  // UIPasteboard (clipboard) and UIColor (adaptive dark/light colours)

// MARK: - Appearance

/// The three choices in the theme switcher.
enum AppearanceMode: String, CaseIterable, Identifiable {
    /// Follow whatever iOS is set to.
    case system
    /// Force dark mode (the app's default look).
    case dark
    /// Force light mode.
    case light

    /// Identity for ForEach: the raw string is unique per case.
    var id: String { rawValue }

    /// Text shown on the segmented control.
    var label: String {
        // Map each case to its display text.
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }

    /// The value handed to `.preferredColorScheme`. `nil` means "do not override; follow the system".
    var colorScheme: ColorScheme? {
        // Explicit schemes for dark/light, nil for system.
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

/// Shared colours. Each value is a dynamic colour: iOS picks the dark or light variant automatically.
enum Theme {
    /// Page background: deep obsidian in dark mode, the normal system background in light mode.
    static let background = Color(UIColor(dynamicProvider: { (trait: UITraitCollection) -> UIColor in
        // Check the current interface style and return the matching colour.
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1)  // deep slate (#0A0D12)
            : UIColor.systemBackground                              // iOS light background
    }))

    /// Card background: slightly lighter than the page in dark mode.
    static let panel = Color(UIColor(dynamicProvider: { (trait: UITraitCollection) -> UIColor in
        // Same pattern as above with a lighter slate tone.
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.09, green: 0.11, blue: 0.14, alpha: 1)  // lifted slate
            : UIColor.secondarySystemBackground                     // iOS light card tone
    }))

    /// Set by AppSettings when the High contrast switch changes. When true, borders use the full-strength label colour.
    nonisolated(unsafe) static var highContrast = false

    /// Thin border colour: `.separator` normally, and the strong label colour when High contrast is on.
    static var hairline: Color {
        // Pick the stronger colour for low-vision users, otherwise the native hairline.
        highContrast ? Color(UIColor.label) : Color(UIColor.separator)
    }

    /// Screen colour for terminal-style text: a near-black background like a classic terminal window.
    static let terminalBackground = Color(red: 0.05, green: 0.05, blue: 0.05)
}

/// The standard 16-colour terminal palette (xterm / VS Code terminal values).
/// Only these colours appear in terminal-style text, so the output looks like a real shell.
enum Ansi {
    /// Normal black. Used for the darkest text.
    static let black = Color(red: 0.07, green: 0.07, blue: 0.07)
    /// Normal red. Used for BLOCK and error messages.
    static let red = Color(red: 0.80, green: 0.19, blue: 0.19)
    /// Normal green. Used for ALLOW, success and hex data.
    static let green = Color(red: 0.05, green: 0.74, blue: 0.47)
    /// Normal yellow. Used for warnings and "not a binary" notices.
    static let yellow = Color(red: 0.90, green: 0.90, blue: 0.06)
    /// Normal blue. Used for section titles and offsets.
    static let blue = Color(red: 0.14, green: 0.45, blue: 0.78)
    /// Normal magenta. Used for ARM64 mnemonics.
    static let magenta = Color(red: 0.74, green: 0.25, blue: 0.74)
    /// Normal cyan. Used for file names and labels.
    static let cyan = Color(red: 0.07, green: 0.66, blue: 0.80)
    /// Normal white. Used for plain output text.
    static let white = Color(red: 0.90, green: 0.90, blue: 0.90)
    /// Bright black (grey). Used for dimmed text such as ASCII columns.
    static let brightBlack = Color(red: 0.40, green: 0.40, blue: 0.40)
    /// Bright red. Used for hard blocks and errors that need attention.
    static let brightRed = Color(red: 0.95, green: 0.30, blue: 0.30)
    /// Bright green. Used for the strongest "OK" highlights.
    static let brightGreen = Color(red: 0.14, green: 0.82, blue: 0.55)
    /// Bright yellow. Used for the hot entropy warning.
    static let brightYellow = Color(red: 0.96, green: 0.96, blue: 0.26)
    /// Bright blue. Used for hex addresses.
    static let brightBlue = Color(red: 0.23, green: 0.56, blue: 0.92)
    /// Bright magenta. Used for ARM64 branch targets.
    static let brightMagenta = Color(red: 0.84, green: 0.44, blue: 0.84)
    /// Bright cyan. Used for values such as hashes and sizes.
    static let brightCyan = Color(red: 0.16, green: 0.72, blue: 0.86)
    /// Bright white. Used for headings inside the terminal.
    static let brightWhite = Color(red: 1.00, green: 1.00, blue: 1.00)
}

extension View {
    /// Wraps content in a rounded card with a hairline border. Used for every section on screen.
    /// - Returns: the decorated view.
    func hairlineCard() -> some View {
        // Inner padding so text does not touch the border.
        self.padding(12)
            // Card fill, clipped to a rounded rectangle.
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            // Thin outline drawn on top of the fill.
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hairline, lineWidth: 0.5))
    }
}

// MARK: - Export plumbing

/// A file waiting to be saved through `.fileExporter`.
struct PendingExport {
    /// Bytes to write.
    let data: Data
    /// Suggested file name in the save dialog.
    let name: String
    /// Content type of the file (for example .data or .plainText).
    let type: UTType
}

/// A FileDocument wrapper so SwiftUI's fileExporter can write our bytes.
/// We never read exports back in this app, so reading exists only to satisfy the protocol.
struct BinaryDocument: FileDocument {
    /// Types we can read back (only needed by the protocol).
    static var readableContentTypes: [UTType] { [.data] }
    /// Types we are willing to write: raw bytes or plain text (for the triage report).
    static var writableContentTypes: [UTType] { [.data, .plainText] }
    /// The bytes to write.
    var data: Data

    /// Build a document from bytes in memory.
    init(data: Data) {
        self.data = data
    }

    /// Protocol requirement for reading. We read the file's contents or throw a clear error.
    init(configuration: ReadConfiguration) throws {
        // regularFileContents is nil for folders or packages; treat that as corrupt.
        guard let bytes = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = bytes
    }

    /// Protocol requirement for writing: wrap the bytes in a single regular file.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Analyst notes

/// A bookmark or comment the analyst attached to a file offset.
struct AnalystNote: Identifiable {
    /// Unique id so the list can update rows.
    let id = UUID()
    /// File offset the note refers to.
    let offset: Int
    /// The note text typed by the analyst.
    let text: String
    /// When the note was created.
    let timestamp = Date()
}

// MARK: - Workbench (shared state)

/// Single source of truth for the loaded file, patches, notes and search results.
/// `@MainActor` keeps every mutation on the main thread so SwiftUI updates are safe.
/// `@Observable` makes each property observable by views.
@MainActor
@Observable
final class Workbench {
    /// The permission matrix and audit log. Shared by every screen.
    let guardrails: GuardrailManager

    /// Creates the workbench. The default uses the app's saved switches; tests pass a private store instead.
    /// - Parameter guardrails: the permission matrix every gate in this class checks.
    init(guardrails: GuardrailManager = GuardrailManager()) {
        // Store the injected matrix so every gate in this class reads the same switches.
        self.guardrails = guardrails
    }

    /// Name of the loaded file (shown in the Triage screen).
    var fileName: String = "(nothing loaded)"
    /// Raw file bytes. `Data` is copy-on-write, so passing it around does not duplicate memory.
    var data: Data? = nil
    /// Triage results for the loaded file.
    var report: TriageReport? = nil
    /// Committed byte patches: file offset -> new byte value. Stored as an overlay so the original bytes are never copied.
    var patches: [Int: UInt8] = [:]
    /// Patches staged by the analyst but not yet committed with "Save edits".
    var stagedPatches: [Int: UInt8] = [:]
    /// Analyst notes and bookmarks.
    var notes: [AnalystNote] = []
    /// Strings found in the file for the Strings pane.
    var strings: [FoundString] = []
    /// Minimum length for a string to be kept. Changing it re-runs the scan.
    var minStringLength: Int = 4 {
        didSet { refreshStrings() }
    }
    /// false = ASCII strings, true = UTF-16LE strings. Changing it is handled by the view calling refreshStrings().
    var utf16Strings: Bool = false
    /// Message shown in an alert (for example a blocked action or an error). nil = no alert.
    var lastMessage: String? = nil
    /// Controls the file importer sheet.
    var showImporter = false
    /// Controls the file exporter sheet.
    var showExporter = false
    /// The file currently waiting to be exported.
    var pendingExport: PendingExport? = nil

    /// Counter used to discard out-of-date background string scans (prevents an old scan overwriting a new one).
    @ObservationIgnored private var stringGeneration = 0

    /// The document handed to fileExporter, built from the pending export (nil when nothing is pending).
    var exportDocument: BinaryDocument? {
        // Wrap the pending bytes in the document type, if there is anything pending.
        pendingExport.map { BinaryDocument(data: $0.data) }
    }

    /// Replaces the current file with new bytes and starts the background triage.
    /// - Parameters:
    ///   - newData: the bytes to load.
    ///   - name: display name for the file.
    func load(data newData: Data, name: String) {
        // Store the new file and clear everything that belonged to the previous one.
        data = newData
        fileName = name
        patches = [:]
        stagedPatches = [:]
        notes = []
        report = nil
        strings = []
        // Copy the value for the background task (Data copy-on-write means this costs almost nothing).
        let snapshot = newData
        // Run the heavy analysis off the main thread, then store the result back on the main actor.
        Task {
            // Detached task: runs on a background thread with userInitiated priority.
            let result = await Task.detached(priority: .userInitiated) {
                BinaryAnalyzer.analyze(snapshot, fileName: name)
            }.value
            // Back on the main actor here (this Task inherits the actor), so the assignment is safe.
            self.report = result
        }
        // Kick off the first strings scan.
        refreshStrings()
    }

    /// Re-runs the strings extractor in the background with the current settings.
    func refreshStrings() {
        // Nothing to scan without data.
        guard let bytes = data else {
            strings = []
            return
        }
        // Capture settings now so the background task sees a consistent snapshot.
        let minLen = minStringLength
        let wide = utf16Strings
        // Advance the generation so older scans are ignored when they finish.
        stringGeneration += 1
        let generation = stringGeneration
        Task {
            // Scan in the background, capped at 5000 results to bound memory.
            let found = await Task.detached(priority: .utility) {
                BinaryAnalyzer.extractStrings(bytes, minLength: minLen, utf16: wide, limit: 5000)
            }.value
            // Store only if no newer scan has started since this one.
            if generation == self.stringGeneration {
                self.strings = found
            }
        }
    }

    /// Returns the byte at `offset`, preferring a committed patch over the original.
    /// - Parameter offset: file position.
    /// - Returns: the effective byte value (0 if out of range).
    func byte(at offset: Int) -> UInt8 {
        // A committed patch wins over the original byte.
        if let patched = patches[offset] {
            return patched
        }
        // Otherwise read the original. Check the file and both bounds first: Data traps (crashes) on an out-of-range subscript.
        guard let original = data, offset >= 0, offset < original.count else { return 0 }
        // The offset is inside the file, so the read is safe.
        return original[offset]
    }

    /// Whether the byte at `offset` has been patched (used to colour it orange).
    func isPatched(_ offset: Int) -> Bool {
        patches[offset] != nil
    }

    /// Builds the output bytes: original file plus every committed patch applied.
    /// - Returns: the patched copy, or nil if nothing is loaded.
    func patchedData() -> Data? {
        // `var` because we are about to change bytes; the copy happens here, only when exporting.
        guard var copy = data else { return nil }
        // Apply each patch that falls inside the file.
        for (offset, value) in patches where offset < copy.count {
            copy[offset] = value
        }
        return copy
    }

    /// Handles the result of the file importer (the "Import" button).
    /// - Parameter result: the chosen URL(s) or the error.
    func handleImport(_ result: Result<[URL], Error>) {
        // READ gate first: if blocked, do not touch the file at all.
        guard guardrails.request(.importBinary) else {
            lastMessage = "Blocked: Read permission is off."
            return
        }
        // Inspect the picker outcome.
        switch result {
        case .failure(let error):
            // The picker itself failed or was not usable.
            lastMessage = "Import failed: \(error.localizedDescription)"
        case .success(let urls):
            // Take the first (and only) URL. If the list is empty there is nothing to do.
            guard let url = urls.first else { return }
            readFile(at: url)
        }
    }

    /// Handles a file that another app sent to us ("Open in…" or Share Sheet).
    /// - Parameter url: the file URL provided by iOS.
    func handleOpenURL(_ url: URL) {
        // Share Sheet ingestion is governed by the READ switch too.
        guard guardrails.request(.shareSheetImport) else {
            lastMessage = "Blocked: Read permission is off (Share Sheet)."
            return
        }
        readFile(at: url)
    }

    /// Reads a file URL into memory under the correct sandbox permission.
    /// - Parameter url: file URL from the importer or from Share Sheet.
    private func readFile(at url: URL) {
        // Security-scoped resources: iOS only lets us read a user-picked file while we hold this token.
        let scoped = url.startAccessingSecurityScopedResource()
        // Always release the token when this function exits, even if reading throws.
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        // Files from iCloud Drive, Dropbox, web downloads and AirDrop may not be on disk yet.
        // NSFileCoordinator makes the file provider download it first and gives us a safe, readable URL.
        var coordinatorError: NSError?
        // Holds the bytes (or the read error) produced inside the coordinator's block.
        var bytes: Data?
        var readError: Error?
        // Ask the coordinator for read access; the block runs once the file is ready.
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readableURL in
            do {
                // Read the whole file into memory (triage needs all bytes for hashing and entropy).
                bytes = try Data(contentsOf: readableURL)
            } catch {
                // Keep the error so we can show it after the block returns.
                readError = error
            }
        }
        // Report the first failure we found: coordination first, then the read itself.
        if let failure = coordinatorError ?? readError {
            lastMessage = "Read failed: \(failure.localizedDescription)"
            return
        }
        // Hand the bytes to the binary-only router, which analyzes binaries and opens archives.
        if let bytes {
            openPayload(bytes, name: url.lastPathComponent)
        }
    }

    /// Opens only binaries. Archives (ZIP, gzip) are unpacked and their binary is used; text and pictures are refused.
    /// - Parameters:
    ///   - bytes: the whole file the user picked or received.
    ///   - name: the file's name, shown in the header.
    func openPayload(_ bytes: Data, name: String) {
        // Decide what the file holds from its first bytes, never from its name.
        switch BinaryAnalyzer.classify(bytes) {
        case .executable, .unknownData:
            // A program or raw binary: analyze it directly.
            load(data: bytes, name: name)
        case .zipArchive, .gzipArchive:
            // A container: take out the files and keep only the binaries.
            do {
                // Expand the archive into its files.
                let entries = try ArchiveReader.entries(in: bytes)
                // Keep the files that are binaries. Programs come first; raw binary data is the fallback.
                let programs = entries.filter { if case .executable = BinaryAnalyzer.classify($0.data) { return true } else { return false } }
                let rawBinaries = entries.filter { BinaryAnalyzer.classify($0.data) == .unknownData }
                let candidates = programs.isEmpty ? rawBinaries : programs
                // Use the largest binary, since it is most likely the real program rather than a helper.
                guard let chosen = candidates.max(by: { $0.data.count < $1.data.count }) else {
                    // Nothing binary inside: only text or pictures.
                    lastMessage = "\(name) holds no binary. It contains only text or pictures, so BinaryBino did not open it."
                    return
                }
                // Load the chosen binary and remember where it came from.
                load(data: chosen.data, name: "\((chosen.name as NSString).lastPathComponent) (from \(name))")
                // Say how many other binaries were skipped, so the user knows the choice was made.
                if candidates.count > 1 {
                    lastMessage = "\(name) holds \(candidates.count) binaries. Opened the largest: \((chosen.name as NSString).lastPathComponent)."
                }
            } catch {
                // Report the archive problem in the Notice alert.
                lastMessage = "\(name): \(error.localizedDescription)"
            }
        case .text, .media:
            // Text and pictures are not binaries, so refuse them with a clear reason.
            lastMessage = "\(name) is not a binary. BinaryBino opens executables, firmware and archives that contain them, not text or pictures."
        }
    }

    /// Loads a file that was copied in another app (Files, Photos, Mail, Safari), READ-gated.
    /// Uses the clipboard's file item provider, so the file never needs a visible path.
    func pasteFile() {
        // Pasting a file is an import, so it falls under the READ switch.
        guard guardrails.request(.importBinary) else {
            lastMessage = "Blocked: Read permission is off (paste file)."
            return
        }
        // Take the first item on the clipboard that can provide a file.
        guard let provider = UIPasteboard.general.itemProviders.first else {
            lastMessage = "The clipboard has no file. Copy a file in Files first."
            return
        }
        // Use the file's own name when the source app gives one, otherwise fall back to a generic name.
        let suggested = provider.suggestedName ?? "pasted-file"
        // Ask for a temporary copy of the file. iOS deletes it when the callback returns, so read it inside.
        provider.loadFileRepresentation(forTypeIdentifier: UTType.item.identifier) { url, error in
            // Read the bytes while the temporary copy still exists.
            let bytes = url.flatMap { try? Data(contentsOf: $0) }
            // The callback runs on a background queue; hop back to the main actor to update the UI.
            Task { @MainActor in
                if let bytes {
                    self.load(data: bytes, name: suggested)
                } else {
                    self.lastMessage = "Paste file failed: \(error?.localizedDescription ?? "unknown error")"
                }
            }
        }
    }

    /// Reads hex text from the clipboard and loads it as a binary (READ-gated).
    func pasteHex() {
        // Gate the clipboard read.
        guard guardrails.request(.pasteHex) else {
            lastMessage = "Blocked: Read permission is off (clipboard)."
            return
        }
        // Parse the clipboard text; fail with a message if it is not usable hex.
        guard let text = UIPasteboard.general.string, let bytes = BinaryAnalyzer.parseHex(text) else {
            lastMessage = "Clipboard does not contain even-length hex."
            return
        }
        // Load the decoded bytes as a new "file".
        load(data: bytes, name: "clipboard-hex")
    }

    /// Stages a one-byte patch (MODIFY-gated). Staged patches are not applied until saveEdits().
    /// - Parameters:
    ///   - offset: file position to patch.
    ///   - hexValue: two hex digits, e.g. "90" or "1f".
    func stagePatch(offset: Int, hexValue: String) {
        // MODIFY gate.
        guard guardrails.request(.stagePatch) else {
            lastMessage = "Blocked: Modify permission is off (Read-Only Forensic Mode)."
            return
        }
        // Remove spaces and parse as a base-16 byte; reject bad input or offsets outside the file.
        guard let value = UInt8(hexValue.trimmingCharacters(in: .whitespaces), radix: 16),
              offset >= 0, offset < (data?.count ?? 0) else {
            lastMessage = "Enter one byte as two hex digits inside the file."
            return
        }
        // Record the staged change.
        stagedPatches[offset] = value
    }

    /// Commits staged patches into the overlay (MODIFY-gated).
    func saveEdits() {
        // MODIFY gate again, because committing changes the binary's state.
        guard guardrails.request(.saveEdits) else {
            lastMessage = "Blocked: Modify permission is off (Read-Only Forensic Mode)."
            return
        }
        // Copy every staged change into the committed overlay.
        for (offset, value) in stagedPatches {
            patches[offset] = value
        }
        // Clear the staging area now that it has been committed.
        stagedPatches.removeAll()
    }

    /// Adds an analyst note at an offset (MODIFY-gated).
    /// - Parameters:
    ///   - offset: file position the note refers to.
    ///   - text: the note text.
    func addNote(offset: Int, text: String) {
        // MODIFY gate.
        guard guardrails.request(.addNote) else {
            lastMessage = "Blocked: Modify permission is off (Read-Only Forensic Mode)."
            return
        }
        // Ignore empty notes.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Append the note to the list.
        notes.append(AnalystNote(offset: offset, text: trimmed))
    }

    /// Prepares the patched binary for export (WRITE-gated) and opens the save dialog.
    func exportPatched() {
        // WRITE gate: exporting sends bytes out of the sandbox.
        guard guardrails.request(.exportBinary) else {
            lastMessage = "Blocked: Write permission is off."
            return
        }
        // Build the output bytes, or report that nothing is loaded.
        guard let out = patchedData() else {
            lastMessage = "Nothing to export: load a binary first."
            return
        }
        // Remember what to save and open the exporter.
        pendingExport = PendingExport(data: out, name: "patched-" + fileName, type: .data)
        showExporter = true
    }

    /// Prepares the triage report as plain text for export (WRITE-gated).
    func exportReport() {
        // WRITE gate for reports as well.
        guard guardrails.request(.exportReport) else {
            lastMessage = "Blocked: Write permission is off."
            return
        }
        // A report only exists once triage has finished.
        guard let r = report else {
            lastMessage = "No triage report yet."
            return
        }
        // Encode the text as UTF-8 bytes and open the exporter.
        pendingExport = PendingExport(data: Data(reportText(r).utf8), name: fileName + "-triage.txt", type: .plainText)
        showExporter = true
    }

    /// Builds the human-readable triage report.
    /// - Parameter r: the triage result to describe.
    /// - Returns: multi-line text.
    private func reportText(_ r: TriageReport) -> String {
        // Accumulate lines in order.
        var lines: [String] = []
        // Title and basic facts.
        lines.append("Binary triage report")
        lines.append("file: \(r.fileName)")
        lines.append("bytes: \(r.byteCount)")
        lines.append("sha256: \(r.sha256)")
        // Header facts.
        lines.append("format: \(r.header.format.rawValue)")
        lines.append("cpu: \(r.header.cpu.rawValue)  bitness: \(r.header.bitness)  endian: \(r.header.endianness.rawValue)")
        lines.append("magic: \(r.header.magicHex)")
        // Entropy with three decimals.
        lines.append("entropy: " + String(format: "%.3f", r.overallEntropy) + " / 8.0")
        // Extra header notes.
        for note in r.header.notes {
            lines.append("note: \(note)")
        }
        // Edit summary and analyst notes.
        lines.append("patched bytes: \(patches.count)")
        lines.append("analyst notes: \(notes.count)")
        for note in notes {
            lines.append(String(format: "  0x%08lX  ", note.offset) + note.text)
        }
        // Join with newlines.
        return lines.joined(separator: "\n")
    }
}

// MARK: - Root view

/// Root of the app: the tab bar plus app-wide modifiers (theme, importer, exporter, Share Sheet, alerts).
struct ContentView: View {
    /// The one Workbench for the session. `@State` keeps the same instance across redraws.
    @State private var workbench = Workbench()
    /// Language, font, text size, zoom and accessibility choices, saved in UserDefaults.
    @State private var settings = AppSettings()
    /// Persisted theme choice. Stored as the raw string; default is "dark".
    @AppStorage("appearanceMode") private var appearanceRaw = AppearanceMode.dark.rawValue

    /// A Binding the Picker and the colour scheme can share. Converts between the stored string and the enum.
    private var appearance: Binding<AppearanceMode> {
        Binding(
            // Read: parse the string, falling back to dark if the stored value is unknown.
            get: { AppearanceMode(rawValue: appearanceRaw) ?? .dark },
            // Write: store the enum's raw string.
            set: { appearanceRaw = $0.rawValue }
        )
    }

    /// The screen layout.
    var body: some View {
        TabView {
            // Screen 1: file headers, hashes and entropy.
            TriageView(workbench: workbench)
                .noticeBar(workbench, reduceMotion: settings.reduceMotion)
                // Zoom the screen content so it reflows to the screen width. The tab bar sits outside it, so it is unaffected.
                .modifier(ZoomFitModifier(zoom: settings.zoom))
                .tabItem { Label(L("Triage"), systemImage: "waveform.path.ecg") }
            // Screen 2: hex viewer, strings and ARM64 decoder.
            HexArmView(workbench: workbench)
                .noticeBar(workbench, reduceMotion: settings.reduceMotion)
                // Zoom the screen content so it reflows to the screen width. The tab bar sits outside it, so it is unaffected.
                .modifier(ZoomFitModifier(zoom: settings.zoom))
                .tabItem { Label(L("Hex & ARM64"), systemImage: "number") }
            // Screen 3: the read-only audit log, with export.
            AuditView(guardrails: workbench.guardrails)
                .noticeBar(workbench, reduceMotion: settings.reduceMotion)
                // Zoom the screen content so it reflows to the screen width. The tab bar sits outside it, so it is unaffected.
                .modifier(ZoomFitModifier(zoom: settings.zoom))
                .tabItem { Label(L("Audit Log"), systemImage: "list.bullet.rectangle") }
            // Screen 4: Settings holds the Read/Modify/Write permissions and the theme.
            SettingsView(guardrails: workbench.guardrails, appearance: appearance, settings: settings)
                .noticeBar(workbench, reduceMotion: settings.reduceMotion)
                // Zoom the screen content so it reflows to the screen width. The tab bar sits outside it, so it is unaffected.
                .modifier(ZoomFitModifier(zoom: settings.zoom))
                .tabItem { Label(L("Settings"), systemImage: "gearshape.2") }
        }
        // Force the chosen theme (nil = follow iOS).
        .preferredColorScheme(appearance.wrappedValue.colorScheme)
        // Selected tabs use the cyber-green tint.
        .tint(Ansi.green)
        // Font family chosen in Settings, applied to every text style that does not set its own font.
        .fontDesign(settings.font.design)
        // Text size chosen in Settings (Dynamic Type).
        .modifier(TextSizeModifier(settings: settings))
        // Bold text switch: asks SwiftUI for the bold legibility weight when on.
        .environment(\.legibilityWeight, settings.boldText ? .bold : .regular)
        // Pinch with two fingers to zoom; the result is clamped and saved by AppSettings.
        .simultaneousGesture(
            MagnifyGesture().onEnded { value in
                // Multiply the saved zoom by the pinch amount.
                settings.zoom = settings.zoom * value.magnification
            }
        )
        // Rebuild the screens when the language changes, so every L() call shows the new language.
        .id(settings.language)
        // File importer: the system file picker. Any file type, because binaries have no reliable extension.
        .fileImporter(
            isPresented: $workbench.showImporter,
            allowedContentTypes: [.data, .executable, .zip, .archive],
            allowsMultipleSelection: false
        ) { result in
            workbench.handleImport(result)
        }
        // File exporter: the system save dialog, fed by the pending export.
        .fileExporter(
            isPresented: $workbench.showExporter,
            document: workbench.exportDocument,
            contentType: workbench.pendingExport?.type ?? .data,
            defaultFilename: workbench.pendingExport?.name
        ) { result in
            // Report success or failure in the alert.
            if case .failure(let error) = result {
                workbench.lastMessage = "Export failed: \(error.localizedDescription)"
            } else {
                workbench.lastMessage = "Export saved."
            }
        }
        // Share Sheet / "Open in…": iOS calls this with a file URL when another app sends us a file.
        .onOpenURL { url in
            workbench.handleOpenURL(url)
        }
    }
}

/// Adds the terminal-style notice bar to a tab's screen. It sits just above the tab bar, never under it.
extension View {
    /// - Parameter workbench: the shared state whose `lastMessage` decides whether the banner shows.
    func noticeBar(_ workbench: Workbench, reduceMotion: Bool) -> some View {
        // safeAreaInset(edge: .bottom) stacks the banner above the tab bar and pushes the screen content up, so nothing is hidden.
        self.safeAreaInset(edge: .bottom) {
            // Show the banner only while there is a message to show.
            if let message = workbench.lastMessage {
                NoticeBanner(message: message) {
                    // Dismissing clears the message, which removes the banner.
                    workbench.lastMessage = nil
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // Animate the banner in and out smoothly.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: workbench.lastMessage)
    }
}

/// A full-width button with an icon and one line of label text. The label shrinks instead of being cut off.
struct ActionButton: View {
    /// The button's visible text.
    let title: String
    /// The SF Symbol shown before the text.
    let systemImage: String
    /// What happens when the button is tapped.
    let action: () -> Void
    /// The current Dynamic Type size, read from the environment (set by the system or by the Settings slider).
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // The whole rectangle is the tap target, at least 48 points tall for comfortable tapping.
        Button(action: action) {
            // At accessibility sizes the icon sits above the text, so a long label never pushes the grid off screen.
            if typeSize.isAccessibilitySize {
                VStack(spacing: 6) {
                    // The icon on its own line.
                    Image(systemName: systemImage)
                        .font(.title2)
                    // The label below it, allowed to wrap onto two lines.
                    Text(L(title))
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        // Wrap inside the cell width instead of stretching the cell wider than the screen.
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Fill the grid cell so every button is the same size.
                .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                Label(L(title), systemImage: systemImage)
                    // A bold system font reads clearly on a dark background.
                    .font(.body.weight(.semibold))
                    // Keep the label on one line.
                    .lineLimit(1)
                    // If the text is still too wide, shrink it rather than truncating.
                    .minimumScaleFactor(0.7)
                    // Fill the grid cell so every button is the same size.
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
        }
        // Bordered style gives a visible, tappable outline.
        .buttonStyle(.bordered)
        // Terminal green so the buttons match the terminal output.
        .tint(Ansi.green)
        // Large control size keeps the hit area generous.
        .controlSize(.large)
        // Use a rounded rectangle instead of the default capsule, so long labels are not pinched into ovals at large sizes.
        .buttonBorderShape(.roundedRectangle(radius: 14))
        // Give UI tests a stable name for this button.
        .accessibilityIdentifier("action-\(title)")
        // Pointer hover highlight for iPad trackpads and mice (no effect on touch-only iPhones).
        .hoverEffect(.highlight)
    }
}

/// A notice shown in terminal style: a `$` prompt, text coloured by severity, and a dismiss button.
struct NoticeBanner: View {
    /// The text to show.
    let message: String
    /// Called when the user taps the close button.
    let onDismiss: () -> Void

    /// The terminal colour for this message, chosen from its wording.
    private var colour: Color {
        // Lower-case once so the checks below ignore capitals.
        let text = message.lowercased()
        // Blocked actions and "not a binary" are warnings: yellow.
        if text.contains("blocked") || text.contains("not a binary") || text.contains("holds no binary") { return Ansi.yellow }
        // Failures and damaged files are errors: bright red.
        if text.contains("failed") || text.contains("damaged") || text.contains("not a zip") || text.contains("cannot") { return Ansi.brightRed }
        // Everything else (saved, opened, holds N binaries) is a success: green.
        return Ansi.green
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // The prompt symbol, in the same colour as the message.
            Text(L("$")).foregroundStyle(colour)
            // The message itself, wrapping onto as many lines as needed.
            Text(message)
                .foregroundStyle(colour)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            // Close button with a 44-point hit area.
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
            }
            .foregroundStyle(Ansi.white)
            .accessibilityLabel("Dismiss notice")
        }
        // Monospaced type, like a shell.
        .font(.system(.footnote, design: .monospaced))
        // Padding inside the banner.
        .padding(12)
        // Near-black fill, like a terminal window.
        .background(Ansi.black, in: RoundedRectangle(cornerRadius: 10))
        // Coloured border matching the message.
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(colour.opacity(0.8), lineWidth: 1))
        // Keep the banner off the screen edges.
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        // Group the banner's children into one accessibility container so UI tests find it as one element.
        .accessibilityElement(children: .contain)
        // UI tests look for this identifier.
        .accessibilityIdentifier("noticeBanner")
    }
}

// MARK: - Zoom that reflows to the screen width

/// Zooms a screen's content without cutting off its edges.
/// Plain scaling enlarges the finished layout, so at 113% the sides fall off the screen.
/// This lays the content out in a box that is `zoom` times narrower and shorter, then enlarges
/// it back to the full screen. The text and buttons reflow to fit, and the tab bar is not touched.
struct ZoomFitModifier: ViewModifier {
    /// The zoom factor from Settings: 1.0 is normal size, 1.6 is 160%.
    let zoom: Double

    /// Wraps the content in a geometry reader so it knows the available screen size.
    func body(content: Content) -> some View {
        // GeometryReader gives the size of the area this screen is allowed to use (below the nav bar, above the tab bar).
        GeometryReader { geo in
            content
                // Lay the content out in a box that is smaller by the zoom factor, so it wraps to fit that narrower width.
                .frame(width: geo.size.width / zoom, height: geo.size.height / zoom)
                // Enlarge the laid-out result by the zoom factor, anchored at the top-left corner.
                .scaleEffect(zoom, anchor: .topLeading)
                // Give the enlarged result the full screen size again, so it fills the area exactly.
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                // Cut off anything that still extends past the area, so it cannot overlap the tab bar.
                .clipped()
        }
    }
}

// MARK: - Screen 1: Triage

/// Headers, hashes, entropy strip and analyst notes for the loaded file.
struct TriageView: View {
    /// Shared state. @Bindable allows `$workbench.property` bindings.
    @Bindable var workbench: Workbench

    /// The current Dynamic Type size, read from the environment so the layout can adapt when it grows.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Column layout for the action buttons: two columns normally, one full-width column at accessibility sizes
    /// so long labels never get squeezed into a narrow cell and broken mid-word.
    private var buttonColumns: [GridItem] {
        // True at xxxLarge and above (DynamicTypeSize is Comparable), because two columns no longer fit there.
        if dynamicTypeSize >= .xxxLarge {
            // A single flexible column takes the full width, giving each label room to stay on one line.
            return [GridItem(.flexible(), spacing: 10)]
        }
        // Normal sizes keep the compact two-column grid.
        return [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    }

    /// The four action buttons, shared by both grid layouts so they stay identical.
    @ViewBuilder
    private var actionButtons: some View {
        // Opens the system file importer (READ gate runs when a file is chosen).
        ActionButton(title: "Import", systemImage: "square.and.arrow.down") {
            workbench.showImporter = true
        }
        // Reads hex from the clipboard (READ gate).
        ActionButton(title: "Paste hex", systemImage: "doc.on.clipboard") {
            workbench.pasteHex()
        }
        // Reads a file that was copied in another app (READ gate).
        ActionButton(title: "Paste file", systemImage: "doc.on.doc") {
            workbench.pasteFile()
        }
        // Exports the triage report (WRITE gate). Disabled until a report exists.
        ActionButton(title: "Report", systemImage: "square.and.arrow.up") {
            workbench.exportReport()
        }
        .disabled(workbench.report == nil)
    }

    /// Screen layout.
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Action buttons in a grid whose column count adapts to the text size (see buttonColumns).
                    // Large text: a plain stack gives each button one full-width row.
                    // Normal text: a two-column grid. Both show the same buttons from actionButtons.
                    if dynamicTypeSize >= .xxxLarge {
                        VStack(spacing: 10) {
                            actionButtons
                        }
                        // Take only the width the screen offers, so the rows never push the page sideways.
                        .frame(maxWidth: .infinity)
                    } else {
                        LazyVGrid(columns: buttonColumns, spacing: 10) {
                            actionButtons
                        }
                    }

                    // Either show the report cards or a hint about what to do.
                    if let r = workbench.report {
                        headerCard(r)
                        entropyCard(r)
                        notesCard()
                    } else {
                        // Empty state: explain how to load a file.
                        Text(L("Import a binary, paste hex, or open a file from the Share Sheet."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                // Outer padding around the whole column.
                .padding()
            }
            // Deep background behind the scroll content.
            .background(Theme.background)
            .navigationTitle(L("Triage"))
            // Centre the title in the bar instead of left-aligned large text.
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// Card with file identity, format, architecture and hashes.
    /// - Parameter r: the triage report.
    private func headerCard(_ r: TriageReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // Card title.
            Text(L("Header")).font(.headline)
            // One key-value row per fact.
            kv("File", r.fileName)
            kv("Size", ByteCountFormatter.string(fromByteCount: Int64(r.byteCount), countStyle: .file))
            kv("Format", r.header.format.rawValue)
            kv("CPU", r.header.cpu.rawValue)
            kv("Bitness", r.header.bitness)
            kv("Endian", r.header.endianness.rawValue)
            kv("Magic", r.header.magicHex)
            kv("SHA-256", r.sha256)
            // Extra notes from the header parser.
            ForEach(r.header.notes, id: \.self) { note in
                Text("• " + note)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        // Apply the card look.
        .hairlineCard()
    }

    /// Card with overall entropy and the per-block entropy strip.
    /// - Parameter r: the triage report.
    private func entropyCard(_ r: TriageReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Title.
            Text(L("Entropy")).font(.headline)
            // Overall value with three decimals, in monospaced type.
            Text(String(format: "%.3f / 8.0 bits per byte", r.overallEntropy))
                .font(.system(.body, design: .monospaced))
            // Warning when the whole file looks compressed or encrypted.
            if r.overallEntropy >= 7.2 {
                Text(L("High overall entropy: likely packed, compressed or encrypted."))
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            // Strip chart: one column per 4 KB block, height = entropy.
            Canvas { context, size in
                // Nothing to draw for an empty file.
                let blocks = r.blocks
                guard !blocks.isEmpty else { return }
                // Width of one column.
                let colWidth = size.width / CGFloat(blocks.count)
                // Draw each block as a bar from the bottom upward.
                for (i, block) in blocks.enumerated() {
                    // Bar height scales 0...8 bits onto the canvas height.
                    let h = size.height * CGFloat(block.value / 8.0)
                    // Rectangle for this column; at least 1 point wide so small files still show.
                    let rect = CGRect(x: CGFloat(i) * colWidth, y: size.height - h, width: max(colWidth, 1), height: h)
                    // Fill the bar in a colour chosen by entropy level.
                    context.fill(Path(rect), with: .color(entropyColor(block.value)))
                }
            }
            .frame(height: 90)
            // A Canvas is invisible to VoiceOver, so give it one summary label instead.
            .accessibilityElement(children: .ignore)
            // Speak the overall entropy and how many blocks are high-entropy (7.2 or more), out of the total.
            .accessibilityLabel("\(L("Entropy")): \(String(format: "%.3f", r.overallEntropy)) / 8.0, \(r.blocks.filter { $0.value >= 7.2 }.count) / \(r.blocks.count)")
            // Legend explaining the strip.
            Text(L("Each column is a 4 KB block. Red ≥ 7.2, amber ≥ 6.0, grey below."))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .hairlineCard()
    }

    /// Card listing analyst notes.
    private func notesCard() -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // Title.
            Text("Analyst notes (\(workbench.notes.count))").font(.headline)
            if workbench.notes.isEmpty {
                // Hint for empty state.
                Text(L("Tap a byte in the Hex tab to add a note."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            // One line per note: offset then text.
            ForEach(workbench.notes) { note in
                Text(String(format: "0x%08lX  ", note.offset) + note.text)
                    .font(.system(.caption, design: .monospaced))
            }
        }
        .hairlineCard()
    }

    /// One key-value row: the key label above a selectable monospaced value.
    /// Long unbroken values (SHA-256 hashes) scroll sideways inside their own box, so they can never widen the screen.
    /// This layout also keeps large Dynamic Type sizes readable, because nothing sits side by side.
    /// - Parameters:
    ///   - key: label text.
    ///   - value: the fact.
    private func kv(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // The label, in the secondary colour so the value stands out.
            Text(key)
                .font(.footnote)
                .foregroundStyle(.secondary)
            // Let long values (such as the SHA-256 hash) wrap onto as many lines as they need, so the whole value is visible
            // without sideways scrolling. The fixed-size flag makes the text take its wrapped height.
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            // VoiceOver reads the key and the value as one item.
            .accessibilityElement(children: .combine)
        }
        // Full width so the label starts at the leading edge.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Picks the bar colour for a block's entropy.
    /// - Parameter v: entropy in bits per byte.
    private func entropyColor(_ v: Double) -> Color {
        // Red for very high (likely encrypted/packed), amber for medium, grey for normal.
        if v >= 7.2 { return .red }
        if v >= 6.0 { return .orange }
        return .gray
    }
}

// MARK: - Screen 2: Hex & ARM64

/// Identifiable wrapper so `.sheet(item:)` can open the byte editor for a chosen offset.
struct OffsetSelection: Identifiable {
    /// The file offset; used as the identity.
    let id: Int
}

/// Container with a segmented control switching between hex dump, strings and ARM64 decoder.
struct HexArmView: View {
    /// Shared state.
    @Bindable var workbench: Workbench
    /// Which pane is visible.
    @State private var pane: Pane = .hex

    /// The three panes of this screen.
    enum Pane: String, CaseIterable, Identifiable {
        /// Hex dump with byte patching.
        case hex = "Hex"
        /// Printable strings.
        case strings = "Strings"
        /// ARM64 decoder (and x86 hints).
        case arm64 = "ARM64"
        /// Identity for ForEach.
        var id: String { rawValue }
    }

    /// Screen layout.
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                // Segmented control to switch panes.
                Picker(L("Pane"), selection: $pane) {
                    ForEach(Pane.allCases) { p in
                        Text(L(p.rawValue)).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                // Show the chosen pane.
                switch pane {
                case .hex: HexPane(workbench: workbench)
                case .strings: StringsPane(workbench: workbench)
                case .arm64: DecoderPane(workbench: workbench)
                }
            }
            .padding(.horizontal)
            .background(Theme.background)
            .navigationTitle(L("Hex & ARM64"))
            // Centre the title in the bar.
            .navigationBarTitleDisplayMode(.inline)
            // Export button in the nav bar (WRITE-gated inside exportPatched()).
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        workbench.exportPatched()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Export patched binary")
                }
            }
        }
    }
}

/// Hex dump: 8 bytes per row, offset column, hex bytes and an ASCII column. Tap a byte to edit it.
struct HexPane: View {
    /// Shared state.
    @Bindable var workbench: Workbench
    /// Bytes per row. 8 keeps the row (hex + ASCII) inside an iPhone width.
    private let bytesPerRow = 8
    /// The byte the analyst tapped; non-nil opens the editor sheet.
    @State private var selected: OffsetSelection?

    /// Screen content.
    var body: some View {
        // Total bytes in the file (0 when nothing is loaded).
        let count = workbench.data?.count ?? 0
        // Number of rows needed to show every byte (rounded up).
        let rowCount = (count + bytesPerRow - 1) / bytesPerRow
        return Group {
            if count == 0 {
                Text(L("No binary loaded.")).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    // Lazy stack: only rows on screen are built, so huge files stay light on memory.
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<rowCount, id: \.self) { row in
                            HexRow(workbench: workbench, start: row * bytesPerRow, bytesPerRow: bytesPerRow) { offset in
                                // Remember which byte was tapped; this opens the sheet.
                                selected = OffsetSelection(id: offset)
                            }
                        }
                    }
                }
            }
        }
        // Editor sheet for the tapped byte.
        .sheet(item: $selected) { sel in
            ByteEditSheet(workbench: workbench, offset: sel.id)
        }
    }
}

/// One row of the hex dump: offset, bytes and ASCII.
struct HexRow: View {
    /// Shared state (reads bytes and patch overlay).
    let workbench: Workbench
    /// File offset of the first byte in this row.
    let start: Int
    /// How many bytes this row shows.
    let bytesPerRow: Int
    /// Called with the offset of a tapped byte.
    let onTap: (Int) -> Void

    /// Row layout.
    var body: some View {
        // Number of bytes that actually exist in this row (the last row may be short).
        let total = workbench.data?.count ?? 0
        let inRow = max(0, min(bytesPerRow, total - start))
        return HStack(alignment: .top, spacing: 10) {
            // Offset column, eight hex digits, zero-padded.
            Text(String(format: "%08lX", start))
                // A caption-style monospaced font grows with the user's Dynamic Type setting, unlike a fixed 11 pt size.
                .font(.system(.caption, design: .monospaced))
                // Terminal blue for addresses.
                .foregroundStyle(Ansi.blue)
            // Hex bytes, each individually tappable.
            HStack(spacing: 4) {
                ForEach(0..<inRow, id: \.self) { col in
                    // Absolute file offset of this byte.
                    let offset = start + col
                    Text(String(format: "%02X", workbench.byte(at: offset)))
                        // A caption-style monospaced font grows with the user's Dynamic Type setting.
                        .font(.system(.caption, design: .monospaced))
                        // Yellow marks bytes changed by a committed patch; plain terminal green otherwise.
                        .foregroundStyle(workbench.isPatched(offset) ? Ansi.yellow : Ansi.green)
                        // Read the byte to VoiceOver as its offset and value, for example "Byte 00000010: 7F".
                        .accessibilityLabel("\(L("Byte")) \(String(format: "%08lX", offset)): \(String(format: "%02X", workbench.byte(at: offset)))")
                        // Tell VoiceOver this byte can be activated, so it is announced as a button.
                        .accessibilityAddTraits(.isButton)
                        // Tap opens the editor for this byte.
                        .onTapGesture { onTap(offset) }
                }
            }
            // ASCII column: printable characters shown, everything else a dot, in terminal cyan.
            Text(asciiPreview(start: start, count: inRow))
                // A caption-style monospaced font grows with the user's Dynamic Type setting.
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(Ansi.cyan)
        }
    }

    /// Builds the ASCII column text for a row.
    /// - Parameters:
    ///   - start: first offset of the row.
    ///   - count: number of bytes to show.
    private func asciiPreview(start: Int, count: Int) -> String {
        // Map each byte to a character; printable ASCII stays, others become ".".
        let chars: [Character] = (0..<count).map { col in
            let b = workbench.byte(at: start + col)
            return (0x20...0x7E).contains(b) ? Character(UnicodeScalar(b)) : "."
        }
        return String(chars)
    }
}

/// Sheet for editing one byte: stage a patch, commit staged patches, or add a note.
struct ByteEditSheet: View {
    /// Shared state.
    let workbench: Workbench
    /// The byte being edited.
    let offset: Int
    /// Text the analyst typed for the new byte value.
    @State private var hexValue = ""
    /// Text the analyst typed for a note.
    @State private var noteText = ""
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// Sheet layout.
    var body: some View {
        NavigationStack {
            Form {
                // Current value of the byte.
                Section("Offset 0x" + String(format: "%08lX", offset)) {
                    Text("Current value: " + String(format: "%02X", workbench.byte(at: offset)))
                        .font(.system(.body, design: .monospaced))
                }
                // Stage a patch (MODIFY gate runs on the button).
                Section(L("Stage patch (two hex digits)")) {
                    TextField("e.g. 90", text: $hexValue)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(L("Stage patch")) {
                        workbench.stagePatch(offset: offset, hexValue: hexValue)
                    }
                }
                // Commit staged patches (MODIFY gate runs inside saveEdits).
                Section("Staged changes: \(workbench.stagedPatches.count)") {
                    Button(L("Save edits")) {
                        workbench.saveEdits()
                    }
                }
                // Add a note at this offset (MODIFY gate runs inside addNote).
                Section(L("Analyst note")) {
                    TextField("Note text", text: $noteText)
                    Button(L("Add note")) {
                        workbench.addNote(offset: offset, text: noteText)
                        noteText = ""
                    }
                }
            }
            .navigationTitle(L("Byte edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}

/// Strings pane: minimum length, ASCII or UTF-16LE, and a live filter.
struct StringsPane: View {
    /// Shared state.
    @Bindable var workbench: Workbench
    /// Filter text typed by the analyst.
    @State private var query = ""

    /// Pane layout.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Controls row: minimum length stepper and encoding toggle.
            HStack {
                Stepper("Min \(workbench.minStringLength)", value: $workbench.minStringLength, in: 2...64)
                    .font(.footnote)
                Toggle(L("UTF-16LE"), isOn: $workbench.utf16Strings)
                    .font(.footnote)
                    .toggleStyle(.button)
                    // Re-scan when the encoding changes.
                    .onChange(of: workbench.utf16Strings) { _, _ in
                        workbench.refreshStrings()
                    }
            }
            // Live filter field.
            TextField("Filter strings", text: $query)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            // Filter the already-found strings on each redraw (cheap: at most 5000 items).
            let shown = workbench.strings.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
            // Count line so the analyst knows about the cap.
            Text("\(shown.count) shown of \(workbench.strings.count) found (cap 5000)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            // Lazy list of results.
            List(shown) { s in
                VStack(alignment: .leading, spacing: 2) {
                    // Offset and encoding label.
                    Text(String(format: "0x%08lX  %@", s.offset, s.isUTF16 ? "UTF-16" : "ASCII"))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                    // The text itself, selectable for copying.
                    Text(s.text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .listStyle(.plain)
        }
    }
}

/// ARM64 decoder pane: pick a start offset, decode 64 instructions, plus an x86 hint at that offset.
struct DecoderPane: View {
    /// Shared state.
    @Bindable var workbench: Workbench
    /// The start offset typed in hex (for example "0x1000" or "1000").
    @State private var startText = "0"
    /// The decoded instructions currently shown.
    @State private var decoded: [Arm64Decoded] = []
    /// The x86 hint for the start offset.
    @State private var x86Note = ""

    /// Pane layout.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Input row.
            HStack {
                TextField("start offset (hex)", text: $startText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(L("Decode 64")) { decodeNow() }
                    .buttonStyle(.bordered)
            }
            // x86 hint line (only filled after a decode).
            if !x86Note.isEmpty {
                Text(x86Note)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            // Decoded instructions: offset, raw word, mnemonic, operands.
            List(decoded) { d in
                HStack(spacing: 8) {
                    Text(String(format: "%08lX", d.offset))
                        .foregroundStyle(.secondary)
                    Text(String(format: "%08X", d.word))
                        .foregroundStyle(.secondary)
                    Text(d.mnemonic)
                        .bold()
                    Text(d.operands)
                }
                .font(.system(.caption, design: .monospaced))
            }
            .listStyle(.plain)
        }
    }

    /// Reads the typed offset, decodes the window and computes the x86 hint.
    private func decodeNow() {
        // Need a loaded file.
        guard let bytes = workbench.data else {
            x86Note = "Load a binary first."
            decoded = []
            return
        }
        // Accept "0x1000" or "1000": strip the prefix and spaces, then parse as hex.
        let cleaned = startText.replacingOccurrences(of: "0x", with: "").trimmingCharacters(in: .whitespaces)
        // Default to 0 if the text is not valid hex.
        let start = Int(cleaned, radix: 16) ?? 0
        // Decode 64 instructions (256 bytes) from that offset.
        decoded = BinaryAnalyzer.decodeArm64Window(bytes, start: start, count: 64)
        // Describe the first bytes as x86 for analysts working on Intel binaries.
        x86Note = "x86 hint @0x" + String(start, radix: 16) + ": " + X86Hints.hint(bytes, at: start)
    }
}

// MARK: - Screen 3: Audit log

/// Read-only list of every permitted or blocked action, newest first.
struct AuditView: View {
    /// The guardrail object that owns the log.
    let guardrails: GuardrailManager
    /// The temporary text file that the share sheet sends (AirDrop, Files, Mail, etc.). Rebuilt whenever the log changes.
    @State private var exportURL: URL?

    /// Builds the plain-text version of the whole log, one line per decision, oldest first.
    /// - Returns: a multi-line string that anyone can read on a Mac or PC.
    private func logText() -> String {
        // Header line so the exported file explains itself.
        var lines = ["BinaryBino audit log (\(guardrails.auditLog.count) entries)"]
        // One line per entry: time, outcome, operation and the permission that decided it.
        for entry in guardrails.auditLog {
            // Format the timestamp the same way the screen does.
            let when = entry.timestamp.formatted(.dateTime.year().month().day().hour().minute().second())
            // Outcome word: ALLOW or BLOCK.
            let outcome = entry.allowed ? "ALLOW" : "BLOCK"
            // Append the finished line.
            lines.append("\(when)  \(outcome)  \(entry.action.rawValue)  (\(entry.permission.rawValue))")
        }
        // Join with newlines and end with one.
        return lines.joined(separator: "\n") + "\n"
    }

    /// Writes the current log to a temporary .txt file and remembers its URL for the share button.
    private func refreshExportFile() {
        // Build a file name in the app's temporary folder.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BinaryBino-audit-log.txt")
        // Write the text atomically so the share sheet never reads a half-written file.
        try? logText().write(to: url, atomically: true, encoding: .utf8)
        // Keep the URL so the ShareLink can use it.
        exportURL = url
    }

    /// Screen layout.
    var body: some View {
        NavigationStack {
            List {
                // Show an explicit empty state before anything has happened.
                if guardrails.auditLog.isEmpty {
                    Text(L("No actions yet.")).foregroundStyle(.secondary)
                }
                // Reverse so the newest entry is at the top.
                ForEach(guardrails.auditLog.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            // Outcome badge: green ALLOW or red BLOCK.
                            Text(entry.allowed ? "ALLOW" : "BLOCK")
                                .font(.system(.caption, design: .monospaced).bold())
                                // Terminal green for allowed, bright red for blocked.
                                .foregroundStyle(entry.allowed ? Ansi.green : Ansi.brightRed)
                            // Operation name, in terminal cyan.
                            Text(entry.action.rawValue)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Ansi.cyan)
                            // Permission family that decided it, in terminal yellow.
                            Text(entry.permission.rawValue.uppercased())
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Ansi.yellow)
                        }
                        // Timestamp with hours, minutes and seconds, in dim grey like a terminal log.
                        Text(entry.timestamp.formatted(.dateTime.year().month().day().hour().minute().second()))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(Ansi.brightBlack)
                    }
                    // Read each log row to VoiceOver as one item, instead of one fragment at a time.
                    .accessibilityElement(children: .combine)
                    // Each log row sits on the terminal background.
                    .listRowBackground(Ansi.black)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Ansi.black)
            // Centred title in the bar.
            .navigationTitle(L("Audit Log"))
            .navigationBarTitleDisplayMode(.inline)
            // Keep the export file in step with the log.
            .onAppear { refreshExportFile() }
            .onChange(of: guardrails.auditLog.count) { _, _ in refreshExportFile() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // When Write is on, the system share sheet opens directly (AirDrop, Save to Files, Mail, ...).
                    if guardrails.canWriteExports, let url = exportURL {
                        ShareLink(item: url) {
                            Label(L("Export"), systemImage: "square.and.arrow.up")
                        }
                        // Record the allowed export in the audit log when the user taps it.
                        .simultaneousGesture(TapGesture().onEnded { _ = guardrails.request(.exportReport) })
                        .accessibilityIdentifier("auditExport")
                    } else {
                        // Write is off: the tap is refused and logged as BLOCK, nothing is shared.
                        Button {
                            _ = guardrails.request(.exportReport)
                        } label: {
                            Label(L("Export blocked"), systemImage: "square.and.arrow.up.trianglebadge.exclamationmark")
                        }
                        .accessibilityIdentifier("auditExportBlocked")
                    }
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    // Live preview of the whole app root.
    ContentView()
}
