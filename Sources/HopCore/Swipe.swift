import Foundation

/// Tells which way a swipe on the island goes, once for each time fingers go down.
public struct Swipe: Sendable {
    public enum Way: Sendable { case up, down, left, right }

    private var x = 0.0, y = 0.0
    /// The way this one went, until the next begins.
    public private(set) var way: Way?

    public init() {}

    public mutating func begin() { self = Swipe() }

    /// The fingers went this much further right and down. The way they're going, when that
    /// first becomes clear. Sideways takes more, so a crooked swipe up or down isn't one.
    public mutating func move(x: Double, y: Double) -> Way? {
        guard way == nil else { return nil }
        self.x += x
        self.y += y
        if abs(self.x) >= 30, abs(self.x) > abs(self.y) * 1.5 {
            way = self.x > 0 ? .right : .left
        } else if abs(self.y) >= 18, abs(self.y) >= abs(self.x) {
            way = self.y > 0 ? .down : .up
        }
        return way
    }
}
