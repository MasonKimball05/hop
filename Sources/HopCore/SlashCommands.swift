import Foundation

/// Commands typed as "/model opus" in Ask Claude: Claude Code's own that make sense
/// here, and Hop's. Claude Code answers some itself; it turns down others (/model,
/// /effort) when run the way Hop runs it, so Hop does those.
public enum SlashCommand: String, CaseIterable, Sendable {
    case model, effort, retry, clear, compact, context, usage, resume, copy, export, config
    case tutor, watch, screen, notes, guide, quiz, help

    /// Other names it answers to, Claude Code's among them.
    public var aliases: [String] {
        switch self {
        case .clear: ["new", "reset"]
        case .usage: ["cost", "stats"]
        case .resume: ["continue", "history"]
        case .config: ["settings"]
        case .screen: ["screenshot"]
        case .guide: ["study"]
        case .help: ["commands"]
        default: []
        }
    }

    public var summary: String {
        switch self {
        case .model: "Choose which Claude answers"
        case .effort: "How hard Claude thinks before answering"
        case .retry: "Answer the last question again, with any model"
        case .clear: "Start a new chat; this one goes to your history"
        case .compact: "Summarize the chat so far to free up room (uses Claude)"
        case .context: "How full Claude\u{2019}s memory of this chat is"
        case .usage: "How much of your plan you\u{2019}ve used"
        case .resume: "Reopen a past conversation"
        case .copy: "Copy Claude\u{2019}s last answer"
        case .export: "Copy the whole conversation as Markdown"
        case .config: "Open Hop\u{2019}s settings"
        case .tutor: "Turn tutor mode on or off"
        case .watch: "Start or stop watching your screen"
        case .screen: "Turn screenshots with each question on or off"
        case .notes: "Turn study notes on or off"
        case .guide: "Make a study guide from this chat"
        case .quiz: "Be quizzed on this chat"
        case .help: "Show every command"
        }
    }

    public struct Option: Equatable, Sendable {
        public let value: String
        public let summary: String
    }

    /// Setting a choice back to what Claude Code itself is set to.
    public static let defaultOption = "default"
    /// Retrying with the model in use.
    public static let sameOption = "same"

    /// What can follow it, when it's one of a few things.
    public var options: [Option] {
        switch self {
        case .model: [
            Option(value: Self.defaultOption, summary: "Claude Code\u{2019}s own setting"),
            Option(value: "sonnet", summary: "Fast, good for most"),
            Option(value: "haiku", summary: "Fastest"),
            Option(value: "opus", summary: "Hardest problems"),
            Option(value: "fable", summary: "Most capable, uses the most"),
        ]
        case .retry:
            [Option(value: Self.sameOption, summary: "The model you\u{2019}re using")]
                + SlashCommand.model.options.filter { $0.value != Self.defaultOption }
        case .effort: [
            Option(value: Self.defaultOption, summary: "Claude Code\u{2019}s own setting"),
            Option(value: "low", summary: "Quickest"),
            Option(value: "medium", summary: "Balanced"),
            Option(value: "high", summary: "Thinks longer"),
            Option(value: "xhigh", summary: "Longer still"),
            Option(value: "max", summary: "As long as it takes"),
        ]
        default: []
        }
    }

    /// Claude Code answers it itself, as a turn in the conversation.
    public var isClaudeCodes: Bool { [.compact, .context, .usage].contains(self) }

    // MARK: Reading what's typed

    public enum Typed: Equatable, Sendable {
        case command(SlashCommand, argument: String?)
        /// Looks like a command, but isn't one of these.
        case unknown(String)
    }

    /// nil for anything that isn't a command, like a question starting with a path
    /// ("/etc/hosts has…").
    public static func parse(_ text: String) -> Typed? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = text.wholeMatch(of: #/\/([A-Za-z][A-Za-z-]*)(?:\s+(.*))?/#.dotMatchesNewlines()) else { return nil }
        let name = match.1.lowercased()
        guard let command = allCases.first(where: { $0.rawValue == name || $0.aliases.contains(name) }) else { return .unknown(name) }
        let argument = match.2.map(String.init) ?? ""
        return .command(command, argument: argument.isEmpty ? nil : argument)
    }

    /// Whether a model's name can go on the command line: one of the options, or a full
    /// name like "claude-opus-5-5".
    public static func isModelName(_ text: String) -> Bool {
        text.wholeMatch(of: #/[A-Za-z][A-Za-z0-9.\-]*(\[[0-9a-z]+\])?/#) != nil
    }

    // MARK: The list while typing

    public struct Match: Equatable, Identifiable, Sendable {
        public let command: SlashCommand
        /// The option this is, when the command is already typed.
        public var option: Option?
        public var id: String { text }
        /// What choosing it puts in the field.
        public var text: String { "/" + command.rawValue + (option.map { " " + $0.value } ?? "") }
        public var title: String { option?.value ?? text }
        public var summary: String { option?.summary ?? command.summary }
        /// Choosing it asks for one of its options instead of running it.
        public var needsOption: Bool { option == nil && !command.options.isEmpty }
    }

    /// What "/…" could become: every command for "/", those starting with "mod" for
    /// "/mod", and a command's options once it's typed with a space.
    public static func matches(_ draft: String) -> [Match] {
        guard draft.hasPrefix("/"), !draft.contains("\n") else { return [] }
        let typed = draft.dropFirst().lowercased()
        guard let space = typed.firstIndex(of: " ") else {
            let starts = allCases.filter { $0.rawValue.hasPrefix(typed) }
            let others = allCases.filter { command in !starts.contains(command) && command.aliases.contains { $0.hasPrefix(typed) } }
            return (starts.filter { $0.rawValue == typed } + starts.filter { $0.rawValue != typed } + others).map { Match(command: $0) }
        }
        guard case .command(let command, _)? = parse("/" + typed[..<space]) else { return [] }
        let rest = typed[space...].trimmingCharacters(in: .whitespaces)
        return command.options.filter { $0.value.hasPrefix(rest) }.map { Match(command: command, option: $0) }
    }
}
