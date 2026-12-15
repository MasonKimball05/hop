import AppKit
import HopCore
import Observation

/// The Ask Claude conversation: each question goes to the `claude` CLI with a fresh
/// screenshot, and follow-ups resume the same session so it remembers the earlier ones.
/// The conversation is saved, so it survives Hop restarting, and starts over on its
/// own after a few hours untouched (a short-term memory for one sitting).
///
/// Watch mode sends the screen by itself whenever it changes and settles, for working
/// through several questions without typing each time.
@MainActor
@Observable
final class AskModel {
    struct Message: Identifiable, Codable, Sendable {
        /// `watch` marks a screenshot watch mode sent on its own; `note` marks a change
        /// of mode, like tutor mode turning on; `deadlines` is a list of due dates to
        /// check over and add to Daybook.
        enum Role: String, Codable { case user, claude, error, watch, note, deadlines }
        var id = UUID()
        let role: Role
        var text: String
        var withScreen = false
        var deadlines: [Deadlines.Item]?
        /// How many of `deadlines` went to Daybook; nil until they're added.
        var added: Int?
        /// The SF Symbol on a `note` divider.
        var symbol: String?
        /// What was typed, for ↑ and study notes, when `text` shows more or less than that.
        var question: String?
        /// Asked with searching the web on.
        var web: Bool?
    }

    private(set) var messages: [Message] = []
    var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            commandSelection = 0
            if !draft.hasPrefix("/") { commandsClosed = false }
        }
    }
    /// The "/" list: which is selected, and whether Escape closed it for this draft.
    var commandSelection = 0
    var commandsClosed = false
    /// The earlier question ↑ last put in the field, and how far back it is.
    @ObservationIgnored var recalled: (index: Int, text: String)?
    /// Send a screenshot with each question. Off for follow-ups that don't need one.
    var includeScreen = true
    /// Claude can search the web, for this chat: off again with the next one, since it uses
    /// more of the plan. Only what's typed goes with it, never watching or the error helper.
    var isWebOn = false
    /// It's looking something up right now.
    private(set) var isSearching = false
    /// The user's own "/" commands, as saved; `AskPrompts.usable` are the ones that work.
    var prompts: [AskPrompt] = []
    /// What's wrong with their file, if it couldn't be read.
    var promptsError: String?
    private(set) var isRunning = false
    private(set) var isWatching = false { didSet { statusChanged() } }
    /// Claude answered (or something went wrong) while the window was hidden. The menu
    /// bar hare shows a dot until the window is opened again.
    private(set) var hasUnseenReply = false { didSet { statusChanged() } }
    /// Listening to a spoken question, which fills in the draft as it's heard.
    private(set) var isListening = false
    @ObservationIgnored private let dictation = Dictation()
    @ObservationIgnored private var wantsToListen = false
    /// Counts listens, so the wind-down of one doesn't end the next.
    @ObservationIgnored private var listens = 0
    /// Add each answered question to today's study notes file.
    var isTakingNotes = UserDefaults.standard.bool(forKey: "askNotes") {
        didSet { UserDefaults.standard.set(isTakingNotes, forKey: "askNotes") }
    }
    /// Read fresh each time, so a folder changed in Settings applies right away.
    private var notes: StudyNotes { StudyNotes() }
    /// An area of the screen picked with Ask About Area, sent with the next question
    /// in place of a screenshot.
    private(set) var area: ScreenCapture.Shot?
    /// What the attached image is called: a dropped file's name, or nil for a picked area.
    private(set) var areaName: String?

    /// A dropped document's text, sent with the next question.
    struct AttachedText {
        let name: String
        let text: String
    }

    private(set) var attachedText: AttachedText?
    /// Guide and check instead of answering. Kept between conversations.
    var isTutoring = UserDefaults.standard.bool(forKey: "askTutorMode") {
        didSet {
            UserDefaults.standard.set(isTutoring, forKey: "askTutorMode")
            if !messages.isEmpty {
                messages.append(Message(role: .note, text: isTutoring ? "Tutor mode on" : "Tutor mode off", symbol: "graduationcap"))
                save()
            }
        }
    }
    /// Bumped whenever the panel is shown, so the view can refocus the field.
    private(set) var focusCount = 0

    @ObservationIgnored private var sessionID: String?
    /// Which conversation this is, for the history: kept when it's reopened.
    @ObservationIgnored private var conversationID = UUID()
    @ObservationIgnored private var started = Date.now
    @ObservationIgnored private let archive: ConversationArchive<Message>
    /// Past conversations, shown in place of this one while browsing.
    private(set) var showingHistory = false
    private(set) var history: [ConversationArchive<Message>.Summary] = []
    var historyQuery = "" { didSet { history = archive.list(matching: historyQuery) } }
    /// The conversation's CLI, kept running between questions.
    @ObservationIgnored private var session: ClaudeProcess?
    /// A one-off request's CLI (reading due dates), while it runs.
    @ObservationIgnored private var oneOff: ClaudeProcess?
    /// The CLI answering right now, so Stop can always reach it (`session` can already
    /// be cleared by the time Stop is pressed).
    @ObservationIgnored private var answering: ClaudeProcess?
    /// The turn in progress came from watching, so turning watching off ends it.
    @ObservationIgnored private var watchTurn = false
    @ObservationIgnored private var idleTimer: Task<Void, Never>?
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var lastActivity = Date.now
    /// Bumped by New Chat, so a turn still finishing can't write into the new one.
    @ObservationIgnored private var chat = 0
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var screenWatch = ScreenWatch()
    @ObservationIgnored private var lastNewScreen = Date.now

    /// Set by the app delegate.
    var close: () -> Void = {}
    var isPanelVisible: () -> Bool = { false }
    /// What Ask Claude is missing before it can answer, shown in an empty conversation.
    var need: SetupState.AskNeed?
    /// Finds that out each time the window opens; set by the app delegate.
    var findNeed: (() async -> SetupState.AskNeed?)?
    var openSetup: () -> Void = {}
    var openSettings: () -> Void = {}
    /// Puts text on the clipboard (a stand-in in tests, so they leave yours alone).
    @ObservationIgnored var writeClipboard: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Called when watching starts or stops, or an unseen reply arrives or is seen.
    var statusChanged: () -> Void = {}
    /// Called for each reply (or error, `true`) that arrives with the window hidden.
    var repliedWhileHidden: (_ isError: Bool) -> Void = { _ in }

    /// Where Ask Claude keeps its files, which CLI it runs and how it sees the screen.
    /// The app uses the defaults; tests swap in a temporary folder, a stand-in CLI and a
    /// made-up screenshot.
    struct Setup {
        var folder = ConfigFile.folder.appending(path: "Ask")
        /// nil: found the usual way (Settings, then the usual install places).
        var claude: URL?
        /// Where the user's own "/" commands are kept.
        var promptsFolder = ConfigFile.folder
        /// Where the model and effort are kept.
        var defaults = UserDefaults.standard
        var capture: @MainActor (ScreenCapture.Scope) async throws -> ScreenCapture.Shot = { try await ScreenCapture.capture($0) }
        /// Reads the text in a screenshot (`true`: the fast pass).
        var readText: @Sendable (CGImage, Bool) async -> [String] = { await TextRecognition.lines(in: $0, fast: $1) }
    }

    @ObservationIgnored let setup: Setup

    init(setup: Setup = Setup()) {
        self.setup = setup
        archive = ConversationArchive(folder: setup.folder.appending(path: "History"))
        restore()
    }

    func didShow() {
        if !isRunning && !isWatching && !isFresh { newChat() }
        hasUnseenReply = false
        focusCount += 1
        loadPrompts()
        warmUp()
        if let findNeed { Task { need = await findNeed() } }
    }

    /// `web` searches the web for this one, whether or not it's on for the chat.
    func send(_ text: String? = nil, web: Bool = false) {
        var question = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        /// What goes to Claude, when that's more than what was typed.
        var expanded: String?
        switch parse(question) {
        case .command(let command, let argument): return run(command, argument)
        case .prompt(let prompt, let argument): expanded = prompt.expanded(argument)
        // Left in the field to fix.
        case .unknown(let name): return fail("Hop doesn\u{2019}t have a /\(name) command. Type / to see them all.")
        case nil: break
        }
        // With something attached, Return on its own asks about it.
        if question.isEmpty && area != nil { question = "What's this? Help me with it." }
        if question.isEmpty && attachedText != nil { question = "Summarize this and help me with it." }
        guard !question.isEmpty, !isRunning else { return }
        draft = ""
        if let file = attachedText {
            // The file is the context, so no screenshot with it.
            attachedText = nil
            return ask(ClaudeCLI.attachmentPrompt(name: file.name, text: file.text, question: expanded ?? question),
                       showing: question + "\n\u{1F4CE} " + file.name, question: question, withScreen: false, web: web || isWebOn)
        }
        ask(expanded ?? question, showing: question, question: question, withScreen: includeScreen || isWatching, web: web || isWebOn)
    }

    /// Attaches an image (an area of the screen, or a dropped picture) to the next question.
    func attach(area image: CGImage, name: String? = nil) {
        do {
            area = try ScreenCapture.shot(area: image)
            areaName = name
            attachedText = nil
            focusCount += 1
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Attaches some text (from a hop:// link) and fills in the question.
    func attach(text: String, name: String, question: String?) {
        attachedText = AttachedText(name: name, text: text)
        area = nil
        if let question { draft = question }
        focusCount += 1
    }

    /// Attaches a web page's whole text from Eclipse's index: `page`, or the tab Eclipse is
    /// showing. `question` fills in the field (nothing is sent until you press Return).
    func attachEclipsePage(_ page: (url: String, title: String?)? = nil, question: String? = nil) {
        Task {
            guard let found = await eclipsePage(page) else { return }
            attachedText = AttachedText(name: found.title, text: "Web page: \(found.url)\n\n" + found.text)
            area = nil
            if let question { draft = question }
            focusCount += 1
        }
    }

    /// The page's address, title and text, or nil after saying why there isn't one.
    private func eclipsePage(_ page: (url: String, title: String?)?) async -> (url: String, title: String, text: String)? {
        var target = page
        if target == nil, let tab = await EclipseControl.currentTab() { target = (tab.url, tab.title) }
        guard let target else {
            fail("Eclipse isn\u{2019}t showing a web page. Open the page in Eclipse, then try again.")
            return nil
        }
        guard let found = await EclipseControl.pageText(target.url) else {
            fail("Eclipse hasn\u{2019}t kept the text of \u{201C}\(target.title ?? target.url)\u{201D} (it skips private windows, pages with a password box, and bank, health and mail sites). Ask about the screen instead.")
            return nil
        }
        return (target.url, found.title, found.text)
    }

    /// Attaches a file dropped on the window: its text, or a picture of it.
    func attach(file url: URL) {
        do {
            switch try FileAttachment.read(url) {
            case .image(let image):
                attach(area: image, name: url.lastPathComponent)
            case .text(let text):
                attachedText = AttachedText(name: url.lastPathComponent, text: text)
                area = nil
                focusCount += 1
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    func removeArea() {
        area = nil
        attachedText = nil
    }

    /// Explains text selected in another app. No screenshot: the text is the question.
    func explain(_ selection: String?, from app: String?) {
        guard let selection else {
            return fail("Nothing selected. Select some text in any app, then press \(Shortcuts.display(.explain)).")
        }
        guard !isRunning else { return fail("Still answering; try again when it\u{2019}s done.") }
        ask(ClaudeCLI.explainPrompt(selection, app: app),
            showing: "Explain \u{201C}\(ClaudeCLI.selectionPreview(selection))\u{201D}", withScreen: false)
    }

    /// Claude rewrites or explains some text (a clipboard entry, from ⌘K). The answer
    /// is the new text, ready for Paste into App.
    func rewrite(_ kind: ClaudeCLI.Rewrite, _ text: String) {
        guard !isRunning else { return fail("Still answering; try again when it\u{2019}s done.") }
        ask(kind.prompt(text), showing: "\(kind.title): \u{201C}\(ClaudeCLI.selectionPreview(text))\u{201D}", withScreen: false)
    }

    /// Sends `prompt`, shown in the conversation as `shown`. `onAnswer` gets the reply
    /// in place of the usual notes entry. `question` is what the user typed, if they did;
    /// `model` answers just this one, in place of the one in use. Without
    /// `usingArea`, an attached area waits for the next question.
    func ask(_ prompt: String, showing shown: String, question: String? = nil, withScreen: Bool,
             usingArea: Bool = true, shot given: ScreenCapture.Shot? = nil, model: String? = nil, web: Bool = false,
             onAnswer: ((String) -> Void)? = nil) {
        isRunning = true
        stopped = false
        // The turn belongs to this conversation even if New Chat comes during the capture.
        let chat = self.chat
        let message = Message(role: .user, text: shown, question: question, web: web ? true : nil)
        messages.append(message)
        let attached = given ?? (usingArea ? area : nil)
        if given == nil, usingArea { area = nil }
        Task {
            var shot = attached
            if shot == nil && withScreen {
                do {
                    shot = try await setup.capture(.display)
                } catch {
                    guard self.chat == chat else { return }
                    isRunning = false
                    return fail(error.localizedDescription)
                }
            }
            await run(prompt, shot: shot, after: message.id, onAnswer: onAnswer, chat: chat, model: model, web: web)
        }
    }

    /// A command Claude Code answers itself. Only /compact uses Claude.
    func askClaudeCode(_ command: SlashCommand, _ argument: String?) {
        let text = "/" + command.rawValue + (argument.map { " " + $0 } ?? "")
        guard !isRunning else {
            draft = text
            return fail("Still answering; try again when it\u{2019}s done.")
        }
        ask(text, showing: text, withScreen: false, usingArea: false) { [weak self] answer in
            guard let self else { return }
            if answer.isEmpty {
                note(command == .compact ? "Conversation compacted" : "Done", symbol: "checkmark.circle")
            }
        }
    }

    func note(_ text: String, symbol: String) {
        messages.append(Message(role: .note, text: text, symbol: symbol))
        save()
    }

    func stop() {
        guard isRunning else { return }
        stopped = true
        // A turn can't be cut short inside the CLI, so it goes; the next question starts
        // a new one that resumes the same conversation.
        answering?.terminate()
        session?.terminate()
        session = nil
        oneOff?.terminate()
    }

    /// Moves on from this conversation. A turn still finishing sees the change and leaves
    /// the new conversation alone, so it's ended here, including the "answering" state;
    /// left to the turn, it would stay set and Ask would ignore every question after.
    private func leaveConversation() {
        chat += 1
        isRunning = false
        isSearching = false
        answering = nil
        watchTurn = false
        session?.terminate()
        session = nil
    }

    func newChat() {
        stopWatching()
        stop()
        archiveConversation()
        leaveConversation()
        conversationID = UUID()
        started = .now
        messages = []
        isWebOn = false
        sessionID = nil
        draft = ""
        try? FileManager.default.removeItem(at: savedFile)
        if isPanelVisible() { warmUp() }
    }

    /// Copies an answer as plain text; `markdown` keeps its formatting, for notes apps.
    func copy(_ message: Message, markdown: Bool = false) {
        writeClipboard(markdown ? message.text : Markdown.plainText(message.text))
    }

    /// Set by the app delegate: pastes into the app you're using.
    var pasteIntoApp: (String) -> Void = { _ in }

    /// Pastes an answer, as plain text, into the app you're using.
    func paste(_ message: Message) {
        pasteIntoApp(Markdown.plainText(message.text))
    }

    /// ⌃⌥V: the latest answer, into the app you're using.
    func pasteLatestAnswer() {
        guard let answer = messages.last(where: { $0.role == .claude && !$0.text.isEmpty }) else {
            return Toast.show("No answer to paste yet", symbol: "text.bubble")
        }
        paste(answer)
    }

    // MARK: Voice

    func toggleListening() {
        if isListening || wantsToListen { stopListening(send: true) } else { startListening() }
    }

    /// Listens for a spoken question; what's heard goes in the draft, after anything
    /// already typed.
    func startListening() {
        guard !wantsToListen else { return }
        wantsToListen = true
        listens += 1
        let typed = draft.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                try await dictation.start { heard in
                    guard self.isListening else { return }
                    self.draft = typed.isEmpty ? heard : typed + " " + heard
                }
            } catch {
                wantsToListen = false
                return fail(error.localizedDescription)
            }
            isListening = true
            // Let go before the microphone was even ready.
            if !wantsToListen { stopListening(send: true) }
        }
    }

    /// Stops listening and, with `send`, asks what was heard once the last words are in.
    func stopListening(send: Bool) {
        wantsToListen = false
        // Always stop the microphone itself, even if this listen hadn't been marked as
        // started yet, so it can't be left on.
        let wasListening = isListening || dictation.isListening
        dictation.stop()
        guard wasListening else { return }
        let listen = listens
        Task {
            // The recognizer delivers its final words just after the audio stops.
            try? await Task.sleep(for: .milliseconds(400))
            // Pressed again meanwhile: that listen carries on from this one's words and
            // sends them all when it ends.
            guard listen == listens, !wantsToListen else { return }
            isListening = false
            if send { self.send() }
        }
    }

    // MARK: Watch mode

    func toggleWatching() {
        if isWatching { stopWatching() } else { startWatching() }
    }

    /// Watching without opening the window, from the menu bar. Replies wait behind a dot
    /// on the hare.
    func watchQuietly() {
        guard !isWatching else { return }
        if !isRunning && !isFresh { newChat() }
        startWatching()
    }

    /// Shows Claude the window you're working in now, then again each time it changes
    /// and settles (switching to another app counts). It carries on with the Ask window
    /// hidden; answers that arrive then put a dot on the menu bar hare.
    private func startWatching() {
        isWatching = true
        screenWatch = ScreenWatch()
        lastNewScreen = .now
        watcher = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                guard let self else { return }
                if Date.now.timeIntervalSince(lastNewScreen) > watchIdleLimit {
                    stopWatching()
                    let minutes = Int(watchIdleLimit / 60)
                    messages.append(Message(role: .note, text: "Stopped watching after \(minutes) minutes with nothing new", symbol: "eye.slash"))
                    return
                }
                if !isRunning {
                    await look(first: first)
                    first = false
                }
                try? await Task.sleep(for: .seconds(first ? 0.5 : 3))
            }
        }
    }

    /// Watching stops by itself after this long without a new screen, so a forgotten
    /// session doesn't keep using Claude. 20 minutes unless set with
    /// `defaults write com.masonkimball.Hop watchIdleMinutes -int 45`.
    private var watchIdleLimit: TimeInterval {
        let minutes = UserDefaults.standard.integer(forKey: "watchIdleMinutes")
        return Double(minutes > 0 ? minutes : 20) * 60
    }

    func stopWatching() {
        watcher?.cancel()
        watcher = nil
        isWatching = false
        // Turning the eye off also ends the answer to the screen it sent.
        if watchTurn { stop() }
    }

    private func look(first: Bool) async {
        let shot: ScreenCapture.Shot
        do {
            shot = try await setup.capture(.frontWindow)
        } catch {
            stopWatching()
            return fail(error.localizedDescription)
        }
        guard isWatching, !isRunning, screenWatch.needsCheck(shot.thumbnail) else { return }
        let lines = ScreenWatch.lines(in: await setup.readText(shot.image, true))
        guard isWatching, !isRunning, screenWatch.isNew(shot.thumbnail, lines: lines) else { return }
        screenWatch.sent(shot.thumbnail, lines: lines)
        lastNewScreen = .now
        isRunning = true
        stopped = false
        let place = shot.appName.map { " in \($0)" } ?? ""
        let marker = Message(role: .watch, text: (first ? "Watching" : "New screen") + place, withScreen: true)
        messages.append(marker)
        var prompt = first ? ClaudeCLI.watchStartPrompt : ClaudeCLI.watchUpdatePrompt
        if let app = shot.appName { prompt += " (This screenshot is just my \(app) window.)" }
        // Its own task: cancelling the watcher (turning the eye off) would otherwise cut
        // the answer's stream off mid-turn and leave the CLI running with no way to stop it.
        // Stopping goes through stop() instead, which ends the CLI cleanly.
        watchTurn = true
        let chat = self.chat
        let turn = Task { await run(prompt, shot: shot, after: marker.id, quietIfNothingNew: !first, chat: chat) }
        await turn.value
        watchTurn = false
    }

    // MARK: Error helper

    /// Explains an error the error helper spotted, from a careful read of the window's
    /// text plus the screenshot.
    func explainError(_ found: ErrorWatcher.Found) {
        guard !isRunning else { return fail("Still answering; try again when it\u{2019}s done.") }
        // Busy from now: reading the error takes a second or so, and a question or a watch
        // turn starting meanwhile would share the CLI with this one and cross their answers.
        isRunning = true
        stopped = false
        let chat = self.chat
        Task {
            let lines = await setup.readText(found.shot.image, false)
            guard self.chat == chat else { return }
            guard !stopped else {
                isRunning = false
                return
            }
            let errors = ErrorScan.errorLines(lines)
            let excerpt = errors.isEmpty ? lines.suffix(30).joined(separator: "\n") : ErrorScan.excerpt(lines, errors: errors)
            let place = found.app.map { " in \($0)" } ?? ""
            ask(ErrorScan.explainPrompt(excerpt, app: found.app),
                showing: "Explain the error\(place): \u{201C}\(ClaudeCLI.selectionPreview(found.preview, length: 100))\u{201D}",
                withScreen: false, shot: found.shot)
        }
    }

    // MARK: Due dates to Daybook

    /// Reads the due dates on the window you're using (or an attached area) and lists
    /// them to check over before they go to Daybook.
    /// With `page`, or with Eclipse in front, from that page's whole text (every date on
    /// it, not only what fits on screen); otherwise from a screenshot.
    func findDeadlines(page: (url: String, title: String?)? = nil) {
        guard !isRunning else { return fail("Still answering; try again when it\u{2019}s done.") }
        isRunning = true
        stopped = false
        let attached = area
        area = nil
        let chat = self.chat
        Task {
            defer { if self.chat == chat { isRunning = false; oneOff = nil; save() } }
            // A page's text, when there's one to use: asked for, or Eclipse in front.
            var text: (url: String, title: String, text: String)?
            if attached == nil, page != nil || (Integrations.isOn(.eclipse) && EclipseControl.isFrontmost) {
                var target = page
                if target == nil, let tab = await EclipseControl.currentTab() { target = (tab.url, tab.title) }
                if let target, let found = await EclipseControl.pageText(target.url) { text = (target.url, found.title, found.text) }
            }
            var shot: ScreenCapture.Shot?
            if text == nil {
                do {
                    if let attached { shot = attached } else { shot = try await setup.capture(.frontWindow) }
                } catch {
                    return self.chat == chat ? fail(error.localizedDescription) : ()
                }
            }
            // New Chat or Stop while the page or screenshot was read.
            guard self.chat == chat, !stopped else { return }
            let place = text.map { " in \u{201C}\($0.title)\u{201D}" }
                ?? (attached != nil ? " in the selected area" : shot?.appName.map { " in \($0)" } ?? "")
            messages.append(Message(role: .user, text: "Find due dates\(place)", withScreen: shot != nil))
            let result = await complete(Deadlines.prompt(page: text.map { ($0.title, $0.text) }), shot: shot)
            guard self.chat == chat else { return }
            switch result {
            case .failure(let failure):
                if !stopped { fail(failure.message) }
            case .success(let reply):
                guard let items = Deadlines.parse(reply) else {
                    return fail("Couldn\u{2019}t read the due dates from Claude\u{2019}s reply. Try again, or ask about them instead.")
                }
                let already = items.filter(wasAdded).count
                let found = "\(items.count) due date\(items.count == 1 ? "" : "s") found"
                let text = items.isEmpty ? "No due dates on this screen. Scroll to them, or pick an area with \(Shortcuts.display(.askArea)), and try again."
                    : already == items.count ? "\(found), all already in Daybook."
                    : already > 0 ? "\(found); \(already) already in Daybook, so those are unticked. Untick any others you don\u{2019}t want, then add them."
                    : "\(found). Untick any you don\u{2019}t want, then add them."
                messages.append(Message(role: items.isEmpty ? .claude : .deadlines, text: text, deadlines: items.isEmpty ? nil : items))
            }
        }
    }

    /// Sends the chosen due dates of a list to Daybook as tasks.
    func addToDaybook(_ messageID: UUID, keeping chosen: [Deadlines.Item]) {
        for item in chosen {
            guard let text = Deadlines.quickAddText(item) else { continue }
            var link = URLComponents()
            link.scheme = "daybook"
            link.host = "add-task"
            link.queryItems = [URLQueryItem(name: "text", value: text)]
            guard let url = link.url else { continue }
            // In the background, without bringing Daybook forward.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.open(url, configuration: configuration) { _, error in
                guard let error else { return }
                Task { @MainActor in self.fail("Couldn\u{2019}t reach Daybook: \(error.localizedDescription)") }
            }
        }
        update(messageID) { $0.added = chosen.count }
        save()
        addedDeadlines.formUnion(chosen.map(Deadlines.key))
        if let data = try? JSONEncoder().encode(addedDeadlines.sorted()) {
            try? data.write(to: addedDeadlinesFile, options: .atomic)
        }
    }

    /// Due dates already sent to Daybook from Hop, so reading the same syllabus again
    /// doesn't add them twice.
    @ObservationIgnored private lazy var addedDeadlines: Set<String> = {
        guard let data = try? Data(contentsOf: addedDeadlinesFile),
              let keys = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(keys)
    }()

    private var addedDeadlinesFile: URL { setup.folder.appending(path: "added-deadlines.json") }

    func wasAdded(_ item: Deadlines.Item) -> Bool { addedDeadlines.contains(Deadlines.key(item)) }

    // MARK: Study notes

    var notesFile: URL { notes.file(for: .now) }

    /// Claude, with the whole conversation in mind, writes a review sheet; it's shown
    /// here and saved at the end of today's notes.
    func makeStudyGuide() {
        guard !messages.isEmpty else { return fail("Ask about some problems first; the study guide is made from this conversation.") }
        guard !isRunning else { return fail("Still answering; try again when it\u{2019}s done.") }
        ask(StudyNotes.studyGuidePrompt, showing: "Make a study guide", withScreen: false) { [weak self] guide in
            guard let self else { return }
            if writeNote(StudyNotes.studyGuide(guide, at: .now)) {
                messages.append(Message(role: .note, text: "Saved to \(notesFile.lastPathComponent) in \(notes.folder.lastPathComponent)",
                                        symbol: "note.text"))
            }
        }
    }

    func openNotes() {
        if FileManager.default.fileExists(atPath: notesFile.path) {
            NSWorkspace.shared.open(notesFile)
        } else if FileManager.default.fileExists(atPath: notes.folder.path) {
            NSWorkspace.shared.open(notes.folder)
        } else {
            fail("No notes yet. Turn on Take Notes and they\u{2019}ll start with the next answer.")
        }
    }

    @discardableResult
    private func writeNote(_ markdown: String) -> Bool {
        do {
            try notes.append(markdown)
            return true
        } catch {
            fail("Couldn\u{2019}t save to your notes: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: Memory

    private struct Saved: Codable {
        var sessionID: String?
        var messages: [Message]
        var lastActivity: Date
        // Optional: files saved before history existed don't have them.
        var id: UUID?
        var started: Date?
    }

    private var savedFile: URL { setup.folder.appending(path: "conversation.json") }

    /// How long a conversation is kept with nothing asked. 3 hours unless set with
    /// `defaults write com.masonkimball.Hop askMemoryHours -float 8`.
    private var memoryWindow: TimeInterval {
        let hours = UserDefaults.standard.double(forKey: "askMemoryHours")
        return (hours > 0 ? hours : 3) * 3600
    }

    private var isFresh: Bool { Date.now.timeIntervalSince(lastActivity) < memoryWindow }

    private func save() {
        lastActivity = .now
        let saved = Saved(sessionID: sessionID, messages: messages, lastActivity: lastActivity, id: conversationID, started: started)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: savedFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: savedFile, options: .atomic)
    }

    private func restore() {
        guard let data = try? Data(contentsOf: savedFile),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        lastActivity = saved.lastActivity
        sessionID = saved.sessionID
        messages = saved.messages
        conversationID = saved.id ?? UUID()
        started = saved.started ?? saved.lastActivity
        // Gone quiet too long: into the history, and a fresh start.
        if !isFresh { newChat() }
    }

    // MARK: History

    /// Saves this conversation to the history (replacing its earlier copy, if it was
    /// reopened). Conversations with nothing asked aren't kept.
    private func archiveConversation() {
        guard let first = messages.first(where: { ($0.role == .user && !isCommand($0.text)) || $0.role == .watch }) else { return }
        let conversation = ConversationArchive<Message>.Conversation(
            id: conversationID, title: ConversationArchive<Message>.title(from: first.text), started: started,
            updated: lastActivity, sessionID: sessionID, messages: messages)
        try? archive.save(conversation, text: messages.map(\.text).joined(separator: " "))
    }

    func toggleHistory() {
        showingHistory.toggle()
        if showingHistory {
            historyQuery = ""
            history = archive.list()
        }
    }

    /// Reopens a past conversation, resuming its Claude session so Claude remembers it.
    func openConversation(_ id: UUID) {
        guard let past = archive.load(id) else { return fail("That conversation couldn\u{2019}t be opened.") }
        if id != conversationID {
            stopWatching()
            stop()
            archiveConversation()
            leaveConversation()
            conversationID = past.id
            started = past.started
            sessionID = past.sessionID
            messages = past.messages
            isWebOn = false
            save()
        }
        showingHistory = false
        warmUp()
    }

    func deleteConversation(_ id: UUID) {
        archive.delete(id)
        history = archive.list(matching: historyQuery)
    }

    // MARK: Quiz

    enum QuizSource {
        case conversation
        case notes(URL)
        case file(URL)
        /// A web page's text from Eclipse's index; nil for the tab Eclipse is showing.
        case page(url: String?, title: String?)
    }

    /// Notes files, newest first, for Quiz Me.
    var recentNotes: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: notes.folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(8).map { $0 }
    }

    /// Claude quizzes you, one question at a time. Notes and files start a new
    /// conversation for it; the conversation itself is quizzed where it is.
    func startQuiz(_ source: QuizSource) {
        guard !isRunning else { return fail("Still answering; try again when it\u{2019}s done.") }
        showingHistory = false
        switch source {
        case .conversation:
            guard messages.contains(where: { $0.role == .claude }) else {
                return fail("Nothing to be quizzed on here yet. Quiz on your notes or a file instead.")
            }
            ask(Quiz.prompt(material: nil, source: ""), showing: "Quiz me on this conversation", withScreen: false)
        case .notes(let url):
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return fail("Couldn\u{2019}t read \(url.lastPathComponent).") }
            newChat()
            let day = url.deletingPathExtension().lastPathComponent
            ask(Quiz.prompt(material: text, source: "my study notes from \(day)"), showing: "Quiz me on my notes from \(day)", withScreen: false)
        case .page(let url, let title):
            Task {
                guard let found = await eclipsePage(url.map { ($0, title) }) else { return }
                newChat()
                ask(Quiz.prompt(material: found.text, source: "the web page \u{201C}\(found.title)\u{201D}"),
                    showing: "Quiz me on \u{201C}\(found.title)\u{201D}", withScreen: false)
            }
        case .file(let url):
            do {
                switch try FileAttachment.read(url) {
                case .text(let text):
                    newChat()
                    ask(Quiz.prompt(material: text, source: url.lastPathComponent), showing: "Quiz me on \(url.lastPathComponent)", withScreen: false)
                case .image(let image):
                    newChat()
                    let shot = try ScreenCapture.shot(area: image)
                    ask(Quiz.prompt(material: "(the attached picture)", source: url.lastPathComponent),
                        showing: "Quiz me on \(url.lastPathComponent)", withScreen: false, shot: shot)
                }
            } catch {
                fail(error.localizedDescription)
            }
        }
    }


    // MARK: Running the CLI

    private var model: String? { setup.defaults.string(forKey: Self.modelKey) }
    private var effort: String? { setup.defaults.string(forKey: Self.effortKey) }

    /// The conversation's CLI: the running one, or a new one that resumes the
    /// conversation when there's none yet or tutor mode, the model or the effort changed.
    /// `once` is a model for just this turn, and `web` whether it can search the web.
    private func conversationProcess(model once: String? = nil, web: Bool) throws(ClaudeProcess.Failure) -> ClaudeProcess {
        let model = once ?? self.model
        if let session, session.isAlive, session.model == model, session.effort == effort, session.tutor == isTutoring, session.web == web { return session }
        session?.terminate()
        let started = try ClaudeProcess(arguments: ClaudeCLI.arguments(resuming: sessionID, model: model, effort: effort, tutor: isTutoring, web: web),
                                        model: model, effort: effort, tutor: isTutoring, web: web, errorLogName: "last-error.log",
                                        executable: setup.claude, folder: setup.folder)
        session = started
        return started
    }

    /// Starts the CLI before the question comes, so it's ready when it does. Starting
    /// it doesn't use any Claude usage; only messages do.
    func warmUp() {
        guard !isRunning else { return }
        // What comes next while watching is most likely a new screen, which goes without.
        _ = try? conversationProcess(web: isWebOn && !isWatching)
        resetIdleTimer()
    }

    /// A conversation left alone for 15 minutes gives its CLI back; the next question
    /// starts a new one that picks up where it left off.
    private func resetIdleTimer() {
        idleTimer?.cancel()
        idleTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15 * 60))
            guard let self, !Task.isCancelled, !isRunning else { return }
            session?.terminate()
            session = nil
        }
    }

    /// One turn. `prompt` goes to Claude with `shot`; the reply goes after the message
    /// `after`, which gets marked as having sent a screenshot. With `quietIfNothingNew`,
    /// a `ClaudeCLI.nothingNew` reply removes the turn instead of showing it.
    /// `chat` is the conversation the turn was queued in (nil: the current one); if
    /// that's no longer the one open, the turn doesn't start.
    private func run(_ prompt: String, shot: ScreenCapture.Shot?, after: UUID, quietIfNothingNew: Bool = false,
                     onAnswer: ((String) -> Void)? = nil, retried: Bool = false, chat queued: Int? = nil, model: String? = nil, web: Bool = false) async {
        let chat = queued ?? self.chat
        // Queued in a conversation that's since been left (New Chat while the screenshot
        // was being taken): leaving it already ended this turn.
        guard self.chat == chat else { return }
        defer {
            if self.chat == chat {
                isRunning = false
                isSearching = false
                save()
                resetIdleTimer()
                // Back to the usual model and tools, ready for the next question.
                if model != nil || web != (isWebOn && !isWatching), !stopped { warmUp() }
            }
        }
        if shot != nil { update(after) { $0.withScreen = true } }
        // Stopped while the turn was getting ready (taking the screenshot, or a watch
        // turn not started yet): there was no CLI to stop then, so don't start one now.
        // `stopped` is cleared where a turn is queued, not here, or that Stop would be lost.
        guard !stopped else { return }

        let claude: ClaudeProcess
        do {
            claude = try conversationProcess(model: model, web: web)
        } catch {
            return fail(error.message)
        }
        answering = claude
        defer { if answering === claude { answering = nil } }

        // The reply is added once there's something to show. A watch reply waits until
        // it can't be "nothing new", so that one never flashes up.
        var answer = ""
        var reply: UUID?
        var streamed = false
        var finished = false
        /// It wrote something, then searched: what comes next starts a new paragraph.
        var searched = false
        func join(_ text: String) -> String {
            defer { searched = false }
            return searched && !answer.isEmpty ? answer + "\n\n" + text : answer + text
        }
        func show(_ text: String) {
            answer = text
            guard self.chat == chat else { return }
            if reply == nil, !answer.isEmpty, !(quietIfNothingNew && ClaudeCLI.mightBeNothingNew(answer)) {
                let message = Message(role: .claude, text: "")
                reply = message.id
                messages.append(message)
            }
            if let reply { update(reply) { $0.text = answer } }
        }

        for await event in claude.turn(prompt, screenshot: shot?.jpeg) {
            guard self.chat == chat else { continue }
            switch event {
            case .started(let id):
                sessionID = id
            case .searching:
                searched = true
                isSearching = true
            case .textDelta(let text):
                streamed = true
                isSearching = false
                show(join(text))
            case .message(let text):
                isSearching = false
                if !streamed { show(join(text)) }
            case .finished(let id, let result, let isError):
                finished = true
                if let id { sessionID = id }
                if isError {
                    if let reply { messages.removeAll { $0.id == reply } }
                    return fail(ClaudeCLI.explain(result))
                }
                if answer.isEmpty { show(result) }
                if quietIfNothingNew && ClaudeCLI.mightBeNothingNew(answer) {
                    messages.removeAll { $0.id == after || $0.id == reply }
                    return
                }
                noteIfHidden(isError: false)
                if let onAnswer {
                    onAnswer(answer)
                } else if isTakingNotes, !answer.isEmpty {
                    let asked = messages.first { $0.id == after }
                    // "Try again" goes under the question it retried.
                    let isRetry = asked.map { !$0.text.contains($0.question ?? "") } ?? false
                    let question = (isRetry ? asked?.question : asked?.text) ?? "Question"
                    writeNote(StudyNotes.entry(question: question, answer: answer, at: .now))
                }
            }
        }

        guard !finished, self.chat == chat else { return }
        // The CLI exited partway: stopped, or something went wrong.
        if answer.isEmpty, let reply { messages.removeAll { $0.id == reply } }
        if session === claude { session = nil }
        guard !stopped else { return }
        let error = await claude.errorText()
        HopLog.shared.error("Ask Claude stopped: \(Self.logLine(error))")
        // Reopened from the history, but Claude Code has since cleaned up its session:
        // carry on in a new one, with the conversation so far given as text.
        if ClaudeCLI.isMissingSession(error), !retried, self.chat == chat {
            // A command is about the session itself, so there's nothing to hand over yet;
            // the next question does that.
            if case .command(let command, _)? = SlashCommand.parse(prompt), command.isClaudeCodes {
                return fail("Claude Code no longer has this conversation\u{2019}s session. Ask something to carry on in a new one, then try /\(command.rawValue) again.")
            }
            sessionID = nil
            let before = messages.prefix { $0.id != after }
                .filter { $0.role == .user || $0.role == .claude }
                .map { (isUser: $0.role == .user, text: $0.text) }
            return await run(ClaudeCLI.continuePrompt(transcript: Array(before), question: prompt), shot: shot, after: after,
                             quietIfNothingNew: quietIfNothingNew, onAnswer: onAnswer, retried: true, chat: chat, model: model, web: web)
        }
        fail(error)
    }

    /// A one-off request outside the conversation: Claude's whole reply, or what went wrong.
    private func complete(_ prompt: String, shot: ScreenCapture.Shot?) async -> Result<String, ClaudeProcess.Failure> {
        let claude: ClaudeProcess
        do {
            claude = try ClaudeProcess(arguments: ClaudeCLI.arguments(resuming: nil, model: model, effort: effort, persist: false),
                                       model: model, effort: effort, tutor: false, errorLogName: "one-off-error.log",
                                       executable: setup.claude, folder: setup.folder)
        } catch {
            return .failure(error)
        }
        oneOff = claude
        guard !stopped else {
            claude.terminate()
            return .failure(.init(message: "Stopped."))
        }
        let events = claude.turn(prompt, screenshot: shot?.jpeg)
        claude.finishInput()
        var answer = ""
        for await event in events {
            switch event {
            case .finished(_, let result, let isError):
                return isError ? .failure(.init(message: ClaudeCLI.explain(result))) : .success(answer.isEmpty ? result : answer)
            case .message(let text):
                answer += text
            default:
                break
            }
        }
        if stopped { return .failure(.init(message: "Stopped.")) }
        let error = await claude.errorText()
        HopLog.shared.error("Claude one-off failed: \(Self.logLine(error))")
        return .failure(.init(message: error))
    }

    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        if let index = messages.firstIndex(where: { $0.id == id }) { change(&messages[index]) }
    }

    /// What kind of error it was, for Hop's log: never its text, which could quote
    /// what was asked or attached.
    static func logLine(_ error: String) -> String {
        let lower = error.lowercased()
        let kinds: [(String, [String])] = [
            ("Claude Code not found", ["couldn\u{2019}t find claude", "couldn't find claude"]),
            ("not signed in", ["isn\u{2019}t signed in", "/login", "authenticate", "401", "not logged in"]),
            ("usage or rate limit", ["rate limit", "usage limit", "limit reached", "429", "overloaded"]),
            ("network", ["network", "offline", "connection", "timed out", "enotfound", "econn"]),
            ("conversation no longer available", ["no conversation found"]),
            ("stopped without answering", ["stopped without answering"]),
        ]
        return kinds.first { _, words in words.contains { lower.contains($0) } }?.0 ?? "other error"
    }

    func fail(_ text: String) {
        messages.append(Message(role: .error, text: text))
        noteIfHidden(isError: true)
    }

    /// A reply nobody saw arrive: a dot on the menu bar hare and a notification.
    private func noteIfHidden(isError: Bool) {
        guard !isPanelVisible() else { return }
        hasUnseenReply = true
        repliedWhileHidden(isError)
    }
}
