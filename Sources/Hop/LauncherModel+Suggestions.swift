import AppKit
import HopCore

// What an empty launcher leads with: pins, then what's likely wanted now.
extension LauncherModel {
    static let watchErrorsCommand = "Watch for Coding Errors"

    /// Works out the suggestions once as the launcher opens, so they hold still while
    /// it's being used.
    func updateSuggestions() {
        guard let habitStore, HabitStore.isOn else { suggestions = Suggestions(); return }
        suggestions = suggestions(habitStore.habits, at: habitStore.moment())
    }

    func suggestions(_ habits: Habits, at moment: Moment, related: RelatedApps = .load()) -> Suggestions {
        var available = Set(apps.map { "app:" + $0.url.path } + commands.map { "cmd:" + $0.name }
            + SystemCommand.all.map { "sys:" + $0.name } + ExtensionStore.commands.map { "ext:" + $0.id })
        available.subtract(Pins.load().keys) // those lead already
        if let focusSession { available.subtract(FocusApps.load().keys(for: focusSession)) }
        if isWatchingErrors() { available.remove("cmd:" + Self.watchErrorsCommand) }
        return Suggestions(habits: habits, usage: usage, moment: moment, related: related, workflows: workflows, available: available)
    }

    /// What's kept for the focus session going on, if there is one.
    func focusRows() -> [Row] {
        focusSession.map { rows(forKeys: FocusApps.load().keys(for: $0)) } ?? []
    }

    /// The focus session's, pinned and suggested rows, with their headings.
    func leadingRows() -> [Row] {
        func section(_ title: String, _ rows: [Row]) -> [Row] {
            var rows = rows
            if !rows.isEmpty { rows[0].section = title }
            return rows
        }
        // One pinned since the launcher opened is only among the pins.
        let focus = focusRows(), session = Set(focus.map(\.id))
        let pinned = pinnedRows().filter { !session.contains($0.id) }, pins = session.union(pinned.map(\.id))
        let with = suggestions.with.flatMap { rows(forKeys: [$0]).first?.title }
        let suggested = suggestions.fromFocus ? "Suggested for this session" : with.map { "Suggested with \($0)" } ?? "Suggested"
        return section(focusSession?.title ?? "Focus", focus)
            + section("Pinned", pinned)
            + section(suggested, rows(forKeys: suggestions.keys.filter { !pins.contains($0) }))
    }

    /// What can go in a related group: apps, and Hop's commands.
    func relatable() -> (apps: [Relatable], commands: [Relatable]) {
        (apps.map { Relatable(key: "app:" + $0.url.path, title: $0.name) }, commands.map { Relatable(key: "cmd:" + $0.name, title: $0.name, symbol: $0.symbol) })
    }

    // MARK: Apps

    /// The key of the app at this URL. Safari runs from inside a system volume rather
    /// than where it's listed, so links are followed on both sides.
    func appKey(for url: URL) -> String? { appKeys[Self.realPath(url)] }

    nonisolated static func realPath(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    /// The installed apps, by real path, and what each says it's for. Reads every app's
    /// Info.plist, so it runs off the main thread.
    nonisolated static func describe(_ apps: [AppEntry]) -> (keys: [String: String], workflows: [String: AppWorkflow]) {
        var keys: [String: String] = [:], workflows: [String: AppWorkflow] = [:]
        for app in apps {
            let key = "app:" + app.url.path
            keys[realPath(app.url)] = key
            let info = NSDictionary(contentsOf: app.url.appending(path: "Contents/Info.plist"))
            workflows[key] = AppWorkflow(bundleID: info?["CFBundleIdentifier"] as? String,
                                         category: info?["LSApplicationCategoryType"] as? String)
        }
        return (keys, workflows)
    }

    func describeApps() {
        let apps = apps
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.describe(apps) }.value
            guard apps == self.apps else { return }
            (appKeys, workflows) = found
        }
    }
}
