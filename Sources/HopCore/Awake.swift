import Foundation

/// "awake 2h": keeping the Mac from sleeping.
public enum Awake {
    public enum Command: Equatable, Sendable {
        /// Nothing typed after it: every choice.
        case choose
        case minutes(Int)
    }

    /// "awake", "awake 2h", "awake 1h 30m", "awake 45"; nil for anything else.
    public static func command(_ text: String) -> Command? {
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard words.first == "awake" else { return nil }
        guard words.count > 1 else { return .choose }
        var total = 0
        for word in words.dropFirst() where word != "for" {
            guard let minutes = Focus.minutes(in: word) else { return nil }
            total += minutes
        }
        return (1...24 * 60).contains(total) ? .minutes(total) : nil
    }
}
