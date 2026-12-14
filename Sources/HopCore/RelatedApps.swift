import Foundation

/// Groups of apps (and commands) you've said go together, in Settings ▸ Launcher: while
/// one is open, the rest are suggested. By the same keys pins use.
public struct RelatedApps: Equatable, Sendable {
    public static let defaultsKey = "relatedApps"
    public var groups: [[String]]

    public init(_ groups: [[String]] = []) {
        self.groups = groups.map { group in
            var seen = Set<String>()
            return group.filter { Pins.canPin($0) && seen.insert($0).inserted }
        }
    }

    /// Everything sharing a group with `key`, in the order the groups list it.
    public func others(with key: String) -> [String] {
        var seen: Set<String> = [key]
        return groups.filter { $0.contains(key) }.joined().filter { seen.insert($0).inserted }
    }

    public mutating func add(_ key: String, to group: Int) {
        guard groups.indices.contains(group), Pins.canPin(key), !groups[group].contains(key) else { return }
        groups[group].append(key)
    }

    public mutating func remove(_ key: String, from group: Int) {
        guard groups.indices.contains(group) else { return }
        groups[group].removeAll { $0 == key }
        if groups[group].isEmpty { groups.remove(at: group) }
    }

    public static func load(from defaults: UserDefaults = .standard) -> RelatedApps {
        RelatedApps(defaults.array(forKey: defaultsKey) as? [[String]] ?? [])
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(groups.filter { !$0.isEmpty }, forKey: Self.defaultsKey)
    }
}
