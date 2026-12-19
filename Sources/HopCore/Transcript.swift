import Foundation

/// What's been said so far. The recognizer starts its text over after a pause, so each
/// finished stretch is kept and the next one added to it.
public struct Transcript: Equatable, Sendable {
    private var finished = ""
    private var current = ""

    public init() {}

    public var text: String {
        [finished, current].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// `ends`: the recognizer is done with this stretch.
    public mutating func hear(_ text: String, ends: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Its last result can hold everything again, or nothing.
        if !finished.isEmpty, text.hasPrefix(finished) {
            (finished, current) = ("", text)
        } else if !text.isEmpty {
            current = text
        }
        if ends { (finished, current) = (self.text, "") }
    }
}
