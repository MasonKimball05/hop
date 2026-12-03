import AppKit
import HopCore
import SwiftUI

/// What the Settings window changes that lives outside user defaults: the shortcuts
/// (registered by the app delegate) and the state of models already running.
@MainActor
@Observable
final class SettingsModel {
    private(set) var shortcuts = Shortcuts.load()
    /// Shortcuts another app already has, so Hop couldn't register them.
    var taken: Set<ShortcutAction> = []
    private(set) var recording: ShortcutAction?
    var recordingMessage: String?

    /// Set by the app delegate.
    @ObservationIgnored var applyShortcuts: () -> Set<ShortcutAction> = { [] }
    @ObservationIgnored var pauseShortcuts: () -> Void = {}
    @ObservationIgnored private var monitor: Any?

    func startRecording(_ action: ShortcutAction) {
        stopRecording()
        recording = action
        recordingMessage = nil
        // Hop's own shortcuts would otherwise catch the keys before they get here.
        pauseShortcuts()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording != nil else { return }
        recording = nil
        taken = applyShortcuts()
    }

    func resetToDefaults() {
        stopRecording()
        shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, .some($0.defaultShortcut)) })
        Shortcuts.save(shortcuts)
        taken = applyShortcuts()
    }

    private static let functionKeys: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    private static let namedKeys: [Int: String] = [
        49: "Space", 36: "\u{21A9}", 48: "\u{21E5}", 123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}",
    ]

    private func record(_ event: NSEvent) {
        guard let action = recording else { return }
        let code = Int(event.keyCode)
        switch code {
        case 53: return stopRecording() // Escape: leave it as it was
        case 51, 117:                   // Delete: no shortcut
            return set(action, to: nil)
        default: break
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers = 0
        if flags.contains(.control) { modifiers |= Shortcut.control }
        if flags.contains(.option) { modifiers |= Shortcut.option }
        if flags.contains(.shift) { modifiers |= Shortcut.shift }
        if flags.contains(.command) { modifiers |= Shortcut.command }
        let functionKey = Self.functionKeys[code]
        // Shift alone would steal a capital letter from every app.
        guard functionKey != nil || modifiers & (Shortcut.control | Shortcut.option | Shortcut.command) != 0 else {
            recordingMessage = "Include \u{2303}, \u{2325} or \u{2318} (or use a function key)."
            return
        }
        let key = functionKey ?? Self.namedKeys[code] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        let shortcut = Shortcut(keyCode: code, modifiers: modifiers, key: key)
        if let other = shortcuts.first(where: { $0.key != action && $0.value == shortcut })?.key {
            recordingMessage = "\(shortcut.display) is already \(other.title)."
            return
        }
        set(action, to: shortcut)
    }

    private func set(_ action: ShortcutAction, to shortcut: Shortcut?) {
        shortcuts[action] = .some(shortcut)
        Shortcuts.save(shortcuts)
        stopRecording()
    }
}

struct SettingsView: View {
    @Bindable var settings: SettingsModel
    @Bindable var ask: AskModel
    let errorHelper: Binding<Bool>
    let eclipseUpdates: Binding<Bool>

    @AppStorage("focusSpace") private var focusSpace = Eclipse.focusSpaceFromLabel
    @State private var eclipseSpaces: [String] = []
    @AppStorage("claudeModel") private var model = ""
    @AppStorage("askMemoryHours") private var memoryHours = 3.0
    @AppStorage("watchIdleMinutes") private var watchMinutes = 20
    @AppStorage("claudePath") private var claudePath = ""
    @AppStorage("notesFolder") private var notesFolder = ""
    @AppStorage("reposFolder") private var reposFolder = ""
    @AppStorage("homebaseURL") private var homebaseURL = ""
    @AppStorage("jobTrackerURL") private var jobTrackerURL = ""
    @AppStorage("shelfURL") private var shelfURL = ""
    @AppStorage(Theme.key) private var themeName = Theme.standard.rawValue
    @AppStorage(Glassiness.key) private var solidity = 0.0
    @AppStorage(Updater.checkKey) private var checkUpdates = true
    @AppStorage(Updater.autoKey) private var autoUpdate = false
    /// What's on this Mac and what's turned off, read when the window opens.
    @State private var detected: Set<Integration> = []
    @State private var off: Set<Integration> = []
    @State private var showServers = false
    @State private var extensions: [HopExtension] = []
    @State private var extensionStatus: [String: ExtensionStore.Status] = [:]

    private func isOn(_ integration: Integration) -> Bool { detected.contains(integration) && !off.contains(integration) }

    private func reloadIntegrations() {
        Integrations.refresh()
        detected = Integrations.detected
        off = Set(Integration.allCases.filter { UserDefaults.standard.bool(forKey: $0.offKey) })
        reloadExtensions()
    }

    private func reloadExtensions() {
        ExtensionStore.reload()
        extensions = ExtensionStore.all
        extensionStatus = Dictionary(uniqueKeysWithValues: extensions.map { ($0.id, ExtensionStore.status($0)) })
    }

    var body: some View {
        Form {
            appearance
            integrations
            extensionsSection

            Section("Ask Claude") {
                Picker("Model", selection: $model) {
                    Text("Claude Code\u{2019}s default").tag("")
                    Text("Sonnet (fast, good for most)").tag("sonnet")
                    Text("Haiku (fastest)").tag("haiku")
                    Text("Opus (hardest problems)").tag("opus")
                }
                Stepper(value: $memoryHours, in: 1...24, step: 1) {
                    Text("Remember a conversation for \(Int(memoryHours)) hour\(memoryHours == 1 ? "" : "s") with nothing asked")
                }
                Stepper(value: $watchMinutes, in: 5...120, step: 5) {
                    Text("Stop watching after \(watchMinutes) minutes with nothing new")
                }
                Toggle("Tutor mode: guide and check instead of answering", isOn: $ask.isTutoring)
                LabeledContent("Claude Code") {
                    HStack {
                        Text(ClaudeCLI.locate(override: claudePath)?.path ?? "Not found")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose\u{2026}") { claudePath = choose(directory: false) ?? claudePath }
                        if !claudePath.isEmpty { Button("Use Default") { claudePath = "" } }
                    }
                }
            }

            Section("Study notes") {
                Toggle("Take notes: add each answer to today\u{2019}s file", isOn: $ask.isTakingNotes)
                LabeledContent("Folder") {
                    HStack {
                        Text(StudyNotes.defaultFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose\u{2026}") { notesFolder = choose(directory: true) ?? notesFolder }
                        if !notesFolder.isEmpty { Button("Use Default") { notesFolder = "" } }
                    }
                }
            }

            Section("Error helper") {
                Toggle("Watch terminals and IDEs for errors", isOn: errorHelper)
            }

            Section("Updates") {
                if Build.isDev {
                    LabeledContent("Version", value: Build.description)
                    Text("Hop Dev doesn\u{2019}t update itself; run make dev to rebuild it from your checkout.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Version") {
                        HStack {
                            Text(Build.version).foregroundStyle(.secondary)
                            Button("Check Now") { Task { await Updater.shared.check(userInitiated: true) } }
                        }
                    }
                    Toggle("Check for updates every day", isOn: $checkUpdates)
                    Toggle("Install updates automatically", isOn: $autoUpdate)
                        .disabled(!checkUpdates)
                    Text(autoUpdate && checkUpdates
                         ? "New versions install and Hop relaunches when none of its windows are open."
                         : "Hop asks before installing a new version.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Section("Projects") {
                LabeledContent("Folder") {
                    HStack {
                        Text(Repos.folderName)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose\u{2026}") { reposFolder = choose(directory: true) ?? reposFolder }
                        if !reposFolder.isEmpty { Button("Use Default") { reposFolder = "" } }
                    }
                }
                Text("Where \u{201C}repo \u{2026}\u{201D} and Repos look for git projects, one level down.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if isOn(.eclipse) {
                Section("Eclipse") {
                    Toggle("Show watched-page changes and new Live Folder items in the menu bar", isOn: eclipseUpdates)
                    Picker("Focus sessions switch Eclipse to", selection: $focusSpace) {
                        Text("The Space the label names (\u{201C}focus school\u{201D})").tag(Eclipse.focusSpaceFromLabel)
                        Text("Never").tag(Eclipse.focusSpaceNever)
                        if !eclipseSpaces.isEmpty { Divider() }
                        ForEach(eclipseSpaces, id: \.self) { name in Text(name).tag(name) }
                    }
                    Text("Only while Eclipse is open; it goes back to your Space when the session ends.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .onAppear {
                    let session = (try? Data(contentsOf: Eclipse.folder.appending(path: "session.json"))).flatMap(Eclipse.session(from:))
                    eclipseSpaces = session?.spaces.map(\.name) ?? []
                }
            }

            Section {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    LabeledContent(action.title) {
                        HStack(spacing: 8) {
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
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                HStack {
                    Text(settings.recordingMessage ?? "Click one, then press the new keys. Escape cancels; Delete turns it off.")
                        .font(.system(size: 11))
                        .foregroundStyle(settings.recordingMessage == nil ? Color.secondary : .orange)
                    Spacer()
                    Button("Reset to Defaults", action: settings.resetToDefaults)
                }
            }
        }
        .formStyle(.grouped)
        // A set height that scrolls: sized to its content, it ran off the bottom of
        // smaller screens once Integrations and Projects joined it.
        .frame(width: 560, height: 680)
        .onAppear(perform: reloadIntegrations)
        // The window is kept and reused, so look again each time it comes forward.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if (note.object as? NSWindow)?.title == "Hop Settings" { reloadIntegrations() }
        }
        .onDisappear { settings.stopRecording() }
        .onChange(of: [homebaseURL, jobTrackerURL, shelfURL]) { reloadIntegrations() }
    }

    // MARK: Integrations

    /// The other apps on this Mac that Hop works with, each with a switch. Those that
    /// aren't here aren't offered; servers are set up under Self-hosted servers.
    private var appearance: some View {
        Section("Appearance") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Theme")
                HStack(spacing: 12) {
                    ForEach(Theme.allCases) { theme in
                        ThemeSwatch(theme: theme, selected: themeName == theme.rawValue) { themeName = theme.rawValue }
                    }
                }
                Text("Colours the launcher and Ask Claude. Default is plain glass in your Mac\u{2019}s accent colour; Midnight is always dark.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Glass") {
                HStack(spacing: 8) {
                    Text("Clear").font(.system(size: 11)).foregroundStyle(.secondary)
                    Slider(value: $solidity, in: 0...1)
                    Text("Solid").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var integrations: some View {
        Section {
            let here = Integration.allCases.filter(detected.contains)
            if here.isEmpty {
                Text("Hop works on its own. Apps it can also work with will show up here once they\u{2019}re installed.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ForEach(here, id: \.self) { integration in
                Toggle(isOn: Binding(get: { !off.contains(integration) }, set: { on in
                    UserDefaults.standard.set(!on, forKey: integration.offKey)
                    if on { off.remove(integration) } else { off.insert(integration) }
                })) {
                    Text(integration.name)
                    Text(integration.adds)
                }
            }
            DisclosureGroup("Self-hosted servers", isExpanded: $showServers) {
                serverField("homebase", text: $homebaseURL, example: "http://my-server:8090")
                serverField("Job Tracker", text: $jobTrackerURL, example: "http://my-server:5206")
                serverField("shelf library", text: $shelfURL, example: "http://my-server:8095")
                Text("The library also needs Media Player on this Mac, for its sign-in and playback.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Integrations")
        } footer: {
            let missing = Integration.allCases.filter { !detected.contains($0) && $0.defaultsKey == nil }
            if !missing.isEmpty {
                Text("Hop can also work with \(ListFormatter.localizedString(byJoining: missing.map(\.name))) once installed.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Extensions

    private var extensionsSection: some View {
        Section {
            if extensions.isEmpty {
                Text("Add your own commands with a script in any language. New extensions stay off until you turn them on here.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ForEach(extensions) { ext in
                extensionRow(ext)
            }
            HStack {
                Button("Open Extensions Folder") {
                    try? FileManager.default.createDirectory(at: ExtensionStore.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ExtensionStore.folder)
                }
                Button("New Extension\u{2026}") {
                    if let folder = try? ExtensionStore.createTemplate() {
                        NSWorkspace.shared.activateFileViewerSelecting([folder.appending(path: Extensions.manifestName)])
                    }
                    reloadExtensions()
                }
                Spacer()
                Link("How to write one", destination: URL(string: "https://github.com/MasonKimball05/hop/blob/main/docs/extensions.md")!)
                    .font(.system(size: 12))
            }
        } header: {
            Text("Extensions")
        } footer: {
            Text("Extensions run with your permissions, like any app. Turn on only ones you trust. If its manifest or a script it runs changes, Hop turns it off until you look again.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func extensionRow(_ ext: HopExtension) -> some View {
        let status = extensionStatus[ext.id] ?? .off
        let commands = ext.manifest?.commands.map(\.name) ?? []
        let byline = [ext.manifest?.version.map { "v\($0)" }, ext.manifest?.author.flatMap { $0.isEmpty ? nil : "by \($0)" }]
            .compactMap { $0 }.joined(separator: " ")
        let title = byline.isEmpty ? Text(ext.name) : Text("\(ext.name)  \(Text(byline).foregroundStyle(.secondary))")
        return VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: Binding(get: { status == .on }, set: { on in
                ExtensionStore.setOn(on, ext)
                reloadExtensions()
            })) {
                title
                if let description = ext.manifest?.description, !description.isEmpty { Text(description) }
                if !commands.isEmpty { Text("Commands: \(ListFormatter.localizedString(byJoining: commands))") }
            }
            .disabled(!ext.isUsable)
            if status == .changed {
                Label("Changed since you turned it on. Check what changed, then turn it on again.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            ForEach(Array(ext.problems.enumerated()), id: \.offset) { _, problem in
                HStack(spacing: 6) {
                    Label(problem.text, systemImage: "xmark.octagon.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                    if case .notExecutable(let url) = problem {
                        Button("Make Executable") {
                            ExtensionStore.makeExecutable(url)
                            reloadExtensions()
                        }
                        .controlSize(.small)
                    }
                }
            }
            HStack(spacing: 6) {
                Text("Runs \(ListFormatter.localizedString(byJoining: ext.files.filter { $0.lastPathComponent != Extensions.manifestName }.map(\.lastPathComponent)))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([ext.url])
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Show in Finder")
            }
        }
    }

    private func serverField(_ name: String, text: Binding<String>, example: String) -> some View {
        TextField(name, text: text, prompt: Text(example))
            .textContentType(.URL)
            .autocorrectionDisabled()
    }

    private func choose(directory: Bool) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        panel.canCreateDirectories = directory
        panel.showsHiddenFiles = !directory
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }
}

/// One theme in Settings: its colours on a small tile, its name, and a ring when chosen.
private struct ThemeSwatch: View {
    let theme: Theme
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.gradient.isEmpty
                          ? AnyShapeStyle(.quaternary)
                          : AnyShapeStyle(LinearGradient(colors: theme.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(theme.accent).frame(width: 12, height: 12)
                            .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5))
                            .padding(5)
                    }
                    .frame(width: 46, height: 34)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(selected ? theme.accent : .clear, lineWidth: 2.5)
                        .padding(-4))
                Text(theme.name)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(theme.name)
    }
}
