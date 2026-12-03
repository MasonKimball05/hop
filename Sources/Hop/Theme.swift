import SwiftUI

/// Hop's colour themes, picked in Settings ▸ Appearance. Each tints the launcher's and
/// Ask window's glass with a soft gradient and sets the colour used for the selected
/// row, mode titles, tags, Claude's send button and your messages. Default keeps the
/// plain glass and follows the Mac's accent colour.
enum Theme: String, CaseIterable, Identifiable {
    case standard = "default", sunset, ocean, forest, grape, rose, midnight

    static let key = "theme"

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
        }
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
        }
    }

    /// How strongly the gradient shows over clear glass, and over a solid background:
    /// enough to colour the panel, not so much that text gets hard to read. Over a solid
    /// background it's stronger, so the theme still reads. Midnight is a dark theme, so
    /// it goes deeper, all the way to its own colours when solid.
    private var gradientOpacity: (glass: Double, solid: Double) {
        self == .midnight ? (0.55, 1.0) : (0.22, 0.32)
    }

    /// Midnight is dark whatever the Mac's appearance, so text stays readable on it.
    var colorScheme: ColorScheme? { self == .midnight ? .dark : nil }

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
