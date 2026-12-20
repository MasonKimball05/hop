import AppKit
import HopCore

/// Keeps up with how much of the menu bar is free beside the notch, so the island never
/// covers a menu or an icon there. Their places come from Accessibility, the only way to
/// see other apps' icons; without it, the island keeps off the icons' side and shows only a symbol.
@MainActor
final class MenuBarRoom {
    var changed: (Island.Sides) -> Void = { _ in }
    /// Nothing is looked at while it isn't.
    var isNeeded = false { didSet { if isNeeded, !oldValue { look(after: 0) } } }

    private var notch = CGRect.zero
    /// Across the screen, and how far down its top is, as Accessibility counts.
    private var across = 0.0...1.0, top = 0.0
    private var room: Island.Sides?
    /// The apps with icons there. Asking every app takes a second or two, so that's only
    /// done when one opens or quits.
    private var withIcons: Set<pid_t> = []
    private var looking: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private static let between: Duration = .seconds(15)

    func watch(_ notch: CGRect, on screen: NSScreen) {
        self.notch = notch
        across = screen.frame.minX...screen.frame.maxX
        top = (NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY) - screen.frame.maxY
        if observers.isEmpty {
            observe(NSWorkspace.didActivateApplicationNotification) { $0.look(after: 0.25) }
            observe(NSWorkspace.activeSpaceDidChangeNotification) { $0.look(after: 0.5) }
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                observe(name) { $0.look(after: 1.5, everyApp: true) }
            }
            // An icon can come, go or grow with no app opening or closing.
            checking = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.between, tolerance: .seconds(3))
                    guard !Task.isCancelled else { return }
                    self?.look(after: 0)
                }
            }
        }
        look(after: 0, everyApp: true)
    }

    func stop() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        looking?.cancel()
        checking?.cancel()
        room = nil
        withIcons = []
        isNeeded = false
    }

    private func observe(_ name: Notification.Name, _ act: @escaping @MainActor (MenuBarRoom) -> Void) {
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        })
    }

    private func look(after wait: Double, everyApp: Bool = false) {
        if everyApp { withIcons = [] } // even if this look is overtaken by another
        guard isNeeded else { return }
        looking?.cancel()
        looking = Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            let front = NSWorkspace.shared.menuBarOwningApplication?.processIdentifier
            let asked = withIcons.isEmpty ? Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier)) : withIcons
            let across = across, top = top
            let found = await Task.detached { Self.read(front: front, icons: asked, across: across, top: top) }.value
            guard !Task.isCancelled else { return }
            withIcons = found.withIcons
            let now = Island.room(beside: notch, taken: found.taken)
            guard now != room else { return }
            room = now
            changed(now)
        }
    }

    private struct Found: Sendable { var taken: [ClosedRange<Double>] = []; var withIcons: Set<pid_t> = [] }

    /// Where each menu of the app in front is, and each icon.
    private nonisolated static func read(front: pid_t?, icons: Set<pid_t>, across: ClosedRange<Double>, top: Double) -> Found {
        var found = Found()
        guard AXIsProcessTrusted() else { return found }
        func places(_ app: pid_t, _ bar: String) -> [ClosedRange<Double>] {
            let element = AXUIElementCreateApplication(app)
            AXUIElementSetMessagingTimeout(element, 0.25) // one that's stuck shouldn't hold up the rest
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, bar as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return [] }
            var items: CFTypeRef?
            guard AXUIElementCopyAttributeValue(value as! AXUIElement, kAXChildrenAttribute as CFString, &items) == .success else { return [] }
            return (items as? [AXUIElement] ?? []).compactMap { item in
                guard let frame = frame(item), frame.width > 0, abs(frame.minY - top) < 40, across.contains(frame.minX) else { return nil }
                return frame.minX...frame.maxX
            }
        }
        if let front { found.taken += places(front, kAXMenuBarAttribute) }
        for app in icons {
            let there = places(app, "AXExtrasMenuBar")
            if !there.isEmpty { found.withIcons.insert(app) }
            found.taken += there
        }
        return found
    }

    private nonisolated static func frame(_ item: AXUIElement) -> CGRect? {
        func value(_ name: String) -> AXValue? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
            return (value as! AXValue)
        }
        var place = CGPoint.zero, size = CGSize.zero
        guard let at = value(kAXPositionAttribute), AXValueGetValue(at, .cgPoint, &place),
              let big = value(kAXSizeAttribute), AXValueGetValue(big, .cgSize, &size) else { return nil }
        return CGRect(origin: place, size: size)
    }
}
