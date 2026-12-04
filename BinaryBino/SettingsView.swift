// SettingsView.swift
// The Settings tab: language, display and accessibility, the Read/Modify/Write permissions, system permission
// status, and an About section (why the app exists, how to use it, ideas for making it easier to use).

import SwiftUI   // Provides Form, Section, Toggle, Picker, Slider and openURL.
import UIKit     // Provides UIView and UITapGestureRecognizer for the window tap listener.

/// The Settings screen. It shows every choice the user can change.
struct SettingsView: View {
    /// The guardrail object whose Read, Modify and Write switches are edited here.
    @Bindable var guardrails: GuardrailManager
    /// The saved theme choice (dark, light or system), owned by ContentView.
    let appearance: Binding<AppearanceMode>
    /// The saved language, font, text size, zoom and accessibility choices.
    @Bindable var settings: AppSettings
    /// SwiftUI action that opens a web address or a system settings page.
    @Environment(\.openURL) private var openURL
    /// Temporary diagnostic log file that the share button sends (AirDrop, Mail, Files, Feedback).
    @State private var diagnosticsURL: URL?
    /// The About topic that is open, or nil. Only one topic can be open at a time.
    @State private var openAboutTopic: AboutTopic?
    /// The screen area of each About topic, reported up from AboutDisclosure.
    @State private var aboutRegions: [AboutTopic: CGRect] = [:]

    /// Screen layout.
    var body: some View {
        NavigationStack {
            Form {
                // MARK: Language
                Section(L("Language")) {
                    // Picker of the two languages, each shown in its own language.
                    Picker(L("Language"), selection: $settings.language) {
                        // One row per language.
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.label).tag(language)
                        }
                    }
                    // Segmented control so both choices are visible at once.
                    .pickerStyle(.segmented)
                }

                // MARK: Display and accessibility
                Section(L("Display")) {
                    // Theme choice (system, dark or light).
                    Picker(L("Theme"), selection: appearance) {
                        // One option per theme.
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(L(mode.label)).tag(mode)
                        }
                    }
                    // Segmented control so System, Dark and Light are all visible without opening a menu.
                    .pickerStyle(.segmented)
                    // Font family for the whole app.
                    Picker(L("Font"), selection: $settings.font) {
                        // One option per font family.
                        ForEach(FontChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    // Text size slider over the Dynamic Type sizes, with the current size's index shown.
                    VStack(alignment: .leading, spacing: 6) {
                        // Label plus the current step, for example "Text size 4 of 12".
                        Text("\(L("Text size")): \(settings.textSizeIndex + 1) / \(AppSettings.textSizes.count)")
                        // Slider over the list indices, stepping by one.
                        Slider(
                            value: Binding(
                                get: { Double(settings.textSizeIndex) },
                                set: { settings.textSizeIndex = Int($0.rounded()) }
                            ),
                            in: 0...Double(AppSettings.textSizes.count - 1),
                            step: 1
                        )
                        // Accessibility label for VoiceOver users.
                        .accessibilityLabel(L("Text size"))
                    }
                    // Whole-layout zoom slider from 80% to 160%.
                    VStack(alignment: .leading, spacing: 6) {
                        // Label plus the zoom as a percentage.
                        Text("\(L("Zoom")): \(Int((settings.zoom * 100).rounded()))%")
                        // Slider bound to the saved zoom value.
                        Slider(value: $settings.zoom, in: AppSettings.zoomRange, step: 0.05)
                            .accessibilityLabel(L("Zoom"))
                        // Explains that pinching also zooms, and that taps still work at every zoom.
                        Text(L("Pinch the screen to zoom too. Buttons stay tappable at every zoom level."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    // Bold text for every style.
                    Toggle(L("Bold text"), isOn: $settings.boldText)
                    // Stronger borders and text colours for low-vision use.
                    Toggle(L("High contrast"), isOn: $settings.highContrast)
                    // Stops the app's own sliding animations.
                    Toggle(L("Reduce motion"), isOn: $settings.reduceMotion)
                    // Puts every setting back to its default.
                    Button(L("Reset settings"), role: .destructive) {
                        settings.resetToDefaults()
                    }
                }

                // MARK: Permissions
                Section {
                    // READ switch: controls everything that brings bytes in.
                    Toggle(L("Import, Share Sheet & clipboard hex"), isOn: $guardrails.canReadFiles)
                } header: {
                    Text(L("Read: bring bytes in"))
                } footer: {
                    Text(L("Off blocks the file importer, Open-in / Share Sheet files and pasted hex."))
                }
                Section {
                    // MODIFY switch: controls byte patches, notes and saving edits.
                    Toggle(L("Byte patches, notes & saving edits"), isOn: $guardrails.canModifyEntries)
                } header: {
                    Text(L("Modify: change or annotate"))
                } footer: {
                    Text(L("Off = Read-Only Forensic Mode. Nothing in the binary can change."))
                }
                Section {
                    // WRITE switch: controls every export and save dialog.
                    Toggle(L("Export patched binary & reports"), isOn: $guardrails.canWriteExports)
                } header: {
                    Text(L("Write: send bytes out"))
                } footer: {
                    Text(L("Off blocks every save dialog from this app."))
                }
                // System permissions: what iOS itself controls, and a link to change it.
                Section(L("Permissions")) {
                    // Files row: no iOS permission needed because the system picker mediates access.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Files and Share Sheet"))
                        Text(L("The system file picker asks you to choose each file, so no iOS permission is needed."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    // Clipboard row: iOS controls the one-time paste prompt.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Clipboard"))
                        Text(L("iOS shows a one-time Allow Paste prompt the first time you paste."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    // Explains that the app asks for no sensitive hardware or data permissions.
                    Text(L("This app asks for no camera, photos, location, contacts, microphone or notification access."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    // Opens this app's page in the iOS Settings app, where iOS-level toggles live.
                    Button(L("Open iOS Settings")) {
                        // Build the settings link; if it cannot be built, do nothing.
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            // Hand the link to the system, which opens Settings.
                            openURL(url)
                        }
                    }
                }

                // MARK: Diagnostics
                Section(L("Diagnostics")) {
                    // What the log contains and what it does not.
                    Text(L("Send a diagnostic log to yourself or to Apple Feedback. The log has no file contents and no personal data."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if guardrails.canWriteExports, let url = diagnosticsURL {
                        // Share sheet: AirDrop, Mail, Save to Files, and any other app.
                        ShareLink(item: url) {
                            Label(L("Share diagnostic log"), systemImage: "square.and.arrow.up")
                        }
                    } else {
                        // Write is off: the log is not shared and nothing leaves the app.
                        Text(L("Turn on Write to share the log."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                // MARK: About
                AboutSection(openTopic: $openAboutTopic)
            }
            // Let our background show through the grouped form.
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            // Keep the About topic areas up to date as the form scrolls and the boxes open and close.
            .onPreferenceChange(AboutRegionKey.self) { aboutRegions = $0 }
            // A tap outside every About group closes the open one. The listener sees taps without taking them away from controls.
            .background(
                WindowTapReporter { location in
                    // Remember which group (if any) was open when this tap landed.
                    let openBefore = openAboutTopic
                    // Nothing to close when no group was open.
                    guard openBefore != nil else { return }
                    // Decide after SwiftUI has handled this same tap. Deciding now would run before a heading tap
                    // closes its group, so the group could be closed here and then reopened by its own heading.
                    DispatchQueue.main.async {
                        // If the tap already changed the open group (a heading closed or switched it), leave it alone.
                        guard openAboutTopic == openBefore else { return }
                        // Is the tap inside any About group's area (its heading or its open box)?
                        let insideTopic = aboutRegions.values.contains { $0.contains(location) }
                        // Close the open group only when the tap was outside every group.
                        if !insideTopic { openAboutTopic = nil }
                    }
                }
            )
            // Centred title in the bar, matching the other screens.
            .navigationTitle(L("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            // Build the diagnostic file when the screen opens and whenever the log grows.
            .onAppear { refreshDiagnostics() }
            .onChange(of: guardrails.auditLog.count) { _, _ in refreshDiagnostics() }
        }
    }

    /// Writes the current diagnostic text to a temporary file and remembers its URL for the share button.
    private func refreshDiagnostics() {
        // Temporary file in the app's own cache area; it is replaced on every refresh.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BinaryBino-diagnostics.txt")
        // Write atomically so the share sheet never reads a partly written file.
        try? diagnosticsText(settings: settings, guardrails: guardrails).write(to: url, atomically: true, encoding: .utf8)
        // Keep the URL for the ShareLink.
        diagnosticsURL = url
    }
}

/// Builds the diagnostic log: app and system versions, settings, permission switches and the audit log.
/// It never includes file names, file contents, paths or personal data.
/// - Parameters:
///   - settings: the saved settings to record.
///   - guardrails: the permission switches and the audit log to record.
/// - Returns: a plain-text log, one fact per line.
func diagnosticsText(settings: AppSettings, guardrails: GuardrailManager) -> String {
    // Read the app version and build number from the bundle.
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
    // Start the log with a title and the time it was made.
    var lines: [String] = ["BinaryBino diagnostic log"]
    lines.append("created: \(Date().formatted(.iso8601))")
    // App and system identification.
    lines.append("app: \(version) (build \(build))")
    lines.append("system: \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
    lines.append("device class: \(UIDevice.current.model)")
    // Settings in effect when the log was made.
    lines.append("settings: language=\(settings.language.rawValue) font=\(settings.font.rawValue) textSizeIndex=\(settings.textSizeIndex) zoom=\(String(format: "%.2f", settings.zoom)) bold=\(settings.boldText) highContrast=\(settings.highContrast) reduceMotion=\(settings.reduceMotion)")
    // Permission switches.
    lines.append("permissions: read=\(guardrails.canReadFiles) modify=\(guardrails.canModifyEntries) write=\(guardrails.canWriteExports)")
    // Every audit entry, oldest first.
    lines.append("audit entries: \(guardrails.auditLog.count)")
    for entry in guardrails.auditLog {
        // Outcome, operation and the permission that decided it.
        lines.append("\(entry.timestamp.formatted(.iso8601))  \(entry.allowed ? "ALLOW" : "BLOCK")  \(entry.action.rawValue)  (\(entry.permission.rawValue))")
    }
    // Statement of what the log leaves out.
    lines.append("note: no file names, file contents, paths or personal data are included.")
    // One line per fact, with a final newline.
    return lines.joined(separator: "\n") + "\n"
}


/// The four groups in the About section. Only one group can be open at a time.
enum AboutTopic: Hashable {
    /// What the app is, the warning, and the first steps.
    case startHere
    /// Screen-by-screen instructions with examples.
    case userGuide
    /// Fixes for common problems, and tips for reading the screen.
    case troubleshooting
    /// Project documents, developer facts and ideas for later versions.
    case documentation
}

/// Reports the screen area each About topic takes up (its heading and, when open, its box).
/// SettingsView uses these areas to tell a tap inside a topic from a tap outside every topic.
struct AboutRegionKey: PreferenceKey {
    /// No topic reported yet.
    static var defaultValue: [AboutTopic: CGRect] = [:]
    /// Merge each topic's area into the collected areas.
    static func reduce(value: inout [AboutTopic: CGRect], nextValue: () -> [AboutTopic: CGRect]) {
        // Keep every topic's latest area.
        value.merge(nextValue()) { _, latest in latest }
    }
}

/// One titled part of a group. Its heading is bold; its lines are the text under it.
struct AboutBlock: Identifiable {
    /// The heading shown in bold above the lines.
    let heading: String
    /// The paragraphs or steps under the heading, one per line.
    let lines: [String]
    /// Optional name of a screenshot in Assets.xcassets, shown after the lines.
    var image: String? = nil
    /// Optional caption under the screenshot. It is also what VoiceOver reads for the picture.
    var caption: String? = nil
    /// Identifier for SwiftUI lists: the heading is unique within a group.
    var id: String { heading }
}

/// Shows the list of lines for one block: a bold heading, then one paragraph per line.
struct AboutBlockView: View {
    /// The block to show.
    let block: AboutBlock

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The bold heading for this part of the group.
            Text(L(block.heading))
                .font(.subheadline.bold())
            // Each paragraph or step as its own text, so VoiceOver reads them one at a time.
            ForEach(block.lines, id: \.self) { line in
                Text(L(line))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // A screenshot from the app, with its caption, when this block has one.
            if let name = block.image {
                VStack(alignment: .leading, spacing: 4) {
                    // The picture is hidden from VoiceOver: the caption describes it in words instead.
                    Image(name)
                        .resizable()
                        .scaledToFit()
                        // Keep tall phone screenshots from filling the whole About box.
                        .frame(maxHeight: 360)
                        // Round the corners and draw a thin border so the picture reads as a screen.
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator), lineWidth: 0.5))
                        .accessibilityHidden(true)
                    // The caption explains what the picture shows.
                    if let caption = block.caption {
                        Text(L(caption))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

/// The About section: a warning, then four expandable groups. Opening one group closes the others.
struct AboutSection: View {
    /// The group that is open, or nil when all are closed. Owned by SettingsView so it can close the group on an outside tap.
    @Binding var openTopic: AboutTopic?

    var body: some View {
        // One section with exactly four groups, so the About list stays short however much text each group holds.
        Section(L("About")) {
            // Warning: always visible above the groups, as the project requires.
            Text(L(AboutText.warning))
                .font(.footnote.bold())
                .foregroundStyle(Ansi.yellow)
            // Group 1: what the app is and how to start.
            AboutDisclosure(topic: .startHere, title: L("Start here"), openTopic: $openTopic) {
                ForEach(AboutText.startHere) { block in
                    AboutBlockView(block: block)
                }
            }
            // Group 2: each screen, step by step.
            AboutDisclosure(topic: .userGuide, title: L("User guide"), openTopic: $openTopic) {
                ForEach(AboutText.userGuide) { block in
                    AboutBlockView(block: block)
                }
            }
            // Group 3: fixes and tips.
            AboutDisclosure(topic: .troubleshooting, title: L("Troubleshooting and tips"), openTopic: $openTopic) {
                ForEach(AboutText.troubleshooting) { block in
                    AboutBlockView(block: block)
                }
            }
            // Group 4: project documents, developer facts and ideas.
            AboutDisclosure(topic: .documentation, title: L("Documentation and developer"), openTopic: $openTopic) {
                ForEach(AboutText.documentation) { block in
                    AboutBlockView(block: block)
                }
            }
        }
    }
}

/// One expandable About topic. Opening it closes whichever other topic was open.
struct AboutDisclosure<Content: View>: View {
    /// Which topic this is, so the shared open-topic value can name it.
    let topic: AboutTopic
    /// The heading shown while the topic is closed.
    let title: String
    /// The topic that is open right now (nil when none is). Shared by every topic in the section.
    @Binding var openTopic: AboutTopic?
    /// The text revealed when the topic is open.
    @ViewBuilder let content: () -> Content

    /// Open when this topic is the open one. Opening it makes it the open topic; closing it clears the choice.
    private var isExpanded: Binding<Bool> {
        Binding(
            get: { openTopic == topic },
            set: { wantsOpen in
                if wantsOpen {
                    // Opening this topic replaces whichever other topic was open.
                    openTopic = topic
                } else if openTopic == topic {
                    // Closing the open topic leaves no topic open.
                    openTopic = nil
                }
            }
        )
    }

    var body: some View {
        // DisclosureGroup draws the arrow and the heading; VoiceOver announces whether the topic is open or closed.
        DisclosureGroup(isExpanded: isExpanded) {
            // The text sits directly in the form, so the whole Settings page scrolls past it.
            // (A second scroll view here would catch the swipes and stop the page from scrolling up.)
            content()
                // Keep the text off the box edges.
                .padding(.vertical, 4)
                // Let the text fill the row width.
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            // The heading uses the headline style, so it scales with Dynamic Type.
            Text(title)
                .font(.headline)
        }
        // Report this topic's area (heading and open box), so SettingsView can tell taps inside it from outside taps.
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: AboutRegionKey.self, value: [topic: geo.frame(in: .global)])
            }
        )
    }
}

/// The About text. Each string is also the key for its Chinese translation in `Localizer.chinese`.
/// Each group is a list of blocks; each block has a bold heading and the lines under it.
enum AboutText {
    /// The warning shown above the groups. It is always shown.
    static let warning = "Only analyse software you own or have written permission to analyse. Examining someone else's software without permission can break the law or the licence terms."

    /// Group 1: what the app is, how the screens fit together, and a first walkthrough.
    static let startHere: [AboutBlock] = [
        AboutBlock(heading: "Opening a group", lines: [
            "Each group in About is a heading with an arrow. Tap the heading to open the group and read its text. The arrow points down when the group is open.",
            "Only one group is open at a time. Opening another group closes the first one.",
            "To close a group, tap its heading again, or tap anywhere outside the group.",
        ], image: "AboutOpenGroup", caption: "Start here is open. Its text scrolls inside the box, and the rest of Settings stays where it is."),
        AboutBlock(heading: "What BinaryBino is", lines: [
            "BinaryBino is a pocket workbench for looking inside compiled programs, called binaries, on your iPhone. A binary is the machine-code file a compiler produces, for example an app, a command-line tool, a library or a firmware image.",
            "It shows the file type and the processor it was built for, the hashes that identify it, how random its bytes look (entropy), the readable text inside it (strings), and it decodes ARM64 instructions. It needs no outside libraries.",
            "You stay in control. Three switches in Settings, Read, Modify and Write, decide what the app may do. Every request is recorded in the Audit Log.",
        ]),
        AboutBlock(heading: "The four tabs", lines: [
            "Triage (the waveform icon): the summary of the loaded file. Use it first.",
            "Hex & ARM64 (the # icon): the raw bytes, the readable strings and the instruction decoder.",
            "Audit Log (the list icon): every allowed or blocked action, newest first.",
            "Settings (the gear icon): language, look, text size, zoom, the three switches and this About section.",
            "To open a tab, tap its icon at the bottom of the screen. The tab you are on is shown in green.",
        ]),
        AboutBlock(heading: "Your first analysis, step by step", lines: [
            "Step 1. Open the Triage tab.",
            "Step 2. Make sure the Read switch is on. Open Settings, find Read: bring bytes in, and check that its switch is green. Go back to Triage when you are done.",
            "Step 3. Tap Import. The iPhone file picker opens.",
            "Step 4. Find the file in Files, for example in On My iPhone or iCloud Drive, and tap it. Only analyse a file you are allowed to examine.",
            "Step 5. Triage now shows three cards: Header (file size, format, processor, bitness, byte order, magic bytes and the SHA-256 hash), Entropy (the strip of blocks) and Analyst notes.",
            "Step 6. Tap Hex & ARM64 to look at the raw bytes, the strings and the decoder.",
            "Example. You import a small command-line tool you wrote yourself. The Header card says its format and processor. The Entropy card gives a number out of 8.0. Most ordinary code scores well below 7.2; a value of 7.2 or more usually means the file is packed, compressed or encrypted.",
        ], image: "AboutTriage", caption: "Triage before a file is loaded. The four buttons along the top are Import, Paste hex, Paste file and Report."),
        AboutBlock(heading: "Four ways to bring a file in", lines: [
            "1. Import: on Triage, tap Import and pick the file. This is the usual way.",
            "2. Share Sheet: in the Files app, tap the file, tap the Share icon, then choose BinaryBino. The file opens straight into the app.",
            "3. AirDrop: send the file from a Mac or another iPhone, then choose BinaryBino from the Open In or Share list.",
            "4. Paste: copy hex text, or a file, in another app. On Triage, tap Paste hex to read hex text from the clipboard, or Paste file to read a copied file. iOS asks you to allow the paste the first time; tap Allow Paste to continue.",
            "Archives: a ZIP or gzip archive is unpacked and only the binary inside it is analysed. Plain text and images are refused, because this app only analyses binaries.",
        ]),
    ]

    /// Group 2: every screen, with the steps for its main jobs and a worked example.
    static let userGuide: [AboutBlock] = [
        AboutBlock(heading: "Triage: the file summary", lines: [
            "Import opens the file picker. Paste hex reads hex text from the clipboard. Paste file reads a file that was copied in another app. Report saves a triage report as a file.",
            "Report is greyed out until a file is loaded and the Write switch is on. Turn Write on in Settings under Write: send bytes out, then tap Report and choose where to save the file.",
            "Header card: the file name, size, format (for example Mach-O or ELF), processor (for example ARM64 or x86_64), bitness, byte order, magic bytes and the SHA-256 hash. The hash is a fingerprint: the same file always gives the same hash, so you can recognise a file later.",
            "Entropy card: the overall number out of 8.0, then one bar per 4 KB block. Red means 7.2 or more (likely packed, compressed or encrypted), amber means 6.0 or more, and grey is lower.",
            "Analyst notes: the notes you add for this file. Add a note from the Hex tab (see below).",
        ]),
        AboutBlock(heading: "Hex & ARM64: the raw bytes", lines: [
            "The Pane picker at the top switches between three views: Hex, Strings and ARM64.",
            "Hex: each row shows the offset (the position in the file, in hex) on the left, the bytes in the middle and the matching characters on the right. A dot means the byte is not a printable character.",
            "Strings: the readable text inside the file. Use it to find messages, file paths, URLs and names that a program uses.",
            "ARM64: type a 32-bit instruction in hex and tap Decode 64 to see what it means. The decoder covers common instructions such as MOV, B, BL, RET and SVC.",
            "Example. In the Strings pane you see the text 'Hello' with an offset beside it. Switch to the Hex pane and find that offset to see the exact bytes behind that text.",
        ]),
        AboutBlock(heading: "Change a byte, step by step", lines: [
            "Step 1. Open Settings and turn on Byte patches, notes & saving edits, under Modify: change or annotate. This switch is off by default, so the file cannot change until you turn it on.",
            "Step 2. Open Hex & ARM64 and tap the byte you want to change. A Byte edit sheet opens for that byte.",
            "Step 3. Type two hex digits for the new value, then tap Stage patch.",
            "Step 4. Tap Save edits to keep the change. The byte turns yellow to show it was changed. Tap Done to close the sheet.",
            "Example. You change the byte at offset 0x10 from 41 to 42. The Audit Log then shows an ALLOW entry for the modify, with the offset.",
        ]),
        AboutBlock(heading: "Add a note to a byte", lines: [
            "Step 1. Turn on Byte patches, notes & saving edits in Settings, as above.",
            "Step 2. In Hex & ARM64, tap a byte. In the Byte edit sheet, tap Add note, type what you found, and tap Done.",
            "Step 3. The note is listed under Analyst notes on Triage. Notes are kept by the app and are never written into the binary itself.",
        ]),
        AboutBlock(heading: "Audit Log: what happened and why", lines: [
            "Each row is one request. ALLOW means the app did it. BLOCK means a switch was off and the app refused it.",
            "Each row shows the action (read, modify or write), the permission that decided it, and the time.",
            "Export: tap Export to share the whole log as a text file. When the Write switch is off the button says Export blocked. Turn Write on in Settings to export.",
        ], image: "AboutAudit", caption: "The Audit Log tab. Each row is one request, marked ALLOW when it was done or BLOCK when a switch refused it."),
        AboutBlock(heading: "Settings, one part at a time", lines: [
            "Language: English or Simplified Chinese (简体中文). The app changes straight away.",
            "Display: Theme chooses System, Dark or Light. Font chooses the design of the text. Text size is a slider from 1 to 12 that changes all text. Zoom is a slider from 80% to 160%, and you can also pinch the screen. Buttons stay tappable at every zoom level.",
            "Accessibility: Bold text makes all text heavier. High contrast makes borders and text stronger. Reduce motion turns off the sliding notices.",
            "Permissions: Read: bring bytes in controls Import, Share Sheet and paste. Modify: change or annotate controls byte patches and notes. Write: send bytes out controls Report and Export.",
            "Reset settings: puts the language, look, text size, zoom and accessibility choices back to their defaults. It does not delete the loaded file or the Audit Log.",
        ]),
    ]

    /// Group 3: fixes for the problems people hit most, and tips for reading the screen.
    static let troubleshooting: [AboutBlock] = [
        AboutBlock(heading: "Import or Paste does nothing", lines: [
            "Cause: the Read switch is off, so the request was blocked.",
            "Step 1. Open Settings. Under Read: bring bytes in, turn on Import, Share Sheet & clipboard hex.",
            "Step 2. Go back to Triage and try again. The Audit Log shows ALLOW for the new request.",
        ]),
        AboutBlock(heading: "Report is greyed out", lines: [
            "Cause: no file is loaded, or the Write switch is off.",
            "Step 1. Load a file first, using Import or one of the other ways in Start here.",
            "Step 2. Open Settings and turn on Write: send bytes out.",
            "Step 3. Go back to Triage. Report is now active.",
        ]),
        AboutBlock(heading: "A byte will not change", lines: [
            "Cause: the Modify switch is off. Read-only mode is the default, so nothing in the file can change until you allow it.",
            "Step 1. Open Settings and turn on Byte patches, notes & saving edits.",
            "Step 2. Try the change again. The Audit Log shows ALLOW for the modify.",
        ]),
        AboutBlock(heading: "A file is refused", lines: [
            "Cause: only binaries can be analysed. Plain text and images are refused on purpose.",
            "What to do: choose the program file itself, for example the file with no extension that the build produced. If the file is an archive, it must be a ZIP or gzip file, because only the binary inside it is analysed.",
        ]),
        AboutBlock(heading: "Text is too small or too large", lines: [
            "Step 1. Open Settings and move the Text size slider. Each step is one size larger or smaller.",
            "Step 2. For the whole layout, move the Zoom slider or pinch the screen with two fingers.",
            "Each screen wraps its text to the width of the screen, so larger text does not cut lines off at the edges.",
        ]),
        AboutBlock(heading: "The tab bar is out of view", lines: [
            "Cause: zoom was set above 100%. The tab bar always stays at the bottom, so this should not happen with the current version; if it does, reset the zoom.",
            "Step 1. Open Settings, move the Zoom slider until it reads 100%, or tap Reset settings.",
        ]),
        AboutBlock(heading: "A notice will not go away", lines: [
            "Notices slide in above the tab bar to report a result or a blocked request.",
            "Tap the close button on the notice to dismiss it. With Reduce motion on, notices appear without sliding.",
        ]),
        AboutBlock(heading: "Tips for reading the screen", lines: [
            "Large text: use the Text size slider. Every screen grows with it.",
            "High contrast: turn it on in Settings under Accessibility for stronger borders and text.",
            "VoiceOver: every hex byte is read as its offset and value, the entropy strip is read as one summary, and each Audit Log row is read as one item.",
            "Reduce motion: turn it on to stop the sliding notices.",
        ]),
    ]

    /// Group 4: where the written material lives, facts for developers, and ideas for later versions.
    static let documentation: [AboutBlock] = [
        AboutBlock(heading: "Project documents", lines: [
            "CLAUDE.md in the repository holds the coding rules, the folder layout and the checks a change must pass.",
            "docs/crash-reports in the repository holds a write-up for each crash that was found and fixed, with its cause and the fix.",
            "The Audit Log can be exported from its tab. It is the record of what the app did with each file.",
        ]),
        AboutBlock(heading: "Developer information", lines: [
            "Requirements: Xcode and iOS 17 or later. The app has no outside packages. It uses only Apple's frameworks: SwiftUI, Foundation, UniformTypeIdentifiers, CryptoKit and Compression.",
            "Build and run: open BinaryBino.xcodeproj in Xcode and run the BinaryBino scheme on a simulator, or on your own device. For personal use, install on a device with your own Apple ID.",
            "Main files: AppSettings.swift (saved display and accessibility choices), GuardrailManager.swift (the Read, Modify and Write switches and the Audit Log), BinaryAnalyzer.swift (file types, entropy and strings), Archive.swift (ZIP and gzip unpacking), ContentView.swift (the screens), SettingsView.swift (Settings and About) and Localization.swift (translations).",
            "Tests: BinaryBinoTests holds the unit tests. BinaryBinoUITests drives the app on the simulator, one screen or behaviour at a time.",
            "Translations: each English string is the key for its Simplified Chinese text in Localizer.chinese. When a key has no translation, the English text is shown.",
        ]),
        AboutBlock(heading: "Ideas for later versions", lines: [
            "A Share Extension, so BinaryBino appears directly in other apps' Share sheets.",
            "A recent-files list, so you can reopen a sample without importing it again.",
            "Search inside the hex view and the strings list.",
            "A side-by-side hex and decoder layout on iPad.",
            "Export bookmarks and notes as a JSON file.",
            "Clearer messages for unsupported files, with the reason and a suggested next step.",
        ]),
    ]
}

/// Reports every tap in the window, with its position in window coordinates.
/// It does not cancel the tap, so the buttons and disclosure headings under the finger still respond.
struct WindowTapReporter: UIViewRepresentable {
    /// Called with the tap position in window coordinates.
    let onTap: (CGPoint) -> Void

    /// Creates the invisible listener view.
    func makeUIView(context: Context) -> WindowTapView {
        WindowTapView(onTap: onTap)
    }

    /// Passes the latest closure in, so it sees the current About areas.
    func updateUIView(_ uiView: WindowTapView, context: Context) {
        uiView.onTap = onTap
    }
}

/// A view that takes no touches itself, but adds a tap recogniser to the whole window it sits in.
final class WindowTapView: UIView, UIGestureRecognizerDelegate {
    /// Called with each tap's position in window coordinates.
    var onTap: (CGPoint) -> Void
    /// The recogniser added to the window, kept so it can be removed again.
    private var recognizer: PassiveTapRecognizer?
    /// The window the recogniser was added to.
    private weak var listenedWindow: UIWindow?

    /// Creates the view with its tap handler.
    init(onTap: @escaping (CGPoint) -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        // This view never receives touches; the window-level recogniser does.
        isUserInteractionEnabled = false
    }

    /// Not used: the view is always created in code.
    required init?(coder: NSCoder) {
        fatalError("WindowTapView is created in code only")
    }

    /// Adds the listener to the window when the view joins one, and removes it when the view leaves.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Remove the listener from the window it was on before.
        if let old = listenedWindow, let existing = recognizer {
            old.removeGestureRecognizer(existing)
        }
        recognizer = nil
        listenedWindow = nil
        // No window means the view has left the screen, so there is nothing more to listen for.
        guard let current = window else { return }
        // A passive recogniser: it watches each touch to report taps and never claims one.
        let tap = PassiveTapRecognizer()
        // Pass each reported tap position on to the SwiftUI side.
        tap.onTap = { [weak self] point in self?.onTap(point) }
        // Allow it to work alongside every other recogniser.
        tap.delegate = self
        current.addGestureRecognizer(tap)
        recognizer = tap
        listenedWindow = current
    }

    /// Lets this recogniser run at the same time as all others, so it never blocks them.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// A passive tap observer. It records where a single finger touched down and, if that finger
/// barely moved before lifting, reports the position. It never recognises a gesture of its own,
/// so SwiftUI's controls (the disclosure headings, toggles and pickers) keep every touch.
final class PassiveTapRecognizer: UIGestureRecognizer {
    /// Called with the touch-down position in window coordinates when a tap is detected.
    var onTap: ((CGPoint) -> Void)?
    /// Where the single touch started, or nil when no single-finger touch is being tracked.
    private var startPoint: CGPoint?
    /// True once the finger has moved far enough that it is a drag, not a tap.
    private var didMove = false
    /// The largest distance (in points) a finger may travel and still count as a tap.
    private let tapSlop: CGFloat = 10

    /// Starts tracking when exactly one finger touches down.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // Track only a single finger; a multi-finger touch (a pinch) is not a tap.
        if touches.count == 1, let touch = touches.first {
            startPoint = touch.location(in: nil)
        } else {
            startPoint = nil
        }
        didMove = false
    }

    /// Marks the touch as a drag once it travels past the tap tolerance.
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let start = startPoint, let touch = touches.first else { return }
        let now = touch.location(in: nil)
        // Distance from where the finger went down to where it is now.
        let distance = hypot(now.x - start.x, now.y - start.y)
        if distance > tapSlop { didMove = true }
    }

    /// Reports the tap when the finger lifts without having dragged.
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if !didMove, let start = startPoint { onTap?(start) }
        startPoint = nil
        // Finish this recogniser so UIKit resets it for the next touch.
        state = .failed
    }

    /// Stops tracking when the system cancels the touch (for example an incoming call).
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        startPoint = nil
        state = .failed
    }
}
