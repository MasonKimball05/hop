import AppKit
import HopCore

/// Learns which apps are used when and together, for the launcher's suggestions, by
/// noticing which app is in front (which needs no permission). Kept in a file on this
/// Mac: never logged, backed up, or sent to Claude.
@MainActor
final class HabitStore {
    static let onKey = "habits.on"
    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }

    private(set) var habits: Habits
    /// The launcher's key for an app's bundle, or nil for one it doesn't list.
    var appKey: (URL) -> String? = { _ in nil }
    /// The focus session going on, if there is one.
    var focus: () -> FocusSession? = { nil }

    private let file: URL
    private var settling: Task<Void, Never>?
    private var saving: Task<Void, Never>?

    /// Hop and Hop Dev share a folder, so each keeps its own file.
    static var defaultFile: URL { ConfigFile.folder.appending(path: Build.isDev ? "habits-dev.json" : "habits.json") }

    init(file: URL) {
        self.file = file
        habits = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Habits.self, from: $0) } ?? Habits()
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.frontAppChanged() }
        }
        frontAppChanged()
    }

    /// Counts the app once it's been in front a few seconds, so passing through with
    /// ⌘Tab doesn't.
    private func frontAppChanged() {
        settling?.cancel()
        guard Self.isOn, let key = Self.frontKey(appKey) else { return }
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, Self.isOn, let self else { return }
            habits.used(key, at: .now, focus: focus()?.name)
            saveSoon()
        }
    }

    /// Something was chosen in the launcher or the menu.
    func chose(_ key: String) {
        guard Self.isOn else { return }
        habits.chose(key, with: Self.frontKey(appKey), at: .now, focus: focus()?.name)
        saveSoon()
    }

    /// What's in front, just used and open right now.
    func moment() -> Moment {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        return Moment(front: Self.frontKey(appKey), recent: habits.recent(at: .now),
                      running: running.compactMap { $0.bundleURL.flatMap(appKey) }, focus: focus()?.name)
    }

    func forget() {
        settling?.cancel()
        saving?.cancel()
        saving = nil
        habits = Habits()
        try? FileManager.default.removeItem(at: file)
    }

    private static func frontKey(_ appKey: (URL) -> String?) -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        return app.bundleURL.flatMap(appKey)
    }

    /// At most one write a minute, and one as Hop quits.
    private func saveSoon() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func save() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(habits).write(to: file, options: .atomic)
        } catch {
            HopLog.shared.error("Couldn\u{2019}t save what suggestions are based on: \(error.localizedDescription)")
        }
    }
}
