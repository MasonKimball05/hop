import CoreGraphics

/// Where a window goes: halves, quarters, thirds, maximized, centered, the next display,
/// or back where it was. The arithmetic only; Hop moves the window through
/// Accessibility.
///
/// Every rectangle here is in Accessibility's coordinates: points from the top left of
/// the main display, y growing downward. `flip` converts the screen frames AppKit
/// gives (origin at the bottom left of the main display, y growing upward).
public enum WindowLayout: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, almostMaximize, center
    case nextDisplay, restore

    public var name: String {
        switch self {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .topHalf: "Top Half"
        case .bottomHalf: "Bottom Half"
        case .topLeft: "Top Left Quarter"
        case .topRight: "Top Right Quarter"
        case .bottomLeft: "Bottom Left Quarter"
        case .bottomRight: "Bottom Right Quarter"
        case .leftThird: "Left Third"
        case .centerThird: "Center Third"
        case .rightThird: "Right Third"
        case .leftTwoThirds: "Left Two Thirds"
        case .rightTwoThirds: "Right Two Thirds"
        case .maximize: "Maximize Window"
        case .almostMaximize: "Almost Maximize Window"
        case .center: "Center Window"
        case .nextDisplay: "Move Window to Next Display"
        case .restore: "Restore Window"
        }
    }

    public var symbol: String {
        switch self {
        case .leftHalf: "rectangle.lefthalf.filled"
        case .rightHalf: "rectangle.righthalf.filled"
        case .topHalf: "rectangle.tophalf.filled"
        case .bottomHalf: "rectangle.bottomhalf.filled"
        case .topLeft: "rectangle.inset.topleft.filled"
        case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"
        case .bottomRight: "rectangle.inset.bottomright.filled"
        case .leftThird: "rectangle.leadingthird.inset.filled"
        case .centerThird: "rectangle.center.inset.filled"
        case .rightThird: "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds, .rightTwoThirds: "rectangle.split.3x1.fill"
        case .maximize: "arrow.up.left.and.arrow.down.right"
        case .almostMaximize: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .center: "dot.square"
        case .nextDisplay: "display.2"
        case .restore: "arrow.uturn.backward"
        }
    }

    public var subtitle: String {
        switch self {
        case .nextDisplay: "Same place and size, on the next screen"
        case .restore: "Back to where it was before Hop last moved it"
        case .almostMaximize: "Nearly the whole screen, centered, with a margin"
        case .center: "Same size, in the middle of the screen"
        default: "Moves and resizes the window you were using"
        }
    }

    /// The new frame on the screen whose usable area (without the menu bar and Dock) is
    /// `visible`, for a window now at `current`. Nil for `nextDisplay` and `restore`,
    /// which need more than one screen's worth of knowledge.
    public func frame(in visible: CGRect, current: CGRect) -> CGRect? {
        let x = visible.minX, y = visible.minY, w = visible.width, h = visible.height
        func part(_ fx: CGFloat, _ fy: CGFloat, _ fw: CGFloat, _ fh: CGFloat) -> CGRect {
            CGRect(x: x + w * fx, y: y + h * fy, width: w * fw, height: h * fh).integral
        }
        switch self {
        case .leftHalf: return part(0, 0, 0.5, 1)
        case .rightHalf: return part(0.5, 0, 0.5, 1)
        case .topHalf: return part(0, 0, 1, 0.5)
        case .bottomHalf: return part(0, 0.5, 1, 0.5)
        case .topLeft: return part(0, 0, 0.5, 0.5)
        case .topRight: return part(0.5, 0, 0.5, 0.5)
        case .bottomLeft: return part(0, 0.5, 0.5, 0.5)
        case .bottomRight: return part(0.5, 0.5, 0.5, 0.5)
        case .leftThird: return part(0, 0, 1.0 / 3, 1)
        case .centerThird: return part(1.0 / 3, 0, 1.0 / 3, 1)
        case .rightThird: return part(2.0 / 3, 0, 1.0 / 3, 1)
        case .leftTwoThirds: return part(0, 0, 2.0 / 3, 1)
        case .rightTwoThirds: return part(1.0 / 3, 0, 2.0 / 3, 1)
        case .maximize: return visible.integral
        case .almostMaximize: return part(0.05, 0.05, 0.9, 0.9)
        case .center:
            let size = CGSize(width: min(current.width, w), height: min(current.height, h))
            return CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                          width: size.width, height: size.height).integral
        case .nextDisplay, .restore:
            return nil
        }
    }

    /// The same place and size, relative to the screen, moved from one screen's usable
    /// area to another's, kept within it.
    public static func move(_ frame: CGRect, from: CGRect, to: CGRect) -> CGRect {
        let sx = to.width / from.width, sy = to.height / from.height
        var moved = CGRect(x: to.minX + (frame.minX - from.minX) * sx, y: to.minY + (frame.minY - from.minY) * sy,
                           width: frame.width * sx, height: frame.height * sy)
        moved.size.width = min(moved.width, to.width)
        moved.size.height = min(moved.height, to.height)
        moved.origin.x = min(max(moved.minX, to.minX), to.maxX - moved.width)
        moved.origin.y = min(max(moved.minY, to.minY), to.maxY - moved.height)
        return moved.integral
    }

    /// Converts between AppKit's screen coordinates and Accessibility's (the same
    /// conversion works both ways). `mainHeight` is the main display's full height.
    public static func flip(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Of `screens`, the index of the one holding most of `frame` (the first if none).
    public static func screen(holding frame: CGRect, among screens: [CGRect]) -> Int {
        let areas = screens.map { screen -> CGFloat in
            let overlap = screen.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 else { return 0 }
        return best
    }
}
