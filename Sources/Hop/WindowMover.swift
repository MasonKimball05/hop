import AppKit
import ApplicationServices
import HopCore

/// Moves and resizes the frontmost app's window through Accessibility, for the window
/// layout commands ("Left Half", "Maximize Window"...). Needs the same Accessibility
/// permission as Paste into App.
@MainActor
enum WindowMover {
    /// The last window Hop moved and where it was before, for Restore Window.
    private static var previous: (window: AXUIElement, frame: CGRect)?

    static func apply(_ layout: WindowLayout) {
        guard Paster.isAllowed else {
            Paster.requestPermission()
            Toast.show("Window layouts need Accessibility: allow Hop in Privacy & Security", symbol: "hand.raised")
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            Toast.show("No window to move: switch to the app first", symbol: "macwindow")
            return
        }
        guard let window = focusedWindow(of: app.processIdentifier), let current = frame(of: window) else {
            Toast.show("\(app.localizedName ?? "That app") has no window Hop can move", symbol: "macwindow")
            return
        }

        let target: CGRect?
        if layout == .restore {
            guard let previous, CFEqual(previous.window, window) else {
                Toast.show("Nothing to restore: Hop hasn\u{2019}t moved this window", symbol: "arrow.uturn.backward")
                return
            }
            target = previous.frame
        } else {
            let screens = usableFrames()
            guard !screens.isEmpty else { return }
            let here = WindowLayout.screen(holding: current, among: screens)
            if layout == .nextDisplay {
                guard screens.count > 1 else {
                    Toast.show("Only one display is connected", symbol: "display")
                    return
                }
                target = WindowLayout.move(current, from: screens[here], to: screens[(here + 1) % screens.count])
            } else {
                target = layout.frame(in: screens[here], current: current)
            }
        }
        guard let target else { return }
        previous = (window, current)
        set(window, to: target)
    }

    /// Every screen's usable area (without the menu bar and Dock), in Accessibility's
    /// coordinates.
    private static func usableFrames() -> [CGRect] {
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return [] }
        return NSScreen.screens.map { WindowLayout.flip($0.visibleFrame, mainHeight: mainHeight) }
    }

    private static func focusedWindow(of pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success,
               let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
                return (value as! AXUIElement)
            }
        }
        return nil
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var position = CGPoint.zero, size = CGSize.zero
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &value) == .success, let value,
              AXValueGetValue(value as! AXValue, .cgPoint, &position) else { return nil }
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success, let sizeValue,
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }

    /// Size, then position, then size again: an app may refuse a size that doesn't fit
    /// where the window is now, and accept it once the window has moved.
    private static func set(_ window: AXUIElement, to frame: CGRect) {
        var size = frame.size, origin = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size), let positionValue = AXValueCreate(.cgPoint, &origin) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
    }
}
