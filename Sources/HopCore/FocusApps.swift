import Foundation

/// A focus session going on now: Hop's own timer, or one started in Eclipse.
public struct FocusSession: Equatable, Sendable {
    /// What it's for ("calc"); nil for a plain focus.
    public let label: String?
    /// The Eclipse Space it's in, if any.
    public let space: String?

    public init(label: String?, space: String?) {
        self.label = label.flatMap { $0.isEmpty ? nil : $0 }
        self.space = space.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What suggestions learn it as; "" for one with no name.
    public var name: String { (label ?? space ?? "").lowercased() }

    /// "Focus on Calc", "Focus in School" or "Focus".
    public var title: String {
        if let label { return "Focus on " + Focus.logTitle(label) }
        return space.map { "Focus in " + $0 } ?? "Focus"
    }

    /// Whether `name` is this session's: the whole label or Space, or words in the label
    /// ("calc" for "calc homework").
    func isNamed(_ name: String) -> Bool {
        space?.lowercased() == name.lowercased() || label.map { Focus.mentions(name, in: $0) } == true
    }
}

/// Apps and commands to keep at hand during focus sessions, set in Settings ▸ Launcher
/// or with ⌘K during one. By the same keys pins use.
public struct FocusApps: Equatable, Sendable {
    public static let defaultsKey = "focusApps"

    public struct Group: Equatable, Sendable {
        /// The label or Space of the sessions it's for; "" for all of them.
        public var name: String
        public var keys: [String]
        /// Its apps open when a session it's for starts.
        public var opens: Bool

        public init(name: String = "", keys: [String] = [], opens: Bool = false) {
            self.name = name
            self.opens = opens
            var seen = Set<String>()
            self.keys = keys.filter { Pins.canPin($0) && seen.insert($0).inserted }
        }
    }

    public var groups: [Group]

    public init(_ groups: [Group] = []) { self.groups = groups }

    private func applies(_ group: Group, to session: FocusSession) -> Bool {
        let name = group.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || session.isNamed(name)
    }

    /// What to lead with during a session: what's named for it, then what's for every one.
    public func keys(for session: FocusSession) -> [String] {
        let mine = groups.filter { applies($0, to: session) }
        func isNamed(_ group: Group) -> Bool { !group.name.trimmingCharacters(in: .whitespaces).isEmpty }
        var seen = Set<String>()
        return (mine.filter(isNamed) + mine.filter { !isNamed($0) }).flatMap(\.keys).filter { seen.insert($0).inserted }
    }

    /// The apps to open as a session starts. Only apps: a command run by itself could
    /// move windows or ask Claude something.
    public func appsToOpen(for session: FocusSession) -> [URL] {
        var seen = Set<String>()
        return groups.filter { $0.opens && applies($0, to: session) }.flatMap(\.keys)
            .filter { $0.hasPrefix("app:") && seen.insert($0).inserted }
            .map { URL(filePath: String($0.dropFirst("app:".count))) }
    }

    /// Adds it for sessions like this one, making the group if there isn't one.
    public mutating func add(_ key: String, for session: FocusSession) {
        guard Pins.canPin(key), !keys(for: session).contains(key) else { return }
        let name = session.label ?? session.space ?? ""
        let index = groups.firstIndex { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased() }
            ?? (name.isEmpty ? nil : groups.firstIndex { !$0.name.isEmpty && applies($0, to: session) })
        if let index { groups[index].keys.append(key) } else { groups.append(Group(name: name, keys: [key])) }
    }

    /// Takes it out of every group this session uses.
    public mutating func remove(_ key: String, for session: FocusSession) {
        for index in groups.indices where applies(groups[index], to: session) { groups[index].keys.removeAll { $0 == key } }
        groups.removeAll { $0.keys.isEmpty }
    }

    public static func load(from defaults: UserDefaults = .standard) -> FocusApps {
        FocusApps((defaults.array(forKey: defaultsKey) as? [[String: Any]] ?? []).map {
            Group(name: $0["name"] as? String ?? "", keys: $0["keys"] as? [String] ?? [], opens: $0["opens"] as? Bool ?? false)
        })
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(groups.filter { !$0.keys.isEmpty }.map { ["name": $0.name, "keys": $0.keys, "opens": $0.opens] as [String: Any] }, forKey: Self.defaultsKey)
    }
}
