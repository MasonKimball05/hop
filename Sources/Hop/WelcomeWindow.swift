import AppKit
import ApplicationServices
import HopCore
import ServiceManagement
import SwiftUI

/// What the welcome window shows: how to open Hop, what Ask Claude needs and whether
/// it's there yet, and the integrations found. Checked once a second while it's open,
/// so a switch flipped in System Settings shows up here without a click.
@MainActor
@Observable
final class WelcomeModel {
    private(set) var claude: URL?
    private(set) var screenAllowed = false
    private(set) var accessibilityAllowed = false
    private(set) var launchAtLogin = false
    private(set) var integrations: [Integration] = []
    /// Whether Homebrew is here, so its install command is worth offering.
    private(set) var hasHomebrew = false
    /// Whether Spotlight still has ⌘Space.
    private(set) var spotlightHasCommandSpace = true
    /// Which step is showing: 0 Set Up, 1 Make It Yours, 2 Try It.
    var step = 0

    /// Set by the app delegate: the shortcuts Settings changes, shared so both agree.
    @ObservationIgnored var settings: SettingsModel?

    /// Set by the app delegate.
    @ObservationIgnored var openLauncher: (String) -> Void = { _ in }
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}

    func check() {
        claude = ClaudeCLI.locate(override: UserDefaults.standard.string(forKey: "claudePath"))
        hasHomebrew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains { FileManager.default.isExecutableFile(atPath: $0) }
        let hotKeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        spotlightHasCommandSpace = SpotlightShortcut.holdsCommandSpace(hotKeys?[SpotlightShortcut.id] as? [String: Any])
        // Can lag behind System Settings until Hop restarts; the row says so.
        screenAllowed = CGPreflightScreenCaptureAccess()
        accessibilityAllowed = AXIsProcessTrusted()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        Integrations.refresh()
        integrations = Integration.allCases.filter(Integrations.isDetected)
    }

    func allowScreen() {
        // The system prompt only appears the first time; after that it's System Settings.
        if !CGRequestScreenCaptureAccess() { openPrivacy("Privacy_ScreenCapture") }
    }

    func allowAccessibility() {
        Paster.requestPermission()
        openPrivacy("Privacy_Accessibility")
    }

    func chooseClaude() {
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
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("brew install --cask claude-code", forType: .string)
        Toast.show("Copied; paste it in Terminal, then run claude once to sign in", symbol: "doc.on.clipboard")
    }

    /// ⌘Space, the shortcut most people know from Spotlight.
    static let commandSpace = Shortcut(keyCode: 49, modifiers: Shortcut.command, key: "Space")

    var launcherIsCommandSpace: Bool { (settings?.shortcuts[.launcher] ?? nil) == Self.commandSpace }

    func useCommandSpace() {
        settings?.assign(.launcher, Self.commandSpace)
    }

    /// Keyboard settings, where Keyboard Shortcuts… ▸ Spotlight turns its shortcut off.
    func openKeyboardShortcuts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func importSettings() { SettingsTransfer.importSettings() }

    func setLaunchAtLogin(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        check()
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

final class WelcomeWindow: NSWindow {
    static let shownKey = "welcomeShown"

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
    @AppStorage(Theme.key) private var themeName = Theme.standard.rawValue
    @AppStorage(Glassiness.key) private var solidity = 0.0

    private static let steps = ["Set Up", "Make It Yours", "Try It"]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepper
            switch model.step {
            case 0: setUp
            case 1: makeItYours
            default: tryIt
            }
            footer
        }
        .padding(28)
        .padding(.top, 8)
        .frame(width: 580)
        .background(.regularMaterial)
        .animation(.easeInOut(duration: 0.2), value: model.step)
        .onAppear { model.check() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                // The window is kept after it's closed, and so is this view; check only
                // while it's on screen.
                if NSApp.windows.contains(where: { $0 is WelcomeWindow && $0.isVisible }) { model.check() }
            }
        }
    }

    /// "1 Set Up · 2 Make It Yours · 3 Try It", each one a button back to it.
    private var stepper: some View {
        HStack(spacing: 6) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, name in
                if index > 0 {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                }
                Button {
                    model.step = index
                } label: {
                    Text("\(index + 1)  \(name)")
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
            SetupRow(symbol: "terminal.fill", color: .orange, title: "Claude Code",
                     detail: model.claude.map { "Found at \($0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))" }
                        ?? "Ask Claude runs through it, signed in to your Claude account. Install it, then run claude once in Terminal to sign in.",
                     done: model.claude != nil) {
                Menu("Set Up") {
                    // Without Homebrew, its command would only fail; Claude Code's own
                    // page has the other ways to install it.
                    if model.hasHomebrew {
                        Button("Copy the Install Command (Homebrew)", action: model.copyInstallCommand)
                    }
                    Button("Open claude.com/claude-code") { NSWorkspace.shared.open(URL(string: "https://claude.com/claude-code")!) }
                    Divider()
                    Button("It\u{2019}s Installed; Choose It\u{2026}", action: model.chooseClaude)
                }
                .fixedSize()
            }
            SetupRow(symbol: "rectangle.dashed.badge.record", color: .red, title: "Screen Recording",
                     detail: model.screenAllowed ? "Claude can see the screen you ask about, and Copy Text from Screen works"
                        : "So Claude can see what you\u{2019}re asking about. Just allowed it? Quit and reopen Hop from the menu bar.",
                     done: model.screenAllowed) {
                Button("Allow\u{2026}", action: model.allowScreen)
            }
            SetupRow(symbol: "accessibility", color: .blue, title: "Accessibility",
                     detail: model.accessibilityAllowed ? "Paste into App, Explain Selection and window layouts work"
                        : "For Paste into App, Explain Selection and window layouts, which press keys and move windows for you",
                     done: model.accessibilityAllowed) {
                Button("Allow\u{2026}", action: model.allowAccessibility)
            }
        }
        section("Works with") {
            Text(model.integrations.isEmpty
                 ? "Hop works on its own. If you install Daybook or Eclipse later, their commands show up by themselves."
                 : "Found on this Mac: \(ListFormatter.localizedString(byJoining: model.integrations.map(\.name))). Their commands are in the launcher; Settings \u{25B8} Integrations turns any off.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.doc").foregroundStyle(.secondary)
            Text("Moving from another Mac?").foregroundStyle(.secondary)
            Button("Import your Hop settings\u{2026}") { model.importSettings() }
                .buttonStyle(.link)
        }
        .font(.system(size: 12))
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

    // MARK: 2. Make It Yours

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
                    }
                }
                if let message = settings.recordingMessage {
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
            }
        }
    }

    /// Spotlight has ⌘Space until it's turned off; then Hop can take it.
    @ViewBuilder private var commandSpaceRow: some View {
        if model.launcherIsCommandSpace {
            SetupRow(symbol: "command", color: .gray, title: "\u{2318}Space opens Hop",
                     detail: model.spotlightHasCommandSpace
                        ? "Spotlight still has it too, and gets it first: turn off Show Spotlight search in Keyboard Shortcuts \u{25B8} Spotlight."
                        : "Like Spotlight did. Spotlight is still in the menu bar.",
                     done: !model.spotlightHasCommandSpace) {
                Button("Open Keyboard Shortcuts\u{2026}") { model.openKeyboardShortcuts() }
            }
        } else if model.spotlightHasCommandSpace {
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

    // MARK: 3. Try It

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
        Text("\u{2318}K on any result shows everything else it can do. Extensions add your own commands: Settings \u{25B8} Extensions.")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Parts

    private var footer: some View {
        HStack {
            if model.step == 0 {
                // A closure, not `set: model.setLaunchAtLogin`: Swift 6.3 (CI's Xcode 26.6)
                // crashes generating the thunk for a main-actor method passed as a setter.
                Toggle("Open Hop at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                    .toggleStyle(.checkbox)
            } else {
                Button("Back") { model.step -= 1 }
            }
            Spacer()
            Button("Settings\u{2026}", action: model.openSettings)
            if model.step < Self.steps.count - 1 {
                Button("Continue") { model.step += 1 }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Get Started") {
                    model.close()
                    model.openLauncher("")
                }
                .buttonStyle(.glassProminent)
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
