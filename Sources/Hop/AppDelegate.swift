import AppKit
import HopCore
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = LauncherModel()
    private var panel: LauncherPanel!
    private var statusItem: NSStatusItem!
    private var clipboard: ClipboardMonitor!
    private let ask = AskModel()
    private var askPanel: AskPanel!
    private var hotKeys: [ShortcutAction: HotKey] = [:]
    private let displays = DisplayControl()
    private let brightnessKeys = BrightnessKeys(), displayTrial = DisplayTrialPanel()
    /// Shortcuts given to results (⌘K ▸ Set Shortcut…), by result key.
    private var resultHotKeys: [String: HotKey] = [:]
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    /// Menu items that show a shortcut, kept in step with Settings.
    private var shortcutItems: [ShortcutAction: NSMenuItem] = [:]
    private let settings = SettingsModel()
    private var settingsWindow: NSWindow?
    private var welcomeWindow: WelcomeWindow?
    private let welcome = WelcomeModel()
    /// Hop Dev's Setup Screens menu.
    private lazy var setupPreviews = SetupPreviews(settings: settings)
    private let errorWatcher = ErrorWatcher()
    private let focus = FocusTimer()
    private let dictation = DictateAnywhere()
    private let island = IslandController()
    private let shelf = ShelfStore(folder: ConfigFile.folder)
    private let claudeCode = ClaudeWatcher()
    private let github = GitHubWatcher()
    private let teller = ClaudeTeller()
    private let notifications = NotificationWatcher()
    private let batteryWatcher = BatteryWatcher()
    private let miniPC = MiniPCWatcher()
    private let umbra = UmbraWatcher()
    /// The Claude Code sessions the island said need you, until they're working again.
    private var saidWaiting: Set<String> = []
    private let media = MediaController()
    /// Downloads and conversions that failed, so each is said once.
    private var failed: Set<UUID> = []
    private var awakeItem: NSMenuItem!
    private let eclipseWatcher = EclipseWatcher()
    /// The Eclipse updates at the top of the menu (with their heading and a separator).
    private var eclipseItems: [NSMenuItem] = []
    /// The Pinned section at the top of the menu, and the rows its items run.
    private var pinnedItems: [NSMenuItem] = []
    private var pinnedRows: [LauncherModel.Row] = []
    private var focusItems: [NSMenuItem] = []
    /// Menu items that need Daybook, hidden without it.
    private var daybookItems: [NSMenuItem] = []
    private var errorItem: NSMenuItem!
    private var errorToggle: NSMenuItem!
    private var spottedError: ErrorWatcher.Found?
    private var answerItem: NSMenuItem!
    private var watchItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Diagnostics.start()
        NetworkStats.start()
        TextRecognition.warmUp()
        panel = LauncherPanel(rootView: LauncherView(model: model))
        panel.onResignKey = { [weak self] in self?.hidePanel() }
        // Keys for the launcher before its search field: quick keys, ⌘1–⌘9, Tab, and
        // recording a shortcut; and ⌘ held, to show the numbers.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let used = MainActor.assumeIsolated { self?.launcherKey(event) == true }
            return used ? nil : event
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            let used = MainActor.assumeIsolated {
                guard let self, event.window === self.panel, let content = self.panel.contentView else { return false }
                return self.model.clicked(at: event.point(in: content), isRightClick: event.isRightClick)
            }
            return used ? nil : event
        }

        clipboard = ClipboardMonitor { [weak self] text in
            self?.model.addClip(text)
            ClipboardShare.shared.send(text)
        }
        clipboard.onWrite = { ClipboardShare.shared.send($0) }
        ClipboardShare.shared.received = { [weak self] text in
            self?.clipboard.write(text, isFromElsewhere: true)
            self?.model.addClip(text)
        }
        model.hide = { [weak self] in self?.hidePanel() }
        model.recordingKeys = { [weak self] recording in
            if recording { self?.pauseAllShortcuts() } else { self?.settings.taken = self?.registerShortcuts() ?? [] }
        }
        model.bindingsChanged = { [weak self] in self?.registerResultShortcuts() }
        model.fieldHasSelection = { [weak self] in
            ((self?.panel.firstResponder as? NSTextView)?.selectedRange().length ?? 0) > 0
        }
        // Tried while Hop's own are paused for recording, then let go.
        model.shortcutIsFree = { shortcut in
            HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: 999) {} != nil
        }
        model.paste = { [weak self] text in self?.paste(text) }

        askPanel = AskPanel(rootView: AskView(model: ask))
        ask.close = { [weak self] in self?.askPanel.orderOut(nil) }
        ask.isPanelVisible = { [weak self] in self?.askPanel.isVisible ?? false }
        ask.findNeed = { await SetupCheck.askNeed() }
        ask.openSettings = { [weak self] in self?.openSettings() }
        ask.openSetup = { [weak self] in
            // The Ask window floats, so it would cover the setup window.
            self?.askPanel.orderOut(nil)
            self?.welcome.step = 0
            self?.showWelcome()
        }
        ask.statusChanged = { [weak self] in self?.updateStatusItem() }
        ask.repliedWhileHidden = { [weak self] isError in
            self?.notifyReply(isError: isError)
            self?.notifications.add(.askClaude, isError ? "Something went wrong while watching" : "Claude has an answer", thread: "answer") { [weak self] in self?.showAsk() }
        }
        UNUserNotificationCenter.current().delegate = self
        model.ask = { [weak self] question in self?.showAsk(question) }
        ask.pasteIntoApp = { [weak self] text in self?.pasteFromAsk(text) }
        model.explainSelection = { [weak self] in self?.explainSelection() }
        model.copyTextFromScreen = { [weak self] in self?.copyTextFromScreen() }
        model.askAboutArea = { [weak self] in self?.askAboutArea() }
        model.findDeadlines = { [weak self] in self?.findDeadlines() }
        model.explainError = { [weak self] in self?.explainError() }
        model.isWatchingErrors = { [weak self] in self?.errorWatcher.isOn ?? false }
        model.watchErrors = { [weak self] on in
            self?.errorWatcher.isOn = on
            self?.errorToggle.state = on ? .on : .off
            Toast.show(on ? "Watching terminals and IDEs for errors" : "No longer watching for errors", symbol: "ant")
        }
        let habits = HabitStore(file: HabitStore.defaultFile)
        habits.appKey = { [weak self] in self?.model.appKey(for: $0) }
        habits.focus = { [weak self] in
            // Read again if Eclipse has saved since, for a session started there.
            if Integrations.isOn(.eclipse) { self?.model.loadEclipse() }
            return self?.model.focusSession
        }
        model.habitStore = habits
        settings.forgetHabits = { [weak self] in habits.forget(); self?.model.updateSuggestions() }
        settings.relatable = { [weak self] in self?.model.relatable() ?? ([], []) }
        settings.focusTrust = { habits.habits.focused.isEmpty ? nil : habits.habits.focusTrust }
        settings.trust = { habits.habits.isEmpty ? nil : habits.habits.trust }
        habits.start()

        model.openSettings = { [weak self] in self?.openSettings() }
        model.showWelcome = { [weak self] in self?.showWelcome() }
        welcome.openSettings = { [weak self] in self?.openSettings() }
        welcome.settings = settings
        welcome.close = { [weak self] in self?.welcomeWindow?.close() }
        welcome.openLauncher = { [weak self] query in
            self?.welcomeWindow?.close()
            self?.showPanel()
            self?.model.query = query
        }
        model.askAboutFile = { [weak self] url in
            self?.showAsk()
            self?.ask.attach(file: url)
        }
        model.askHistory = { [weak self] in
            self?.showAsk()
            if self?.ask.showingHistory == false { self?.ask.toggleHistory() }
        }
        model.quiz = { [weak self] in
            guard let self else { return }
            showAsk()
            // Today's notes when there are some, else what's been asked so far.
            if let today = ask.recentNotes.first, Calendar.current.isDateInToday(
                (try? today.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) {
                ask.startQuiz(.notes(today))
            } else {
                ask.startQuiz(.conversation)
            }
        }
        model.rewrite = { [weak self] kind, text in
            self?.showAsk()
            self?.ask.rewrite(kind, text)
        }

        setUpStatusItem()
        settings.isFree = { [weak self] in self?.model.shortcutIsFree($0) ?? true }
        settings.applyShortcuts = { [weak self] in self?.registerShortcuts() ?? [] }
        settings.pauseShortcuts = { [weak self] in self?.pauseAllShortcuts() }
        settings.titles = { [weak self] keys in
            let island = keys.compactMap { key in IslandTool.title(forKey: key).map { (key, $0) } }
            return Dictionary((self?.model.rows(forKeys: keys) ?? []).map { ($0.id, $0.title) } + island, uniquingKeysWith: { first, _ in first })
        }
        settings.bindingsChanged = { [weak self] in
            self?.model.bindings = Bindings.load()
            self?.registerResultShortcuts()
        }
        let taken = registerShortcuts()
        settings.taken = taken
        model.startFocus = { [weak self] minutes, label in self?.startFocus(minutes: minutes, label: label) }
        model.endFocus = { [weak self] in self?.focus.finish() }
        model.startBreak = { [weak self] in self?.focus.rest(minutes: $0) }
        model.breakStatus = { [weak self] in
            guard let self, let session = focus.session, session.isResting else { return nil }
            return (focus.remaining, again(after: session))
        }
        focus.offerNext = { [weak self] in self?.offerNext(after: $0, saying: $1) }
        model.cancelFocus = { [weak self] in self?.focus.cancel() }
        model.focusStatus = { [weak self] in
            guard let self, let session = focus.session, !session.isResting else { return nil }
            return (FocusSession(label: session.label, space: session.space), focus.remaining)
        }
        dictation.insert = { [weak self] text in self?.type(text) }
        model.dictate = { [weak self] in
            // Once the launcher has given the keyboard back.
            guard let self, !ask.isListening else { return }
            dictation.start()
        }
        model.showAgain = { [weak self] mode in
            self?.showPanel()
            self?.model.enter(mode)
        }
        model.awake.changed = { [weak self] in self?.showAwake(); self?.syncIsland() }
        model.conversions.finished = { job in
            if case .finished(let file) = job.state { Toast.show("Made \u{201C}\(file.lastPathComponent.suffix(60))\u{201D}", action: .reveal(file)) }
        }
        model.downloads.finished = { [weak self] job in
            let file: URL? = if case .finished(let file) = job.state { file } else { nil }
            Toast.show("Downloaded \u{201C}\(job.video.title.prefix(60))\u{201D}", action: file.map { .reveal($0) })
            self?.notifications.add(.download, "Downloaded", body: job.video.title) { file.map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
        }
        model.showBrief = { [weak self] in self?.showBrief() }
        model.askAboutPage = { [weak self] in
            self?.showAsk()
            self?.ask.attachEclipsePage()
        }
        model.quizOnPage = { [weak self] in
            self?.showAsk()
            self?.ask.startQuiz(.page(url: nil, title: nil))
        }
        focus.onTick = { [weak self] session, remaining in self?.showFocus(session, remaining); self?.syncIsland(); self?.displays.focusing(session?.isResting == false) }
        eclipseWatcher.onChange = { [weak self] updates in self?.showEclipseUpdates(updates) }
        eclipseWatcher.start()
        focus.resume()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appOpened), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        // At once, though Hop is never the app in front.
        for name in [Eclipse.focusEnded, Eclipse.focusReplaced] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(eclipseFocusEnded), name: .init(name), object: nil,
                                                                suspensionBehavior: .deliverImmediately)
        }
        errorWatcher.onChange = { [weak self] found in self?.showError(found) }
        showError(errorWatcher.found)
        // One Hop chose itself in an update isn't worth a warning; Settings shows it.
        let newcomers: Set<ShortcutAction> = Shortcuts.load()[.dictate] == .some(ShortcutAction.dictate.defaultShortcut) ? [.dictate] : []
        if !taken.subtracting(newcomers).isEmpty {
            let names = taken.subtracting(newcomers).map { "\($0.title) (\(Shortcuts.display($0)))" }.sorted().joined(separator: ", ")
            showAlert("Some shortcuts are already in use",
                      "Another app has claimed: \(names). Pick different keys in Hop\u{2019}s Settings; everything also works from the menu bar icon.")
        }
        let newInstall = !UserDefaults.standard.bool(forKey: WelcomeWindow.shownKey)
        // Relaunched partway through setup, for Screen Recording: carry on with it.
        let resume = UserDefaults.standard.bool(forKey: WelcomeWindow.resumeKey)
        UserDefaults.standard.removeObject(forKey: WelcomeWindow.resumeKey)
        if newInstall || resume { showWelcome() }
        WhatsNewWindow.openSettings = { [weak self] in self?.showSettings(on: $0) }
        WhatsNewWindow.showIfUpdated(isNewInstall: newInstall)

        // An automatic update waits until no window of Hop's is open and Claude isn't
        // answering, so a relaunch never cuts anything off.
        Updater.shared.isBusy = { [weak self] in
            NSApp.windows.contains { $0.isVisible && $0.canBecomeKey } || self?.ask.isRunning == true
                || self?.model.downloads.active.isEmpty == false
                || self?.model.conversions.active.isEmpty == false || self?.dictation.isOn == true
                || self?.model.awake.isOn == true
        }
        Updater.shared.start()
        setUpIsland()
    }

    private func setUpIsland() {
        island.model.search = { [weak self] in self?.showPanel() }
        island.model.setShortcut = { [weak self] in self?.setShortcut(for: $0) }
        island.model.use = { [weak self] in self?.use($0) }
        island.model.startFocus = { [weak self] in self?.startFocus(minutes: $0, label: nil) }
        island.model.eject = { [weak self] in self?.model.ejectDisks(only: $0) }
        island.model.cleanUp = { [weak self] in self?.model.showAgain(.sweep) }
        island.model.takeBreak = { [weak self] in self?.focus.rest(minutes: Focus.breakLength) }
        island.model.keepAwake = { [weak self] minutes in
            let until = minutes.map { KeepAwake.Until.date(.now.addingTimeInterval(Double($0) * 60)) } ?? .stopped
            if self?.model.awake.start(until) == false {
                Toast.show("macOS wouldn\u{2019}t let Hop keep it awake", symbol: LauncherModel.awakePage.symbol)
            }
        }
        island.model.settings = { [weak self] in self?.showSettings(on: .island) }
        island.model.finishDictating = { [weak self] in self?.dictation.press() }
        island.model.show = { [weak self] kind in self?.showActivity(kind) }
        island.model.stop = { [weak self] kind in
            switch kind {
            case .focus, .rest: self?.focus.finish()
            case .awake: self?.model.awake.stop()
            default: break
            }
        }
        Toast.island = { [weak self] text, symbol, action in self?.island.say(text, symbol: symbol, action: action) ?? false }
        FocusNextPanel.island = { [weak self] text, symbol, choices in self?.island.offer(text, symbol: symbol, choices: choices) ?? false }
        FocusNextPanel.endIsland = { [weak self] in self?.island.endOffer() }
        island.lostWords = { [weak self] in self?.dictation.showPanel() }
        dictation.island = { [weak self] words in self?.island.dictate(words) ?? false }
        model.workChanged = { [weak self] in self?.syncIsland(); self?.sayWhatFailed() }
        island.model.player = media
        media.changed = { [weak self] in self?.syncIsland() }
        island.model.shelf = shelf
        shelf.changed = { [weak self] in self?.syncIsland() }
        island.model.received = { [weak self] in self?.receive($1, for: $0) }
        island.model.claude = claudeCode
        claudeCode.changed = { [weak self] in
            guard let self else { return }
            self.notifications.follow(self.claudeCode.sessions)
            self.saidWaiting.formIntersection(self.claudeCode.sessions.filter { $0.state == .waiting }.map(\.id))
            self.syncIsland()
        }
        claudeCode.news = { [weak self] session in
            let name = "\u{201C}\(session.title.prefix(50))\u{201D}"
            self?.notifications.add(.claudeCode, session.state == .waiting ? "\(name) needs you" : "\(name) finished", body: session.folder,
                                    about: .session(id: session.id, needsYou: session.state == .waiting, folder: session.location), thread: session.id) { ClaudeWatcher.show(session) }
            guard let self else { return }
            // Umbra may have said so already. This one knows more, so it's the one that's kept.
            if let said = self.umbra.justShown(ClaudeWatcher.umbraTab(of: session)) { return self.notifications.settle(terminals: [said]) }
            // You can see that for yourself with its app in front.
            guard self.island.panel != nil, !ClaudeWatcher.isInFront(session) else { return }
            let isSaid = self.island.say(session.state == .waiting ? "\(name) needs you" : "\(name) finished", symbol: ClaudeMark.standIn,
                                         action: .init(title: "Show", symbol: "arrow.up.forward") { ClaudeWatcher.show(session) })
            if isSaid, session.state == .waiting { self.saidWaiting.insert(session.id) }
        }
        umbra.show = { [weak self] alert in
            // Claude Code can take a while to tell Umbra what Hop has said already.
            if let self, alert.kind == .needs, self.claudeCode.sessions.contains(where: { self.saidWaiting.contains($0.id) && ClaudeWatcher.umbraTab(of: $0)?.link == alert.link }) { return true }
            let symbol = switch alert.kind { case .finished: "checkmark.circle.fill"; case .failed: "xmark.circle.fill"; case .needs: LauncherModel.umbraSymbol }
            guard let self, self.island.say(alert.text, symbol: symbol,
                                              action: .init(title: "Show", symbol: "arrow.up.forward") { LauncherModel.openInUmbra(alert.link) }, id: alert.id) else { return false }
            VoiceOver.announce(alert.text)
            self.notifications.add(.umbra, alert.text, about: .terminal(id: alert.id), thread: alert.link.absoluteString) { LauncherModel.openInUmbra(alert.link) }
            return true
        }
        umbra.gone = { [weak self] ids in
            self?.island.take(ids)
            self?.notifications.settle(terminals: ids)
        }
        model.downloads.play = { MediaPlayerApp.play($0) }
        model.downloads.send = { [weak self] in try await self?.model.addToLibrary($0) }
        let desk = DownloadDesk(model.downloads)
        desk.changed = { [weak self] in self?.syncIsland() }
        desk.chooseFolder = { [weak self] in self?.chooseVideosFolder() }
        island.model.desk = desk
        displays.toggleDark = { [weak self] in self?.use(.darkMode) }
        displays.changed = { [weak self] in self?.syncIsland() }
        displays.asks = { [weak self] trial in
            guard let self, let trial else { self?.displayTrial.hide(); return }
            // The screens take a moment to settle at their new sizes.
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                guard self.displays.trial == trial else { return }
                let what = trial.new.size == trial.old.size ? trial.new.speed : trial.new.size
                self.displayTrial.show(what, seconds: Int(self.displays.trialLength) - 1, keep: { Task { await self.displays.keep() } }, back: { Task { await self.displays.goBack() } })
            }
        }
        brightnessKeys.press = { [weak self] display, step in
            guard let light = self?.displays.step(display, by: step), let value = light.value else { return false }
            Toast.show("\(light.name): \(Int((value * 100).rounded()))%", symbol: "sun.max")
            return true
        }
        island.model.displays = displays
        island.model.github = github
        island.model.miniPC = miniPC
        miniPC.news = { [weak self] problems in
            for one in problems { self?.notifications.add(.miniPC, one.text, thread: one.id) { [weak self] in _ = self?.island.toggle(.miniPC) } }
            guard let self, self.island.panel != nil, let first = problems.first else { return }
            Toast.show(first.text + (problems.count > 1 ? ", and \(problems.count - 1) more" : ""), symbol: first.id == "back" ? "checkmark.circle.fill" : "exclamationmark.triangle",
                       action: .init(title: "Show", symbol: IslandTool.miniPC.symbol) { [weak self] in _ = self?.island.toggle(.miniPC) })
        }
        island.model.notifications = notifications
        notifications.changed = { [weak self] in self?.syncIsland() }
        github.changed = { [weak self] in self?.syncIsland() }
        github.said = { Toast.show($0.text, symbol: $0.isDone ? "checkmark.circle.fill" : "exclamationmark.triangle") }
        github.news = { [weak self] news in
            for item in news { self?.notifications.add(.github, item.text, about: .github(item.kind, item.url, item.subject), thread: item.thread) { NSWorkspace.shared.open(item.url) } }
            guard let self, self.island.panel != nil, let first = news.first else { return }
            // The rest are on the page.
            Toast.show(first.text + (news.count > 1 ? ", and \(news.count - 1) more" : ""), symbol: first.kind.symbol, action: .init(title: "Show", symbol: "arrow.up.forward") { [weak self] in
                if news.count > 1 { _ = self?.island.toggle(.github) } else { NSWorkspace.shared.open(first.url) }
            })
        }
        teller.activity = { [weak self] in self.flatMap { $0.github.hasFailed ? nil : $0.github.activity } }
        github.everyNews = { [weak self] news in Task { await self?.teller.take(news) } }
        teller.said = { [weak self] said in
            guard let self, self.island.panel != nil else { return }
            switch said {
            case .sent(let session, let count):
                Toast.show("Told \u{201C}\(session.title.prefix(40))\u{201D} \(count > 1 ? "\(count) things" : "the news") from GitHub", symbol: "paperplane.fill",
                           action: .init(title: "Show", symbol: "arrow.up.forward") { ClaudeWatcher.show(session) })
            case .waits(let session, let usage):
                let name = "\u{201C}\(session.title.prefix(40))\u{201D}"
                Toast.show(usage.map { "\(name) hears from GitHub when your Claude plan has room (\($0.words))" } ?? "\(name) hasn\u{2019}t been told: Hop can\u{2019}t see how much of your Claude plan is used", symbol: "hourglass",
                           action: .init(title: "Show", symbol: "arrow.up.forward") { ClaudeWatcher.show(session) })
            }
        }
        batteryWatcher.isLow = { [weak self] percent in
            self?.notifications.add(.battery, "\(percent)% battery left", thread: "low") { [weak self] in _ = self?.island.toggle(.battery) }
            Toast.show("\(percent)% battery left", symbol: "battery.25percent",
                       action: .init(title: "Show", symbol: "battery.25percent") { [weak self] in _ = self?.island.toggle(.battery) })
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        settings.islandChanged = { [weak self] in self?.updateIsland() }
        updateIsland()
        syncIsland()
    }

    @objc private func woke() { miniPC.woke() }

    @objc private func screensChanged() { if BrightnessKeys.isOn { Task { await displays.getReady(again: true) } };  if island.screensChanged() { updateIsland() } }

    private func updateIsland() {
        island.model.tools = IslandTool.chosen()
        island.model.homeTools = IslandTool.chosenHome()
        island.update()
        claudeCode.update(ClaudeWatcher.isOn && island.panel != nil)
        notifications.update(NotificationWatcher.isOn && island.panel != nil)
        github.update(GitHubWatcher.isOn && island.panel != nil)
        syncIsland()
        media.update(MediaController.isOn && island.panel != nil)
        batteryWatcher.update(BatteryWatcher.isOn && island.panel != nil)
        miniPC.update(MiniPCWatcher.tellsNews && island.panel != nil)
        umbra.update(island.panel != nil)
        ClipboardShare.shared.update(UserDefaults.standard.bool(forKey: ClipboardShare.key) ? MiniPCWatcher.address : nil)
        brightnessKeys.update(BrightnessKeys.isOn)
        if BrightnessKeys.isOn { Task { await displays.getReady() } }
    }

    /// Gives the island what's going on now.
    private func syncIsland() {
        island.model.desk?.sync()
        if focus.session != nil { island.endOffer() } // what's next was chosen somewhere else
        let quiet = Island.Activity.Kind.quiet()
        let all = Island.activities(focus: focus.session, remaining: focus.remaining, conversions: model.conversions.jobs,
                                     downloads: model.downloads.jobs, awake: model.awake.until, awakeSummary: model.awake.summary, media: media.shown,
                                    claude: claudeCode.sessions, github: github.activity, shelf: shelf.files)
        island.set(all.map { activity in
            var activity = activity
            if quiet.contains(activity.kind) { activity.isQuiet = true }
            return activity
        })
    }

    /// Files let go on the island.
    private func receive(_ files: [URL], for place: Shelf.Drop) {
        HopLog.shared.info("Island took \(files.count) file\(files.count == 1 ? "" : "s") to \(place.rawValue)")
        guard let file = files.first else { return }
        switch place {
        case .keep:
            shelf.add(files)
            island.say("Kept \(files.count == 1 ? "\u{201C}\(file.lastPathComponent.prefix(50))\u{201D}" : "\(files.count) files")", symbol: "tray.full.fill",
                       action: .init(title: "Show", symbol: "tray.full") { [weak self] in _ = self?.island.toggle(.shelf) })
        case .convert: model.showAgain(.convert(file))
        case .send: MiniPCWatcher.sendAndSay(files)
        case .ask: model.askAboutFile(file)
        }
    }

    /// One that fails with the launcher closed would otherwise just be gone.
    private func sayWhatFailed() {
        let conversions = model.conversions.jobs.compactMap { job in
            if case .failed = job.state { (job.id, job.file.lastPathComponent, "convert", Island.Activity.Kind.convert) } else { nil }
        }
        let downloads = model.downloads.jobs.compactMap { job in
            if case .failed = job.state { (job.id, job.video.title, "download", Island.Activity.Kind.download) } else { nil }
        }
        let now = conversions + downloads
        for (id, name, verb, kind) in now where !failed.contains(id) && !panel.isVisible {
            Toast.show("Couldn\u{2019}t \(verb) \u{201C}\(name.prefix(60))\u{201D}", symbol: "exclamationmark.triangle.fill",
                       action: .init(title: "Why?", symbol: "questionmark") { [weak self] in self?.showActivity(kind) })
        }
        failed = Set(now.map(\.0)) // one tried again can fail again
    }

    /// One of the island's shortcuts.
    private func runIsland(_ key: String) {
        if panel.isVisible { hidePanel() }
        guard let page = key == IslandTool.openKey ? .home : IslandTool(key: key)?.page else {
            if let tool = IslandTool(key: key) {
                island.close()
                use(tool)
            }
            return
        }
        guard !island.toggle(page), !dictation.isOn else { return }
        // It's off, or on a Mac whose notch isn't in use: the launcher does the same.
        switch page {
        case .timer: showActivity(.focus)
        case .awake: showActivity(.awake)
        case .download: showActivity(.download)
        case .home, .menu: showPanel()
        case .system, .disks, .network, .battery, .miniPC, .windows, .screen, .controls, .displays, .music, .playlists, .shelf, .claude, .github, .githubItem, .notifications: Toast.show("That shows in the island, which isn\u{2019}t on", symbol: "capsule")
        }
    }

    /// From the island, which comes back with the page as it was.
    private func chooseVideosFolder() {
        island.close()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = VideoDownloader.folder
        panel.message = "Where should Hop save videos?"
        panel.prompt = "Choose"
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { UserDefaults.standard.set(url.path, forKey: VideoDownloader.folderKey) }
        _ = island.toggle(.download)
    }

    private func showSettings(on page: SettingsPage) {
        UserDefaults.standard.set(page.rawValue, forKey: SettingsPage.defaultsKey)
        openSettings()
        (settingsWindow?.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = SettingsPage.allCases.firstIndex(of: page) ?? 0
    }

    /// Settings, waiting for this tool's new shortcut.
    private func setShortcut(for tool: IslandTool) {
        showSettings(on: .shortcuts)
        if let action = tool.action { settings.startRecording(action) } else { settings.startRecording(islandKey: tool.key) }
    }

    /// A tile in the island; those with a page there open it instead.
    private func use(_ tool: IslandTool) {
        func run(_ name: String) {
            if let command = SystemCommand.all.first(where: { $0.name == name }) { model.run(command) }
        }
        switch tool {
        case .timer, .music, .files, .download, .claudeCode, .github, .notifications, .system, .disks, .network, .battery, .miniPC, .windows, .screen, .controls, .displays, .keepAwake: break
        case .explain: explainSelection()
        case .menus: model.showAgain(.command(LauncherModel.menuPage))
        case .askClaude: showAsk()
        case .dictate: model.dictate()
        case .copyText: copyTextFromScreen()
        case .askArea: askAboutArea()
        case .pickColor: model.pickColor()
        case .clipboard: model.showAgain(.clipboard)
        case .snippets: model.showAgain(.snippets)
        case .convert: model.showAgain(.command(LauncherModel.convertPage))
        case .darkMode: run("Toggle Dark Mode")
        case .microphone: run("Toggle Microphone")
        case .sleepDisplays: run("Sleep Displays")
        case .lock: run("Lock Screen")
        }
    }

    /// The page behind a card in the island.
    private func showActivity(_ kind: Island.Activity.Kind) {
        switch kind {
        case .convert: model.showAgain(.command(LauncherModel.convertPage))
        case .download: model.showAgain(.command(LauncherModel.downloadPage))
        case .awake: model.showAgain(.command(LauncherModel.awakePage))
        case .focus, .rest:
            showPanel()
            model.query = kind == .rest ? "break" : "focus"
        case .over, .claude, .github, .music, .shelf: break
        }
    }

    /// Opening Hop again (from Finder, Spotlight or Launchpad) while it's running shows
    /// the launcher: Hop has no Dock icon or window, and its menu bar icon can be hidden
    /// behind the notch, so otherwise nothing would seem to happen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isVisible { showPanel() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.habitStore?.save()
        island.model.desk?.stop()
        model.downloads.stopAll()
        model.conversions.stopAll()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let videos = model.downloads.active.count + model.downloads.sending.count, files = model.conversions.active.count
        guard videos + files > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = [videos == 0 ? nil : videos == 1 ? "a video is still downloading or being sent" : "\(videos) videos are still downloading or being sent",
                             files == 0 ? nil : files == 1 ? "a file is still converting" : "\(files) files are still converting"]
            .compactMap { $0 }.joined(separator: " and ").capitalizedFirst
        alert.informativeText = "Quitting Hop stops \(videos + files == 1 ? "it" : "them")."
        alert.addButton(withTitle: "Keep Going")
        alert.addButton(withTitle: "Quit Anyway")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    // MARK: Shortcuts

    private func pauseAllShortcuts() {
        hotKeys = [:]
        resultHotKeys = [:]
    }

    /// Results' own shortcuts; logs any another app has taken since they were set.
    private func registerResultShortcuts() {
        resultHotKeys = [:]
        var taken: [String] = []
        for (index, (key, shortcut)) in Bindings.load().shortcuts.sorted(by: { $0.key < $1.key }).enumerated() {
            let hotKey = HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: UInt32(1000 + index)) { [weak self] in
                if key.hasPrefix(IslandTool.keyPrefix) { self?.runIsland(key) } else { self?.runResult(key) }
            }
            if let hotKey { resultHotKeys[key] = hotKey } else { taken.append(shortcut.display) }
        }
        island.model.shortcuts = IslandTool.shortcuts()
        if !taken.isEmpty { HopLog.shared.error("Shortcuts another app has: \(taken.joined(separator: ", "))") }
    }

    /// Registers every shortcut from Settings; returns the ones another app already has.
    @discardableResult
    private func registerShortcuts() -> Set<ShortcutAction> {
        defer { registerResultShortcuts() }
        hotKeys = [:] // unregisters the old ones first
        var taken: Set<ShortcutAction> = []
        for (index, action) in ShortcutAction.allCases.enumerated() {
            let shortcut = Shortcuts.load()[action] ?? nil
            updateMenu(action, shortcut)
            guard let shortcut else { continue }
            // A result you gave these keys before Hop had a use for them keeps them.
            if action == .dictate, Bindings.load().shortcuts.values.contains(shortcut) { continue }
            let id = UInt32(index + 1)
            let hotKey = switch action {
            case .launcher: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.togglePanel() }
            case .ask: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.toggleAsk() }
            case .explain: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.explainSelection() }
            case .askArea: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.askAboutArea() }
            case .copyText: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.copyTextFromScreen() }
            case .pasteAnswer: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.ask.pasteLatestAnswer() }
            // Hold to talk: listens while held, asks when let go.
            case .talk: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id,
                               action: { [weak self] in
                                   guard self?.dictation.isOn == false else { return }
                                   self?.showAsk()
                                   self?.ask.startListening()
                               },
                               release: { [weak self] in self?.ask.stopListening(send: true) })
            case .dictate: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id,
                                  action: { [weak self] in
                                      guard let self, !ask.isListening else { return }
                                      hidePanel()
                                      dictation.press()
                                  },
                                  release: { [weak self] in self?.dictation.release() })
            case .videoBack: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.media.jump(-Media.jump) }
            case .displaysDay, .displaysEvening, .displaysNight, .displaysFocus:
                HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in
                    let name: DisplayLevels.Name = switch action { case .displaysDay: .day; case .displaysEvening: .evening; case .displaysNight: .night; default: .focus }
                    self?.displays.use(name, said: true)
                }
            case .videoForward: HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, id: id) { [weak self] in self?.media.jump(Media.jump) }
            }
            if let hotKey { hotKeys[action] = hotKey } else { taken.insert(action) }
        }
        return taken
    }

    /// Shows a shortcut next to its menu item (menus only show single-character keys).
    private func updateMenu(_ action: ShortcutAction, _ shortcut: Shortcut?) {
        guard let item = shortcutItems[action] else { return }
        guard let shortcut, shortcut.key == "Space" || shortcut.key.count == 1 else {
            item.keyEquivalent = ""
            return
        }
        item.keyEquivalent = shortcut.key == "Space" ? " " : shortcut.key.lowercased()
        var flags: NSEvent.ModifierFlags = []
        if shortcut.modifiers & Shortcut.control != 0 { flags.insert(.control) }
        if shortcut.modifiers & Shortcut.option != 0 { flags.insert(.option) }
        if shortcut.modifiers & Shortcut.shift != 0 { flags.insert(.shift) }
        if shortcut.modifiers & Shortcut.command != 0 { flags.insert(.command) }
        item.keyEquivalentModifierMask = flags
    }

    // MARK: Settings

    /// The welcome window: on Hop's first launch, then from the menu bar or the launcher.
    @objc private func checkForUpdates() {
        Task { await Updater.shared.check(userInitiated: true) }
    }

    @objc private func showWelcome() {
        UserDefaults.standard.set(true, forKey: WelcomeWindow.shownKey)
        if welcomeWindow == nil {
            let window = WelcomeWindow(model: welcome)
            stopRecordingOnClose(window)
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                UserDefaults.standard.removeObject(forKey: WelcomeWindow.resumeKey)
            }
            welcomeWindow = window
        }
        if welcomeWindow?.isVisible != true { welcome.restart() }
        bringForward(welcomeWindow)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let errorHelper = Binding<Bool>(
                get: { [weak self] in self?.errorWatcher.isOn ?? false },
                set: { [weak self] on in
                    self?.errorWatcher.isOn = on
                    self?.errorToggle.state = on ? .on : .off
                })
            let eclipseUpdates = Binding<Bool>(
                get: { [weak self] in self?.eclipseWatcher.isOn ?? false },
                set: { [weak self] on in self?.eclipseWatcher.isOn = on })
            // The Mac's usual settings window: tabs as icons in the toolbar.
            let tabs = SettingsTabs()
            tabs.tabStyle = .toolbar
            for page in SettingsPage.allCases {
                let host = NSHostingController(rootView: SettingsView(page: page, settings: settings, ask: ask,
                                                                     errorHelper: errorHelper, eclipseUpdates: eclipseUpdates))
                host.sizingOptions = [.preferredContentSize]
                // The window takes the selected tab's title ("General").
                host.title = page.title
                let item = NSTabViewItem(viewController: host)
                item.label = page.title
                item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
                tabs.addTabViewItem(item)
            }
            let saved = UserDefaults.standard.string(forKey: SettingsPage.defaultsKey).flatMap(SettingsPage.init(rawValue:)) ?? .general
            tabs.selectedTabViewItemIndex = SettingsPage.allCases.firstIndex(of: saved) ?? 0
            let window = NSWindow(contentViewController: tabs)
            window.identifier = SettingsPage.windowID
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.toolbarStyle = .preference
            // The toolbar shows the window's background (the theme) instead of its own.
            window.titlebarAppearsTransparent = true
            // See-through, so the glass setting shows here too.
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            window.center()
            stopRecordingOnClose(window)
            settingsWindow = window
        }
        bringForward(settingsWindow)
    }

    /// Closing a window with a shortcut half recorded gives up on it. These windows are
    /// kept when closed, so their views' onDisappear can't be relied on for it.
    private func stopRecordingOnClose(_ window: NSWindow) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings.stopRecording() }
        }
    }

    /// Shows one of Hop's windows in front and ready for typing. Hop has no Dock icon
    /// and the launcher never makes it the active app, so macOS can turn down the
    /// request to come forward; the window is put in front regardless, before the
    /// launcher hides, so it never ends up behind other apps.
    private func bringForward(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        hidePanel()
    }

    // MARK: Panel

    private func togglePanel() {
        if panel.isVisible { hidePanel() } else { showPanel(resume: true) }
    }

    private func showPanel(resume: Bool = false) {
        model.didOpen(resume: resume)
        panel.show()
        // Picked up where it was left: select that text, so typing starts afresh.
        if resume, !model.query.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                (self?.panel.firstResponder as? NSTextView)?.selectAll(nil)
            }
        }
    }

    private func hidePanel() {
        guard panel.isVisible else { return }
        model.didClose()
        panel.orderOut(nil)
    }

    /// A key or ⌘ change while the launcher is in front; true when the launcher used it.
    private func launcherKey(_ event: NSEvent) -> Bool {
        guard event.window === panel, panel.isKeyWindow else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .flagsChanged {
            let held = flags.contains(.command)
            if model.commandHeld != held { model.commandHeld = held }
            return false
        }
        var modifiers = 0
        if flags.contains(.control) { modifiers |= Shortcut.control }
        if flags.contains(.option) { modifiers |= Shortcut.option }
        if flags.contains(.shift) { modifiers |= Shortcut.shift }
        if flags.contains(.command) { modifiers |= Shortcut.command }
        return model.handleKey(keyCode: Int(event.keyCode), modifiers: modifiers, characters: event.charactersIgnoringModifiers)
    }

    /// Puts the text on the clipboard, then sends ⌘V to the app that was in front.
    /// The panel never activated Hop, so that app is still frontmost.
    private func paste(_ text: String) {
        clipboard.write(text)
        guard Paster.isAllowed else {
            Paster.requestPermission()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Paster.pressCommandV() }
    }

    /// Puts dictated text where you're typing and leaves the clipboard as it was.
    private func type(_ text: String) {
        guard Paster.isAllowed else {
            clipboard.write(text)
            Paster.requestPermission()
            return Toast.show("Copied. Allow Hop under Accessibility to type it for you", symbol: "doc.on.clipboard")
        }
        Task {
            await clipboard.lend(text) {
                try? await Task.sleep(for: .milliseconds(80))
                Paster.pressCommandV()
                // Apps read the clipboard a moment after the keys.
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    /// Pastes an Ask Claude answer where you were typing. The Ask window steps aside so
    /// the keyboard goes back to that app, then comes back without taking it.
    private func pasteFromAsk(_ text: String) {
        let wasVisible = askPanel.isVisible
        askPanel.orderOut(nil)
        paste(text)
        if !Paster.isAllowed { Toast.show("Copied. Allow Hop under Accessibility to paste it for you", symbol: "doc.on.clipboard") }
        if wasVisible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.askPanel.orderFront(nil) }
        }
    }

    // MARK: Ask Claude

    /// Shows the Ask window, and sends `question` with a screenshot when there is one.
    private func showAsk(_ question: String? = nil) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.replyNotification])
        hidePanel()
        askPanel.show()
        ask.didShow()
        if let question { ask.send(question) }
    }

    /// Reads the selection in the app you're using and asks Claude to explain it.
    private func explainSelection() {
        // The selection has to be read from that app, so Hop's own windows give up
        // the keyboard first; the Ask window comes back with the answer.
        let app = NSWorkspace.shared.frontmostApplication?.localizedName
        let wasFocused = panel.isKeyWindow || askPanel.isKeyWindow
        hidePanel()
        if askPanel.isKeyWindow { askPanel.orderOut(nil) }
        Task {
            if wasFocused { try? await Task.sleep(for: .milliseconds(150)) }
            let text = await Selection.read(clipboard: clipboard)
            showAsk()
            ask.explain(text, from: app)
        }
    }

    // MARK: Areas of the screen

    /// Drag over anything on screen and its text goes to the clipboard, read on this Mac.
    private func copyTextFromScreen() {
        hidePanel()
        Task {
            guard let image = await ScreenRegion.pick() else { return }
            let lines = await TextRecognition.lines(in: image, fast: false)
            // Only with no text around it: a box over a page that has one is after the words.
            if lines.isEmpty, let code = await TextRecognition.codes(in: image).first {
                model.copy(code)
                return Toast.show("Copied the QR code: \(ClaudeCLI.selectionPreview(code, length: 50))", symbol: "qrcode")
            }
            guard !lines.isEmpty else { return Toast.show("No text found there", symbol: "text.badge.xmark") }
            let text = lines.joined(separator: "\n")
            // Through the clipboard as usual, so it lands in clipboard history too.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            Toast.show(lines.count == 1 ? "Copied: \(ClaudeCLI.selectionPreview(text, length: 40))" : "Copied \(lines.count) lines")
        }
    }

    /// Drag over part of the screen and attach it to the next Ask Claude question:
    /// for an equation, a diagram, or one question out of a busy page.
    private func askAboutArea() {
        hidePanel()
        Task {
            guard let image = await ScreenRegion.pick() else { return }
            showAsk()
            ask.attach(area: image)
        }
    }

    /// Due dates on the window you're using, listed in Ask Claude to add to Daybook.
    private func findDeadlines() {
        showAsk()
        ask.findDeadlines()
    }

    // MARK: Focus timer

    /// The countdown next to the hare, and its menu items, while a focus runs.
    private func showFocus(_ session: FocusTimer.Session?, _ remaining: Int) {
        guard let button = statusItem.button else { return }
        if let session {
            statusItem.length = NSStatusItem.variableLength
            button.imagePosition = .imageLeading
            button.attributedTitle = NSAttributedString(string: (session.isResting ? " Break " : " ") + Focus.clock(remaining), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)])
            let what = session.isResting ? "Break" : "Focus" + (session.label.map { " on \($0)" } ?? "")
            focusItems.first?.title = "\(what): \(Focus.clock(remaining)) left"
            focusItems.first?.image = NSImage(systemSymbolName: session.isResting ? "cup.and.saucer.fill" : "timer", accessibilityDescription: nil)
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            statusItem.length = NSStatusItem.squareLength
        }
        focusItems.forEach { $0.isHidden = session == nil }
        focusItems[2].isHidden = session?.isResting ?? true // a break has nothing to cancel
    }

    // MARK: Keep Awake

    private func showAwake() {
        awakeItem.isHidden = !model.awake.isOn
        awakeItem.title = "Let Mac Sleep (Awake \(model.awake.summary ?? ""))"
    }

    @objc private func letSleep() { model.awake.stop() }

    private func startFocus(minutes: Int, label: String?) {
        let space = model.focusSpace(for: label)
        startFocus(minutes: minutes, label: label, space: space)
        openApps(for: FocusSession(label: label, space: space?.name))
        model.openUmbraWorkspace(forFocus: label)
    }

    private func startFocus(minutes: Int, label: String?, space: (name: String, returnTo: String?)?, planned: Int? = nil) {
        FocusNextPanel.close()
        focus.start(minutes: minutes, label: label, space: space,
                    blocksSites: Integrations.isOn(.eclipse) && EclipseControl.blocksSites, planned: planned)
    }

    /// Opens what's chosen to open with this session, behind what you're using. Not what's
    /// open already, which opening again could bring a new window up in.
    private func openApps(for session: FocusSession) {
        let open = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map(LauncherModel.realPath) })
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        for app in FocusApps.load().appsToOpen(for: session) where !open.contains(LauncherModel.realPath(app)) {
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, error in
                if let error { HopLog.shared.error("Couldn\u{2019}t open an app for a focus session: \(error.localizedDescription)") }
            }
        }
    }

    // MARK: After a session or break

    private func offerNext(after session: FocusTimer.Session, saying text: String) {
        notifications.add(.focus, text)
        var choices: [FocusNextPanel.Choice] = []
        if session.isResting {
            choices.append(again(after: session) ?? .init(title: "Focus \(Focus.defaultMinutes) min", symbol: "timer") { [weak self] in
                self?.startFocus(minutes: Focus.defaultMinutes, label: nil)
            })
        } else {
            choices.append(.init(title: "\(Focus.breakLength) min Break", symbol: "cup.and.saucer.fill") { [weak self] in self?.focus.rest(minutes: Focus.breakLength) })
            choices.append(.init(title: "10 More Minutes", symbol: "plus") { [weak self] in self?.goOn(10, after: session) })
            if let again = again(after: session) { choices.append(again) }
        }
        FocusNextPanel.show(text, symbol: session.isResting ? "cup.and.saucer.fill" : "checkmark.circle.fill", choices: choices)
    }

    /// The same session once more; nil for a break that didn't follow one.
    private func again(after session: FocusTimer.Session) -> FocusNextPanel.Choice? {
        guard let minutes = session.planned else { return nil }
        let what = session.label.map { " on \(Focus.logTitle($0))" } ?? ""
        return .init(title: "Focus\(what) for \(Focus.length(minutes))", symbol: "arrow.clockwise") { [weak self] in self?.goOn(minutes, after: session) }
    }

    private func goOn(_ minutes: Int, after session: FocusTimer.Session) {
        // Straight after a session, the Spaces it used: Eclipse has just been told to go back,
        // which its saved file doesn't show yet. After a break, wherever you are now.
        let same = session.space.map { (name: $0, returnTo: session.returnTo) }
        let space = session.isResting ? model.focusSpace(for: session.label) : EclipseControl.isRunning ? same : nil
        startFocus(minutes: minutes, label: session.label, space: space, planned: session.planned)
    }

    /// Eclipse, opened after the session started, is told of it too.
    @objc private func appOpened(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier.map(Umbra.bundleIDs.contains) == true {
            Integrations.refresh()
            Task {
                // The first time, it makes its folder as it opens.
                try? await Task.sleep(for: .seconds(3))
                umbra.update(island.panel != nil)
            }
        }
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier.map(Eclipse.bundleIDs.contains) == true,
              Integrations.isOn(.eclipse), EclipseControl.blocksSites else { return }
        focus.eclipseOpened()
    }

    @objc private func eclipseFocusEnded(_ note: Notification) { focus.eclipseEnded(isReplaced: note.name.rawValue == Eclipse.focusReplaced) }

    @objc private func endFocusFromMenu() { focus.finish() }

    @objc private func cancelFocusFromMenu() { focus.cancel() }

    // MARK: Today's brief

    private var briefPanel: BriefPanel?

    /// Today's Daybook brief, in a window of its own.
    private func showBrief() {
        hidePanel()
        let panel = briefPanel ?? BriefPanel()
        briefPanel = panel
        panel.load()
        panel.show()
    }

    @objc private func showBriefFromMenu() { showBrief() }

    // MARK: Error helper

    /// A spotted error turns the hare orange and puts "Explain Error" at the top of its menu.
    private func showError(_ found: ErrorWatcher.Found?) {
        spottedError = found
        updateStatusItem()
        errorItem.isHidden = found == nil
        if let found {
            let place = found.app.map { " in \($0)" } ?? ""
            errorItem.title = "Explain Error\(place): \(ClaudeCLI.selectionPreview(found.preview, length: 50))"
        }
    }

    private func explainError() {
        guard let found = errorWatcher.take() else {
            return Toast.show(errorWatcher.isOn ? "No error spotted" : "Turn on Watch for Coding Errors in the menu bar first",
                              symbol: "checkmark.circle")
        }
        showAsk()
        ask.explainError(found)
    }

    @objc private func explainErrorFromMenu() { explainError() }

    @objc private func toggleErrorWatching(_ item: NSMenuItem) {
        errorWatcher.isOn.toggle()
        item.state = errorWatcher.isOn ? .on : .off
    }

    // MARK: Watching from the menu bar

    /// The hare, filled and orange for a spotted error, with a ring while Claude is
    /// watching the screen and a dot when it has answered something you haven't seen.
    // MARK: hop:// links

    /// hop:// links from other apps (Eclipse's ⌘T, Shortcuts, Daybook). None sends anything
    /// to Claude by itself: an "ask" link attaches the page and fills in the question.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let link = HopLink.parse(url) else {
                Toast.show("Hop doesn\u{2019}t know the link \(url.absoluteString.prefix(60))", symbol: "questionmark.circle")
                continue
            }
            switch link {
            case .open(let query):
                showPanel()
                if let query { model.query = query }
            case .ask(let question, let page, let title, let text):
                showAsk()
                if let page {
                    ask.attachEclipsePage((page, title), question: question)
                } else if let text {
                    ask.attach(text: text, name: title ?? "Text", question: question)
                } else if let question {
                    ask.draft = question
                }
            case .focus(let minutes, let label):
                startFocus(minutes: minutes, label: label)
            case .deadlines(let page, let title):
                guard Integrations.isOn(.daybook) else { needsDaybook(); continue }
                showAsk()
                ask.findDeadlines(page: page.map { ($0, title) })
            case .brief:
                guard Integrations.isOn(.daybook) else { needsDaybook(); continue }
                showBrief()
            }
        }
    }

    private func needsDaybook() {
        Toast.show("That link needs Daybook, which isn\u{2019}t on this Mac", symbol: "calendar.badge.exclamationmark")
    }

    // MARK: Eclipse updates

    /// Eclipse's page changes and new Live Folder items, at the top of the menu.
    private func showEclipseUpdates(_ updates: [EclipseWatcher.Update]) {
        if let menu = statusItem.menu {
            eclipseItems.forEach(menu.removeItem)
            eclipseItems = []
            if !updates.isEmpty {
                var items = [NSMenuItem.sectionHeader(title: "Eclipse")]
                for update in updates.prefix(8) {
                    let item = NSMenuItem(title: update.title, action: #selector(openEclipseUpdate(_:)), keyEquivalent: "")
                    item.subtitle = update.detail
                    item.image = NSImage(systemSymbolName: update.kind == .page ? "eye" : "folder.badge.plus", accessibilityDescription: nil)
                    item.representedObject = update.id
                    item.target = self
                    items.append(item)
                }
                let clear = NSMenuItem(title: "Mark All as Read", action: #selector(markEclipseRead), keyEquivalent: "")
                clear.target = self
                items += [clear, .separator()]
                for (index, item) in items.enumerated() { menu.insertItem(item, at: index) }
                eclipseItems = items
            }
        }
        updateStatusItem()
    }

    @objc private func openEclipseUpdate(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let update = eclipseWatcher.updates.first(where: { $0.id == id }) else { return }
        eclipseWatcher.open(update)
    }

    @objc private func markEclipseRead() { eclipseWatcher.markAllRead() }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        // Filled for something to look at: orange for a coding error, blue for Eclipse news.
        let news = !eclipseWatcher.updates.isEmpty
        let mark: MenuBarHare.Mark? = ask.hasUnseenReply ? .dot : ask.isWatching ? .ring : nil
        // Hop Dev's hare is purple, to tell it from Hop at a glance.
        button.image = MenuBarHare.image(isFilled: spottedError != nil || news, mark: mark,
                                         color: spottedError != nil ? .systemOrange : news ? .systemBlue : Build.isDev ? .systemPurple : nil)
        answerItem.isHidden = !ask.hasUnseenReply
        watchItem.state = ask.isWatching ? .on : .off
    }

    @objc private func showAnswerFromMenu() { showAsk() }

    private static let replyNotification = "ask-reply"

    /// A notification that says only that Claude replied, never what it said, so
    /// nothing from the screen shows up in a banner. Silent, and each one replaces the
    /// last, so they don't pile up in Notification Center.
    private func notifyReply(isError: Bool) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "Ask Claude"
            content.body = isError ? "Something went wrong while watching." : "Claude has an answer."
            try? await center.add(UNNotificationRequest(identifier: Self.replyNotification, content: content, trigger: nil))
        }
    }

    @objc private func toggleQuietWatching() {
        if ask.isWatching { ask.stopWatching() } else { ask.watchQuietly() }
    }

    private func toggleAsk() {
        if askPanel.isVisible && askPanel.isKeyWindow { askPanel.orderOut(nil) } else { showAsk() }
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarHare.image(color: Build.isDev ? .systemPurple : nil)
        let menu = NSMenu()
        if Build.isDev {
            menu.addItem(withTitle: Build.description, action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(setupPreviews.menuItem())
            menu.addItem(setupPreviews.islandItem(island))
            menu.addItem(.separator())
        }
        errorItem = menu.addItem(withTitle: "Explain Error", action: #selector(explainErrorFromMenu), keyEquivalent: "")
        errorItem.image = NSImage(systemSymbolName: "exclamationmark.bubble.fill", accessibilityDescription: nil)
        errorItem.isHidden = true
        focusItems = [
            menu.addItem(withTitle: "Focus", action: nil, keyEquivalent: ""),
            menu.addItem(withTitle: "End Focus and Log It", action: #selector(endFocusFromMenu), keyEquivalent: ""),
            menu.addItem(withTitle: "Cancel Focus", action: #selector(cancelFocusFromMenu), keyEquivalent: ""),
            .separator(),
        ]
        focusItems[0].image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        focusItems.forEach { $0.isHidden = true }
        awakeItem = menu.addItem(withTitle: "Let Mac Sleep", action: #selector(letSleep), keyEquivalent: "")
        awakeItem.image = NSImage(systemSymbolName: "mug.fill", accessibilityDescription: nil)
        awakeItem.isHidden = true
        answerItem = menu.addItem(withTitle: "Show Claude\u{2019}s Answer", action: #selector(showAnswerFromMenu), keyEquivalent: "")
        answerItem.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
        answerItem.isHidden = true
        shortcutItems[.launcher] = menu.addItem(withTitle: "Open Hop", action: #selector(openFromMenu), keyEquivalent: "")
        shortcutItems[.ask] = menu.addItem(withTitle: "Ask Claude About Screen", action: #selector(openAsk), keyEquivalent: "")
        shortcutItems[.explain] = menu.addItem(withTitle: "Explain Selection", action: #selector(explainFromMenu), keyEquivalent: "")
        shortcutItems[.askArea] = menu.addItem(withTitle: "Ask About Area\u{2026}", action: #selector(askAboutAreaFromMenu), keyEquivalent: "")
        shortcutItems[.copyText] = menu.addItem(withTitle: "Copy Text from Screen\u{2026}", action: #selector(copyTextFromMenu), keyEquivalent: "")
        shortcutItems[.dictate] = menu.addItem(withTitle: "Dictate", action: #selector(dictateFromMenu), keyEquivalent: "")
        watchItem = menu.addItem(withTitle: "Watch Screen Quietly", action: #selector(toggleQuietWatching), keyEquivalent: "")
        daybookItems = [
            menu.addItem(withTitle: "Today\u{2019}s Brief", action: #selector(showBriefFromMenu), keyEquivalent: ""),
            menu.addItem(withTitle: "Due Dates to Daybook", action: #selector(findDeadlinesFromMenu), keyEquivalent: ""),
        ]
        menu.addItem(withTitle: "Clipboard History", action: #selector(openClipboard), keyEquivalent: "")
        menu.addItem(withTitle: "Clear Clipboard History", action: #selector(clearClipboard), keyEquivalent: "")
        menu.addItem(.separator())
        errorToggle = menu.addItem(withTitle: "Watch for Coding Errors", action: #selector(toggleErrorWatching(_:)), keyEquivalent: "")
        errorToggle.state = errorWatcher.isOn ? .on : .off
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Welcome to Hop\u{2026}", action: #selector(showWelcome), keyEquivalent: "")
        menu.addItem(withTitle: "What\u{2019}s New in Hop", action: #selector(showWhatsNew), keyEquivalent: "")
        menu.addItem(withTitle: "Check for Updates\u{2026}", action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(withTitle: "Report a Problem\u{2026}", action: #selector(reportProblem), keyEquivalent: "")
        menu.addItem(withTitle: "Settings\u{2026}", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Hop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        // Not one with a submenu: its target is the submenu, and changing it turns it off.
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) && !item.hasSubmenu { item.target = self }
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Shows only what the integrations on this Mac can do, checked as the menu opens.
    /// Here and not in menuWillOpen, where AppKit says not to add or remove items.
    func menuNeedsUpdate(_ menu: NSMenu) {
        Integrations.refresh()
        let daybook = Integrations.isOn(.daybook)
        daybookItems.forEach { $0.isHidden = !daybook }
        focusItems[1].title = focus.session?.isResting == true ? "End Break" : daybook ? "End Focus and Log It" : "End Focus"
        errorToggle.state = errorWatcher.isOn ? .on : .off // it can turn itself off
        showPinned(in: menu)
    }

    // MARK: Pinned

    /// Results pinned from the launcher (⌘K ▸ Pin), at the top of the menu, after any
    /// kept for the focus session going on.
    /// Holding ⌥ turns each into Unpin.
    private func showPinned(in menu: NSMenu) {
        pinnedItems.forEach { menu.removeItem($0) }
        pinnedItems = []
        ExtensionStore.reload()
        let focusRows = model.focusRows(), kept = Set(focusRows.map(\.id))
        pinnedRows = focusRows + model.pinnedRows().filter { !kept.contains($0.id) }
        guard !pinnedRows.isEmpty, let at = menu.items.firstIndex(of: errorItem) else { return }
        var items: [NSMenuItem] = []
        if let session = model.focusSession, !focusRows.isEmpty { items.append(.sectionHeader(title: session.title)) }
        for (index, row) in pinnedRows.enumerated() {
            if index == focusRows.count { items.append(.sectionHeader(title: "Pinned")) }
            let item = NSMenuItem(title: row.title, action: #selector(runPinned(_:)), keyEquivalent: "")
            item.image = menuIcon(row.icon)
            item.tag = index
            item.target = self
            item.toolTip = row.subtitle
            items.append(item)
            guard index >= focusRows.count else { continue }
            let unpin = NSMenuItem(title: "Unpin \u{201C}\(row.title)\u{201D}", action: #selector(unpin(_:)), keyEquivalent: "")
            unpin.image = NSImage(systemSymbolName: "pin.slash", accessibilityDescription: nil)
            unpin.tag = index
            unpin.target = self
            unpin.isAlternate = true
            unpin.keyEquivalentModifierMask = .option
            items.append(unpin)
        }
        items.append(.separator())
        for (offset, item) in items.enumerated() { menu.insertItem(item, at: at + offset) }
        pinnedItems = items
    }

    /// Runs a pinned result as if chosen in a freshly opened launcher; if it needs more
    /// (text to type, a list to pick from), the launcher opens showing that.
    @objc private func runPinned(_ item: NSMenuItem) {
        guard pinnedRows.indices.contains(item.tag) else { return }
        runResult(pinnedRows[item.tag].id)
    }

    /// Runs a result by key (a pin, or a result's shortcut) as if chosen in a freshly
    /// opened launcher, looked up now so it's the result as it is today.
    private func runResult(_ key: String) {
        if panel.isVisible { hidePanel() }
        // Not the launcher being opened, so what it would pick up from stays.
        let leftOff = model.leftOff
        defer { if !panel.isVisible { model.leftOff = leftOff } }
        model.didOpen()
        guard let row = model.rows(forKeys: [key]).first, let action = row.action else {
            Toast.show("That result isn\u{2019}t here any more", symbol: "questionmark.circle")
            return
        }
        if let usage = model.usageKey(row) { model.record(usage) }
        action()
        if !model.query.isEmpty || model.mode != .search { panel.show() }
    }

    @objc private func unpin(_ item: NSMenuItem) {
        guard pinnedRows.indices.contains(item.tag) else { return }
        var pins = Pins.load()
        pins.unpin(pinnedRows[item.tag].id)
        pins.save()
    }

    /// A row's icon at menu size: the app's or file's icon, a picture, or its symbol in
    /// its colour.
    private func menuIcon(_ icon: LauncherModel.Icon) -> NSImage? {
        let image: NSImage?
        switch icon {
        case .app(let url): image = NSWorkspace.shared.icon(forFile: url.path)
        case .image(let url): image = NSImage(contentsOf: url)
        case .symbol(let name, let color):
            let config = NSImage.SymbolConfiguration(paletteColors: [color ?? .secondaryLabelColor])
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        }
        guard let image = image?.copy() as? NSImage else { return nil }
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    @objc private func openFromMenu() { showPanel(resume: true) }

    @objc private func reportProblem() { Diagnostics.reportProblem() }

    @objc private func showWhatsNew() { WhatsNewWindow.showRecent() }

    @objc private func openAsk() { showAsk() }

    @objc private func explainFromMenu() { explainSelection() }

    @objc private func askAboutAreaFromMenu() { askAboutArea() }

    @objc private func dictateFromMenu() { model.dictate() }

    @objc private func copyTextFromMenu() { copyTextFromScreen() }

    @objc private func findDeadlinesFromMenu() { findDeadlines() }

    @objc private func openClipboard() {
        showPanel()
        model.enter(.clipboard)
    }

    @objc private func clearClipboard() { model.clearClipboardHistory() }

    @objc private func toggleLaunchAtLogin(_ item: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert("Couldn\u{2019}t change Launch at Login", error.localizedDescription)
        }
        item.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Clicking the notification opens Ask Claude.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        await MainActor.run { showAsk() }
    }

    /// Shows it even when Hop counts as the active app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
