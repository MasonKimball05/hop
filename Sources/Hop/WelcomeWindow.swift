import AppKit
import ApplicationServices
import AVFoundation
import HopCore
import ServiceManagement
import Speech
import SwiftUI
import UserNotifications

/// What the welcome window shows: what Ask Claude needs and whether it's there yet, the
/// optional extras, and the integrations found. Checked once a second while it's open,
/// so a switch flipped in System Settings shows up here without a click.
///
/// Given a `preview` (Hop Dev's Setup Screens menu), it shows that made-up Mac instead,
/// and its buttons say what they'd do without changing anything.
@MainActor
@Observable
final class WelcomeModel {
    private(set) var state = SetupState()
    enum Step: String { case setUp = "Set Up", extras = "Extras", makeItYours = "Make It Yours", island = "The Island", tryIt = "Try It" }

    /// On a Mac without a notch there's no island to show.
    var steps: [Step] { [.setUp, .extras, .makeItYours] + (state.hasNotch ? [.island] : []) + [.tryIt] }
    /// Which of them is showing.
    var step = 0
    var page: Step { steps[min(step, steps.count - 1)] }

    /// The theme and glass setup itself wears: none until Make It Yours is done, then
    /// what was chosen there, on every step.
    struct Look: Equatable {
        var theme: String
        var solidity: Double
    }

    private(set) var look: Look?

    @ObservationIgnored let isPreview: Bool

    /// Set by the app delegate: the shortcuts Settings changes, shared so both agree.
    @ObservationIgnored var settings: SettingsModel?

    /// Set by the app delegate.
    @ObservationIgnored var openLauncher: (String) -> Void = { _ in }
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}

    /// The copy of Claude Code the sign-in check last ran for.
    @ObservationIgnored private var signInCheckedFor: String?

    init(preview: SetupState? = nil) {
        isPreview = preview != nil
        if let preview { state = preview }
    }

    /// Moves to another step. Going on from Make It Yours puts `chosen` on the window.
    func go(to next: Int, chosen: Look) {
        if step == 2 && next > 2 { look = chosen }
        step = next
    }

    /// Back to the first step, as it looks when setup opens.
    func restart() {
        step = 0
        look = nil
    }

    /// The quick checks, safe to run every second.
    func check() {
        guard !isPreview else { return }
        let defaults = UserDefaults.standard
        var now = state
        now.claudePath = ClaudeCLI.locate(override: defaults.string(forKey: "claudePath"))?.path
        now.hasHomebrew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains { FileManager.default.isExecutableFile(atPath: $0) }
        let hotKeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        now.spotlightHasCommandSpace = SpotlightShortcut.holdsCommandSpace(hotKeys?[SpotlightShortcut.id] as? [String: Any])
        now.launcherIsCommandSpace = (settings?.shortcuts[.launcher] ?? nil) == Self.commandSpace
        // Can lag behind System Settings until Hop restarts; the row says so.
        now.screenAllowed = CGPreflightScreenCaptureAccess()
        now.accessibilityAllowed = AXIsProcessTrusted()
        now.microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
        now.speech = switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
        now.launchAtLogin = SMAppService.mainApp.status == .enabled
        now.autoUpdate = defaults.bool(forKey: Updater.checkKey) && defaults.bool(forKey: Updater.autoKey)
        // Not from under the step that's showing, if a display comes or goes.
        if step < 3 { now.hasNotch = IslandController.notchScreen != nil }
        now.showsIsland = IslandController.isOn(IslandController.onKey)
        now.islandOpensOnHover = IslandController.opensOnHover
        Integrations.refresh()
        now.integrations = Integration.allCases.filter(Integrations.isDetected)
        now.integrationsOff = Set(now.integrations.filter { defaults.bool(forKey: $0.offKey) })
        now.projectsFolder = Repos.folderName
        now.notesFolder = (StudyNotes.defaultFolder.path as NSString).abbreviatingWithTildeInPath
        if now.claudePath != state.claudePath { now.signIn = .unknown }
        if now != state { state = now }
        if now.claudePath != signInCheckedFor { checkSignIn() }
    }

    /// What has to be asked of another process: when the window opens, and on coming back
    /// to Hop (from Terminal or System Settings, say).
    func checkSlowly() {
        guard !isPreview else { return }
        checkSignIn()
        checkNotifications()
    }

    /// Asks Claude Code whether it's signed in; also when it turns up or changes.
    func checkSignIn() {
        guard !isPreview else { return }
        let path = state.claudePath
        signInCheckedFor = path
        guard let path else { return }
        Task {
            let signIn = await SetupCheck.signIn(URL(filePath: path))
            if state.claudePath == path { state.signIn = signIn }
        }
    }

    private func checkNotifications() {
        // Only an app has notifications; asking from anything else (the tests) crashes.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            let now: SetupState.Permission = switch status {
            case .notDetermined: .notAsked
            case .denied: .denied
            default: .allowed
            }
            if state.notifications != now { state.notifications = now }
        }
    }

    /// False in a preview, after saying what the button would have done.
    private func isReal(_ action: String) -> Bool {
        if isPreview { Toast.show("Preview: this would \(action)", symbol: "eye") }
        return !isPreview
    }

    func allowScreen() {
        guard isReal("ask for Screen Recording") else { return }
        state.screenAsked = true
        // macOS offers to quit and reopen Hop itself; setup carries on after that.
        UserDefaults.standard.set(true, forKey: WelcomeWindow.resumeKey)
        // The system prompt only appears the first time; after that it's System Settings.
        if !CGRequestScreenCaptureAccess() { openPrivacy("Privacy_ScreenCapture") }
    }

    func relaunch() {
        guard isReal("relaunch Hop") else { return }
        UserDefaults.standard.set(true, forKey: WelcomeWindow.resumeKey)
        Updater.relaunch()
    }

    func allowAccessibility() {
        guard isReal("ask for Accessibility") else { return }
        Paster.requestPermission()
        openPrivacy("Privacy_Accessibility")
    }

    func allowVoice() {
        guard isReal("ask for the microphone and speech recognition") else { return }
        if state.voice == .denied {
            openPrivacy(state.microphone == .denied ? "Privacy_Microphone" : "Privacy_SpeechRecognition")
        } else {
            Task {
                _ = await Dictation.allowed()
                check()
            }
        }
    }

    func allowNotifications() {
        guard isReal("ask for notifications") else { return }
        if state.notifications == .denied {
            open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        } else {
            Task {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                checkNotifications()
            }
        }
    }

    func chooseClaude() {
        guard isReal("let you choose the claude command") else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.message = "Choose the claude command (often /opt/homebrew/bin/claude or ~/.local/bin/claude)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: "claudePath")
        check()
    }

    func copyInstallCommand() {
        guard isReal("copy the install command") else { return }
        copy("brew install --cask claude-code")
        Toast.show("Copied; paste it in Terminal, then run claude once to sign in", symbol: "doc.on.clipboard")
    }

    func openClaudePage() {
        guard isReal("open claude.com/claude-code") else { return }
        open("https://claude.com/claude-code")
    }

    /// Signing in is between you and Claude Code, in Terminal; Hop only copies the command.
    func copySignInCommand() {
        guard isReal("copy the sign-in command") else { return }
        guard let path = state.claudePath else { return }
        // The whole path: Terminal may not look where Hop found it.
        copy("'\(path.replacingOccurrences(of: "'", with: "'\\''"))' auth login")
        Toast.show("Copied; paste it in Terminal to sign in, then come back here", symbol: "doc.on.clipboard")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// ⌘Space, the shortcut most people know from Spotlight.
    static let commandSpace = Shortcut(keyCode: 49, modifiers: Shortcut.command, key: "Space")

    func useCommandSpace() {
        guard isReal("give Hop \u{2318}Space") else { return }
        settings?.assign(.launcher, Self.commandSpace)
        check()
    }

    /// Keyboard settings, where Keyboard Shortcuts… ▸ Spotlight turns its shortcut off.
    func openKeyboardShortcuts() {
        guard isReal("open Keyboard settings") else { return }
        open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
    }

    func importSettings() {
        guard isReal("let you choose a settings file") else { return }
        SettingsTransfer.importSettings()
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard isReal("turn opening at login \(on ? "on" : "off")") else { return }
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        check()
    }

    func setAutoUpdate(_ on: Bool) {
        guard isReal("turn automatic updates \(on ? "on" : "off")") else { return }
        if on { UserDefaults.standard.set(true, forKey: Updater.checkKey) }
        UserDefaults.standard.set(on, forKey: Updater.autoKey)
        check()
    }

    func setIsland(_ on: Bool) {
        guard isReal("turn the island \(on ? "on" : "off")") else { return }
        UserDefaults.standard.set(on, forKey: IslandController.onKey)
        settings?.islandChanged()
        check()
    }

    func setIslandHover(_ on: Bool) {
        guard isReal("turn opening it with the pointer \(on ? "on" : "off")") else { return }
        UserDefaults.standard.set(on, forKey: IslandController.hoverKey)
        check()
    }

    func setIntegration(_ integration: Integration, on: Bool) {
        guard isReal("turn \(integration.name) \(on ? "on" : "off")") else { return }
        UserDefaults.standard.set(!on, forKey: integration.offKey)
        check()
    }

    func chooseProjectsFolder() { chooseFolder("reposFolder", message: "Choose the folder your git projects are in") }
    func chooseNotesFolder() { chooseFolder("notesFolder", message: "Choose where Hop saves study notes") }

    private func chooseFolder(_ key: String, message: String) {
        guard isReal("let you choose a folder") else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: key)
        check()
    }

    private func openPrivacy(_ pane: String) {
        open("x-apple.systempreferences:com.apple.preference.security?\(pane)")
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}

final class WelcomeWindow: NSWindow {
    static let shownKey = "welcomeShown"
    /// Set while setup waits on a relaunch, so it opens again after it.
    nonisolated static let resumeKey = "welcomeResume"

    static var isOnScreen: Bool { NSApp.windows.contains { $0 is WelcomeWindow && $0.isVisible } }

    init(model: WelcomeModel) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        contentViewController = NSHostingController(rootView: WelcomeView(model: model))
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        center()
    }
}

private struct WelcomeView: View {
    let model: WelcomeModel
    private var state: SetupState { model.state }
    @AppStorage(Theme.key) private var themeName = Theme.standard.rawValue
    @AppStorage(Glassiness.key) private var solidity = 0.0
    /// The Mac's own light or dark, whatever the window is wearing.
    @Environment(\.colorScheme) private var scheme

    private func go(to step: Int) {
        model.go(to: step, chosen: .init(theme: themeName, solidity: solidity))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepper
            switch model.page {
            case .setUp: setUp
            case .extras: extras
            case .makeItYours: makeItYours
            case .island: island
            case .tryIt: tryIt
            }
            footer
        }
        .padding(28)
        .padding(.top, 8)
        .frame(width: 580)
        .background {
            if let look = model.look {
                (Theme(rawValue: look.theme) ?? .standard).backdrop(solidity: look.solidity)
                    .ignoresSafeArea()   // up behind the title bar too
            }
        }
        .background(.regularMaterial)
        .themed(model.look.flatMap { Theme(rawValue: $0.theme) } ?? .standard)
        .animation(.easeInOut(duration: 0.2), value: model.step)
        .onAppear {
            model.check()
            model.checkSlowly()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isOnScreen { model.checkSlowly() }
        }
        // A shortcut left half recorded would keep Hop's shortcuts paused and catch
        // every key typed (closing the window stops it too; see AppDelegate).
        .onChange(of: model.step) { model.settings?.stopRecording() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                // The window is kept after it's closed, and so is this view; check only
                // while it's on screen.
                if isOnScreen { model.check() }
            }
        }
    }

    private var isOnScreen: Bool { WelcomeWindow.isOnScreen }

    /// "1 Set Up · 2 Extras · 3 Make It Yours…", each one a button back to it.
    private var stepper: some View {
        HStack(spacing: 6) {
            if model.isPreview {
                Label("Preview only", systemImage: "eye")
                    .font(.system(size: 11))
                    .foregroundStyle(.purple)
                Spacer()
            }
            ForEach(Array(model.steps.enumerated()), id: \.element) { index, page in
                if index > 0 {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                }
                Button {
                    go(to: index)
                } label: {
                    Text("\(index + 1)  \(page.rawValue)")
                        .font(.system(size: 11, weight: index == model.step ? .semibold : .regular))
                        .foregroundStyle(index == model.step ? .primary : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == model.step ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: 1. Set Up

    @ViewBuilder private var setUp: some View {
        header
        section("Ask Claude needs") {
            SetupRow(symbol: "terminal.fill", color: .orange, title: "Claude Code", detail: claudeDetail,
                     done: state.claudePath != nil && state.signIn != .signedOut) {
                Menu("Set Up") {
                    if state.claudePath != nil {
                        Button("Copy the Sign-In Command") { model.copySignInCommand() }
                        Button("Check Again") { model.checkSignIn() }
                    } else {
                        // Without Homebrew, its command would only fail; Claude Code's own
                        // page has the other ways to install it.
                        if state.hasHomebrew {
                            Button("Copy the Install Command (Homebrew)") { model.copyInstallCommand() }
                        }
                        Button("Open claude.com/claude-code") { model.openClaudePage() }
                    }
                    Divider()
                    Button(state.claudePath == nil ? "It\u{2019}s Installed; Choose It\u{2026}" : "Choose Another Copy\u{2026}") { model.chooseClaude() }
                }
                .fixedSize()
            }
            SetupRow(symbol: "rectangle.dashed.badge.record", color: .red, title: "Screen Recording",
                     detail: state.screenAllowed ? "Claude can see the screen you ask about, and Copy Text from Screen works"
                        : state.screenAsked ? "Turned it on in System Settings? Hop has to relaunch to use it; setup opens again after."
                        : "So Claude can see what you\u{2019}re asking about, and to copy text from the screen",
                     done: state.screenAllowed) {
                if state.screenAsked {
                    Button("Relaunch Hop") { model.relaunch() }
                } else {
                    Button("Allow\u{2026}") { model.allowScreen() }
                }
            }
            SetupRow(symbol: "accessibility", color: .blue, title: "Accessibility",
                     detail: state.accessibilityAllowed ? "Paste into App, Explain Selection and window layouts work"
                        : "For Paste into App, Explain Selection and window layouts, which press keys and move windows for you",
                     done: state.accessibilityAllowed) {
                Button("Allow\u{2026}") { model.allowAccessibility() }
            }
        }
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.doc").foregroundStyle(.secondary)
            Text("Moving from another Mac?").foregroundStyle(.secondary)
            Button("Import your Hop settings\u{2026}") { model.importSettings() }
                .buttonStyle(.link)
        }
        .font(.system(size: 12))
    }

    private var claudeDetail: String {
        guard let path = state.claudePath else {
            return "Ask Claude runs through it, signed in to your Claude account. Install it, then run claude once in Terminal to sign in."
        }
        let place = (path as NSString).abbreviatingWithTildeInPath
        return switch state.signIn {
        case .signedOut: "It\u{2019}s installed, but says it isn\u{2019}t signed in. Sign in once in Terminal."
        case .signedIn: "Signed in, at \(place)"
        case .unknown: "Found at \(place)"
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 76, height: 76)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to Hop").font(.system(size: 24, weight: .semibold))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        KeyCap(Shortcuts.display(.launcher))
                        Text("opens it from anywhere")
                    }
                    HStack(spacing: 6) {
                        KeyCap(Shortcuts.display(.ask))
                        Text("asks Claude about your screen")
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                Text("It lives in the menu bar (the hare), not the Dock.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: 2. Extras

    @ViewBuilder private var extras: some View {
        title("Extras", "None of this is needed. Allow what you\u{2019}ll use now, or Hop asks the first time you use it.")
        section("Permissions") {
            SetupRow(symbol: "mic.fill", color: .pink, title: "Ask out loud and dictate",
                     detail: state.voice == .denied
                        ? "Microphone or Speech Recognition is turned off for Hop in System Settings."
                        : "\(talkHint) Uses the microphone and speech recognition.",
                     done: state.voice == .allowed) {
                Button(state.voice == .denied ? "Open Settings\u{2026}" : "Allow\u{2026}") { model.allowVoice() }
            }
            SetupRow(symbol: "bell.badge.fill", color: .red, title: "Notifications",
                     detail: state.notifications == .denied
                        ? "Turned off for Hop in System Settings. The menu bar hare still shows when Claude has answered."
                        : "Tells you Claude has an answer when its window is closed",
                     done: state.notifications == .allowed) {
                Button(state.notifications == .denied ? "Open Settings\u{2026}" : "Allow\u{2026}") { model.allowNotifications() }
            }
        }
        section("Folders") {
            folderRow("Projects", "Where \u{201C}repo \u{2026}\u{201D} looks for git projects", path: state.projectsFolder) { model.chooseProjectsFolder() }
            folderRow("Study notes", "Where Ask Claude saves notes, if you turn them on", path: state.notesFolder) { model.chooseNotesFolder() }
        }
        section("Works with") {
            if state.integrations.isEmpty {
                Text("Hop works on its own. If you install Daybook or Eclipse later, their commands show up by themselves.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Found on this Mac. Turn off any whose commands you don\u{2019}t want.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 8) {
                    ForEach(state.integrations, id: \.self) { integration in
                        Toggle(integration.name, isOn: Binding(get: { !state.integrationsOff.contains(integration) },
                                                              set: { model.setIntegration(integration, on: $0) }))
                            .toggleStyle(.checkbox)
                            .help(integration.adds)
                    }
                }
            }
        }
        // Hop Dev is rebuilt, not updated.
        if !Build.isDev || model.isPreview {
            section("Updates") {
                Toggle("Install updates automatically, when no Hop window is open",
                       isOn: Binding(get: { state.autoUpdate }, set: { model.setAutoUpdate($0) }))
                    .toggleStyle(.checkbox)
            }
        }
    }

    private var talkHint: String {
        (Shortcuts.load()[.talk] ?? nil) == nil ? "Ask Claude by speaking: click the microphone in its window."
            : "Hold \(Shortcuts.display(.talk)) and ask Claude by speaking."
    }

    private func folderRow(_ name: String, _ detail: String, path: String, choose: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Text(path)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Choose\u{2026}", action: choose)
                .accessibilityLabel("Choose the \(name) folder")
        }
    }

    // MARK: 3. Make It Yours

    @ViewBuilder private var makeItYours: some View {
        title("Make it yours", "Your shortcuts and how Hop looks. All of this is in Settings later too.")
        section("Shortcuts") {
            if let settings = model.settings {
                ForEach([ShortcutAction.launcher, .ask], id: \.self) { action in
                    HStack {
                        Text(action == .launcher ? "Open Hop" : "Ask Claude about your screen").font(.system(size: 13))
                        Spacer()
                        if settings.taken.contains(action) {
                            Text("Another app has this").font(.system(size: 11)).foregroundStyle(.red)
                        }
                        Button(settings.recording == action ? "Type a shortcut\u{2026}" : (settings.shortcuts[action] ?? nil)?.display ?? "None") {
                            if settings.recording == action { settings.stopRecording() } else { settings.startRecording(action) }
                        }
                        .monospacedDigit()
                        .frame(minWidth: 130)
                        .disabled(model.isPreview)   // these are the real shortcuts
                    }
                }
                if let message = settings.recordingMessage, !model.isPreview {
                    Text(message).font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
            commandSpaceRow
        }
        section("Look") {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(52), spacing: 8), count: 4), alignment: .leading, spacing: 10) {
                        ForEach(Theme.builtIn) { theme in
                            ThemeSwatch(theme: theme, selected: theme.rawValue == themeName) { themeName = theme.rawValue }
                        }
                    }
                    HStack(spacing: 8) {
                        Text("Glass").font(.system(size: 12))
                        Text("Clear").font(.system(size: 10)).foregroundStyle(.secondary)
                        Slider(value: $solidity, in: 0...1)
                            .accessibilityLabel("Glass, from clear to solid")
                        Text("Solid").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                LauncherPreview(theme: Theme(rawValue: themeName) ?? .standard, solidity: solidity)
                    // Not the window's: a theme that's always dark would darken this one too.
                    .environment(\.colorScheme, scheme)
            }
            Text("Setup takes on your theme too, once you click Continue.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .disabled(model.isPreview)   // and the real theme
    }

    /// Spotlight has ⌘Space until it's turned off; then Hop can take it.
    @ViewBuilder private var commandSpaceRow: some View {
        if state.launcherIsCommandSpace {
            SetupRow(symbol: "command", color: .gray, title: "\u{2318}Space opens Hop",
                     detail: state.spotlightHasCommandSpace
                        ? "Spotlight still has it too, and gets it first: turn off Show Spotlight search in Keyboard Shortcuts \u{25B8} Spotlight."
                        : "Like Spotlight did. Spotlight is still in the menu bar.",
                     done: !state.spotlightHasCommandSpace) {
                Button("Open Keyboard Shortcuts\u{2026}") { model.openKeyboardShortcuts() }
            }
        } else if state.spotlightHasCommandSpace {
            SetupRow(symbol: "command", color: .gray, title: "Use \u{2318}Space for Hop?",
                     detail: "Spotlight has it now. In Keyboard \u{25B8} Keyboard Shortcuts\u{2026} \u{25B8} Spotlight, turn off Show Spotlight search, then come back here.",
                     done: false) {
                Button("Open Keyboard Shortcuts\u{2026}") { model.openKeyboardShortcuts() }
            }
        } else {
            SetupRow(symbol: "command", color: .gray, title: "\u{2318}Space is free",
                     detail: "Spotlight isn\u{2019}t using it. Hop can.",
                     done: false) {
                Button("Use \u{2318}Space for Hop") { model.useCommandSpace() }
            }
        }
    }

    // MARK: 4. The Island

    @ViewBuilder private var island: some View {
        title("The island", "Hop can live around the camera and show you what\u{2019}s going on.")
        IslandTour()
        section("Turn it on") {
            islandSwitch("Show Hop around the notch",
                         state.showsIsland ? "It\u{2019}s on now. Point at the notch at the top of your screen, then click it."
                            : "It\u{2019}s off. Messages show at the bottom of the screen instead.",
                         isOn: state.showsIsland) { model.setIsland($0) }
            if state.showsIsland {
                islandSwitch("Open it by resting the pointer on it", "Without a click. It closes again when the pointer leaves.",
                             isOn: state.islandOpensOnHover) { model.setIslandHover($0) }
            }
            Text("Choose its tools, their shortcuts and what it shows in Settings \u{25B8} Island.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func islandSwitch(_ name: String, _ detail: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { set($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: 5. Try It

    @ViewBuilder private var tryIt: some View {
        title("Try it", "Press \(Shortcuts.display(.launcher)) anywhere, or click one of these to see what it does.")
        section("Try typing") {
            let examples = [
                ("safari", "Open an app"), ("5 km in mi", "Convert and calculate"), ("f resume", "Find a file"),
                ("left half", "Move the window you were using"), ("clipboard", "What you copied"), ("ask what does this error mean", "Ask Claude about your screen"),
            ]
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(examples, id: \.0) { example, what in
                    Button { model.openLauncher(example) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(example).font(.system(size: 12, design: .monospaced))
                            Text(what).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(what): try \(example)")
                }
            }
        }
        section("Good to know") {
            tip("\u{2318}K", "Everything else a result can do (or right-click it): pin it to the top, give it an alias or its own shortcut")
            tip("\u{2318}1\u{2013}9", "Runs one of the first nine results")
            tip("\u{2318}/", "Lists every key, while the launcher is open")
            Text("Extensions add your own commands: Settings \u{25B8} Extensions.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func tip(_ key: String, _ what: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            KeyCap(key).frame(width: 56, alignment: .leading)
            Text(what).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Parts

    private var footer: some View {
        HStack {
            if model.step == 0 {
                // A closure, not `set: model.setLaunchAtLogin`: Swift 6.3 (CI's Xcode 26.6)
                // crashes generating the thunk for a main-actor method passed as a setter.
                Toggle("Open Hop at login", isOn: Binding(get: { state.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                    .toggleStyle(.checkbox)
            } else {
                Button("Back") { go(to: model.step - 1) }
            }
            Spacer()
            Button("Settings\u{2026}", action: model.openSettings)
            if model.page != .tryIt {
                Button("Continue") { go(to: model.step + 1) }
                    .buttonStyle(ThemedProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Get Started") {
                    model.close()
                    model.openLauncher("")
                }
                .buttonStyle(ThemedProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(.system(size: 22, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.6)
            VStack(alignment: .leading, spacing: 10) { content() }
        }
    }
}

/// A small launcher in the chosen theme and glass, over a busy backdrop so the glass
/// setting shows.
struct LauncherPreview: View {
    let theme: Theme
    let solidity: Double

    var body: some View {
        ZStack {
            // Stand-in for whatever is behind Hop's window.
            LinearGradient(colors: [.blue.opacity(0.7), .purple.opacity(0.6), .orange.opacity(0.7)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text("left half").font(.system(size: 12))
                    Spacer()
                }
                .padding(.bottom, 2)
                row("Left Half", symbol: "rectangle.lefthalf.filled", selected: true)
                row("Safari", symbol: "safari", selected: false)
            }
            .padding(10)
            .background(.ultraThinMaterial)
            .background(theme.backdrop(solidity: solidity))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(14)
        }
        .frame(width: 210, height: 130)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .themed(theme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the launcher in the \(theme.name) theme")
    }

    private func row(_ title: String, symbol: String, selected: Bool) -> some View {
        HStack(spacing: 6) {
            IconTile(symbol: symbol, color: theme.tile, size: 16)
            Text(title).font(.system(size: 11, weight: selected ? .medium : .regular))
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(selected ? theme.accent.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// One thing Hop needs: a tile, what it's for, and a check mark or the button that fixes it.
private struct SetupRow<Fix: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder let fix: Fix

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: symbol, color: color, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            } else {
                fix
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.spring(duration: 0.3), value: done)
    }
}

/// A shortcut shown as a key, "⌥Space".
private struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
