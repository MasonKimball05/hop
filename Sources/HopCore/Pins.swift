import Foundation

/// Launcher results pinned to the top of Hop's menu bar menu (⌘K ▸ Pin to Menu Bar),
/// by the same key the launcher ranks them by ("app:/Applications/Safari.app",
/// "cmd:Focus Timer", "sys:Left Half", "link:GitHub", "snip:<id>", "ext:Weather/Weather").
public struct Pins: Equatable, Sendable {
    public static let defaultsKey = "pinned"
    public static let limit = 12
    /// The prefixes of keys that can be pinned: results that stand for the same thing
    /// every time, not answers to what was typed.
    public static let pinnable = ["app:", "cmd:", "sys:", "link:", "snip:", "ext:"]

    public internal(set) var keys: [String]

    public init(_ keys: [String]) {
        var seen = Set<String>()
        self.keys = keys.filter { Self.canPin($0) && seen.insert($0).inserted }.prefix(Self.limit).map { $0 }
    }

    public static func canPin(_ key: String) -> Bool { pinnable.contains { key.hasPrefix($0) } }

    public func contains(_ key: String) -> Bool { keys.contains(key) }

    public var isFull: Bool { keys.count >= Self.limit }

    /// Adds it at the end; false if it can't be pinned or there's no room.
    @discardableResult
    public mutating func pin(_ key: String) -> Bool {
        guard Self.canPin(key), !isFull, !contains(key) else { return contains(key) }
        keys.append(key)
        return true
    }

    public mutating func unpin(_ key: String) { keys.removeAll { $0 == key } }

    public static func load(from defaults: UserDefaults = .standard) -> Pins {
        Pins(defaults.stringArray(forKey: defaultsKey) ?? [])
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(keys, forKey: Self.defaultsKey)
    }
}
