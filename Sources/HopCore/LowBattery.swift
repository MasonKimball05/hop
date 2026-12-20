/// When to say the battery is getting low: once at each level on the way down, and again
/// only after it has been plugged in.
public struct LowBattery: Sendable {
    public static let levels = [20, 10]
    /// The least it has been since it was unplugged, or since Hop opened.
    private var least: Int?

    public init() {}

    /// Whether it has just got down to one of the levels. Not for one it was already below
    /// when first looked at: you'd know.
    public mutating func isLow(percent: Int, isPluggedIn: Bool) -> Bool {
        guard !isPluggedIn else { least = nil; return false }
        defer { least = min(least ?? percent, percent) }
        guard let least else { return false }
        return Self.levels.contains { percent <= $0 && least > $0 }
    }
}
