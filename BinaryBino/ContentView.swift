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

    /// Thin border colour; `.separator` is the native hairline colour in both modes.
    static let hairline = Color(UIColor.separator)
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
    let guardrails = GuardrailManager()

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
        // Otherwise read the original, or 0 if the offset is out of range.
        return data?[offset] ?? 0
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
        do {
            // Read the whole file into memory (triage needs all bytes for hashing and entropy).
            let bytes = try Data(contentsOf: url)
            // Replace the workbench contents with the new file.
            load(data: bytes, name: url.lastPathComponent)
        } catch {
            // Report failure instead of crashing.
            lastMessage = "Read failed: \(error.localizedDescription)"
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
                .tabItem { Label("Triage", systemImage: "waveform.path.ecg") }
            // Screen 2: hex viewer, strings and ARM64 decoder.
            HexArmView(workbench: workbench)
                .tabItem { Label("Hex & ARM64", systemImage: "number") }
            // Screen 3: the three permission switches and the theme switcher.
            PermissionsView(guardrails: workbench.guardrails, appearance: appearance)
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
            // Screen 4: the read-only audit log.
            AuditView(guardrails: workbench.guardrails)
                .tabItem { Label("Audit Log", systemImage: "list.bullet.rectangle") }
        }
        // Force the chosen theme (nil = follow iOS).
        .preferredColorScheme(appearance.wrappedValue.colorScheme)
        // File importer: the system file picker. Any file type, because binaries have no reliable extension.
        .fileImporter(
            isPresented: $workbench.showImporter,
            allowedContentTypes: [.data, .item],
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
        // Alert for blocked actions, errors and confirmations. The binding turns nil/non-nil into true/false.
        .alert(
            "Notice",
            isPresented: Binding(
                get: { workbench.lastMessage != nil },
                set: { if !$0 { workbench.lastMessage = nil } }
            )
        ) {
            // Single dismiss button.
            Button("OK", role: .cancel) {}
        } message: {
            // The text stored in the workbench.
            Text(workbench.lastMessage ?? "")
        }
    }
}

// MARK: - Screen 1: Triage

/// Headers, hashes, entropy strip and analyst notes for the loaded file.
struct TriageView: View {
    /// Shared state. @Bindable allows `$workbench.property` bindings.
    @Bindable var workbench: Workbench

    /// Screen layout.
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Action buttons: import, paste and export.
                    HStack(spacing: 10) {
                        // Opens the system file importer (READ gate runs when a file is chosen).
                        Button {
                            workbench.showImporter = true
                        } label: {
                            Label("Import", systemImage: "square.and.arrow.down")
                        }
                        // Reads hex from the clipboard (READ gate).
                        Button {
                            workbench.pasteHex()
                        } label: {
                            Label("Paste hex", systemImage: "doc.on.clipboard")
                        }
                        // Exports the triage report (WRITE gate). Disabled until a report exists.
                        Button {
                            workbench.exportReport()
                        } label: {
                            Label("Report", systemImage: "square.and.arrow.up")
                        }
                        .disabled(workbench.report == nil)
                    }
                    .buttonStyle(.bordered)

                    // Either show the report cards or a hint about what to do.
                    if let r = workbench.report {
                        headerCard(r)
                        entropyCard(r)
                        notesCard()
                    } else {
                        // Empty state: explain how to load a file.
                        Text("Import a binary, paste hex, or open a file from the Share Sheet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                // Outer padding around the whole column.
                .padding()
            }
            // Deep background behind the scroll content.
            .background(Theme.background)
            .navigationTitle("Triage")
        }
    }

    /// Card with file identity, format, architecture and hashes.
    /// - Parameter r: the triage report.
    private func headerCard(_ r: TriageReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // Card title.
            Text("Header").font(.headline)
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
            Text("Entropy").font(.headline)
            // Overall value with three decimals, in monospaced type.
            Text(String(format: "%.3f / 8.0 bits per byte", r.overallEntropy))
                .font(.system(.body, design: .monospaced))
            // Warning when the whole file looks compressed or encrypted.
            if r.overallEntropy >= 7.2 {
                Text("High overall entropy: likely packed, compressed or encrypted.")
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
            // Legend explaining the strip.
            Text("Each column is a 4 KB block. Red ≥ 7.2, amber ≥ 6.0, grey below.")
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
                Text("Tap a byte in the Hex tab to add a note.")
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

    /// One key-value row with a fixed-width key column and a selectable monospaced value.
    /// - Parameters:
    ///   - key: label text.
    ///   - value: the fact.
    private func kv(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            // Fixed width keeps the values aligned in a column.
            Text(key)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)
            // Values are selectable so the analyst can copy hashes.
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            // Push content to the left.
            Spacer(minLength: 0)
        }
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
                Picker("Pane", selection: $pane) {
                    ForEach(Pane.allCases) { p in
                        Text(p.rawValue).tag(p)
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
            .navigationTitle("Hex & ARM64")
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
                Text("No binary loaded.").font(.footnote).foregroundStyle(.secondary)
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
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
            // Hex bytes, each individually tappable.
            HStack(spacing: 4) {
                ForEach(0..<inRow, id: \.self) { col in
                    // Absolute file offset of this byte.
                    let offset = start + col
                    Text(String(format: "%02X", workbench.byte(at: offset)))
                        .font(.system(size: 11, design: .monospaced))
                        // Orange marks bytes changed by a committed patch.
                        .foregroundStyle(workbench.isPatched(offset) ? Color.orange : Color.primary)
                        // Tap opens the editor for this byte.
                        .onTapGesture { onTap(offset) }
                }
            }
            // ASCII column: printable characters shown, everything else a dot.
            Text(asciiPreview(start: start, count: inRow))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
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
                Section("Stage patch (two hex digits)") {
                    TextField("e.g. 90", text: $hexValue)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Stage patch") {
                        workbench.stagePatch(offset: offset, hexValue: hexValue)
                    }
                }
                // Commit staged patches (MODIFY gate runs inside saveEdits).
                Section("Staged changes: \(workbench.stagedPatches.count)") {
                    Button("Save edits") {
                        workbench.saveEdits()
                    }
                }
                // Add a note at this offset (MODIFY gate runs inside addNote).
                Section("Analyst note") {
                    TextField("Note text", text: $noteText)
                    Button("Add note") {
                        workbench.addNote(offset: offset, text: noteText)
                        noteText = ""
                    }
                }
            }
            .navigationTitle("Byte edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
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
                Toggle("UTF-16LE", isOn: $workbench.utf16Strings)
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
                Button("Decode 64") { decodeNow() }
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

// MARK: - Screen 3: Permissions

/// The three permission switches (no biometrics) plus the theme switcher.
struct PermissionsView: View {
    /// The guardrail object whose switches we bind to.
    @Bindable var guardrails: GuardrailManager
    /// Theme choice binding (owned by ContentView).
    let appearance: Binding<AppearanceMode>

    /// Screen layout.
    var body: some View {
        NavigationStack {
            Form {
                // READ switch.
                Section {
                    Toggle("Import, Share Sheet & clipboard hex", isOn: $guardrails.canReadFiles)
                } header: {
                    Text("Read: bring bytes in")
                } footer: {
                    Text("Off blocks the file importer, Open-in / Share Sheet files and pasted hex.")
                }
                // MODIFY switch.
                Section {
                    Toggle("Byte patches, notes & saving edits", isOn: $guardrails.canModifyEntries)
                } header: {
                    Text("Modify: change or annotate")
                } footer: {
                    Text("Off = Read-Only Forensic Mode. Nothing in the binary can change.")
                }
                // WRITE switch.
                Section {
                    Toggle("Export patched binary & reports", isOn: $guardrails.canWriteExports)
                } header: {
                    Text("Write: send bytes out")
                } footer: {
                    Text("Off blocks every save dialog from this app.")
                }
                // Theme switcher.
                Section("Appearance") {
                    Picker("Theme", selection: appearance) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            // Let our background show through the grouped form.
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Permissions")
        }
    }
}

// MARK: - Screen 4: Audit log

/// Read-only list of every permitted or blocked action, newest first.
struct AuditView: View {
    /// The guardrail object that owns the log.
    let guardrails: GuardrailManager

    /// Screen layout.
    var body: some View {
        NavigationStack {
            List {
                // Show an explicit empty state before anything has happened.
                if guardrails.auditLog.isEmpty {
                    Text("No actions yet.").foregroundStyle(.secondary)
                }
                // Reverse so the newest entry is at the top.
                ForEach(guardrails.auditLog.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            // Outcome badge: green ALLOW or red BLOCK.
                            Text(entry.allowed ? "ALLOW" : "BLOCK")
                                .font(.system(.caption, design: .monospaced).bold())
                                .foregroundStyle(entry.allowed ? Color.green : Color.red)
                            // Operation name.
                            Text(entry.action.rawValue)
                                .font(.system(.caption, design: .monospaced))
                            // Permission family that decided it.
                            Text(entry.permission.rawValue.uppercased())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        // Timestamp with hours, minutes and seconds.
                        Text(entry.timestamp.formatted(.dateTime.year().month().day().hour().minute().second()))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Audit Log")
        }
    }
}

// MARK: - Preview

#Preview {
    // Live preview of the whole app root.
    ContentView()
}
