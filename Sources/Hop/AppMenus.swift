import AppKit
import ApplicationServices
import HopCore

/// Reads another app's menus and chooses from them, through Accessibility. Every call
/// waits on that app, so it's all off the main thread.
enum AppMenus {
    /// Accessibility's references can be used from any thread.
    struct Element: @unchecked Sendable { let ref: AXUIElement }

    struct Found: Sendable {
        var items: [AppMenuItem] = []
        var elements: [Element] = []
    }

    enum Outcome { case done, greyedOut, gone }

    /// Big apps have thousands, and some make up menus as they're read.
    private static let limit = 4000
    private static let time: TimeInterval = 4

    static func read(_ pid: pid_t) async -> Found {
        await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 1)
            var found = Found()
            var bar: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar) == .success, let bar,
                  CFGetTypeID(bar) == AXUIElementGetTypeID() else { return found }
            let deadline = Date.now.addingTimeInterval(time)
            // Not the Apple menu, which is the same everywhere.
            for menu in children(bar as! AXUIElement).dropFirst() { walk(menu, [], &found, deadline, depth: 0) }
            return found
        }.value
    }

    /// Chooses it, if it can be chosen now.
    static func press(_ element: Element) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            AXUIElementSetMessagingTimeout(element.ref, 2)
            var enabled: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element.ref, kAXEnabledAttribute as CFString, &enabled) == .success else { return .gone }
            guard enabled as? Bool == true else { return .greyedOut }
            // An item that opens a sheet can answer only once that's closed, so "no answer" is fine.
            return [.success, .cannotComplete].contains(AXUIElementPerformAction(element.ref, kAXPressAction as CFString)) ? .done : .gone
        }.value
    }

    private static let attributes = [kAXTitleAttribute, kAXEnabledAttribute, kAXChildrenAttribute, kAXMenuItemCmdCharAttribute,
                                     kAXMenuItemCmdModifiersAttribute, kAXMenuItemMarkCharAttribute]

    private static func walk(_ element: AXUIElement, _ path: [String], _ found: inout Found, _ deadline: Date, depth: Int) {
        guard depth < 6, found.items.count < limit, Date.now < deadline else { return }
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, AXCopyMultipleAttributeOptions(), &values) == .success,
              let values = values as? [AnyObject], values.count == 6 else { return }
        guard let title = values[0] as? String, !title.isEmpty else { return } // a separator
        // The Services menu is every app's, and slow to make.
        if depth > 0, title == "Services" { return }
        let path = path + [title]
        let submenus = elements(values[2])
        guard submenus.isEmpty else {
            for item in submenus.flatMap(children) { walk(item, path, &found, deadline, depth: depth + 1) }
            return
        }
        guard depth > 0 else { return }
        found.items.append(AppMenuItem(path: path, isEnabled: values[1] as? Bool ?? true, isChecked: (values[5] as? String)?.isEmpty == false,
                                       shortcut: AppMenuItem.shortcut(key: values[3] as? String, flags: values[4] as? Int ?? 0), id: found.items.count))
        found.elements.append(Element(ref: element))
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success, let value else { return [] }
        return elements(value)
    }

    private static func elements(_ value: AnyObject) -> [AXUIElement] {
        guard CFGetTypeID(value) == CFArrayGetTypeID(), let list = value as? [AnyObject] else { return [] }
        return list.filter { CFGetTypeID($0) == AXUIElementGetTypeID() }.map { $0 as! AXUIElement }
    }
}
