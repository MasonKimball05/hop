import Foundation

/// Your own "/" command in Ask Claude: a saved prompt, run by its name with anything typed
/// after it. Stored in ~/Library/Application Support/Hop/ask-commands.json.
public struct AskPrompt: Codable, Hashable, Sendable {
    /// Without the "/".
    public var name: String
    public var prompt: String
    /// Shown in the list; the start of the prompt without one.
    public var summary: String?

    public init(name: String, prompt: String, summary: String? = nil) {
        self.name = name
        self.prompt = prompt
        self.summary = summary
    }

    /// Where what's typed after the command goes; at the end without one.
    public static let input = "{input}"

    /// What's sent to Claude for "/name argument".
    public func expanded(_ argument: String?) -> String {
        let argument = argument ?? ""
        if prompt.contains(Self.input) {
            return prompt.replacingOccurrences(of: Self.input, with: argument).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return argument.isEmpty ? prompt : prompt + "\n\n" + argument
    }

    public var listSummary: String {
        if let summary, !summary.isEmpty { return summary }
        return ClaudeCLI.selectionPreview(prompt, length: 80)
    }
}

public enum AskPrompts {
    public static let fileName = "ask-commands.json"

    /// Starters, to use, change or delete.
    public static let defaults = [
        AskPrompt(name: "flashcards", prompt: """
            Make about ten flashcards as a table with two columns, Question and Answer. Keep each \
            answer to one sentence. Make them about this, or if nothing follows, about what we've \
            been discussing or what's on my screen:
            """, summary: "Make flashcards, on a topic or on this chat"),
        AskPrompt(name: "explain-simply", prompt: """
            Explain this in plain words with one everyday example, as if I'm new to it. If nothing \
            follows, explain what's on my screen or your last answer:
            """, summary: "Explain in plain words, with an example"),
    ]

    /// Why a command can't be used as it is, or nil when it can.
    public static func problem(with prompt: AskPrompt, among all: [AskPrompt]) -> String? {
        let name = prompt.name.lowercased()
        if name.isEmpty { return "Give it a name" }
        if name.wholeMatch(of: #/[a-z][a-z0-9-]*/#) == nil { return "Use letters, numbers and dashes, starting with a letter" }
        if SlashCommand.named(name) != nil { return "Hop already has a /\(name) command" }
        if all.filter({ $0.name.lowercased() == name }).count > 1 { return "Two commands are called /\(name)" }
        if prompt.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write what to ask Claude" }
        return nil
    }

    /// The ones that work. Hop's own commands keep their names.
    public static func usable(_ all: [AskPrompt]) -> [AskPrompt] { all.filter { problem(with: $0, among: all) == nil } }
}
