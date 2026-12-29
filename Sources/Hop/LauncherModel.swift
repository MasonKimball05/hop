import AppKit
import HopCore
import Observation

/// What the launcher shows and what Enter does, for every mode. Each feature's
/// rows and actions live in its own file (LauncherModel+Repos.swift, ...); this
/// file has the shared state, navigation, and the main search that combines them.
@MainActor
@Observable
final class LauncherModel {
    enum Mode: Equatable {
        case search
        case clipboard
        case snippets
        case homebase
        case homebaseApp(HomebaseClient.App)
        case checkup(String)
        case repos
        case repo(Repo)
        case ports(Int) // 0 = every port
        case port(ListeningPort)
        case library
        case jobs
        case daybook
        /// Finished focus sessions, added up.
        case focusTime
        /// An extension command's list, with the argument it ran with.
        case extensionList(ExtensionCommand, String?)
        /// Giving a result (by key, with its title) an alias, a quick key or a shortcut.
        case setAlias(String, String)
        case setQuickKey(String, String)
        case setShortcut(String, String)
        /// Every key the launcher knows (⌘/).
        case keys
        /// A command's own page, for what it takes ("Check Site": a site's address).
        case command(CommandPage)
        /// What a file can be converted to.
        case convert(URL)
        /// A colour picked off the screen, ready to copy.
        case color(PickedColor)
        /// What Sweep found to clean up.
        case sweep
        /// Umbra's devices and workspaces.
        case umbra

        /// The main search, or a command's page, which searches as if its word were typed.
        var isSearch: Bool {
            switch self {
            case .search, .command: true
            default: false
            }
        }

        /// Whether keys pressed go to recording instead of the search field.
        var isRecordingKeys: Bool {
            switch self {
            case .setQuickKey, .setShortcut: true
            default: false
            }
        }

        var title: String? {
            switch self {
            case .search: nil
            case .clipboard: "Clipboard"
            case .snippets: "Snippets"
            case .homebase: "Homebase"
            case .homebaseApp(let app): app.displayName
            case .checkup(let site): site
            case .repos: "Repos"
            case .repo(let repo): repo.name
            case .ports(let port): port == 0 ? "Ports" : "Port \(port)"
            case .port(let port): ":\(port.port) \(port.command)"
            case .library: "Library"
            case .jobs: "Jobs"
            case .daybook: "Daybook"
            case .focusTime: "Focus Time"
            case .extensionList(let command, _): command.spec.name
            case .setAlias: "Alias"
            case .setQuickKey: "Quick Key"
            case .setShortcut: "Shortcut"
            case .keys: "Keyboard Shortcuts"
            case .command(let page): page.name
            case .convert: "Convert"
            case .color: "Color"
            case .sweep: "Sweep"
            case .umbra: "Umbra"
            }
        }

        /// Where Escape goes from here.
        var parent: Mode? {
            switch self {
            case .search: nil
            case .homebaseApp: .homebase
            case .repo: .repos
            case .port: .ports(0)
            case .convert: .command(LauncherModel.convertPage)
            default: .search
            }
        }
    }

    enum Icon {
        case app(URL)
        /// A picture file, like a site's favicon.
        case image(URL)
        case symbol(String, NSColor? = nil)
    }

    struct Row: Identifiable {
        let id: String
        var title: String
        var subtitle: String?
        var icon: Icon
        var accessory: String?
        /// What Enter does, shown in the footer. Empty for rows that do nothing.
        var actionName: String = ""
        var action: (@MainActor () -> Void)?
        /// ⌘⌫ on this row, when it can be deleted. Returns what puts it back (⌘Z).
        var delete: (@MainActor () -> (@MainActor () -> Void)?)?
        /// More it can do, listed by ⌘K after what Return does.
        var actions: [RowAction] = []
        /// What Tab fills in; the title when nil.
        var completion: String?
        /// What ⌘C copies: an answer, a path, a link, a clip.
        var copyText: String?
        /// A file or app, which can be dragged out of the list.
        var fileURL: URL?
        /// A heading above this row, the first of its group.
        var section: String?
    }

    struct RowAction: Identifiable {
        var id: String { title }
        let title: String
        let symbol: String
        /// Asks Claude (shown with a sparkle, since it uses Claude usage).
        var isClaude = false
        let run: @MainActor () -> Void
    }

    // MARK: Shared state

    private(set) var mode: Mode = .search {
        didSet {
            // Hop's shortcuts, and results' shortcuts, would catch the keys being recorded.
            if mode.isRecordingKeys != oldValue.isRecordingKeys { recordingKeys(mode.isRecordingKeys) }
        }
    }
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            refresh()
            searchFilesIfAsked()
            searchPagesIfAsked()
            lookUpVideoIfAsked()
            rerunExtensionIfFiltering()
        }
    }
    private(set) var rows: [Row] = []
    var selection = 0
    var message: String?
    var isLoading = false
    /// The ⌘K list for the selected row.
    var actionsShown = false
    var actionSelection = 0
    /// Where that list is, from the launcher's top left.
    @ObservationIgnored var actionsFrame = CGRect.zero
    /// Bumped every time the panel opens, so the view can refocus the field.
    private(set) var openCount = 0
    /// Aliases, quick keys and shortcuts given to results.
    var bindings = Bindings.load()
    /// ⌘ is held: the first nine rows show ⌘1…⌘9.
    var commandHeld = false
    /// Where the launcher was when it was last closed without choosing anything, to
    /// pick up from if it opens again soon.
    @ObservationIgnored var leftOff: (mode: Mode, query: String, selection: Int, at: Date)?
    @ObservationIgnored var actedAt: Date?
    /// The last search something was chosen from, for ↑ in an empty field.
    @ObservationIgnored var lastSearch: String?
    /// What the last ⌘⌫ removed, and how to put it back, until the launcher closes.
    @ObservationIgnored var pendingUndo: (title: String, undo: @MainActor () -> Void)?
    /// Puts text on the clipboard (a stand-in in tests, so they leave yours alone).
    @ObservationIgnored var writeClipboard: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Whether the search field has text selected, so ⌘C copies that instead.
    var fieldHasSelection: () -> Bool = { false }
    static let resumeKey = "launcher.resume"
    static let clickKey = "launcher.click"
    static let resumeWindow: TimeInterval = 30

    /// Set by the app delegate.
    var hide: () -> Void = {}
    var paste: (String) -> Void = { _ in }
    var askAboutFile: (URL) -> Void = { _ in }
    var rewrite: (ClaudeCLI.Rewrite, String) -> Void = { _, _ in }
    var askHistory: () -> Void = {}
    var startFocus: (Int, String?) -> Void = { _, _ in }
    var endFocus: () -> Void = {}
    var cancelFocus: () -> Void = {}
    var focusStatus: () -> (session: FocusSession, remaining: Int)? = { nil }
    var startBreak: (Int) -> Void = { _ in }
    /// The break going on, and (if it followed a session) what goes back to focusing.
    var breakStatus: () -> (remaining: Int, next: FocusNextPanel.Choice?)? = { nil }
    @ObservationIgnored var focusLog = FocusLogStore(file: FocusLogStore.defaultFile)
    var showBrief: () -> Void = {}
    /// Ask Claude about (or be quizzed on) the page Eclipse is showing.
    var askAboutPage: () -> Void = {}
    var quizOnPage: () -> Void = {}
    var quiz: () -> Void = {}
    /// Opens Ask Claude, sending the question with a screenshot when there is one.
    var ask: (String?) -> Void = { _ in }
    var explainSelection: () -> Void = {}
    var copyTextFromScreen: () -> Void = {}
    var askAboutArea: () -> Void = {}
    var findDeadlines: () -> Void = {}
    var explainError: () -> Void = {}
    var isWatchingErrors: () -> Bool = { false }
    var watchErrors: (Bool) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var showWelcome: () -> Void = {}
    var dictate: () -> Void = {}
    /// Opens the launcher again at a page, after something else was in front.
    var showAgain: (Mode) -> Void = { _ in }
    /// Pauses (true) and restores Hop's global shortcuts while keys are recorded.
    var recordingKeys: (Bool) -> Void = { _ in }
    /// After a result's shortcut changes, so it can be registered.
    var bindingsChanged: () -> Void = {}
    /// Whether no other app has this shortcut, tried before it's saved.
    var shortcutIsFree: (Shortcut) -> Bool = { _ in true }

    // Feature state, used by the extensions.
    var apps: [AppEntry] = []
    var usage: UsageCounts
    /// What suggestions are learned from; nil (as in tests) learns nothing.
    @ObservationIgnored var habitStore: HabitStore?
    @ObservationIgnored var suggestions = Suggestions()
    /// Installed apps by real path, and the kind of work each is for.
    @ObservationIgnored var appKeys: [String: String] = [:]
    @ObservationIgnored var workflows: [String: AppWorkflow] = [:]
    var clipboard = ClipboardHistory()
    var homebaseApps: [HomebaseClient.App] = []
    var checkupReport: CheckupClient.Report?
    var repos: [Repo] = []
    var repoStatus: [URL: RepoStatus] = [:]
    var repoIDE: [URL: Repos.IDE] = [:]
    var ports: [ListeningPort] = []
    var snippets: [Snippet] = []
    var quicklinks: [Quicklink] = Quicklinks.defaults
    var translation = TranslationState()
    var library = LibraryState()
    var jobs = JobsState()
    var repoGitHub: [URL: GitHubState] = [:]
    var fileHits: [FileSearch.Hit] = []
    /// Videos downloading, which carry on with the launcher closed.
    @ObservationIgnored var downloads = VideoDownloader() { didSet { watchDownloads() } }
    /// Something changed there while the ⌘K list was open.
    @ObservationIgnored var downloadsWaiting = false
    /// Files converting, which carry on too.
    @ObservationIgnored var conversions = FileConverter() { didSet { watchConversions() } }
    /// After anything about a download or conversion changes, whatever the launcher shows.
    @ObservationIgnored var workChanged: () -> Void = {}
    @ObservationIgnored let awake = KeepAwake()
    var menus = MenuState()
    @ObservationIgnored var menuReads = 0
    // Stand-ins in tests, which have no other app, clipboard or Sweep to look at.
    @ObservationIgnored var readMenus: (pid_t) async -> AppMenus.Found = { await AppMenus.read($0) }
    @ObservationIgnored var frontApp: () -> (pid: pid_t, name: String)? = {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        return (app.processIdentifier, app.localizedName ?? "That App")
    }
    @ObservationIgnored var readClipboard: () -> String? = { NSPasteboard.general.string(forType: .string) }
    @ObservationIgnored var copiedFile: () -> URL? = {
        (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
    }
    @ObservationIgnored var umbraFile = Umbra.defaultFile
    @ObservationIgnored var umbra: Umbra.Links?
    @ObservationIgnored var openUmbraBehind: (URL) -> Void = { LauncherModel.openInUmbra($0, behind: true) }
    @ObservationIgnored var openUmbra: (URL?) -> Void = { LauncherModel.openInUmbra($0) }
    @ObservationIgnored var sweepFile = Sweep.defaultFile
    @ObservationIgnored var sweepTakesLinks: () -> Bool = { NSWorkspace.shared.urlForApplication(toOpen: Sweep.scanLink) != nil }
    var eclipse: Eclipse.Session?
    @ObservationIgnored var eclipseSaved: Date?
    var extensionList = ExtensionListState()
    @ObservationIgnored var extensionTask: Task<Void, Never>?
    var pageHits: [Eclipse.PageHit] = []
    var pageQuery: String?
    var pageSearching = false
    var fileQuery: String?
    var fileSearching = false
    @ObservationIgnored let finder = FileFinder()
    @ObservationIgnored var cachedShelfToken: String?
    @ObservationIgnored var iconCache: [URL: NSImage] = [:]

    private static let usageKey = "usageCounts"

    init() {
        usage = UsageCounts(UserDefaults.standard.dictionary(forKey: Self.usageKey) as? [String: Int] ?? [:])
        apps = AppIndex.scan()
        loadQuicklinks()
        describeApps()
        watchDownloads()
        watchConversions()
    }

    private func watchConversions() {
        conversions.changed = { [weak self] in self?.conversionsChanged(); self?.workChanged() }
    }

    private func watchDownloads() {
        downloads.changed = { [weak self] in self?.downloadsChanged(); self?.workChanged() }
    }

    var selectedRow: Row? { rows.indices.contains(selection) ? rows[selection] : nil }

    var placeholder: String {
        switch mode {
        case .search: "Search apps and commands, or calculate\u{2026}"
        case .clipboard: "Search clipboard history\u{2026}"
        case .snippets: "Search snippets, or type a name to save the clipboard\u{2026}"
        case .homebase: "Filter homebase\u{2019}s apps\u{2026}"
        case .homebaseApp, .repo, .port: "Choose an action\u{2026}"
        case .checkup: "Filter findings\u{2026}"
        case .repos: "Search repos\u{2026}"
        case .ports: "Filter by port or process\u{2026}"
        case .library: "Search the media library\u{2026}"
        case .jobs: "Search your applications\u{2026}"
        case .focusTime: "Filter by what it was for\u{2026}"
        case .daybook: "Filter today, or type \u{201C}task \u{2026}\u{201D} in the main search\u{2026}"
        case .extensionList(let command, _): extensionPlaceholder(command)
        case .setAlias(_, let title): "Type an alias for \(title), then Return\u{2026}"
        case .setQuickKey(_, let title): "Press a letter or digit for \(title)\u{2026}"
        case .setShortcut(_, let title): "Press the shortcut for \(title)\u{2026}"
        case .keys: "Filter keyboard shortcuts\u{2026}"
        case .command(let page): page.prompt + "\u{2026}"
        case .convert(let file): "Convert \(file.lastPathComponent) to\u{2026}"
        case .color: "Copy it as\u{2026}"
        case .sweep: "Filter what Sweep found\u{2026}"
        case .umbra: "Filter devices and workspaces\u{2026}"
        }
    }

    // MARK: Opening and navigation

    /// Opens fresh, or with `resume`, where it was left if that was moments ago and
    /// nothing was chosen (closed by accident, or to look at something).
    func didOpen(resume: Bool = false) {
        openCount += 1
        commandHeld = false
        let back = resume && UserDefaults.standard.object(forKey: Self.resumeKey) as? Bool ?? true
            ? leftOff.flatMap { Date.now.timeIntervalSince($0.at) < Self.resumeWindow ? $0 : nil } : nil
        leftOff = nil
        actedAt = nil
        pendingUndo = nil
        stopExtensionRun()
        message = nil
        mode = .search
        query = ""
        bindings = Bindings.load()
        loadQuicklinks()
        Integrations.refresh()
        ExtensionStore.reload()
        loadUmbra()
        if Integrations.isOn(.eclipse) { loadEclipse() } else { eclipse = nil; eclipseSaved = nil }
        updateSuggestions()
        refresh()
        // Pick up newly installed apps without slowing down the open itself: the scan
        // (about 8 ms) runs off the main thread.
        Task {
            let scanned = await Task.detached(priority: .userInitiated) { AppIndex.scan() }.value
            guard scanned != apps else { return }
            apps = scanned
            describeApps()
            if mode == .search { refreshKeepingSelection() }
        }
        if let back { pickUp(back) }
    }

    private func pickUp(_ back: (mode: Mode, query: String, selection: Int, at: Date)) {
        if back.mode != .search { enter(back.mode) }
        query = back.query
        refresh()
        selection = min(back.selection, max(rows.count - 1, 0))
    }

    /// The launcher closed. Unless that was something chosen in it, remember where
    /// it was.
    func didClose() {
        commandHeld = false
        closeActions()
        let acted = actedAt.map { Date.now.timeIntervalSince($0) < 1.5 } ?? false
        switch mode {
        case .extensionList, .setAlias, .setQuickKey, .setShortcut: leftOff = nil
        default: leftOff = acted || (mode == .search && query.isEmpty) ? nil : (mode, query, selection, .now)
        }
        if mode.isRecordingKeys { mode = .search }
    }

    func moveSelection(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selection = min(max(selection + delta, 0), rows.count - 1)
    }

    /// Escape: close ⌘K, clear the query, then go back a level, then close.
    func escape() {
        if actionsShown {
            closeActions()
        } else if !query.isEmpty {
            query = ""
        } else if let parent = mode.parent {
            enter(parent)
        } else {
            hide()
        }
    }

    func enter(_ newMode: Mode) {
        if case .extensionList = newMode {} else { stopExtensionRun() }
        mode = newMode
        message = nil
        query = ""
        refresh()
        switch newMode {
        case .homebase: loadHomebase()
        case .checkup(let site): runCheckup(site)
        case .repos: loadRepos()
        case .repo(let repo): loadGitHub(repo)
        case .ports: loadPorts()
        case .snippets: loadSnippets()
        case .jobs: loadJobs()
        case .command(Self.menuPage): loadMenus()
        default: break
        }
    }

    func performSelected() {
        guard let row = selectedRow, let action = row.action else { return }
        actedAt = .now
        rememberSearch()
        if let key = usageKey(row) { record(key) }
        action()
    }

    func deleteSelected() {
        guard let row = selectedRow, let delete = row.delete else { return }
        let keep = selection
        let undo = delete()
        refresh()
        selection = min(keep, max(rows.count - 1, 0))
        if let undo {
            pendingUndo = (row.title, undo)
            message = "Deleted \u{201C}\(row.title)\u{201D} \u{00B7} \u{2318}Z to undo"
        }
    }

    /// ⌘Z after a delete: puts it back.
    func undoDelete() {
        guard let (title, undo) = pendingUndo else { return }
        pendingUndo = nil
        undo()
        refreshKeepingSelection()
        message = "Put back \u{201C}\(title)\u{201D}"
    }

    /// Something was chosen from a search: ↑ in an empty field brings it back.
    func rememberSearch() {
        let text = query.trimmingCharacters(in: .whitespaces)
        if mode == .search, !text.isEmpty { lastSearch = query }
    }

    // MARK: Rows

    func refresh() {
        actionsShown = false
        selection = 0
        rows = rowsForMode()
    }

    func refreshKeepingSelection() {
        let keep = selectedRow?.id
        rows = rowsForMode()
        selection = rows.firstIndex { $0.id == keep } ?? 0
    }

    private func rowsForMode() -> [Row] {
        switch mode {
        case .search: searchRows()
        case .clipboard: clipboardRows()
        case .snippets: snippetRows()
        case .homebase: homebaseRows()
        case .homebaseApp(let app): homebaseActionRows(app)
        case .checkup: checkupRows()
        case .repos: repoRows(matching: query)
        case .repo(let repo): repoActionRows(repo)
        case .ports(let port): portRows(port)
        case .port(let port): portActionRows(port)
        case .library: libraryRows(for: query.trimmingCharacters(in: .whitespaces))
        case .jobs: jobRows()
        case .daybook: daybookRows()
        case .focusTime: focusTimeRows()
        case .command(let page): commandPageRows(page)
        case .convert(let file): convertChoiceRows(file)
        case .color(let color): colorRows(color)
        case .sweep: sweepRows()
        case .umbra: umbraRows()
        case .extensionList(let command, _): extensionListRows(command)
        case .setAlias(let key, let title): aliasRows(key: key, title: title)
        case .setQuickKey(let key, let title): quickKeyRows(key: key, title: title)
        case .setShortcut(let key, let title): shortcutRows(key: key, title: title)
        case .keys: keyRows()
        }
    }

    /// Commands found by name in the main search, like apps.
    struct Command {
        let name: String
        let subtitle: String
        let symbol: String
        /// The integration it needs; it's left out without it.
        var needs: Integration?
        /// What it types into the search field, for Tab.
        var fills: String?
        /// With `fills`: it opens a page of its own, saying this, rather than running.
        var prompt: String?
        /// Names it's found by but doesn't show.
        var otherNames: [String] = []
        let run: @MainActor (LauncherModel) -> Void

        var page: CommandPage? {
            guard let fills, let prompt else { return nil }
            return CommandPage(name: name, word: fills, prompt: prompt, symbol: symbol)
        }
    }

    /// A command's page: what's typed there is searched as if after its word.
    struct CommandPage: Equatable {
        let name: String
        /// "check ", with its space.
        let word: String
        let prompt: String
        let symbol: String
    }

    /// What the search's results are for: on a command's page, its word and what's typed.
    var searchText: String {
        if case .command(let page) = mode { return page.word + query }
        return query
    }

    var commands: [Command] {
        allCommands.filter { $0.needs.map(Integrations.isOn) ?? true } + (downloads.isInstalled ? [Self.downloadCommand] : [])
    }

    /// Only with yt-dlp here.
    private static let downloadCommand = Command(name: downloadPage.name, subtitle: "Save a video, a playlist or just the sound: type \u{201C}download\u{201D} and a link",
                                                 symbol: downloadPage.symbol, fills: downloadPage.word, prompt: downloadPage.prompt,
                                                 otherNames: ["YouTube Downloader", "YT Downloader", "Video Downloader", "Save Video", "yt-dlp"]) { $0.enter(.command(downloadPage)) }

    private var allCommands: [Command] {
        let daybook = Integrations.isOn(.daybook)
        return [
            Command(name: "Ask Claude", subtitle: "About what's on your screen; \(Shortcuts.display(.ask)) opens it from anywhere", symbol: "sparkles") { $0.ask(nil) },
            Command(name: "Focus Timer", subtitle: "Type \u{201C}focus 45m calc\u{201D}: a countdown in the menu bar" + (daybook ? ", logged to Daybook" : ""), symbol: "timer", fills: "focus ", prompt: "How long, and what for: 45m calc") { $0.query = "focus " },
            Command(name: "Focus Time", subtitle: "How long you\u{2019}ve focused today, this week and last week, by what it was for", symbol: "chart.bar.fill") { $0.enter(.focusTime) },
            Command(name: "Take a Break", subtitle: "\(Focus.breakLength) minutes, counted down in the menu bar; type \u{201C}break 10\u{201D} for longer", symbol: "cup.and.saucer.fill") { $0.hide(); $0.startBreak(Focus.breakLength) },
            Command(name: "Today\u{2019}s Brief", subtitle: "This morning\u{2019}s Daybook brief, right here", symbol: "sun.horizon", needs: .daybook) { $0.showBrief() },
            Command(name: "Past Conversations", subtitle: "Search and reopen earlier Ask Claude conversations", symbol: "clock.arrow.circlepath") { $0.askHistory() },
            Command(name: "Quiz Me", subtitle: "Claude quizzes you on today\u{2019}s study notes, one question at a time", symbol: "questionmark.square.dashed") { $0.quiz() },
            Command(name: "Explain Selection", subtitle: "Claude explains the text selected in the app you were using; \(Shortcuts.display(.explain)) from anywhere", symbol: "text.magnifyingglass") { $0.explainSelection() },
            Command(name: "Ask About Area", subtitle: "Drag over part of the screen (an equation, a diagram) and ask Claude about it; \(Shortcuts.display(.askArea))", symbol: "rectangle.dashed.and.paperclip") { $0.askAboutArea() },
            Command(name: "Copy Text from Screen", subtitle: "Drag over anything (a PDF, a video, an image) and copy its text; \(Shortcuts.display(.copyText))", symbol: "text.viewfinder") { $0.copyTextFromScreen() },
            Command(name: "Explain Error", subtitle: "The error the error helper spotted in your terminal or IDE (turn it on in the menu bar)", symbol: "exclamationmark.bubble") { $0.hide(); $0.explainError() },
            Command(name: Self.watchErrorsCommand, subtitle: isWatchingErrors()
                ? "On: the hare turns orange when your terminal or IDE shows an error. Return turns it off"
                : "The hare turns orange when your terminal or IDE shows an error, ready for Claude to explain", symbol: "ant") {
                $0.hide()
                $0.watchErrors(!$0.isWatchingErrors())
            },
            Command(name: "Eclipse Tabs", subtitle: "Switch to any tab in any Space: type \u{201C}tab canvas\u{201D}", symbol: "safari", needs: .eclipse, fills: "tab ", prompt: "Search your tabs") { $0.query = "tab " },
            Command(name: "Eclipse Spaces", subtitle: "Switch Eclipse to a Space: type \u{201C}space school\u{201D}", symbol: "square.stack.3d.up", needs: .eclipse, fills: "space ", prompt: "Search your Spaces") { $0.query = "space " },
            Command(name: "Ask About Eclipse Page", subtitle: "The page you\u{2019}re on in Eclipse, all of its text, attached to Ask Claude", symbol: "sparkles.rectangle.stack", needs: .eclipse) { $0.hide(); $0.askAboutPage() },
            Command(name: "Quiz Me on Eclipse Page", subtitle: "Claude quizzes you on the page you\u{2019}re reading in Eclipse", symbol: "questionmark.square.dashed", needs: .eclipse) { $0.hide(); $0.quizOnPage() },
            Command(name: "Eclipse Archive", subtitle: "Tabs Eclipse tidied away: type \u{201C}archive canvas\u{201D} to bring one back", symbol: "archivebox", needs: .eclipse, fills: "archive ", prompt: "Search tabs Eclipse tidied away") { $0.query = "archive " },
            Command(name: "Eclipse Notes", subtitle: "Search your Eclipse notes: type \u{201C}note essay\u{201D}", symbol: "note.text", needs: .eclipse, fills: "note ", prompt: "Search your notes") { $0.query = "note " },
            Command(name: "Eclipse History", subtitle: "Pages you\u{2019}ve visited in Eclipse: type \u{201C}h swift docs\u{201D}", symbol: "clock.arrow.circlepath", needs: .eclipse, fills: "h ", prompt: "Search pages you\u{2019}ve visited") { $0.query = "h " },
            Command(name: "Search Pages You\u{2019}ve Read", subtitle: "By what was on them, from Eclipse\u{2019}s index: type \u{201C}page diffie hellman\u{201D}", symbol: "text.page.badge.magnifyingglass", needs: .eclipse, fills: "page ", prompt: "Search what was on pages you\u{2019}ve read") { $0.query = "page " },
            Command(name: "Search Files", subtitle: "By name, from Spotlight: type \u{201C}f syllabus\u{201D}", symbol: "doc.text.magnifyingglass", fills: "f ", prompt: "Search files by name") { $0.query = "f " },
            Command(name: Self.convertPage.name, subtitle: "Videos, sound and pictures to MP4, GIF, MP3, JPEG and more: type \u{201C}convert holiday\u{201D}", symbol: Self.convertPage.symbol,
                    fills: Self.convertPage.word, prompt: Self.convertPage.prompt, otherNames: ["Video Converter", "Image Converter", "Compress Video", "HEIC to JPG", "Make GIF", "ffmpeg"]) { $0.enter(.command(Self.convertPage)) },
            Command(name: Self.menuPage.name, subtitle: "Find and choose anything in the menus of the app you were using: type \u{201C}menu export\u{201D}", symbol: Self.menuPage.symbol,
                    fills: Self.menuPage.word, prompt: Self.menuPage.prompt, otherNames: ["Menu Bar Search", "Menu Items"]) { $0.enter(.command(Self.menuPage)) },
            Command(name: "Dictate", subtitle: "Talk, and the words go where you\u{2019}re typing; \(Shortcuts.display(.dictate)) from anywhere", symbol: "mic.fill",
                    otherNames: ["Speech to Text", "Voice Typing", "Transcribe"]) { $0.hide(); $0.dictate() },
            Command(name: Self.awakePage.name, subtitle: "Stop the Mac going to sleep for a while: type \u{201C}awake 2h\u{201D}", symbol: Self.awakePage.symbol,
                    fills: Self.awakePage.word, prompt: Self.awakePage.prompt, otherNames: ["Caffeinate", "Prevent Sleep", "Stay Awake", "No Sleep"]) { $0.enter(.command(Self.awakePage)) },
            Command(name: "Clean Link", subtitle: "Takes the tracking out of the link you copied", symbol: "link.badge.plus", otherNames: ["Remove Tracking", "Clean URL"]) { $0.cleanCopiedLink() },
            Command(name: "Pick Color", subtitle: "Click anywhere on screen and copy its color as HEX, RGB, HSL or SwiftUI", symbol: "eyedropper",
                    otherNames: ["Color Picker", "Colour Picker", "Eyedropper"]) { $0.pickColor() },
            Command(name: "Sweep", subtitle: "What there is to clean up on this Mac; review it in Sweep", symbol: Self.sweepSymbol, needs: .sweep,
                    otherNames: ["Clean Up", "Cleaner", "Free Up Space", "Disk Space", "Storage"]) { $0.enter(.sweep) },
            Command(name: "Umbra", subtitle: "Its devices and workspaces, opened there", symbol: Self.umbraSymbol, needs: .umbra,
                    otherNames: ["Terminal", "SSH", "Workspaces"]) { $0.enter(.umbra) },
            Command(name: "Clipboard History", subtitle: "Search and paste recent copies", symbol: "doc.on.clipboard") { $0.enter(.clipboard) },
            Command(name: "Snippets", subtitle: "Saved text to paste, with {date} and {clipboard}", symbol: "text.quote") { $0.enter(.snippets) },
            Command(name: "Repos", subtitle: "Git projects in \(Repos.folderName): open in the right IDE, terminal, GitHub", symbol: "folder.badge.gearshape") { $0.enter(.repos) },
            Command(name: "Ports", subtitle: "What's listening on which port; quit it", symbol: "network") { $0.enter(.ports(0)) },
            Command(name: "Library", subtitle: "Search the desktop's movies and music, play in Media Player", symbol: "film.stack", needs: .library) { $0.enter(.library) },
            Command(name: "Jobs", subtitle: "Follow-ups due, Radar matches, and a search of your board", symbol: "briefcase", needs: .jobTracker) { $0.enter(.jobs) },
            Command(name: "Add Job", subtitle: "Job Tracker's new-job form, with the link from the clipboard", symbol: "plus.rectangle.on.rectangle", needs: .jobTracker) { $0.addJobFromClipboard() },
            Command(name: "Homebase", subtitle: "The apps homebase runs: status, start, stop, restart", symbol: "server.rack", needs: .homebase) { $0.enter(.homebase) },
            Command(name: "Due Dates to Daybook", subtitle: "Claude reads the due dates on a syllabus or assignment page; check them, then add them as tasks", symbol: "calendar.badge.plus", needs: .daybook) { $0.findDeadlines() },
            Command(name: "Daybook", subtitle: "Today's events, tasks due and countdowns; check tasks off", symbol: "calendar", needs: .daybook) { $0.enter(.daybook) },
            Command(name: "Add Task", subtitle: "To Daybook: type \u{201C}task submit report friday 3pm\u{201D}", symbol: "checklist", needs: .daybook, fills: "task ", prompt: "The task, and when: submit report friday 3pm") { $0.query = "task " },
            Command(name: "Log Activity", subtitle: "Time spent, to Daybook: type \u{201C}log study 10-11pm\u{201D}", symbol: "clock.badge.checkmark", needs: .daybook, fills: "log ", prompt: "What, and when: study 10-11pm") { $0.query = "log " },
            Command(name: "Time Recap", subtitle: "This week in Daybook: free time, coding, logged", symbol: "chart.bar", needs: .daybook) {
                $0.sendToDaybook(Daybook.showLink("time"), activate: true)
            },
            Command(name: "Check Site", subtitle: "Grade a site's HTTPS and headers: type \u{201C}check example.com\u{201D}", symbol: "checkmark.shield", fills: "check ", prompt: "A site\u{2019}s address, like example.com") { $0.query = "check " },
            Command(name: "Hop Settings", subtitle: "Integrations, shortcuts, Claude\u{2019}s model, notes and projects folders", symbol: "gearshape") { $0.openSettings() },
            Command(name: "Check for Updates", subtitle: "Hop \(Build.version); installs a newer version if there is one", symbol: "arrow.down.circle") {
                $0.hide()
                Task { await Updater.shared.check(userInitiated: true) }
            },
            Command(name: "Welcome to Hop", subtitle: "What Hop needs, what it found, and a few things to try", symbol: "hand.wave") { $0.showWelcome() },
            Command(name: "Edit Quicklinks", subtitle: "Bookmarks and search keywords (quicklinks.json)", symbol: "link") { $0.editConfig("quicklinks.json") },
            Command(name: "Keyboard Shortcuts", subtitle: "Every key the launcher knows; \u{2318}/ from anywhere in it", symbol: "keyboard") { $0.enter(.keys) },
            Command(name: "Paste as Plain Text", subtitle: "Pastes what you copied without its fonts, colors and links", symbol: "doc.plaintext") { $0.pastePlainText() },
            Command(name: "Edit Snippets", subtitle: "snippets.json, for longer edits", symbol: "square.and.pencil") { $0.editConfig(Snippets.fileName) },
        ]
    }

    private enum Candidate {
        case app(AppEntry)
        case command(Command)
        case system(SystemCommand)
        case link(Quicklink)
        case snippet(Snippet)
        case extensionCommand(ExtensionCommand)

        var name: String {
            switch self {
            case .app(let app): app.name
            case .command(let command): command.name
            case .system(let command): command.name
            case .link(let link): link.name
            case .snippet(let snippet): snippet.name
            case .extensionCommand(let command): command.spec.name
            }
        }

        var otherNames: [String] {
            if case .command(let command) = self { command.otherNames } else { [] }
        }

        var key: String {
            switch self {
            case .app(let app): "app:" + app.url.path
            case .command(let command): "cmd:" + command.name
            case .system(let command): "sys:" + command.name
            case .link(let link): "link:" + link.name
            case .snippet(let snippet): "snip:" + snippet.id.uuidString
            case .extensionCommand(let command): "ext:" + command.id
            }
        }
    }

    /// The main search: special inputs first (a site check, a calculation, a
    /// translation, a web search), then everything findable by name, then a
    /// web search as the fallback.
    /// `everything` false: only the results for a command's word, for its page.
    private func searchRows(everything: Bool = true) -> [Row] {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        var out: [Row] = []

        if everything, let row = downloadRow(for: text) { out.append(row) }
        if text.isEmpty {
            out += [downloadingRow(), convertingRow(), everything ? awakeRunningRow() : nil].compactMap { $0 }
        }
        out += awakeRows(for: text)
        if everything { out += [convertRow(for: text), menuRow(for: text)].compactMap { $0 } }
        if everything, let question = question(in: text) {
            out.append(Row(id: "ask", title: "Ask Claude: \u{201C}\(question)\u{201D}", subtitle: "Sends a screenshot of your screen with the question",
                           icon: .symbol("sparkles", .systemOrange), actionName: "Ask") { [unowned self] in ask(question) })
        }
        let daybook = Integrations.isOn(.daybook)
        if daybook, let row = daybookCommandRow(for: text) {
            out.append(row)
        }
        if let focus = Focus.command(text) {
            let what = focus.label.map { " on \($0)" } ?? ""
            out.append(Row(id: "focus-start", title: "Focus\(what) for \(Focus.length(focus.minutes))",
                           subtitle: daybook ? "Counts down in the menu bar, then logs the time to Daybook" : "Counts down in the menu bar, with a chime at the end",
                           icon: .symbol("timer", .systemOrange), actionName: "Start") { [unowned self] in
                startFocus(focus.minutes, focus.label)
                hide()
            })
        }
        if let row = breakStartRow(for: text) { out.append(row) }
        if text.isEmpty, let row = breakRunningRow() { out.append(row) }
        if text.isEmpty, let running = focusStatus() {
            let what = running.session.label.map { " on \($0)" } ?? ""
            out.append(Row(id: "focus-running", title: "Focus\(what): \(Focus.clock(running.remaining)) left",
                           subtitle: daybook ? "Return ends it now and logs the time; \u{2318}K to cancel instead" : "Return ends it now",
                           icon: .symbol("timer", .systemOrange), actionName: daybook ? "End and Log" : "End",
                           action: { [unowned self] in endFocus(); hide() },
                           actions: [RowAction(title: daybook ? "Cancel Without Logging" : "Cancel", symbol: "xmark.circle") { [unowned self] in
                               cancelFocus()
                               hide()
                           }]))
        }
        if daybook, text.isEmpty, let next = nextEventRow() {
            out.append(next)
        }
        if let site = CheckupClient.site(fromCommand: text) {
            out.append(Row(id: "checkup:" + site, title: "Check \(site)", subtitle: "Grade its HTTPS, post-quantum TLS and security headers",
                           icon: .symbol("checkmark.shield"), actionName: "Run Check") { [unowned self] in enter(.checkup(site)) })
        }
        if let port = Ports.query(fromCommand: text) {
            out.append(Row(id: "ports", title: port == 0 ? "Show Listening Ports" : "Show What's on Port \(port)", icon: .symbol("network"),
                           actionName: "Show") { [unowned self] in enter(.ports(port)) })
        }
        if let row = extensionArgumentRow(for: text) { out.append(row) }
        out += fileRows()
        let eclipseRows = eclipseRows(for: text)
        out += eclipseRows.leading
        if let repoQuery = Self.repoQuery(text) {
            if repos.isEmpty { repos = Repos.scan() }
            out += repoRows(matching: repoQuery).prefix(8)
        }
        if Integrations.isOn(.library), let title = Self.libraryQuery(text) {
            out += libraryRows(for: title, limit: 8)
        }
        out += translationRows(for: text)
        if let answer = Calculator.evaluate(text) ?? DateMath().evaluate(text) {
            out.append(Row(id: "answer", title: answer.text, subtitle: answer.detail, icon: .symbol("equal.square.fill", .systemOrange),
                           actionName: "Copy Answer", action: { [unowned self] in copyAndClose(answer.text) }, copyText: answer.text))
        }
        if let (link, search) = Quicklinks.search(text, in: quicklinks), let url = link.url(for: search) {
            out.append(Row(id: "search:" + link.name, title: "Search \(link.name) for \u{201C}\(search)\u{201D}", icon: .symbol("magnifyingglass"),
                           accessory: link.keyword, actionName: "Search") { [unowned self] in open(url) })
        }

        guard everything else { return out + eclipseRows.trailing }
        // A command's word typed with nothing after it ("check "), and nothing to show
        // yet: its page, in place of the command itself.
        var waiting: Command?
        if out.isEmpty, let command = commands.first(where: { $0.fills.map { query.lowercased() == $0 } ?? false }), let page = command.page {
            waiting = command
            out.append(Row(id: "waiting:" + command.name, title: command.name, subtitle: page.prompt,
                           icon: .symbol(command.symbol), accessory: "Command", actionName: "Open Command") { [unowned self] in
                enter(.command(page))
            })
        }

        let empty = text.isEmpty
        var candidates = apps.map(Candidate.app)
        let extensionCommands = ExtensionStore.commands
        candidates += commands.map(Candidate.command) + SystemCommand.all.map(Candidate.system)
        candidates += extensionCommands.map(Candidate.extensionCommand)
        if !empty { candidates += quicklinks.map(Candidate.link) + snippets.map(Candidate.snippet) }
        // Nothing typed yet: after the pins and suggestions, the commands, then the most
        // used apps, then the commands you hid (found by name as ever).
        let hidden = HiddenCommands.load()
        let listed = commands.map(Candidate.command) + extensionCommands.map(Candidate.extensionCommand)
        let ranked: [Candidate] = empty
            ? listed.filter { !hidden.contains($0.key) } + Ranking.rank(apps.map(Candidate.app), query: "", name: \.name, key: \.key, usage: usage, limit: 40)
            : Ranking.rank(candidates, query: text, name: \.name, otherNames: \.otherNames, key: \.key, usage: usage, extra: suggestions.boosts, limit: 40)
        var found = ranked.map(row(for:))
        if let waiting { found.removeAll { $0.id == "cmd:" + waiting.name } }
        var hiddenRows = empty ? listed.filter { hidden.contains($0.key) }.map(row(for:)) : []
        // An alias typed exactly: its result first.
        if let key = bindings.key(forAlias: text), let aliased = rows(forKeys: [key]).first {
            found.removeAll { $0.id == key }
            out.insert(aliased, at: 0)
        }
        if empty {
            let leading = leadingRows()
            let shown = Set(leading.map(\.id))
            found.removeAll { shown.contains($0.id) }
            hiddenRows.removeAll { shown.contains($0.id) }
            if let first = found.first, !first.id.hasPrefix("app:") { found[0].section = "Commands" }
            if let app = found.firstIndex(where: { $0.id.hasPrefix("app:") }) { found[app].section = "Apps" }
            if !hiddenRows.isEmpty { hiddenRows[0].section = "Hidden Commands" }
            out += leading
        }
        out += found + hiddenRows
        out += umbraRows(for: text)
        out += eclipseRows.trailing

        // Always offer a web search for whatever was typed, last.
        if !empty, let google = quicklinks.first(where: { $0.keyword == "g" }), let url = google.url(for: text) {
            out.append(Row(id: "fallback", title: "Search Google for \u{201C}\(text)\u{201D}", icon: .symbol("globe"),
                           actionName: "Search") { [unowned self] in open(url) })
        }
        return out
    }

    private func row(for candidate: Candidate) -> Row {
        var row = plainRow(for: candidate)
        // What you gave it: "ff  ⌥F  ⌃⌥←" in place of its kind.
        let hints = [bindings.alias(for: row.id), bindings.quickKey(for: row.id).map { "\u{2325}" + $0.uppercased() },
                     bindings.shortcut(for: row.id)?.display].compactMap { $0 }
        if !hints.isEmpty { row.accessory = hints.joined(separator: "  ") }
        return row
    }

    private func plainRow(for candidate: Candidate) -> Row {
        switch candidate {
        case .app(let app):
            return Row(id: candidate.key, title: app.name, icon: .app(app.url), accessory: "Application", actionName: "Open Application",
                       action: { [unowned self] in
                           hide()
                           NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
                       }, actions: appActions(app.url), copyText: app.url.path, fileURL: app.url)
        case .command(let command):
            return Row(id: candidate.key, title: command.name, subtitle: command.subtitle, icon: .symbol(command.symbol),
                       accessory: "Command", actionName: "Open Command", action: { [unowned self] in
                           if let page = command.page { enter(.command(page)) } else { command.run(self) }
                       }, completion: command.fills)
        case .system(let command):
            return Row(id: candidate.key, title: command.name, subtitle: command.subtitle, icon: .symbol(command.symbol),
                       accessory: "System", actionName: command.actionName) { [unowned self] in run(command) }
        case .link(let link):
            if link.takesQuery {
                return Row(id: candidate.key, title: link.name, subtitle: "Type \u{201C}\(link.keyword ?? "") \u{2026}\u{201D} to search",
                           icon: .symbol("magnifyingglass"), accessory: link.keyword, actionName: "Search",
                           action: { [unowned self] in query = (link.keyword ?? link.name) + " " }, completion: (link.keyword ?? link.name) + " ")
            }
            return Row(id: candidate.key, title: link.name, subtitle: link.url, icon: .symbol("link"), accessory: "Quicklink",
                       actionName: "Open Link", action: { [unowned self] in if let url = link.url() { open(url) } }, copyText: link.url)
        case .snippet(let snippet):
            return Row(id: candidate.key, title: snippet.name, subtitle: snippet.text, icon: .symbol("text.quote"), accessory: "Snippet",
                       actionName: "Paste", action: { [unowned self] in pasteSnippet(snippet) }, actions: textActions(snippet.text),
                       copyText: snippet.text)
        case .extensionCommand(let command):
            return extensionCommandRow(command, id: candidate.key)
        }
    }

    /// A command's page: its results for what's typed, or what to type.
    private func commandPageRows(_ page: CommandPage) -> [Row] {
        let found = switch page {
        case Self.downloadPage: downloadPageRows()
        case Self.convertPage: convertPageRows()
        case Self.menuPage: menuRows()
        default: searchRows(everything: false)
        }
        guard found.isEmpty else { return found }
        let typed = !query.trimmingCharacters(in: .whitespaces).isEmpty
        return [Row(id: "page-prompt", title: typed ? "Keep typing" : page.prompt, subtitle: typed ? page.prompt : nil,
                    icon: .symbol(page.symbol), actionName: "") { [unowned self] in message = page.prompt }]
    }

    /// The pinned results, in order, as rows ready to run from the menu bar. One whose
    /// app was removed or whose extension is off is left out, and stays pinned for
    /// when it's back.
    func pinnedRows() -> [Row] {
        rows(forKeys: Pins.load().keys)
    }

    /// The results for these keys, in order, as they'd show in the search; a key whose
    /// app is gone or extension is off is left out. Looked up each time, so a shortcut
    /// or quick key always runs the result as it is now.
    func rows(forKeys keys: [String]) -> [Row] {
        guard !keys.isEmpty else { return [] }
        var candidates = apps.map(Candidate.app) + commands.map(Candidate.command) + SystemCommand.all.map(Candidate.system)
        candidates += quicklinks.map(Candidate.link) + snippets.map(Candidate.snippet)
        candidates += ExtensionStore.commands.map(Candidate.extensionCommand)
        let byKey = Dictionary(candidates.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return keys.compactMap { byKey[$0].map(row(for:)) }
    }

    /// Keywords an alias mustn't hide: quicklinks' and extension commands'.
    var takenKeywords: Set<String> {
        Set(quicklinks.compactMap { $0.keyword?.lowercased() } + ExtensionStore.commands.compactMap { $0.spec.keyword?.lowercased() })
    }

    /// Rows whose use should count toward ranking.
    func usageKey(_ row: Row) -> String? {
        let prefixes = ["app:", "cmd:", "sys:", "link:", "snip:", "repo:", "ext:"]
        return prefixes.contains { row.id.hasPrefix($0) } ? row.id : nil
    }

    // MARK: Shared helpers

    func record(_ key: String) {
        habitStore?.chose(key)
        usage.record(key)
        UserDefaults.standard.set(usage.counts, forKey: Self.usageKey)
    }

    func copy(_ text: String) { writeClipboard(text) }

    func copyAndClose(_ text: String) {
        copy(text)
        hide()
    }

    func open(_ url: URL) {
        hide()
        NSWorkspace.shared.open(url)
    }

    /// An app's or file's icon, or (`picture`) the image in a picture file.
    func icon(for url: URL, picture: Bool = false) -> NSImage {
        if let cached = iconCache[url] { return cached }
        // Pictures from file and page results add up over a long day; start over now and then.
        if iconCache.count > 400 { iconCache.removeAll() }
        let image = picture ? NSImage(contentsOf: url) ?? NSWorkspace.shared.icon(forFile: url.path) : NSWorkspace.shared.icon(forFile: url.path)
        iconCache[url] = image
        return image
    }

    func loadQuicklinks() {
        let loaded = ConfigFile.load("quicklinks.json", defaults: Quicklinks.defaults)
        quicklinks = loaded.value
        if let error = loaded.error {
            message = error
            HopLog.shared.error("quicklinks.json: \(error)")
        }
        if snippets.isEmpty { snippets = ConfigFile.load(Snippets.fileName, defaults: Snippets.defaults).value }
    }

    /// Opens one of Hop's JSON files in its default app (TextEdit unless set otherwise).
    func editConfig(_ name: String) {
        if name == "quicklinks.json" { _ = ConfigFile.load(name, defaults: Quicklinks.defaults) }
        if name == Snippets.fileName { _ = ConfigFile.load(name, defaults: Snippets.defaults) }
        open(ConfigFile.folder.appending(path: name))
    }

    static func relative(_ date: Date) -> String {
        let seconds = Int(Date.now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60) min ago" }
        if seconds < 86400 { return "\(seconds / 3600) h ago" }
        return "\(seconds / 86400) d ago"
    }
}

extension LauncherModel {
    /// The question Return would send to Claude for this text, if any. "Ask Claude" or
    /// "ask about area" is still a command's name being typed, so Return runs that
    /// command; it's a question once it goes past every name.
    func question(in text: String) -> String? {
        let namingCommand = commands.contains { $0.name.lowercased().hasPrefix(text.lowercased()) }
        return namingCommand ? nil : ClaudeCLI.question(fromCommand: text)
    }
}
