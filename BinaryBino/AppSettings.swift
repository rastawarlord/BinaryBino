// AppSettings.swift
// Display, language and accessibility choices. Every value is saved in UserDefaults so it survives relaunches.
// Views read these values, and ContentView applies them to the whole app (font design, text size, zoom, motion, contrast).

import SwiftUI   // Provides Observation-friendly types, Font.Design and DynamicTypeSize.

/// The font families the user can pick for the whole app. Stored as a raw string.
enum FontChoice: String, CaseIterable, Identifiable {
    /// The system font (San Francisco), the iOS default.
    case standard
    /// A serif design, easier to read for some people.
    case serif
    /// A rounded design, softer letter shapes.
    case rounded
    /// A fixed-width design, like a terminal.
    case monospaced

    /// Identifier for SwiftUI pickers.
    var id: String { rawValue }

    /// The matching SwiftUI font design.
    var design: Font.Design {
        // Map each choice to the SwiftUI design of the same meaning.
        switch self {
        case .standard: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        }
    }

    /// The name shown in the picker (translated through L).
    var label: String {
        // Each case returns the English key; L() swaps in the Chinese text when that language is active.
        switch self {
        case .standard: return L("Default")
        case .serif: return L("Serif")
        case .rounded: return L("Rounded")
        case .monospaced: return L("Monospaced")
        }
    }
}

/// The saved settings. Marked @Observable so SwiftUI redraws any view that reads a value when it changes.
@Observable
final class AppSettings {
    /// Where the values are saved. Injectable so unit tests can use a private store.
    private let defaults: UserDefaults

    /// The UserDefaults keys, kept in one place so they are easy to find.
    private enum Keys {
        /// Language tag, for example "en" or "zh-Hans".
        static let language = "settings.language"
        /// Font choice raw value.
        static let font = "settings.fontDesign"
        /// Index into `textSizes`.
        static let textSize = "settings.textSizeIndex"
        /// Layout zoom factor.
        static let zoom = "settings.zoom"
        /// Bold text on or off.
        static let bold = "settings.boldText"
        /// High contrast on or off.
        static let contrast = "settings.highContrast"
        /// Reduce motion on or off.
        static let motion = "settings.reduceMotion"
        /// Whether the user chose a text size (otherwise the system Dynamic Type size applies).
        static let customText = "settings.customTextSize"
    }

    /// The text sizes the slider can pick, smallest first. Accessibility sizes are the largest iOS offers.
    static let textSizes: [DynamicTypeSize] = [
        .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
        .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5,
    ]

    /// The default text size is `.large`, which is index 3 in the list above (iOS's standard size).
    static let defaultTextSizeIndex = 3

    /// The allowed zoom range: 80% to 160%.
    static let zoomRange: ClosedRange<Double> = 0.8...1.6

    /// The active language. Writing it also updates `Localizer`, so the next redraw shows the new language.
    var language: AppLanguage {
        // Save every change, and push it into the translation lookup.
        didSet {
            defaults.set(language.rawValue, forKey: Keys.language)
            Localizer.language = language
        }
    }

    /// The font family for the whole app.
    var font: FontChoice {
        // Save every change.
        didSet { defaults.set(font.rawValue, forKey: Keys.font) }
    }

    /// Position in `textSizes`. Clamped to the valid range when set.
    var textSizeIndex: Int {
        // Read the stored position.
        get { storedTextSizeIndex }
        // Clamp the new value into the list, store it, and save it.
        set {
            storedTextSizeIndex = min(max(newValue, 0), Self.textSizes.count - 1)
            defaults.set(storedTextSizeIndex, forKey: Keys.textSize)
            // Moving the slider means the user chose a size, so it overrides the system size.
            customTextSize = true
        }
    }

    /// Backing storage for `textSizeIndex`. Kept separate so the setter never reassigns itself (that recursed under @Observable).
    private var storedTextSizeIndex: Int = AppSettings.defaultTextSizeIndex

    /// True once the user moves the text-size slider. When false, the system (Dynamic Type) size is used.
    var customTextSize: Bool {
        // Save every change.
        didSet { defaults.set(customTextSize, forKey: Keys.customText) }
    }

    /// Whole-layout zoom factor, 1.0 means normal size.
    var zoom: Double {
        // Read the stored zoom.
        get { storedZoom }
        // Clamp into the allowed range, store it, and save it.
        set {
            storedZoom = min(max(newValue, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
            defaults.set(storedZoom, forKey: Keys.zoom)
        }
    }

    /// Backing storage for `zoom`; the setter above never reassigns itself (that recursed under @Observable).
    private var storedZoom: Double = 1.0

    /// Makes every text style bold (the iOS "Bold Text" look) when on.
    var boldText: Bool {
        // Save every change.
        didSet { defaults.set(boldText, forKey: Keys.bold) }
    }

    /// Makes borders and text colours stronger when on, for low-vision users.
    var highContrast: Bool {
        // Save every change.
        didSet {
            defaults.set(highContrast, forKey: Keys.contrast)
            // Tell the colour theme so borders update.
            Theme.highContrast = highContrast
        }
    }

    /// Turns off the app's own animations when on (the sliding notice banner, for example).
    var reduceMotion: Bool {
        // Save every change.
        didSet { defaults.set(reduceMotion, forKey: Keys.motion) }
    }

    /// The SwiftUI text size for the current slider position.
    var dynamicType: DynamicTypeSize {
        // Read the size at the saved index.
        Self.textSizes[textSizeIndex]
    }

    /// Creates the settings, loading each saved value or using the default.
    /// - Parameter defaults: the store to read and write. The app uses `.standard`; tests pass a private suite.
    init(defaults: UserDefaults = .standard) {
        // Keep the store for later writes.
        self.defaults = defaults
        // Language: fall back to English when nothing (or an unknown tag) is saved.
        let savedLanguage = AppLanguage(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .english
        language = savedLanguage
        // Tell the translation lookup which language is active right away.
        Localizer.language = savedLanguage
        // Font: fall back to the standard design.
        font = FontChoice(rawValue: defaults.string(forKey: Keys.font) ?? "") ?? .standard
        // Text size: only use a saved number if one was stored (integer(forKey:) returns 0 when missing).
        storedTextSizeIndex = defaults.object(forKey: Keys.textSize) == nil ? Self.defaultTextSizeIndex : min(max(defaults.integer(forKey: Keys.textSize), 0), Self.textSizes.count - 1)
        // Zoom: same missing-value check, default 1.0, clamped into range.
        storedZoom = defaults.object(forKey: Keys.zoom) == nil ? 1.0 : min(max(defaults.double(forKey: Keys.zoom), Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        // Accessibility switches default to off.
        boldText = defaults.bool(forKey: Keys.bold)
        let savedContrast = defaults.bool(forKey: Keys.contrast)
        highContrast = savedContrast
        // Apply the saved high-contrast choice to the theme right away (uses the saved value, not self, during init).
        Theme.highContrast = savedContrast
        reduceMotion = defaults.bool(forKey: Keys.motion)
        // Saved text-size override flag (false unless the user moved the slider).
        customTextSize = defaults.bool(forKey: Keys.customText)
    }

    /// Puts every setting back to its default and saves that.
    func resetToDefaults() {
        // Each assignment runs its didSet, which saves the new value.
        language = .english
        font = .standard
        textSizeIndex = Self.defaultTextSizeIndex
        // Back to the system text size.
        customTextSize = false
        zoom = 1.0
        boldText = false
        highContrast = false
        reduceMotion = false
    }
}

/// Applies the chosen text size only when the user set one; otherwise the system Dynamic Type size is kept.
struct TextSizeModifier: ViewModifier {
    /// The settings that say whether a custom size is set and which one.
    let settings: AppSettings

    /// Returns the content with the custom size applied, or unchanged when the system size should be used.
    func body(content: Content) -> some View {
        // Only override when the user has moved the text-size slider.
        if settings.customTextSize {
            content.dynamicTypeSize(settings.dynamicType)
        } else {
            content
        }
    }
}
