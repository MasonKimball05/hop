import SwiftUI

/// Hop's colour themes, picked in Settings ▸ Appearance. Each tints the launcher's and
/// Ask window's glass with a soft gradient and sets the colour used for the selected
/// row, mode titles, tags, Claude's send button and your messages. Default keeps the
/// plain glass and follows the Mac's accent colour.
enum Theme: String, CaseIterable, Identifiable {
    case standard = "default", sunset, ocean, forest, grape, rose, midnight, custom

    static let key = "theme"
    /// The custom theme's colours, as CustomTheme writes them.
    static let customKey = "theme.custom"

    /// The ready-made themes, without Custom (your own ones are listed after them).
    static var builtIn: [Theme] { allCases.filter { $0 != .custom } }

    var id: String { rawValue }

    /// The one chosen in Settings.
    static var current: Theme { Theme(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .standard }

    var name: String {
        switch self {
        case .standard: "Default"
        case .sunset: "Sunset"
        case .ocean: "Ocean"
        case .forest: "Forest"
        case .grape: "Grape"
        case .rose: "Rose"
        case .midnight: "Midnight"
        case .custom: "Custom"
        }
    }

    /// Selection, titles, tags, the send button and your messages.
    var accent: Color {
        switch self {
        case .standard: .accentColor
        case .sunset: Color(red: 1.00, green: 0.45, blue: 0.30)
        case .ocean: Color(red: 0.16, green: 0.55, blue: 1.00)
        case .forest: Color(red: 0.18, green: 0.72, blue: 0.45)
        case .grape: Color(red: 0.60, green: 0.38, blue: 1.00)
        case .rose: Color(red: 1.00, green: 0.33, blue: 0.55)
        case .midnight: Color(red: 0.45, green: 0.52, blue: 1.00)
        case .custom: CustomTheme.current.accent
        }
    }

    /// The accent behind text: a little deeper, so white reads on it.
    var accentFill: Color { self == .standard ? accent : accent.mix(with: .black, by: 0.15) }

    /// Text on `accentFill`: white, unless a custom accent is too pale for it.
    var onAccent: Color {
        guard let fill = NSColor(accentFill).usingColorSpace(.sRGB) else { return .white }
        let brightness = 0.299 * fill.redComponent + 0.587 * fill.greenComponent + 0.114 * fill.blueComponent
        return brightness > 0.7 ? .black : .white
    }

    /// The gradient laid softly over the glass, top left to bottom right; none for Default.
    var gradient: [Color] {
        switch self {
        case .standard: []
        case .sunset: [Color(red: 1.00, green: 0.62, blue: 0.20), Color(red: 0.96, green: 0.26, blue: 0.47)]
        case .ocean: [Color(red: 0.10, green: 0.62, blue: 1.00), Color(red: 0.10, green: 0.80, blue: 0.75)]
        case .forest: [Color(red: 0.20, green: 0.75, blue: 0.40), Color(red: 0.05, green: 0.55, blue: 0.55)]
        case .grape: [Color(red: 0.69, green: 0.45, blue: 1.00), Color(red: 0.36, green: 0.27, blue: 0.93)]
        case .rose: [Color(red: 1.00, green: 0.45, blue: 0.62), Color(red: 0.90, green: 0.25, blue: 0.45)]
        case .midnight: [Color(red: 0.10, green: 0.12, blue: 0.35), Color(red: 0.25, green: 0.15, blue: 0.45)]
        case .custom: [CustomTheme.current.start, CustomTheme.current.end]
        }
    }

    /// How strongly the gradient shows over clear glass, and over a solid background:
    /// enough to colour the panel, not so much that text gets hard to read. Over a solid
    /// background it's stronger, so the theme still reads. Midnight is a dark theme, so
    /// it goes deeper, all the way to its own colours when solid.
    private var gradientOpacity: (glass: Double, solid: Double) {
        isDark ? (0.55, 1.0) : (0.22, 0.32)
    }

    /// Midnight (and a custom theme set to) is dark whatever the Mac's appearance, so
    /// text stays readable on it.
    var colorScheme: ColorScheme? { isDark ? .dark : nil }

    private var isDark: Bool { self == .midnight || (self == .custom && CustomTheme.current.dark) }

    /// Command tiles without a colour of their own.
    var tile: Color {
        switch self {
        case .standard: Color(white: 0.48)
        default: accent.mix(with: .gray, by: 0.35)
        }
    }

    /// What goes behind a window's content, over its glass: the window's own background
    /// colour, as solid as Settings ▸ Appearance ▸ Glass asks (0 is clear glass, 1 hides
    /// it completely), with the theme's gradient on top.
    func backdrop(solidity: Double) -> some View {
        let s = min(max(solidity, 0), 1)
        let strength = gradientOpacity.glass + (gradientOpacity.solid - gradientOpacity.glass) * s
        return ZStack {
            Color(nsColor: .windowBackgroundColor).opacity(s)
            if !gradient.isEmpty {
                LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(strength)
            }
        }
    }
}

/// The colours of the Custom theme, chosen in Settings ▸ General: the two ends of its
/// gradient, the highlight colour, and whether it's always dark. Kept in one string
/// ("#RRGGBB,#RRGGBB,#RRGGBB,dark") under `Theme.customKey`.
struct CustomTheme: Equatable {
    var start: Color
    var end: Color
    var accent: Color
    var dark: Bool

    static let starter = CustomTheme(start: Color(red: 0.95, green: 0.55, blue: 0.20), end: Color(red: 0.55, green: 0.30, blue: 0.95),
                                     accent: Color(red: 0.85, green: 0.40, blue: 0.70), dark: false)

    static var current: CustomTheme { CustomTheme(UserDefaults.standard.string(forKey: Theme.customKey) ?? "") ?? starter }

    init(start: Color, end: Color, accent: Color, dark: Bool) {
        self.start = start
        self.end = end
        self.accent = accent
        self.dark = dark
    }

    init?(_ text: String) {
        let parts = text.split(separator: ",").map(String.init)
        guard parts.count == 4, let a = Self.color(parts[0]), let b = Self.color(parts[1]), let c = Self.color(parts[2]) else { return nil }
        self.init(start: a, end: b, accent: c, dark: parts[3] == "dark")
    }

    var text: String { [Self.hex(start), Self.hex(end), Self.hex(accent), dark ? "dark" : "light"].joined(separator: ",") }

    static func hex(_ color: Color) -> String {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .gray
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    static func color(_ hex: String) -> Color? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        return Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

/// A custom theme you've named and saved. Choosing one copies its colours to
/// `Theme.customKey`, which is what the windows draw with; editing it saves back here.
struct CustomPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// CustomTheme's text form.
    var colors: String

    var theme: CustomTheme { CustomTheme(colors) ?? .starter }
}

/// Your saved custom themes, in the order made, under "theme.presets"; and which one
/// is chosen, under "theme.preset".
enum CustomPresets {
    static let key = "theme.presets"
    static let activeKey = "theme.preset"

    /// The saved ones. Someone who made a custom theme before they could be named finds
    /// it here as "My Theme".
    static func load(from defaults: UserDefaults = .standard) -> [CustomPreset] {
        if let data = defaults.data(forKey: key), let presets = try? JSONDecoder().decode([CustomPreset].self, from: data) {
            return presets
        }
        guard let colors = defaults.string(forKey: Theme.customKey), CustomTheme(colors) != nil else { return [] }
        return [CustomPreset(name: "My Theme", colors: colors)]
    }

    static func save(_ presets: [CustomPreset], to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: key) }
    }

    /// "Theme 2", or the next number not taken.
    static func newName(among presets: [CustomPreset]) -> String {
        let names = Set(presets.map(\.name))
        return (1...).lazy.map { "Theme \($0)" }.first { !names.contains($0) }!
    }
}

/// How see-through Hop's glass is, from 0 (clear, the default) to 1 (solid).
enum Glassiness {
    static let key = "glassSolidity"
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme.standard
}

extension EnvironmentValues {
    /// The theme views draw with; set at the top of each window.
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension View {
    /// Applies `theme` to this window's content: the environment value its views read,
    /// and Midnight's dark appearance.
    func themed(_ theme: Theme) -> some View {
        modifier(Themed(theme: theme))
    }
}

/// Sets the colour scheme in the environment rather than with `preferredColorScheme`,
/// which doesn't reach SwiftUI content hosted in Hop's AppKit panels.
private struct Themed: ViewModifier {
    let theme: Theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .environment(\.theme, theme)
            .environment(\.colorScheme, theme.colorScheme ?? scheme)
    }
}
