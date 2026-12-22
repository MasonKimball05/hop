import AppKit
import HopCore
import SwiftUI

/// Hop Dev's Setup Screens menu: every window about setting Hop up or updating it, in
/// every state, without having to put the Mac in that state. They show made-up values,
/// and nothing in them changes a setting, asks for a permission or sends anything.
@MainActor
final class SetupPreviews: NSObject {
    private let settings: SettingsModel
    private var window: NSWindow?
    /// What each menu item opens, by its tag.
    private var actions: [() -> Void] = []

    init(settings: SettingsModel) { self.settings = settings }

    func menuItem() -> NSMenuItem {
        actions = []
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: "Welcome to Hop"))
        for (name, state) in SetupState.examples {
            // The ⌘Space states differ only on Make It Yours.
            add(name, to: menu) { $0.showWelcome(state, step: name.hasPrefix("\u{2318}") ? 2 : 0) }
        }
        menu.addItem(.sectionHeader(title: "Ask Claude"))
        add("Claude Code Missing", to: menu) { $0.showAsk(.claudeCode) }
        add("Claude Code Signed Out", to: menu) { $0.showAsk(.signIn) }
        add("Screen Recording Off", to: menu) { $0.showAsk(.screenRecording) }
        menu.addItem(.sectionHeader(title: "What\u{2019}s New"))
        add("Newest Version", to: menu) { _ in WhatsNewWindow.show(Array(WhatsNewWindow.entries.prefix(1))) }
        add("Every Version", to: menu) { _ in WhatsNewWindow.show(WhatsNewWindow.entries) }
        add("Details", to: menu) { _ in WhatsNewWindow.showDetails(from: "1.6.0") }
        menu.addItem(.sectionHeader(title: "Updates"))
        add("Available", to: menu) { $0.showUpdate(.available) }
        add("Installing", to: menu) { $0.showUpdate(.installing) }
        add("Failed", to: menu) { $0.showUpdate(.failed("The download\u{2019}s signature didn\u{2019}t match this copy of Hop.")) }
        add("Can\u{2019}t Install Itself", to: menu) {
            $0.showUpdate(.available, problem: "Move Hop to your Applications folder first; it can\u{2019}t update itself where it is.")
        }
        menu.addItem(.sectionHeader(title: "Dialogs"))
        add("After a Crash", to: menu) { _ in
            if Diagnostics.offerReport() { Toast.show("Preview: this would open a GitHub issue", symbol: "eye") }
        }
        add("Import Settings", to: menu) { $0.showImport() }

        let item = NSMenuItem(title: "Setup Screens", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "eye", accessibilityDescription: nil)
        item.submenu = menu
        return item
    }

    /// The island with made-up things going on. Comes after `menuItem()`, which starts the list over.
    func islandItem(_ island: IslandController) -> NSMenuItem {
        let menu = NSMenu()
        let focus = Island.Activity(.focus, "Essay", value: "24:10", progress: 0.42)
        let convert = Island.Activity(.convert, "Trip.mov to MP4", value: "64%", progress: 0.64)
        let music = Island.Activity(.music, "Fertile Aberrants", detail: "Gareth Coker")
        let claude = Island.Activity(.claude, "hop", detail: "Running the tests", value: "6 min")
        add("Nothing Going On", to: menu) { _ in island.set([]) }
        add("Music Playing", to: menu) { _ in island.set([music]) }
        add("A Player Refusing", to: menu) { _ in
            if !island.say("Eclipse\u{2019}s window is closed. Open it to play this", symbol: "exclamationmark.circle") { Toast.show("The island isn\u{2019}t showing", symbol: "eye") }
        }
        add("Focus Running", to: menu) { _ in island.set([focus]) }
        add("Converting", to: menu) { _ in island.set([convert]) }
        add("Four Things at Once", to: menu) { _ in island.set([music, focus, convert, claude]) }
        menu.addItem(.separator())
        add("A Message", to: menu) { _ in
            if !island.say("Made \u{201C}Trip.mp4\u{201D}", symbol: "checkmark.circle.fill") { Toast.show("The island isn\u{2019}t showing", symbol: "eye") }
        }
        add("Checks Running", to: menu) { _ in
            var checks = Island.Activity(.github, "hop", detail: "CI running")
            checks.words = "Running"
            island.set([checks])
        }
        add("Checks Failed", to: menu) { _ in
            let show = FocusNextPanel.Choice(title: "Show", symbol: "arrow.up.forward") { Toast.show("Preview: this would open the run", symbol: "eye") }
            if !island.say("CI failed on hop", symbol: "xmark.circle.fill", action: show) { Toast.show("The island isn\u{2019}t showing", symbol: "eye") }
        }
        add("What\u{2019}s Next?", to: menu) { _ in
            func choice(_ title: String, _ symbol: String) -> FocusNextPanel.Choice {
                .init(title: title, symbol: symbol) { Toast.show("Preview: this would start it", symbol: "eye") }
            }
            _ = island.offer("Focus done on Essay: 25 min", symbol: "checkmark.circle.fill", choices: [
                choice("5 min Break", "cup.and.saucer.fill"), choice("10 More Minutes", "plus"), choice("Focus on Essay for 25 min", "arrow.clockwise")])
        }
        let item = NSMenuItem(title: "Island", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: nil)
        item.submenu = menu
        return item
    }

    private func add(_ title: String, to menu: NSMenu, _ action: @escaping (SetupPreviews) -> Void) {
        let item = menu.addItem(withTitle: title, action: #selector(open(_:)), keyEquivalent: "")
        item.target = self
        item.tag = actions.count
        actions.append { [unowned self] in action(self) }
    }

    @objc private func open(_ sender: NSMenuItem) { actions[sender.tag]() }

    private func show(_ window: NSWindow) {
        self.window?.close()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func showWelcome(_ state: SetupState, step: Int) {
        let model = WelcomeModel(preview: state)
        model.settings = settings   // to show the shortcuts; the preview can't change them
        model.step = step
        model.close = { [weak self] in self?.window?.close() }
        model.openLauncher = { query in
            Toast.show(query.isEmpty ? "Preview: this would open the launcher" : "Preview: this would type \u{201C}\(query)\u{201D}", symbol: "eye")
        }
        model.openSettings = { Toast.show("Preview: this would open Settings", symbol: "eye") }
        show(WelcomeWindow(model: model))
    }

    /// The Ask window with its setup card, as an empty conversation of its own: nothing
    /// in it reaches Claude, the screen or the saved conversations.
    private func showAsk(_ need: SetupState.AskNeed) {
        var setup = AskModel.Setup()
        setup.folder = FileManager.default.temporaryDirectory.appending(path: "Hop Setup Preview")
        setup.claude = URL(filePath: "/usr/bin/false")
        let model = AskModel(setup: setup)
        model.need = need
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: AskPanel.defaultSize),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Ask Claude"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        // Looking only: its header's switches are real settings.
        window.contentView = NSHostingView(rootView: AskView(model: model).disabled(true))
        window.center()
        show(window)
    }

    private func showUpdate(_ state: UpdateModel.State, problem: String? = nil) {
        guard let release = Updates.parse(Data(Self.release.utf8)) else { return }
        let model = UpdateModel(release: release, problem: problem)
        model.state = state
        model.install = { Toast.show("Preview: this would install the update", symbol: "eye") }
        model.openReleasePage = { Toast.show("Preview: this would open the release page", symbol: "eye") }
        model.later = { [weak self] in self?.window?.close() }
        model.skip = { [weak self] in self?.window?.close() }
        show(UpdateWindow(model: model))
    }

    static let release = """
        {"tag_name": "v9.9.9", "html_url": "https://github.com/", "body": "## What's Changed\\n* A made-up change, to see how one looks\\n* A longer one, which goes on for long enough that it has to wrap onto a second line in the window",
         "assets": [{"name": "Hop-9.9.9.zip", "browser_download_url": "https://github.com/"}]}
        """

    private func showImport() {
        let text = "\u{201C}Hop Settings.hopsettings\u{201D} was exported from Hop \(Build.version) on \(Date.now.formatted(date: .abbreviated, time: .shortened)).\n\nIt replaces your settings and shortcuts, quicklinks and snippets; settings it doesn\u{2019}t have stay as they are. The files it replaces are kept in Hop\u{2019}s Application Support folder.\n\nIt adds 2 extensions, turned off until you turn them on in Settings: Emoji and Weather.\n\nHop will connect to these servers:\nhomebase: http://homebase.example"
        NSApp.activate()
        if SettingsTransfer.confirmImport(text) { Toast.show("Preview: this would import and relaunch", symbol: "eye") }
    }
}
