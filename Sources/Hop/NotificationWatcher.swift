import AppKit
import ApplicationServices
import HopCore

/// Keeps the last notifications for the island: macOS's banners, noticed through
/// Accessibility as Notification Center shows them, and Hop's own. Only in memory, so
/// they're gone when Hop quits; nothing about them goes in Hop's log.
@MainActor @Observable
final class NotificationWatcher {
    nonisolated static let onKey = "island.notifications"
    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    nonisolated static let centerID = "com.apple.notificationcenterui"

    private(set) var log = NotificationLog()
    var items: [RecentNotification] { log.items }
    /// When the page was last looked at, so the bell can say there's something new.
    private(set) var seen = Date.now
    var hasUnseen: Bool { items.first.map { $0.at > seen } ?? false }
    func markSeen() { seen = .now }
    /// Whether Accessibility lets Hop see banners; Hop's own are kept either way.
    private(set) var canSeeBanners = false
    @ObservationIgnored var changed: () -> Void = {}
    /// What clicking one of Hop's own does, by its id.
    @ObservationIgnored private var actions: [String: () -> Void] = [:]
    @ObservationIgnored private var observer: AXObserver?
    @ObservationIgnored private var watched: pid_t = 0
    @ObservationIgnored private var retry: Timer?
    @ObservationIgnored private var launches: NSObjectProtocol?
    @ObservationIgnored private var isWatching = false
    /// Hop's own banners are kept as they're sent, with what they were about.
    private let ownNames: Set<String> = ["Hop", "Hop Dev", Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Hop"]

    /// False for tests, which keep to Hop's own.
    private let watchesBanners: Bool
    @ObservationIgnored private let defaults: UserDefaults
    init(watchesBanners: Bool = true, defaults: UserDefaults = .standard) { (self.watchesBanners, self.defaults) = (watchesBanners, defaults) }

    // MARK: Which aren't kept

    nonisolated static let notKeptKey = "island.notificationsNotKept"
    nonisolated static func notKept(_ defaults: UserDefaults = .standard) -> [NotificationRule] {
        (defaults.stringArray(forKey: notKeptKey) ?? []).compactMap(NotificationRule.init(key:))
    }

    nonisolated static func keepAgain(_ rule: NotificationRule, _ defaults: UserDefaults = .standard) {
        defaults.set(notKept(defaults).filter { $0 != rule }.map(\.key), forKey: notKeptKey)
    }

    /// Clears these, and doesn't keep any that come later. They still show as they always
    /// did when they come up; it's only this list they're left out of.
    func stopKeeping(_ rule: NotificationRule) {
        let rules = Self.notKept(defaults)
        if !rules.contains(rule) { defaults.set((rules + [rule]).map(\.key), forKey: Self.notKeptKey) }
        clear(rule)
    }

    func clear(_ rule: NotificationRule) {
        log.remove(rule)
        tidy()
    }

    private func isKept(_ item: RecentNotification) -> Bool { !Self.notKept(defaults).contains { $0.covers(item) } }

    /// The Claude Code sessions changed.
    func follow(_ sessions: [ClaudeSession]) {
        if log.settle(waiting: Set(sessions.filter { $0.state == .waiting }.map(\.id))) { tidy() }
    }

    /// You've looked at these terminals in Umbra.
    func settle(terminals ids: Set<String>) { if log.settle(terminals: ids) { tidy() } }

    func update(_ isOn: Bool) {
        guard isOn != isWatching else { return }
        isWatching = isOn
        if isOn, watchesBanners {
            launches = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.centerID else { return }
                MainActor.assumeIsolated { self?.attach() }
            }
            // Accessibility may be allowed later, or Notification Center restarts.
            retry = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.attach() }
            }
            attach()
        } else if !isOn {
            retry?.invalidate()
            retry = nil
            launches.map(NSWorkspace.shared.notificationCenter.removeObserver)
            launches = nil
            detach()
            log.clear()
            actions = [:]
            changed()
        }
    }

    /// One of Hop's own, with what clicking it does.
    func add(_ source: RecentNotification.Source, _ title: String, body: String? = nil, about: RecentNotification.About? = nil, thread: String? = nil, action: (() -> Void)? = nil) {
        guard isWatching else { return }
        let new = RecentNotification(source: source, title: title, body: body, about: about, thread: thread)
        guard isKept(new), log.add(new) else { return }
        if let action { actions[new.id] = action }
        tidy()
    }

    func open(_ item: RecentNotification) {
        if let action = actions[item.id] { return action() }
        guard case .app(let name) = item.source else { return }
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) {
            app.activate()
        } else if let url = Self.app(named: name) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func remove(_ item: RecentNotification) {
        log.remove(item.id)
        actions[item.id] = nil
        changed()
    }

    func clear() {
        log.clear()
        actions = [:]
        changed()
    }

    private func tidy() {
        log.prune()
        actions = actions.filter { id, _ in log.items.contains { $0.id == id } }
        changed()
    }

    /// Where macOS says how an app may notify you; the list of them all if it can't be told.
    static func settings(for name: String) -> URL {
        let running = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }?.bundleIdentifier
        guard let id = running ?? app(named: name).flatMap({ Bundle(url: $0)?.bundleIdentifier }) else { return IslandNotifications.settings }
        return IslandNotifications.settings.appending(queryItems: [URLQueryItem(name: "id", value: id)])
    }

    /// An app that isn't running, by the name its banner gave.
    static func app(named name: String) -> URL? {
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        return folders.map { URL(filePath: $0).appending(path: name + ".app") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: Notification Center

    private func attach() {
        canSeeBanners = watchesBanners && AXIsProcessTrusted()
        guard isWatching, canSeeBanners,
              let center = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == Self.centerID }) else { return }
        guard center.processIdentifier != watched || observer == nil else { return }
        detach()
        var made: AXObserver?
        let heard: AXObserverCallback = { _, element, _, context in
            guard let context else { return }
            let watcher = Unmanaged<NotificationWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.look(element) }
        }
        guard AXObserverCreate(center.processIdentifier, heard, &made) == .success, let made else { return }
        let app = AXUIElementCreateApplication(center.processIdentifier)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            AXObserverAddNotification(made, app, name as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .defaultMode)
        observer = made
        watched = center.processIdentifier
    }

    private func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        watched = 0
    }

    /// Finds the banners in what changed.
    private func look(_ element: AXUIElement) {
        var found = false
        for banner in Self.banners(in: element, depth: 0) {
            guard let new = Self.read(banner), case .app(let name) = new.source, !ownNames.contains(name), isKept(new) else { continue }
            found = log.add(new) || found
        }
        if found { tidy() }
    }

    private static func banners(in element: AXUIElement, depth: Int) -> [AXUIElement] {
        guard depth < 8 else { return [] }
        if value(element, kAXSubroleAttribute) as? String == "AXNotificationCenterBanner" { return [element] }
        guard value(element, kAXRoleAttribute) as? String != kAXMenuBarRole else { return [] }
        return (value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { banners(in: $0, depth: depth + 1) }
    }

    private static func read(_ banner: AXUIElement) -> RecentNotification? {
        var parts: [String: String] = [:]
        for child in value(banner, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            guard let id = value(child, kAXIdentifierAttribute) as? String, ["title", "subtitle", "body"].contains(id) else { continue }
            parts[id] = value(child, kAXValueAttribute) as? String
        }
        return RecentNotification(banner: value(banner, kAXIdentifierAttribute) as? String ?? "", description: value(banner, kAXDescriptionAttribute) as? String ?? "",
                                  title: parts["title"], subtitle: parts["subtitle"], body: parts["body"])
    }

    private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
