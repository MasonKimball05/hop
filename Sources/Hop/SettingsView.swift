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
    /// One of the island's, by its key (`IslandTool.keys`), and what they all are now.
    private(set) var recordingIsland: String?
    private(set) var islandShortcuts = Bindings.load().shortcuts
    var recordingMessage: String?
    private(set) var islandMessage: String?

    /// Set by the app delegate.
    @ObservationIgnored var applyShortcuts: () -> Set<ShortcutAction> = { [] }
    @ObservationIgnored var pauseShortcuts: () -> Void = {}
    @ObservationIgnored private var monitor: Any?

    /// Set by the app delegate: results' titles by key, and what to do after a
    /// result's shortcut is removed.
    var titles: ([String]) -> [String: String] = { _ in [:] }
    var bindingsChanged: () -> Void = {}
    /// Whether no app has this shortcut, Hop included.
    var isFree: (Shortcut) -> Bool = { _ in true }
    var islandChanged: () -> Void = {}
    var forgetHabits: () -> Void = {}
    /// What can go in a related group, and how far each clue is trusted (nil until
    /// there's something learned).
    /// nil until something's been used in a focus session.
    var focusTrust: () -> Double? = { nil }
    var relatable: () -> (apps: [Relatable], commands: [Relatable]) = { ([], []) }
    var trust: () -> [Clue: Double]? = { nil }

    func startRecording(_ action: ShortcutAction) {
        stopRecording()
        recording = action
        listen()
    }

    func startRecording(islandKey: String) {
        stopRecording()
        recordingIsland = islandKey
        listen()
    }

    private func listen() {
        recordingMessage = nil
        islandMessage = nil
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
        guard recording != nil || recordingIsland != nil else { return }
        recording = nil
        recordingIsland = nil
        taken = applyShortcuts()
    }

    func reloadIslandShortcuts() { islandShortcuts = Bindings.load().shortcuts }

    /// Sets one of the island's, or says why not. Nil takes it away.
    private func setIsland(_ shortcut: Shortcut?, for key: String) {
        var bindings = Bindings.load()
        do throws(Bindings.Problem) {
            try bindings.setShortcut(shortcut, for: key, hopShortcuts: shortcuts.values.compactMap { $0 })
        } catch {
            islandMessage = if case .taken(let other) = error {
                "\(shortcut?.display ?? "That") is already \(titles([other])[other] ?? "another result")."
            } else { error.description + "." }
            return
        }
        if let shortcut, !isFree(shortcut) {
            islandMessage = "Another app already has \(shortcut.display); try a different one."
            return
        }
        bindings.save()
        islandShortcuts = bindings.shortcuts
        bindingsChanged()
        stopRecording()
    }

    /// Fills in the suggested ones for tools without any, leaving out what's in use.
    func suggestIslandShortcuts() {
        stopRecording()
        var bindings = Bindings.load(), skipped: [String] = []
        for key in IslandTool.keys where bindings.shortcut(for: key) == nil {
            guard let shortcut = IslandTool.suggested[key] else { continue }
            let isSet = isFree(shortcut) && (try? bindings.setShortcut(shortcut, for: key, hopShortcuts: shortcuts.values.compactMap { $0 })) != nil
            if !isSet { skipped.append(shortcut.display) }
        }
        bindings.save()
        islandShortcuts = bindings.shortcuts
        bindingsChanged()
        islandMessage = skipped.isEmpty ? nil : "In use already, so left out: \(skipped.joined(separator: ", "))."
    }

    /// Hop's own shortcuts as they shipped. A result given one of them since gives it
    /// up, and the footer says so: both can't have it, and Hop's would win silently.
    func resetToDefaults() {
        stopRecording()
        recordingMessage = nil
        shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.defaultShortcut) })
        Shortcuts.save(shortcuts)
        var bindings = Bindings.load()
        let defaults = Set(ShortcutAction.allCases.compactMap(\.defaultShortcut))
        let given = bindings.shortcuts.filter { defaults.contains($0.value) }
        if !given.isEmpty {
            for key in given.keys { try? bindings.setShortcut(nil, for: key) }
            bindings.save()
            bindingsChanged()
            let names = titles(Array(given.keys))
            let lost = given.map { "\(names[$0.key] ?? "A result") (\($0.value.display))" }.sorted()
            recordingMessage = "These gave their shortcut back to Hop: \(lost.joined(separator: ", "))."
        }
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
        guard recording != nil || recordingIsland != nil else { return }
        let code = Int(event.keyCode)
        switch code {
        case 53: return stopRecording() // Escape: leave it as it was
        case 51, 117:                   // Delete: no shortcut
            if let recordingIsland { return setIsland(nil, for: recordingIsland) }
            if let recording { set(recording, to: nil) }
            return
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
            let hint = "Include \u{2303}, \u{2325} or \u{2318} (or use a function key)."
            if recordingIsland != nil { islandMessage = hint } else { recordingMessage = hint }
            return
        }
        let key = functionKey ?? Self.namedKeys[code] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        let shortcut = Shortcut(keyCode: code, modifiers: modifiers, key: key)
        if let recordingIsland { return setIsland(shortcut, for: recordingIsland) }
        guard let action = recording else { return }
        if let other = shortcuts.first(where: { $0.key != action && $0.value == shortcut })?.key {
            recordingMessage = "\(shortcut.display) is already \(other.title)."
            return
        }
        if Bindings.load().shortcuts.values.contains(shortcut) {
            recordingMessage = "\(shortcut.display) already runs one of your results (Settings \u{25B8} Launcher)."
            return
        }
        set(action, to: shortcut)
    }

    /// Sets a shortcut without recording it (setup's "Use ⌘Space for Hop"), unless
    /// another of Hop's actions, or a result, already has it.
    func assign(_ action: ShortcutAction, _ shortcut: Shortcut) {
        if let other = shortcuts.first(where: { $0.key != action && $0.value == shortcut })?.key {
            recordingMessage = "\(shortcut.display) is already \(other.title)."
            return
        }
        if Bindings.load().shortcuts.values.contains(shortcut) {
            recordingMessage = "\(shortcut.display) already runs one of your results (Settings \u{25B8} Launcher)."
            return
        }
        shortcuts[action] = .some(shortcut)
        Shortcuts.save(shortcuts)
        taken = applyShortcuts()
    }

    private func set(_ action: ShortcutAction, to shortcut: Shortcut?) {
        shortcuts[action] = .some(shortcut)
        Shortcuts.save(shortcuts)
        stopRecording()
    }
}

/// The tabs along the top of Settings.
enum SettingsPage: String, CaseIterable {
    case general, launcher, island, shortcuts, ask, integrations, extensions

    static let windowID = NSUserInterfaceItemIdentifier("settings")
    /// The tab showing, kept between openings.
    static let defaultsKey = "settings.tab"

    var title: String {
        switch self {
        case .general: "General"
        case .launcher: "Launcher"
        case .island: "Island"
        case .shortcuts: "Shortcuts"
        case .ask: "Ask Claude"
        case .integrations: "Integrations"
        case .extensions: "Extensions"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .launcher: "magnifyingglass"
        case .island: "capsule.fill"
        case .shortcuts: "keyboard"
        case .ask: "sparkles"
        case .integrations: "square.grid.2x2"
        case .extensions: "puzzlepiece.extension"
        }
    }
}

struct SettingsView: View {
    let page: SettingsPage
    @Bindable var settings: SettingsModel
    @Bindable var ask: AskModel
    let errorHelper: Binding<Bool>
    let eclipseUpdates: Binding<Bool>

    @AppStorage("focusSpace") private var focusSpace = Eclipse.focusSpaceFromLabel
    @AppStorage(EclipseControl.blockSitesKey) private var focusBlocksSites = true
    @State private var eclipseSpaces: [String] = []
    @AppStorage(AskModel.modelKey) private var model = ""
    @AppStorage(AskModel.effortKey) private var effort = ""
    @AppStorage("askMemoryHours") private var memoryHours = 3.0
    @AppStorage("watchIdleMinutes") private var watchMinutes = 20
    @AppStorage("claudePath") private var claudePath = ""
    @AppStorage("notesFolder") private var notesFolder = ""
    @AppStorage("reposFolder") private var reposFolder = ""
    @AppStorage(TerminalApp.key) private var terminal = ""
    @AppStorage(LauncherModel.umbraFocusKey) private var umbraFocus = ""
    @State private var umbraWorkspaces: [String] = []
    @AppStorage(VideoDownloader.folderKey) private var videosFolder = ""
    @AppStorage("homebaseURL") private var homebaseURL = ""
    @AppStorage("jobTrackerURL") private var jobTrackerURL = ""
    @AppStorage("shelfURL") private var shelfURL = ""
    @AppStorage(Theme.key) private var themeName = Theme.standard.rawValue
    @AppStorage(Glassiness.key) private var solidity = 0.0
    /// The custom theme's colours; read here so the window redraws as they change.
    @AppStorage(Theme.customKey) private var customTheme = ""
    @AppStorage(CustomPresets.activeKey) private var activePreset = ""
    @State private var presets: [CustomPreset] = CustomPresets.load()
    @AppStorage(Updater.checkKey) private var checkUpdates = true
    @AppStorage(Updater.autoKey) private var autoUpdate = false
    /// What's on this Mac and what's turned off, read when the window opens.
    @State private var detected: Set<Integration> = []
    @State private var off: Set<Integration> = []
    @State private var showServers = false
    @State private var extensions: [HopExtension] = []
    @State private var extensionStatus: [String: ExtensionStore.Status] = [:]

    private var currentTheme: Theme { Theme(rawValue: themeName) ?? .standard }

    /// One of the custom theme's colours, saved as it's picked.
    private func customColor(_ part: WritableKeyPath<CustomTheme, Color>) -> Binding<Color> {
        Binding(get: { CustomTheme.current[keyPath: part] }, set: { color in
            var theme = CustomTheme.current
            theme[keyPath: part] = color
            setCustom(theme)
        })
    }

    /// The colours the windows draw with, saved to the chosen custom theme too.
    private func setCustom(_ theme: CustomTheme) {
        customTheme = theme.text
        guard let index = presets.firstIndex(where: { $0.id.uuidString == activePreset }) else { return }
        presets[index].colors = theme.text
        CustomPresets.save(presets)
    }

    /// Reads the saved themes again; keeps one carried over from before they had
    /// names, and makes sure a custom theme showing is one of them.
    private func reloadPresets() {
        presets = CustomPresets.load()
        if UserDefaults.standard.data(forKey: CustomPresets.key) == nil, !presets.isEmpty { CustomPresets.save(presets) }
        if currentTheme == .custom, !presets.contains(where: { $0.id.uuidString == activePreset }) {
            if let first = presets.first { choose(first) } else { newPreset() }
        }
    }

    private func choose(_ preset: CustomPreset) {
        activePreset = preset.id.uuidString
        customTheme = preset.colors
        themeName = Theme.custom.rawValue
    }

    /// A new custom theme, starting from `copying`'s colours, or the ones showing.
    private func newPreset(copying source: CustomPreset? = nil) {
        let colors = source?.colors ?? (currentTheme == .custom ? CustomTheme.current.text : CustomTheme.starter.text)
        let preset = CustomPreset(name: source.map { "\($0.name) Copy" } ?? CustomPresets.newName(among: presets), colors: colors)
        presets.append(preset)
        CustomPresets.save(presets)
        choose(preset)
    }

    /// Deletes it; if it was showing, the next one of yours shows, or Default.
    private func deletePreset(_ preset: CustomPreset) {
        presets.removeAll { $0.id == preset.id }
        CustomPresets.save(presets)
        if let next = presets.first {
            choose(next)
        } else {
            activePreset = ""
            themeName = Theme.standard.rawValue
        }
    }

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
        Group {
            switch page {
            case .island: IslandSettings(changed: settings.islandChanged)
            case .general:
            Form {
                appearance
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

                Section {
                    HStack {
                        Button("Export Settings\u{2026}") { SettingsTransfer.export() }
                        Button("Import Settings\u{2026}") { SettingsTransfer.importSettings() }
                    }
                } header: {
                    Text("Backup")
                } footer: {
                    Text("Settings, shortcuts, quicklinks, snippets and extensions, in one file for a new Mac. Not your clipboard history or Claude conversations. Imported extensions start off.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Section("Help") {
                    HStack {
                        Button("Report a Problem\u{2026}") { Diagnostics.reportProblem() }
                        Button("Show Hop\u{2019}s Log") { Diagnostics.showLog() }
                    }
                    Text("Report a Problem opens a GitHub issue with Hop\u{2019}s version and your Mac\u{2019}s filled in. The log records what Hop did and what went wrong, not what you asked or copied; attach it only if you\u{2019}re happy to.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            case .launcher:
            Form {
                LauncherSettings(settings: settings)
                SuggestionSettings(settings: settings)
                RelatedSettings(settings: settings)
                FocusSettings(settings: settings)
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
                    Picker(selection: Binding(get: { TerminalApp.current(chosen: terminal) }, set: { terminal = $0.rawValue })) {
                        ForEach(TerminalApp.allCases.filter(\.isHere), id: \.self) { Text($0.name).tag($0) }
                    } label: {
                        Text("Open folders in")
                        Text("For Open in Terminal, in Repos and on the island.")
                    }
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                if VideoDownload.tool("yt-dlp") != nil {
                    Section("Downloaded videos") {
                        LabeledContent("Folder") {
                            HStack {
                                Text(VideoDownloader.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Button("Choose\u{2026}") { videosFolder = choose(directory: true) ?? videosFolder }
                                if !videosFolder.isEmpty { Button("Use Default") { videosFolder = "" } }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            case .shortcuts:
            ScrollViewReader { scroll in Form {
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
                if IslandController.notchScreen != nil { islandShortcuts }
            }
            .formStyle(.grouped)
            .onChange(of: settings.recordingIsland, initial: true) { _, key in
                guard let key else { return }
                // Once the page is up, when it's just being opened.
                Task { withAnimation { scroll.scrollTo(key, anchor: .center) } }
            }
            }
            case .ask:
            Form {
                Section("Ask Claude") {
                    Picker("Model", selection: $model) {
                        Text("Claude Code\u{2019}s default").tag("")
                        Text("Sonnet (fast, good for most)").tag("sonnet")
                        Text("Haiku (fastest)").tag("haiku")
                        Text("Opus (hardest problems)").tag("opus")
                        Text("Fable (most capable, uses the most)").tag("fable")
                        // One set by its full name, with /model in Ask Claude.
                        if !model.isEmpty, !SlashCommand.model.options.contains(where: { $0.value == model }) { Text(model).tag(model) }
                    }
                    Picker("Effort", selection: $effort) {
                        Text("Claude Code\u{2019}s default").tag("")
                        ForEach(SlashCommand.effort.options.dropFirst(), id: \.value) { Text("\($0.value) (\($0.summary.lowercased()))").tag($0.value) }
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

                PromptSettings(ask: ask)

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

            }
            .formStyle(.grouped)
            case .integrations:
            Form {
                integrations
                if isOn(.umbra) {
                    Section("Umbra") {
                        Picker("Focus sessions open", selection: $umbraFocus) {
                            Text("Nothing").tag("")
                            Text("The workspace the label names (\u{201C}focus coding\u{201D})").tag(Umbra.fromLabel)
                            // One that's gone stays shown as what's chosen.
                            let names = umbraWorkspaces + (["", Umbra.fromLabel].contains(umbraFocus) || umbraWorkspaces.contains(umbraFocus) ? [] : [umbraFocus])
                            if !names.isEmpty { Divider() }
                            ForEach(names, id: \.self) { Text($0).tag($0) }
                        }
                        Text("Adds the workspace\u{2019}s tabs to the ones open in Umbra, each time a session starts.").font(.system(size: 11)).foregroundStyle(.secondary)
                        Text("For its alerts on the island and its snippets in Hop\u{2019}s search, turn on Show Alerts in Hop and List Snippets in Hop in Umbra\u{2019}s Settings.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .onAppear { umbraWorkspaces = LauncherModel.umbraLinks()?.workspaces.map(\.name) ?? [] }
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
                        if EclipseControl.canFocus {
                            Toggle("Keep distracting sites away in Eclipse during focus sessions", isOn: $focusBlocksSites)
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

            }
            .formStyle(.grouped)
            case .extensions:
            Form {
                extensionsSection
            }
            .formStyle(.grouped)
        }
        }
        // Settings wears the theme and glass it sets, like the launcher and Ask
        // Claude, so a change shows the moment it's made.
        // Scrolled settings stop at the toolbar instead of sliding under it, where
        // they'd show through.
        .clipped()
        .scrollContentBackground(.hidden)
        // Up under the toolbar too, so the whole window is in the theme.
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                currentTheme.backdrop(solidity: solidity)
            }
            .ignoresSafeArea()
        }
        .themed(currentTheme)
        .animation(.easeInOut(duration: 0.25), value: themeName)
        // A set height that scrolls, so a long tab can't run off a small screen.
        .frame(width: 620, height: 560)
        .onAppear(perform: reloadIntegrations)
        // The window is kept and reused, so look again each time it comes forward.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if (note.object as? NSWindow)?.identifier == SettingsPage.windowID { reloadIntegrations() }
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 10)], alignment: .leading, spacing: 12) {
                    ForEach(Theme.builtIn) { theme in
                        ThemeSwatch(theme: theme, selected: themeName == theme.rawValue) { themeName = theme.rawValue }
                    }
                    ForEach(presets) { preset in
                        let colors = preset.theme
                        ThemeSwatch(name: preset.name, gradient: [colors.start, colors.end], accent: colors.accent,
                                    selected: themeName == Theme.custom.rawValue && activePreset == preset.id.uuidString) { choose(preset) }
                    }
                    Button { newPreset() } label: {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                                .overlay(Image(systemName: "plus").foregroundStyle(.secondary))
                                .frame(width: 46, height: 34)
                            Text("New").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Make a theme of your own")
                    .accessibilityLabel("New custom theme")
                }
                Text("Colors the launcher, Ask Claude and this window. Default is plain glass in your Mac\u{2019}s accent color; Midnight is always dark; Custom is yours.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if currentTheme == .custom, let index = presets.firstIndex(where: { $0.id.uuidString == activePreset }) {
                TextField("Name", text: Binding(get: { presets[index].name }, set: { name in
                    presets[index].name = name
                    CustomPresets.save(presets)
                }))
                ColorPicker("Gradient, top left", selection: customColor(\.start), supportsOpacity: false)
                ColorPicker("Gradient, bottom right", selection: customColor(\.end), supportsOpacity: false)
                ColorPicker("Highlight (selection, buttons, your messages)", selection: customColor(\.accent), supportsOpacity: false)
                Toggle("Always dark", isOn: Binding(get: { CustomTheme.current.dark }, set: { dark in
                    var theme = CustomTheme.current
                    theme.dark = dark
                    setCustom(theme)
                }))
                HStack {
                    Button("Duplicate") { newPreset(copying: presets[index]) }
                    Button("Start Over") { setCustom(.starter) }
                    Spacer()
                    Button("Delete \u{201C}\(presets[index].name)\u{201D}", role: .destructive) { deletePreset(presets[index]) }
                }
            }
            LabeledContent("Glass") {
                HStack(spacing: 8) {
                    Text("Clear").font(.system(size: 11)).foregroundStyle(.secondary)
                    Slider(value: $solidity, in: 0...1)
                    Text("Solid").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { reloadPresets() }
    }

    private var islandShortcuts: some View {
        Section {
            ForEach(IslandTool.keys, id: \.self) { key in
                LabeledContent(IslandTool.title(forKey: key) ?? key) {
                    Button(settings.recordingIsland == key ? "Type a shortcut\u{2026}" : settings.islandShortcuts[key]?.display ?? "None") {
                        if settings.recordingIsland == key { settings.stopRecording() } else { settings.startRecording(islandKey: key) }
                    }
                    .monospacedDigit()
                    .frame(minWidth: 130)
                }
                .id(key)
            }
        } header: {
            Text("Island")
        } footer: {
            HStack {
                Text(settings.islandMessage ?? "These work in any app, and show under each tool in the island. Right-click a tool there to change its shortcut.")
                    .font(.system(size: 11)).foregroundStyle(settings.islandMessage == nil ? Color.secondary : .orange)
                Spacer()
                Button("Use Suggested", action: settings.suggestIslandShortcuts)
                    .help("Gives \u{2303}\u{2325} and a letter to the tools that have none")
            }
        }
        .onAppear { settings.reloadIslandShortcuts() }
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
                .accessibilityLabel("Show \(ext.name) in Finder")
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
struct ThemeSwatch: View {
    let name: String
    let gradient: [Color]
    let accent: Color
    let selected: Bool
    let choose: () -> Void

    init(theme: Theme, selected: Bool, choose: @escaping () -> Void) {
        self.init(name: theme.name, gradient: theme.gradient, accent: theme.accent, selected: selected, choose: choose)
    }

    init(name: String, gradient: [Color], accent: Color, selected: Bool, choose: @escaping () -> Void) {
        self.name = name
        self.gradient = gradient
        self.accent = accent
        self.selected = selected
        self.choose = choose
    }

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(gradient.isEmpty
                          ? AnyShapeStyle(.quaternary)
                          : AnyShapeStyle(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(accent).frame(width: 12, height: 12)
                            .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5))
                            .padding(5)
                    }
                    .frame(width: 46, height: 34)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(selected ? accent : .clear, lineWidth: 2.5)
                        .padding(-4))
                Text(name)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 64)
            }
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("\(name) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Settings' tabs; remembers the one showing and titles the window after it.
final class SettingsTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        let index = item.map { tabView.indexOfTabViewItem($0) } ?? 0
        if SettingsPage.allCases.indices.contains(index) {
            UserDefaults.standard.set(SettingsPage.allCases[index].rawValue, forKey: SettingsPage.defaultsKey)
        }
    }
}
