import Foundation

/// Commands moved out of the Commands list that opens the launcher (⌘K ▸ Hide from
/// Commands). They're listed last, under Hidden Commands, and typing finds them as
/// before. By the launcher's keys: "cmd:Quiz Me", "ext:Weather/Weather".
public struct HiddenCommands: Equatable, Sendable {
    public static let defaultsKey = "hiddenCommands"
    /// The keys of rows in the Commands list: Hop's own commands and extensions'.
    public static let hideable = ["cmd:", "ext:"]

    public private(set) var keys: [String]

    public init(_ keys: [String]) {
        var seen = Set<String>()
        self.keys = keys.filter { Self.canHide($0) && seen.insert($0).inserted }
    }

    public static func canHide(_ key: String) -> Bool { hideable.contains { key.hasPrefix($0) } }

    public func contains(_ key: String) -> Bool { keys.contains(key) }

    public mutating func hide(_ key: String) {
        guard Self.canHide(key), !contains(key) else { return }
        keys.append(key)
    }

    public mutating func show(_ key: String) { keys.removeAll { $0 == key } }

    public static func load(from defaults: UserDefaults = .standard) -> HiddenCommands {
        HiddenCommands(defaults.stringArray(forKey: defaultsKey) ?? [])
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(keys, forKey: Self.defaultsKey)
    }
}
