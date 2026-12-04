// SettingsTests.swift
// Unit tests for the new Settings model (AppSettings), the translation lookup (L / Localizer) and the font and
// text-size mappings. Each test uses a private UserDefaults suite, so the app's real settings are never changed.

import XCTest        // Apple's test framework: XCTestCase and assertions.
import SwiftUI       // Needed for DynamicTypeSize and Font.Design used by the mappings.
import UIKit         // Needed to compare colours as UIColor values.
@testable import BinaryBino   // Gives access to AppSettings, Localizer, L(), FontChoice.

/// Tests for saved settings: defaults, clamping, persistence, reset, language switching and translations.
final class SettingsTests: XCTestCase {

    /// The private store used by every test in this class.
    private let suiteName = "BinaryBinoTests.settings"
    /// The UserDefaults object backed by `suiteName`.
    private var defaults: UserDefaults!

    /// Runs before each test: start with an empty private store and English as the active language.
    override func setUp() {
        super.setUp()
        // Create (or reopen) the private suite.
        defaults = UserDefaults(suiteName: suiteName)!
        // Remove anything saved by a previous test.
        defaults.removePersistentDomain(forName: suiteName)
        // Reset the global language so translations never leak between tests.
        Localizer.language = .english
        // Reset the global contrast flag too.
        Theme.highContrast = false
    }

    /// Runs after each test: clean the store and restore English.
    override func tearDown() {
        // Delete the private suite again.
        defaults.removePersistentDomain(forName: suiteName)
        // Put the global language back to English for the next test class.
        Localizer.language = .english
        Theme.highContrast = false
        super.tearDown()
    }

    // MARK: - Defaults

    /// A fresh store gives English, the standard font, the Large text size, zoom 100%, and every switch off.
    func testFreshSettingsUseDefaults() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.language, .english)
        XCTAssertEqual(settings.font, .standard)
        XCTAssertEqual(settings.textSizeIndex, AppSettings.defaultTextSizeIndex)
        XCTAssertEqual(settings.dynamicType, .large)
        XCTAssertEqual(settings.zoom, 1.0, accuracy: 0.0001)
        XCTAssertFalse(settings.boldText)
        XCTAssertFalse(settings.highContrast)
        XCTAssertFalse(settings.reduceMotion)
    }

    // MARK: - Clamping

    /// Zoom is kept between 80% and 160%, whatever value is set.
    func testZoomIsClamped() {
        let settings = AppSettings(defaults: defaults)
        settings.zoom = 5.0
        XCTAssertEqual(settings.zoom, AppSettings.zoomRange.upperBound, accuracy: 0.0001)
        settings.zoom = 0.1
        XCTAssertEqual(settings.zoom, AppSettings.zoomRange.lowerBound, accuracy: 0.0001)
    }

    /// The text-size index is kept inside the list of sizes.
    func testTextSizeIndexIsClamped() {
        let settings = AppSettings(defaults: defaults)
        settings.textSizeIndex = 99
        XCTAssertEqual(settings.textSizeIndex, AppSettings.textSizes.count - 1)
        settings.textSizeIndex = -4
        XCTAssertEqual(settings.textSizeIndex, 0)
    }

    /// The slider offers twelve sizes: the seven standard ones plus five accessibility sizes.
    func testTextSizeListHasTwelveSizes() {
        XCTAssertEqual(AppSettings.textSizes.count, 12)
        XCTAssertEqual(AppSettings.textSizes.last, .accessibility5)
    }

    // MARK: - Persistence

    /// Values saved by one instance are read back by a new instance on the same store (simulating a relaunch).
    func testSettingsPersistAcrossInstances() {
        // Change every value.
        let first = AppSettings(defaults: defaults)
        first.language = .chineseSimplified
        first.font = .monospaced
        first.textSizeIndex = 7
        first.zoom = 1.25
        first.boldText = true
        first.highContrast = true
        first.reduceMotion = true
        // Read them back from a new instance.
        let second = AppSettings(defaults: defaults)
        XCTAssertEqual(second.language, .chineseSimplified)
        XCTAssertEqual(second.font, .monospaced)
        XCTAssertEqual(second.textSizeIndex, 7)
        XCTAssertEqual(second.zoom, 1.25, accuracy: 0.0001)
        XCTAssertTrue(second.boldText)
        XCTAssertTrue(second.highContrast)
        XCTAssertTrue(second.reduceMotion)
    }

    /// Resetting puts every value back to its default and saves that.
    func testResetRestoresDefaults() {
        let settings = AppSettings(defaults: defaults)
        settings.language = .chineseSimplified
        settings.font = .serif
        settings.textSizeIndex = 0
        settings.zoom = 1.5
        settings.boldText = true
        settings.highContrast = true
        settings.reduceMotion = true
        settings.resetToDefaults()
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.language, .english)
        XCTAssertEqual(again.font, .standard)
        XCTAssertEqual(again.textSizeIndex, AppSettings.defaultTextSizeIndex)
        XCTAssertEqual(again.zoom, 1.0, accuracy: 0.0001)
        XCTAssertFalse(again.boldText)
        XCTAssertFalse(again.highContrast)
        XCTAssertFalse(again.reduceMotion)
    }

    /// An unknown saved language tag falls back to English instead of crashing.
    func testUnknownSavedLanguageFallsBackToEnglish() {
        defaults.set("xx-unknown", forKey: "settings.language")
        XCTAssertEqual(AppSettings(defaults: defaults).language, .english)
    }

    // MARK: - Language switch

    /// Choosing Chinese updates the global Localizer straight away, and choosing English restores it.
    func testLanguageChangeUpdatesLocalizer() {
        let settings = AppSettings(defaults: defaults)
        settings.language = .chineseSimplified
        XCTAssertEqual(Localizer.language, .chineseSimplified)
        settings.language = .english
        XCTAssertEqual(Localizer.language, .english)
    }

    /// Chinese is the second language and its tag is the standard simplified-Chinese code.
    func testLanguageTagsAndLabels() {
        XCTAssertEqual(AppLanguage.allCases.map { $0.rawValue }, ["en", "zh-Hans"])
        XCTAssertEqual(AppLanguage.chineseSimplified.label, "简体中文")
        XCTAssertEqual(AppLanguage.english.label, "English")
    }

    // MARK: - Translations

    /// In English, L() returns the key unchanged.
    func testEnglishReturnsKey() {
        Localizer.language = .english
        XCTAssertEqual(L("Triage"), "Triage")
        XCTAssertEqual(L("Settings"), "Settings")
    }

    /// In Chinese, L() returns the official Simplified Chinese text for each key used by the tabs and settings.
    func testChineseTranslatesTabsAndSettings() {
        Localizer.language = .chineseSimplified
        XCTAssertEqual(L("Triage"), "初步分析")
        XCTAssertEqual(L("Hex & ARM64"), "十六进制与 ARM64")
        XCTAssertEqual(L("Audit Log"), "审计日志")
        XCTAssertEqual(L("Settings"), "设置")
        XCTAssertEqual(L("Language"), "语言")
        XCTAssertEqual(L("Text size"), "文字大小")
        XCTAssertEqual(L("Zoom"), "缩放")
        XCTAssertEqual(L("Reset settings"), "恢复默认设置")
    }

    /// Every key in the table has a non-empty translation, and no translation is left as the English text.
    func testEveryChineseEntryIsTranslated() {
        for (english, chinese) in Localizer.chinese {
            XCTAssertFalse(chinese.isEmpty, "empty translation for \(english)")
            // Names like "UTF-16LE" and "ARM64" are the same in both languages, so only check longer phrases.
            if english.count > 12 {
                XCTAssertNotEqual(chinese, english, "missing translation for \(english)")
            }
        }
    }

    /// Every key that an accessible screen uses has a Chinese entry, so no label shows English by mistake.
    func testKeysUsedByScreensAreTranslated() {
        let keys = ["Triage", "Hex & ARM64", "Audit Log", "Settings", "Import", "Paste hex", "Paste file",
                    "Report", "Export", "Dismiss notice", "Permissions", "About", "Font", "Theme", "Zoom",
                    "Bold text", "High contrast", "Reduce motion", "Open iOS Settings", "No actions yet."]
        for key in keys {
            XCTAssertNotNil(Localizer.chinese[key], "no Chinese entry for \(key)")
        }
    }

    // MARK: - Font and text size mapping

    /// Each font choice maps to the matching SwiftUI design.
    func testFontChoiceMapsToDesign() {
        XCTAssertEqual(FontChoice.standard.design, .default)
        XCTAssertEqual(FontChoice.serif.design, .serif)
        XCTAssertEqual(FontChoice.rounded.design, .rounded)
        XCTAssertEqual(FontChoice.monospaced.design, .monospaced)
    }

    /// The high-contrast switch changes the border colour used by every card.
    func testHighContrastChangesHairline() {
        Theme.highContrast = false
        let normal = Theme.hairline
        Theme.highContrast = true
        XCTAssertNotEqual(UIColor(normal), UIColor(Theme.hairline))
    }
}
