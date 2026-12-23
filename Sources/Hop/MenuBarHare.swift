import AppKit

/// The hare in the menu bar. Its color is in the image itself: macOS draws the menu bar and
/// can leave out a button's tint, which turned a blue hare black.
enum MenuBarHare {
    /// Small, at its top right.
    enum Mark { case ring, dot }

    /// Without a color, it follows the menu bar's light or dark look.
    static func image(isFilled: Bool = false, mark: Mark? = nil, color: NSColor? = nil) -> NSImage {
        let plain = NSImage(systemSymbolName: isFilled ? "hare.fill" : "hare", accessibilityDescription: "Hop")!
        let hare = color.flatMap { plain.withSymbolConfiguration(.init(paletteColors: [$0])) } ?? plain
        hare.isTemplate = color == nil
        guard let mark else { return hare }
        let diameter: CGFloat = 6
        let size = NSSize(width: hare.size.width + 2, height: max(hare.size.height, 15))
        let marked = NSImage(size: size, flipped: false) { rect in
            hare.draw(in: NSRect(x: 0, y: (rect.height - hare.size.height) / 2, width: hare.size.width, height: hare.size.height))
            // Cut out of the hare, so it reads clearly.
            let spot = NSRect(x: rect.maxX - diameter, y: rect.maxY - diameter, width: diameter, height: diameter)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: spot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            (color ?? .black).set()
            switch mark {
            case .dot: NSBezierPath(ovalIn: spot).fill()
            case .ring:
                let ring = NSBezierPath(ovalIn: spot.insetBy(dx: 0.75, dy: 0.75))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            return true
        }
        marked.isTemplate = color == nil
        marked.accessibilityDescription = "Hop"
        return marked
    }
}
