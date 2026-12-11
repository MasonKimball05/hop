import AppKit
import SwiftUI

/// The floating search window. It's a non-activating panel, like Spotlight's:
/// it takes keyboard focus without making Hop the active app, so the app you
/// were using stays frontmost and a pasted clipboard item lands there.
final class LauncherPanel: NSPanel {
    static let size = NSSize(width: 720, height: 460)

    /// Called when the panel loses focus (a click elsewhere) so it can hide.
    var onResignKey: (() -> Void)?

    init<Content: View>(rootView: Content) {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        // No window shadow: macOS traces it as a rectangle around the glass, which shows
        // as square corners behind the rounded panel. The glass's own rim edges it.
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow

        let host = NSHostingView(rootView: rootView)
        host.frame = NSRect(origin: .zero, size: Self.size)
        contentView = host
    }

    // A borderless panel refuses keyboard focus unless told otherwise.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    /// Where it opens: "window", the display with the window you're working in (the
    /// default), or "pointer", the display with the mouse.
    static let screenKey = "launcher.screen"

    /// Centered horizontally on the chosen display, a little above middle.
    func show() {
        let followPointer = UserDefaults.standard.string(forKey: Self.screenKey) == "pointer"
        let screen = (followPointer ? nil : Self.screenWithFrontWindow()) ?? Self.screenWithPointer()
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(x: visible.midX - Self.size.width / 2,
                                 y: visible.maxY - Self.size.height - visible.height * 0.18)
            setFrameOrigin(origin)
        }
        makeKeyAndOrderFront(nil)
        stopBounce(in: contentView)
    }

    static func screenWithPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    /// The display holding most of the front app's frontmost window. Window bounds
    /// need no permission (only their titles would); nil if that app has no window.
    static func screenWithFrontWindow() -> NSScreen? {
        guard NSScreen.screens.count > 1, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let window = list.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict),
              let primary = NSScreen.screens.first else { return nil }
        // Window bounds count down from the top of the main display; screens count up.
        let frame = CGRect(x: bounds.minX, y: primary.frame.maxY - bounds.maxY, width: bounds.width, height: bounds.height)
        return NSScreen.screens.max { a, b in
            a.frame.intersection(frame).width * a.frame.intersection(frame).height
                < b.frame.intersection(frame).width * b.frame.intersection(frame).height
        }.flatMap { $0.frame.intersects(frame) ? $0 : nil }
    }

    /// No rubber band past the ends of the results: inside the panel it read as the
    /// list jumping back. SwiftUI has no setting for it on the Mac
    /// (`scrollBounceBehavior` only stops it for content that fits), so this sets it on
    /// the scroll view underneath, each time the panel opens.
    private func stopBounce(in view: NSView?) {
        guard let view else { return }
        if let scrollView = view as? NSScrollView {
            scrollView.verticalScrollElasticity = .none
            scrollView.horizontalScrollElasticity = .none
        }
        view.subviews.forEach(stopBounce)
    }
}
