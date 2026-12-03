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

    /// Set by the app delegate.
    @ObservationIgnored var openLauncher: (String) -> Void = { _ in }
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}

    func check() {
        claude = ClaudeCLI.locate(override: UserDefaults.standard.string(forKey: "claudePath"))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            section("Ask Claude needs") {
                SetupRow(symbol: "terminal.fill", color: .orange, title: "Claude Code",
                         detail: model.claude.map { "Found at \($0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))" }
                            ?? "Ask Claude runs through it, signed in to your Claude account. Install it, then run claude once in Terminal to sign in.",
                         done: model.claude != nil) {
                    Menu("Set Up") {
                        Button("Copy the Install Command (Homebrew)", action: model.copyInstallCommand)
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
                         detail: model.accessibilityAllowed ? "Paste into App and Explain Selection work"
                            : "For Paste into App and Explain Selection, which press \u{2318}V and \u{2318}C for you",
                         done: model.accessibilityAllowed) {
                    Button("Allow\u{2026}", action: model.allowAccessibility)
                }
            }
            section("Works with") {
                if model.integrations.isEmpty {
                    Text("Hop works on its own. If you install Daybook or Eclipse later, their commands show up by themselves.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Found on this Mac: \(ListFormatter.localizedString(byJoining: model.integrations.map(\.name))). Their commands are in the launcher; Settings \u{25B8} Integrations turns any off.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            section("Try typing") {
                HStack(spacing: 8) {
                    ForEach(["safari", "5 km in mi", "f resume", "ask what does this error mean"], id: \.self) { example in
                        Button(example) { model.openLauncher(example) }
                            .buttonStyle(.hoverGlass)
                            .font(.system(size: 12, design: .monospaced))
                            .background(.quaternary.opacity(0.6), in: .capsule)
                    }
                }
            }
            footer
        }
        .padding(28)
        .padding(.top, 8)
        .frame(width: 560)
        .background(.regularMaterial)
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

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "hare.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .orange.opacity(0.35), radius: 10, y: 4)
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

    private var footer: some View {
        HStack {
            // A closure, not `set: model.setLaunchAtLogin`: Swift 6.3 (CI's Xcode 26.6)
            // crashes generating the thunk for a main-actor method passed as a setter.
            Toggle("Open Hop at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox)
            Spacer()
            Button("Settings\u{2026}", action: model.openSettings)
            Button("Get Started") {
                model.close()
                model.openLauncher("")
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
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
