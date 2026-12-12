import SwiftUI

// Hover and selection in Hop's lists and toolbars: a pane of Liquid Glass under the
// row or button, not a flat blue fill. Hovering shows clear glass; the keyboard
// selection is the same glass tinted with the accent color, so the two can be told
// apart when the pointer rests on one row and the arrows have moved to another.

extension View {
    /// Glass behind a list row while it's hovered or selected. Hover is only a look:
    /// it never moves the selection, so Return always does what the footer says.
    func rowHighlight(selected: Bool, hovered: Bool, cornerRadius: CGFloat = 8) -> some View {
        modifier(RowHighlight(selected: selected, hovered: hovered, cornerRadius: cornerRadius))
    }
}

private struct RowHighlight: ViewModifier {
    let selected: Bool
    let hovered: Bool
    let cornerRadius: CGFloat
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            // The glass is a separate view that exists only while the row is hovered or
            // selected. Glass, shadows and effects set to "off" on every row still cost
            // a pass per row each frame, which made long lists stutter when scrolled.
            .background {
                if selected || hovered {
                    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    // Over the panel there's little for glass to bend, so a hovered row
                    // is also lit a little and lifted, to read at a glance.
                    Color.clear
                        .glassEffect(selected ? .regular.tint(theme.accent.opacity(theme == .standard ? 0.22 : 0.32)) : .regular.tint(.white.opacity(0.15)), in: shape)
                        .shadow(color: .black.opacity(selected ? 0 : 0.25), radius: 6, y: 2)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

/// A list row that tracks the pointer itself and highlights with `rowHighlight`.
struct HoverRow<Content: View>: View {
    var selected = false
    var cornerRadius: CGFloat = 8
    @ViewBuilder let content: Content
    @State private var hovered = false

    var body: some View {
        content
            .rowHighlight(selected: selected, hovered: hovered, cornerRadius: cornerRadius)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

/// Borderless toolbar buttons that pick up a glass capsule under the pointer.
struct HoverGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverGlassLabel(configuration: configuration)
    }
}

private struct HoverGlassLabel: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    var body: some View {
        configuration.label
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .glassEffect(isEnabled && (hovered || configuration.isPressed) ? .regular.interactive() : .identity, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(.capsule)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

extension ButtonStyle where Self == HoverGlassButtonStyle {
    static var hoverGlass: HoverGlassButtonStyle { HoverGlassButtonStyle() }
}

/// A symbol in white on a small tile of color, the way app icons sit in a list, so a
/// command reads as clearly as an app beside it.
struct IconTile: View {
    let symbol: String
    var color: Color = .gray
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
    }
}

/// A window's main button, in the theme's colour. Drawn here instead of with
/// `.glassProminent`, whose label stays black on a dark theme.
struct ThemedProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ThemedProminentLabel(configuration: configuration)
    }
}

private struct ThemedProminentLabel: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(theme.onAccent)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(theme.accentFill, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .contentShape(.capsule)
    }
}
