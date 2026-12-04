// SettingsView.swift
// The Settings tab: language, display and accessibility, the Read/Modify/Write permissions, system permission
// status, and an About section (why the app exists, how to use it, ideas for making it easier to use).

import SwiftUI   // Provides Form, Section, Toggle, Picker, Slider and openURL.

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
                AboutSection()
            }
            // Let our background show through the grouped form.
            .scrollContentBackground(.hidden)
            .background(Theme.background)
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


/// The About section: why the app exists, how to use it, and ideas for better usability.
struct AboutSection: View {
    var body: some View {
        // One section; each topic is a heading that opens and closes, so the list stays short as it grows.
        Section(L("About")) {
            // Warning: always visible above the topics, as the project requires.
            Text(L(AboutText.warning))
                .font(.footnote.bold())
                .foregroundStyle(Ansi.yellow)
            // Why the app exists. Collapsed by default to save space.
            AboutDisclosure(title: L("Why BinaryBino exists")) {
                Text(L(AboutText.why))
                    .font(.footnote)
            }
            // How to use it, including navigation and each way to bring in a file. Collapsed by default.
            AboutDisclosure(title: L("How to use it")) {
                ForEach(AboutText.howToUse, id: \.self) { paragraph in
                    Text(L(paragraph)).font(.footnote)
                }
            }
            // Ideas to make the app easier to use. Collapsed by default.
            AboutDisclosure(title: L("Ways to make it easier to use")) {
                ForEach(AboutText.ideas, id: \.self) { idea in
                    Text(L(idea)).font(.footnote)
                }
            }
        }
    }
}

/// One expandable About topic: a heading that opens to reveal its text. Collapsed when the screen first appears.
struct AboutDisclosure<Content: View>: View {
    /// The heading shown while the topic is closed.
    let title: String
    /// The text revealed when the topic is open.
    @ViewBuilder let content: () -> Content
    /// Whether the topic is open. Starts closed so the About list stays short.
    @State private var isExpanded = false

    var body: some View {
        // DisclosureGroup draws the arrow and the heading; VoiceOver announces whether the topic is open or closed.
        DisclosureGroup(isExpanded: $isExpanded) {
            // Padding above the revealed text separates it from its heading.
            content()
                .padding(.top, 4)
        } label: {
            // The heading uses the headline style, so it scales with Dynamic Type.
            Text(title)
                .font(.headline)
        }
    }
}

/// The About text. Each string is also the key for its Chinese translation in `Localizer.chinese`.
enum AboutText {
    /// Why the app exists.
    static let why = "BinaryBino is a pocket workbench for looking inside compiled programs (binaries) on your iPhone. It shows the file type, its hashes, how random its bytes look (entropy), its readable strings, and it decodes ARM64 instructions. It has no outside libraries and keeps you in control with Read, Modify and Write switches."

    /// The warning shown with the About text. It is always shown.
    static let warning = "Only analyse software you own or have written permission to analyse. Examining someone else's software without permission can break the law or the licence terms."

    /// Step-by-step help: navigation first, then how to bring files in.
    static let howToUse: [String] = [
        "Navigation: the four tabs along the bottom are Triage (file summary), Hex & ARM64 (hex dump, strings and decoder), Audit Log (every allowed or blocked action) and Settings. Tap a tab to open it. Notices slide in above the tab bar; tap × to close one.",
        "Triage buttons: Import opens the file picker. Paste hex reads hex text from the clipboard. Paste file reads a file copied to the clipboard. Report exports a triage report, which needs Write switched on.",
        "Uploading files: (1) In the Files app, open the file, tap Share or the share icon, then choose BinaryBino. (2) AirDrop: send the file from a Mac or iPhone, then choose BinaryBino from the Open In or Share list. (3) Web downloads: save the download to Files, then open it with BinaryBino.",
        "Compressed files: a ZIP or gzip archive is unpacked and only the binary inside it is used. Plain text and images are refused, because this app only analyses binaries.",
        "Permissions: the Read, Modify and Write switches are in Settings. When a switch is off, the matching action is blocked and recorded in the Audit Log as BLOCK.",
        "Zoom and text: pinch with two fingers, or use the Zoom and Text size sliders in Settings. Buttons stay tappable at every zoom level.",
    ]

    /// Ideas for making the app easier to use, suggested for the next round of work.
    static let ideas: [String] = [
        "A Share Extension, so BinaryBino appears directly in other apps' Share sheets.",
        "A recent-files list, so you can reopen a sample without importing it again.",
        "Search inside the hex view and the strings list.",
        "A side-by-side hex and decoder layout on iPad.",
        "Export bookmarks and notes as a JSON file.",
        "Clearer messages for unsupported files, with the reason and a suggested next step.",
    ]
}
