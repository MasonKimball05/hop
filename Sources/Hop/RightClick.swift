import AppKit
import SwiftUI

extension View {
    /// Right-click (or Control-click), with where it was in the window. SwiftUI only
    /// offers the system's own context menu for this.
    func onRightClick(_ clicked: @escaping (CGPoint) -> Void) -> some View {
        overlay(RightClickCatcher(clicked: clicked).accessibilityHidden(true))
    }
}

extension NSEvent {
    var isRightClick: Bool { type == .rightMouseDown || (type == .leftMouseDown && modifierFlags.contains(.control)) }

    /// Where it was from the window's top left, as SwiftUI's global space counts.
    @MainActor func point(in content: NSView) -> CGPoint {
        let point = content.convert(locationInWindow, from: nil)
        return CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y)
    }
}

private struct RightClickCatcher: NSViewRepresentable {
    let clicked: (CGPoint) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.clicked = clicked }

    /// Only there for right-clicks; every other click, drag and scroll goes to what's
    /// under it.
    final class Catcher: NSView {
        var clicked: (CGPoint) -> Void = { _ in }

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.isRightClick == true ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { report(event) }
        override func mouseDown(with event: NSEvent) { report(event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func report(_ event: NSEvent) {
            if let content = window?.contentView { clicked(event.point(in: content)) }
        }
    }
}

/// Puts the ⌘K list at `point`, moved in from the edges so all of it shows, or in the
/// bottom right corner when it was opened from the keyboard.
struct ActionPlacement: Layout {
    var point: CGPoint?
    static let margin: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let origin = Self.origin(for: view.sizeThatFits(.unspecified), at: point, in: bounds.size)
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    static func origin(for size: CGSize, at point: CGPoint?, in space: CGSize) -> CGPoint {
        let last = CGPoint(x: space.width - size.width - margin, y: space.height - size.height - margin)
        guard let point else { return last }
        return CGPoint(x: max(margin, min(point.x, last.x)), y: max(margin, min(point.y, last.y)))
    }
}
