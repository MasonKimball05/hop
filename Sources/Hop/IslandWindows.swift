import AppKit
import HopCore
import SwiftUI

/// Places to put the window you're using.
struct IslandWindows: View {
    let model: IslandModel
    @State private var bindings = Bindings.load()

    static let rows: [[WindowLayout]] = [
        [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .maximize],
        [.topLeft, .topRight, .bottomLeft, .bottomRight, .almostMaximize],
        [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds],
        [.center, .nextDisplay, .restore],
    ]

    var body: some View {
        VStack(spacing: Island.cardGap) {
            ForEach(Self.rows, id: \.self) { row in
                HStack(spacing: Island.cardGap) {
                    // The island never takes the front app's place, so it's that one's window.
                    ForEach(row, id: \.self) { layout in IslandLayoutTile(layout: layout, shortcut: bindings.shortcut(for: "sys:" + layout.name)?.display) { WindowMover.apply(layout) } }
                }
            }
        }
        .frame(height: Island.windowsHeight)
    }
}

private struct IslandLayoutTile: View {
    let layout: WindowLayout
    let shortcut: String?
    let act: () -> Void
    @State private var isPointed = false
    @Environment(\.theme) private var theme

    private var title: String {
        switch layout {
        case .leftHalf: "Left"
        case .rightHalf: "Right"
        case .topHalf: "Top"
        case .bottomHalf: "Bottom"
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        case .leftThird: "Left \u{2153}"
        case .centerThird: "Center \u{2153}"
        case .rightThird: "Right \u{2153}"
        case .leftTwoThirds: "Left \u{2154}"
        case .rightTwoThirds: "Right \u{2154}"
        case .maximize: "Fill"
        case .almostMaximize: "Nearly Fill"
        case .center: "Center"
        case .nextDisplay: "Next Display"
        case .restore: "Put Back"
        }
    }

    var body: some View {
        Button(action: act) {
            VStack(spacing: 4) {
                picture.frame(width: 27, height: 18).foregroundStyle(isPointed ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.primary.opacity(0.85)))
                Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(isPointed ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
                if let shortcut { Text(shortcut).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(isPointed ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isPointed = $0 }
        .help(layout.name)
        .accessibilityLabel(layout.name)
    }

    /// A screen with the part the window goes to filled in.
    @ViewBuilder private var picture: some View {
        let screen = CGRect(x: 0, y: 0, width: 2300, height: 1400)
        if let part = layout.frame(in: screen, current: CGRect(x: 0, y: 0, width: 1200, height: 750)) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3.5).strokeBorder(lineWidth: 1.2)
                RoundedRectangle(cornerRadius: 1.5)
                    .frame(width: part.width / 100 - 1, height: part.height / 100 - 1)
                    .offset(x: 2.5 + part.minX / 100, y: 2.5 + part.minY / 100)
            }
        } else { Image(systemName: layout.symbol).font(.system(size: 14, weight: .medium)) }
    }
}
