import AppKit
import HopCore

// "/" commands in Ask Claude: the list that filters as you type, and what each does.
extension AskModel {
    static let modelKey = "claudeModel"
    static let effortKey = "claudeEffort"

    /// What the draft could become, unless the list was closed with Escape.
    var commandMatches: [SlashCommand.Match] { commandsClosed ? [] : SlashCommand.matches(draft, prompts: AskPrompts.usable(prompts)) }

    func parse(_ text: String) -> SlashCommand.Typed? { SlashCommand.parse(text, prompts: AskPrompts.usable(prompts)) }

    /// Something for Hop or Claude Code to do, not a question for Claude. The user's own
    /// commands are questions.
    func isCommand(_ text: String) -> Bool {
        switch parse(text) {
        case nil, .prompt: false
        case .command, .unknown: true
        }
    }

    /// Read fresh each time the window opens, so edits to the file count.
    func loadPrompts() {
        let loaded = ConfigFile.load(AskPrompts.fileName, defaults: AskPrompts.defaults, in: setup.promptsFolder)
        prompts = loaded.value
        promptsError = loaded.error
    }

    func savePrompts() {
        do {
            try ConfigFile.save(prompts, to: AskPrompts.fileName, in: setup.promptsFolder)
        } catch {
            promptsError = "Couldn\u{2019}t save: \(error.localizedDescription)"
        }
    }

    func moveCommandSelection(_ delta: Int) {
        commandSelection = min(max(commandSelection + delta, 0), max(commandMatches.count - 1, 0))
    }

    /// Return: the selected command while the list is open, otherwise the question.
    func submit() {
        let matches = commandMatches
        if matches.indices.contains(commandSelection) { choose(matches[commandSelection]) } else { send() }
    }

    /// Runs a command from the list, or goes on to its options.
    func choose(_ match: SlashCommand.Match) {
        // One of the user's own asks Claude something, so it waits for anything to add,
        // unless it's typed out already.
        let isTyped = draft.trimmingCharacters(in: .whitespaces).lowercased() == match.text.lowercased()
        if match.needsOption || (match.prompt != nil && !isTyped) { draft = match.text + " " } else { send(match.text) }
    }

    /// Tab: fills in the selected one, to add to it.
    func completeCommand() {
        let matches = commandMatches
        guard matches.indices.contains(commandSelection) else { return }
        draft = matches[commandSelection].text + " "
    }

    /// Whether an option is the one in use, for its tick.
    func isCurrent(_ match: SlashCommand.Match) -> Bool {
        guard let option = match.option, let command = match.command, [.model, .effort].contains(command) else { return false }
        let saved = setup.defaults.string(forKey: command == .model ? Self.modelKey : Self.effortKey) ?? ""
        return option.value == (saved.isEmpty ? SlashCommand.defaultOption : saved)
    }

    func run(_ command: SlashCommand, _ argument: String?) {
        draft = ""
        switch command {
        case .model, .effort:
            guard let value = argument?.lowercased() else { return draft = "/\(command.rawValue) " }
            set(command, to: value)
        case .web:
            // "/web what's new in Swift" is for that question; on its own it's a switch.
            switch argument?.lowercased() {
            case nil: setWeb(!isWebOn)
            case "on": setWeb(true)
            case "off": setWeb(false)
            default:
                guard !isRunning else {
                    draft = "/web " + (argument ?? "")
                    return fail("Still answering; try again when it\u{2019}s done.")
                }
                send(argument, web: true)
            }
        case .retry:
            let name = argument?.lowercased()
            retry(with: name == SlashCommand.sameOption ? nil : name)
        // Haiku tends to answer instead of summarizing, which loses the conversation.
        case .compact where setup.defaults.string(forKey: Self.modelKey)?.contains("haiku") == true:
            fail("Haiku often loses the conversation when it compacts. Switch with /model sonnet first, then /compact.")
        case .compact, .context, .usage:
            askClaudeCode(command, argument)
        case .clear: newChat()
        case .resume: if !showingHistory { toggleHistory() }
        case .copy:
            guard let answer = messages.last(where: { $0.role == .claude && !$0.text.isEmpty }) else { return fail("No answer to copy yet.") }
            copy(answer)
            note("Copied the last answer", symbol: "doc.on.doc")
        case .export:
            guard let text = transcript else { return fail("Nothing to export yet.") }
            writeClipboard(text)
            note("Copied the conversation as Markdown", symbol: "doc.on.doc")
        case .config: openSettings()
        case .tutor:
            let quiet = messages.isEmpty // it leaves its own note otherwise
            isTutoring.toggle()
            if quiet { note(isTutoring ? "Tutor mode on" : "Tutor mode off", symbol: "graduationcap") }
        case .watch: toggleWatching()
        case .screen:
            includeScreen.toggle()
            note(includeScreen ? "Sending a screenshot with each question" : "Not sending screenshots", symbol: "camera")
        case .notes:
            isTakingNotes.toggle()
            note(isTakingNotes ? "Taking notes" : "No longer taking notes", symbol: "note.text")
        case .guide: makeStudyGuide()
        case .quiz: startQuiz(.conversation)
        case .help: draft = "/"
        }
    }

    // MARK: Asking again

    /// The last answer, if it's one to a question Retry can ask again: not the output of
    /// a command like /usage.
    var retryable: Message? {
        guard let answer = messages.lastIndex(where: { $0.role == .claude }),
              let question = messages[..<answer].last(where: { $0.role == .user || $0.role == .watch }),
              question.role == .user, !isCommand(question.text) else { return nil }
        return messages[answer]
    }

    /// Answers the last question again, below the first answer, to compare. `name` is the
    /// model for this one answer; nil for the one in use.
    func retry(with name: String? = nil) {
        guard !isRunning else { return fail("Still answering; try again when it\u{2019}s done.") }
        guard let answer = retryable, let index = messages.firstIndex(where: { $0.id == answer.id }) else {
            return fail("There\u{2019}s no answer to retry yet.")
        }
        if let name, !SlashCommand.isModelName(name) {
            return fail("There\u{2019}s no model called \u{201C}\(name)\u{201D}. Try \(SlashCommand.retry.options.map(\.value).formatted(.list(type: .or))).")
        }
        let last = messages[..<index].last { $0.role == .user }
        var question = last?.question ?? last?.text ?? ""
        if case .prompt(let prompt, let argument)? = parse(question) { question = prompt.expanded(argument) }
        let shown = name.map { name in
            "Try again with " + (SlashCommand.retry.options.contains { $0.value == name } ? name.capitalized : name)
        } ?? "Try again"
        ask(ClaudeCLI.retryPrompt(question), showing: shown, question: last?.question ?? question, withScreen: false, usingArea: false, model: name, web: last?.web == true || isWebOn)
    }

    /// ↑ and ↓ in the field: back and forward through what you've asked here, as long
    /// as the field is empty or still holds one of them unchanged. False if it did nothing.
    @discardableResult
    func recall(_ delta: Int) -> Bool {
        guard draft.isEmpty || draft == recalled?.text else { return false }
        var asked: [String] = []
        for question in messages.reversed().compactMap(\.question) where question != asked.last { asked.append(question) }
        let next = (draft.isEmpty ? -1 : recalled?.index ?? -1) + delta
        if next < 0 {
            guard !draft.isEmpty else { return false }
            draft = ""
        } else if asked.indices.contains(next) {
            recalled = (next, asked[next])
            draft = asked[next]
        } else {
            return !draft.isEmpty
        }
        return true
    }

    func setWeb(_ on: Bool) {
        isWebOn = on
        note(on ? "Claude can search the web, until you turn it off or start a new chat" : "No longer searching the web", symbol: "globe")
        warmUp()
    }

    /// Kept for later conversations too, like the same choice in Settings. The running
    /// CLI can't change it, so the next question goes to a new one that picks the
    /// conversation up.
    private func set(_ command: SlashCommand, to value: String) {
        let isOption = command.options.contains { $0.value == value }
        guard isOption || (command == .model && SlashCommand.isModelName(value)) else {
            return fail("There\u{2019}s no \(command.rawValue) called \u{201C}\(value)\u{201D}. Try \(command.options.map(\.value).formatted(.list(type: .or))).")
        }
        let key = command == .model ? Self.modelKey : Self.effortKey
        if value == SlashCommand.defaultOption { setup.defaults.removeObject(forKey: key) } else { setup.defaults.set(value, forKey: key) }
        let name = value == SlashCommand.defaultOption ? "Claude Code\u{2019}s default" : command == .model && isOption ? value.capitalized : value
        note("\(command == .model ? "Model" : "Effort"): \(name)", symbol: command == .model ? "cpu" : "gauge.with.dots.needle.67percent")
        warmUp()
    }

    /// The questions and answers so far, for /export.
    private var transcript: String? {
        let parts = messages.compactMap { message -> String? in
            switch message.role {
            case .user: "**You:** " + message.text
            case .claude: "**Claude:** " + message.text
            default: nil
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }
}
