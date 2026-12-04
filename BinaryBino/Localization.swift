// Localization.swift
// Two languages, English (the source text) and Simplified Chinese (Mandarin, written form used in mainland China).
// No resource catalog and no third-party library: the translations live in this file as a plain Swift dictionary.
// Views call `L("English text")`; the function returns the Chinese text when the Chinese language is selected,
// otherwise it returns the English text unchanged.

import Foundation   // Provides String, Dictionary and the basic value types used here.

/// The languages the app can show. The raw value is the standard BCP-47 language tag stored in settings.
enum AppLanguage: String, CaseIterable, Identifiable {
    /// English is the default and the source language of every key below.
    case english = "en"
    /// Simplified Chinese (Mandarin, 简体中文) as used in mainland China.
    case chineseSimplified = "zh-Hans"

    /// Identifier for SwiftUI lists (the raw tag is already unique).
    var id: String { rawValue }

    /// The name of the language written in that language, so a speaker can find their own language.
    var label: String {
        // Choose the self-name for each language.
        switch self {
        // English is shown as English.
        case .english: return "English"
        // Chinese is shown in Chinese so it can be recognised.
        case .chineseSimplified: return "简体中文"
        }
    }
}

/// Holds the language the UI is currently using. Views read it through `L(_:)`.
enum Localizer {
    /// The active language. `AppSettings` writes this whenever the user picks a language.
    /// Default is English so the app starts in English.
    nonisolated(unsafe) static var language: AppLanguage = .english

    /// English key -> Simplified Chinese text. Every key must equal the English text used in the views.
    static let chinese: [String: String] = [
        // Spoken by VoiceOver before each hex byte's offset and value.
        "Byte": "字节",
        // MARK: Tabs
        "Triage": "初步分析",                       // Name of the first tab (file summary).
        "Hex & ARM64": "十六进制与 ARM64",          // Name of the second tab (hex viewer and decoder).
        "Audit Log": "审计日志",                    // Name of the third tab (record of every decision).
        "Settings": "设置",                         // Name of the fourth tab (permissions, display, about).

        // MARK: Notice banner
        "Dismiss notice": "关闭提示",               // Accessibility label of the close button.

        // MARK: Triage screen
        "Import": "导入",                           // Button: open the system file picker.
        "Paste hex": "粘贴十六进制",                // Button: read hex text from the clipboard.
        "Paste file": "粘贴文件",                   // Button: read a file copied to the clipboard.
        "Report": "报告",                           // Button: export a triage report.
        "Import a binary, paste hex, or open a file from the Share Sheet.": "导入二进制文件、粘贴十六进制，或从“共享”菜单打开文件。",
        "Header": "文件头",                         // Card title: file format and architecture.
        "Entropy": "熵值",                          // Card title: Shannon entropy per block.
        "High overall entropy: likely packed, compressed or encrypted.": "整体熵值很高：可能经过加壳、压缩或加密。",
        "Each column is a 4 KB block. Red ≥ 7.2, amber ≥ 6.0, grey below.": "每一列是一个 4 KB 数据块。红色 ≥ 7.2，琥珀色 ≥ 6.0，其余为灰色。",
        "Tap a byte in the Hex tab to add a note.": "在“十六进制”页点按一个字节即可添加备注。",

        // MARK: Hex & ARM64 screen
        "Hex": "十六进制",                          // Segment of the pane picker: hex dump.
        "Strings": "字符串",                        // Segment of the pane picker: printable strings.
        "Pane": "面板",                             // Accessibility label of the pane picker.
        "Export patched binary": "导出已修改的二进制文件", // Toolbar button.
        "No binary loaded.": "尚未加载二进制文件。",  // Empty state.
        "Offset 0x": "偏移量 0x",                   // Section title in the byte editor.
        "Current value: ": "当前值：",               // Label before the byte value.
        "Stage patch (two hex digits)": "暂存修改（两位十六进制数）", // Section title.
        "Stage patch": "暂存修改",                  // Button.
        "Save edits": "保存修改",                   // Button.
        "Analyst note": "分析备注",                 // Section title.
        "Add note": "添加备注",                     // Button.
        "Byte edit": "字节编辑",                    // Navigation title of the byte editor sheet.
        "Done": "完成",                             // Button that closes a sheet.
        "UTF-16LE": "UTF-16LE",                     // Toggle: also search wide (UTF-16LE) strings.
        "Decode 64": "解码 64 位",                  // Button: decode 64 bytes as ARM64 instructions.

        // MARK: Settings screen
        "Language": "语言",                         // Section title.
        "Display": "显示",                          // Section title.
        "Theme": "主题",                            // Picker label.
        "System": "跟随系统",                       // Theme choice.
        "Dark": "深色",                             // Theme choice.
        "Light": "浅色",                            // Theme choice.
        "Appearance": "外观",                       // Section title.
        "Font": "字体",                             // Picker label: font design.
        "Default": "默认",                          // Font choice: system default.
        "Serif": "衬线体",                          // Font choice.
        "Rounded": "圆体",                          // Font choice.
        "Monospaced": "等宽体",                     // Font choice.
        "Text size": "文字大小",                    // Slider label.
        "Bold text": "粗体文字",                    // Toggle.
        "High contrast": "高对比度",                // Toggle.
        "Reduce motion": "减少动态效果",            // Toggle.
        "Zoom": "缩放",                             // Slider label: whole-layout zoom.
        "Pinch the screen to zoom too. Buttons stay tappable at every zoom level.": "也可以用双指捏合屏幕缩放。任何缩放比例下按钮都可以点按。",
        "Accessibility": "辅助功能",                // Section title.
        "Read: bring bytes in": "读取：导入字节",    // Section title for the Read switch.
        "Modify: change or annotate": "修改：更改或备注", // Section title for the Modify switch.
        "Write: send bytes out": "写入：导出字节",    // Section title for the Write switch.
        "Import, Share Sheet & clipboard hex": "导入、共享菜单与剪贴板十六进制", // Toggle.
        "Byte patches, notes & saving edits": "字节修改、备注与保存修改", // Toggle.
        "Export patched binary & reports": "导出已修改的二进制文件与报告", // Toggle.
        "Off blocks the file importer, Open-in / Share Sheet files and pasted hex.": "关闭后将阻止文件导入、“打开方式”或共享菜单文件，以及粘贴的十六进制。",
        "Off = Read-Only Forensic Mode. Nothing in the binary can change.": "关闭 = 只读取证模式，二进制文件内容不会被更改。",
        "Off blocks every save dialog from this app.": "关闭后，本应用的所有保存对话框都会被阻止。",
        "Permissions": "权限",                      // Section title.
        "Files and Share Sheet": "文件与共享菜单",   // Permission row: handled by the system picker.
        "The system file picker asks you to choose each file, so no iOS permission is needed.": "系统文件选择器会让您逐个选择文件，因此不需要 iOS 权限。",
        "Clipboard": "剪贴板",                      // Permission row.
        "iOS shows a one-time Allow Paste prompt the first time you paste.": "首次粘贴时，iOS 会弹出一次“允许粘贴”提示。",
        "Open iOS Settings": "打开 iOS 设置",        // Button: jump to this app's page in the Settings app.
        "This app asks for no camera, photos, location, contacts, microphone or notification access.": "本应用不请求相机、照片、位置、通讯录、麦克风或通知权限。",
        "About": "关于",                            // Section title and navigation link.
        "Why BinaryBino exists": "BinaryBino 的用途", // About heading.
        "How to use it": "使用方法",                // About heading.
        "Ways to make it easier to use": "改进易用性的建议", // About heading.

        // MARK: Audit log screen
        "No actions yet.": "暂无操作记录。",         // Empty state.
        "Export": "导出",                           // Toolbar share button.
        "Export blocked": "导出已阻止",             // Toolbar button when the Write switch is off.

        // MARK: Settings extras
        "Reset settings": "恢复默认设置",           // Button that puts every setting back to its default.
        "Diagnostics": "诊断",                      // Section title for the diagnostic log.
        "Send a diagnostic log to yourself or to Apple Feedback. The log has no file contents and no personal data.": "可将诊断日志发送给自己，或提交给苹果反馈。日志不包含文件内容和个人数据。",
        "Share diagnostic log": "分享诊断日志",     // Button that opens the share sheet.
        "Turn on Write to share the log.": "请先打开“写入”开关，才能分享日志。", // Shown while Write is off.

        // MARK: About text (keys are the English sentences in AboutText)
        "BinaryBino is a pocket workbench for looking inside compiled programs (binaries) on your iPhone. It shows the file type, its hashes, how random its bytes look (entropy), its readable strings, and it decodes ARM64 instructions. It has no outside libraries and keeps you in control with Read, Modify and Write switches.":
            "BinaryBino 是一个放在口袋里的工具，用于查看 iPhone 上已编译程序（二进制文件）的内部情况。它显示文件类型、哈希值、字节的随机程度（熵值）、可读字符串，并可解码 ARM64 指令。本应用不依赖任何外部库，并通过“读取”“修改”“写入”开关让您掌控每一步操作。",
        "Only analyse software you own or have written permission to analyse. Examining someone else's software without permission can break the law or the licence terms.":
            "请仅分析您拥有或已获得书面许可分析的软件。未经许可检查他人的软件可能违法，或违反许可协议。",
        "Navigation: the four tabs along the bottom are Triage (file summary), Hex & ARM64 (hex dump, strings and decoder), Audit Log (every allowed or blocked action) and Settings. Tap a tab to open it. Notices slide in above the tab bar; tap × to close one.":
            "导航：底部的四个标签页依次为“初步分析”（文件概要）、“十六进制与 ARM64”（十六进制转储、字符串和解码器）、“审计日志”（每一次允许或阻止的操作）和“设置”。点按标签即可打开。提示会在标签栏上方滑入；点按 × 可关闭。",
        "Triage buttons: Import opens the file picker. Paste hex reads hex text from the clipboard. Paste file reads a file copied to the clipboard. Report exports a triage report, which needs Write switched on.":
            "“初步分析”按钮：“导入”打开文件选择器。“粘贴十六进制”从剪贴板读取十六进制文本。“粘贴文件”读取剪贴板中的文件。“报告”导出初步分析报告，需要打开“写入”开关。",
        "Uploading files: (1) In the Files app, open the file, tap Share or the share icon, then choose BinaryBino. (2) AirDrop: send the file from a Mac or iPhone, then choose BinaryBino from the Open In or Share list. (3) Web downloads: save the download to Files, then open it with BinaryBino.":
            "上传文件：(1) 在“文件”App 中打开文件，点按“共享”或分享图标，然后选择 BinaryBino。(2) 隔空投送（AirDrop）：从 Mac 或 iPhone 发送文件，然后在“打开方式”或共享列表中选择 BinaryBino。(3) 网页下载：先将下载内容保存到“文件”，再用 BinaryBino 打开。",
        "Compressed files: a ZIP or gzip archive is unpacked and only the binary inside it is used. Plain text and images are refused, because this app only analyses binaries.":
            "压缩文件：ZIP 或 gzip 压缩包会被解压，只使用其中的二进制文件。纯文本和图片会被拒绝，因为本应用只分析二进制文件。",
        "Permissions: the Read, Modify and Write switches are in Settings. When a switch is off, the matching action is blocked and recorded in the Audit Log as BLOCK.":
            "权限：“读取”“修改”“写入”开关位于“设置”中。开关关闭时，对应操作会被阻止，并在“审计日志”中记录为 BLOCK。",
        "Zoom and text: pinch with two fingers, or use the Zoom and Text size sliders in Settings. Buttons stay tappable at every zoom level.":
            "缩放与文字：用双指捏合屏幕，或使用“设置”中的“缩放”和“文字大小”滑块。任何缩放比例下按钮都可以点按。",
        "A Share Extension, so BinaryBino appears directly in other apps' Share sheets.":
            "加入共享扩展，让 BinaryBino 直接出现在其他 App 的共享菜单中。",
        "A recent-files list, so you can reopen a sample without importing it again.":
            "加入最近文件列表，无需重新导入即可再次打开样本。",
        "Search inside the hex view and the strings list.":
            "在十六进制视图和字符串列表中加入搜索。",
        "A side-by-side hex and decoder layout on iPad.":
            "在 iPad 上提供十六进制与解码器并排显示的布局。",
        "Export bookmarks and notes as a JSON file.":
            "将书签和备注导出为 JSON 文件。",
        "Clearer messages for unsupported files, with the reason and a suggested next step.":
            "对不支持的文件给出更清楚的提示，说明原因并建议下一步操作。",
    ]
}

/// Returns the text to show for an English key in the active language.
/// - Parameter key: the English text, exactly as written in the source code.
/// - Returns: the Chinese translation when Chinese is active and a translation exists; otherwise the key itself.
func L(_ key: String) -> String {
    // English (or a missing translation) returns the key itself, so nothing ever shows up blank.
    guard Localizer.language == .chineseSimplified else { return key }
    // Look the key up; fall back to English if a translation is missing.
    return Localizer.chinese[key] ?? key
}
