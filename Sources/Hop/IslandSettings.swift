import HopCore
import SwiftUI

/// Settings ▸ Island: how it opens, what it shows, and which tools it has.
struct IslandSettings: View {
    let changed: () -> Void

    init(opened: Set<IslandTool> = [], changed: @escaping () -> Void) {
        self.changed = changed
        _opened = State(initialValue: opened)
    }

    @AppStorage(IslandController.onKey) private var isOn = true
    @AppStorage(IslandController.hoverKey) private var opensOnHover = false
    @AppStorage(IslandController.waitKey) private var wait = IslandController.usualWait
    @AppStorage(IslandController.tapKey) private var taps = true
    @AppStorage(IslandController.fullScreenKey) private var hides = true
    @AppStorage(IslandController.fitsKey) private var fits = true
    @AppStorage(IslandController.messagesKey) private var messages = true
    @AppStorage(BatteryWatcher.onKey) private var lowBattery = true
    @AppStorage(IslandController.messageTimeKey) private var messageTime = 1.0
    @AppStorage(IslandController.dragKey) private var opensForFiles = true
    @AppStorage(MediaController.onKey) private var media = true
    @AppStorage(MusicApp.key) private var app = MusicApp.music.rawValue
    @State private var spotify = MusicPicks.saved(MusicPicks.spotifyPlaylistsKey)
    @State private var newName = ""
    @State private var newLink = ""
    @AppStorage(ClaudeWatcher.onKey) private var claude = true
    @AppStorage(GitHubWatcher.onKey) private var github = true
    @AppStorage(GitHubWatcher.newsKey) private var githubNews = true
    @AppStorage(MiniPCWatcher.addressKey) private var miniPC = ""
    @AppStorage(MiniPCWatcher.newsKey) private var miniPCNews = true
    @AppStorage(NotificationWatcher.onKey) private var notifications = true
    @AppStorage(ClaudeWatcher.newsKey) private var claudeNews = true
    @AppStorage(ClipboardShare.key) private var sharesClipboard = false
    @AppStorage(BrightnessKeys.key) private var brightnessKeys = false
    @State private var isAllowed = AXIsProcessTrusted()
    @State private var quiet: Set<String> = []
    @State private var notKept: [NotificationRule] = []
    @State private var home = IslandTool.home
    @State private var tools = IslandTool.allCases
    @State private var hidden: Set<IslandTool> = []
    /// Those whose own tools are listed under them.
    @State private var opened: Set<IslandTool>

    var body: some View {
        Form {
            if IslandController.notchScreen == nil {
                Section {
                    Text("The island goes around the camera notch, and none of the displays connected now has one.").foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Toggle(isOn: $isOn) {
                        Text("Show Hop around the notch")
                        Text("What\u{2019}s going on sits beside the camera, and messages drop out of it; click or scroll down on it for more. Swipe right to put it away, and left to bring it back. It uses your theme\u{2019}s colors.")
                    }
                }
                if isOn {
                    opening
                    beside
                    Section("Messages") {
                        Toggle(isOn: $messages) {
                            Text("Drop messages out of the notch")
                            Text("When something\u{2019}s done or goes wrong. Off, they show at the bottom of the screen.")
                        }
                        if messages {
                            Picker("Keep them up", selection: $messageTime) {
                                Text("Briefly").tag(0.7)
                                Text("As usual").tag(1.0)
                                Text("Longer").tag(1.8)
                            }
                        }
                        if BatteryStats.isThere {
                            Toggle(isOn: $lowBattery) {
                                Text("Say when the battery is low")
                                Text("At 20% and 10%, while it isn\u{2019}t plugged in.")
                            }
                        }
                    }
                    Section("Music") {
                        Toggle(isOn: $media) {
                            Text("Show what\u{2019}s playing")
                            Text("From Music, Spotify, Eclipse\(MediaPlayerApp.url == nil ? "" : ", Media Player"), with its cover and buttons. macOS asks before Hop can control each one.")
                        }
                        if media { musicApp }
                    }
                    Section("Files") {
                        Toggle(isOn: $opensForFiles) {
                            Text("Open when dragging files")
                            Text("Drag a file anywhere and the island opens a little, to keep it, convert it or ask Claude about it. Off, you can still drop files right on the notch.")
                        }
                    }
                    Section("Claude Code") {
                        Toggle(isOn: $claude) {
                            Text("Show Claude Code sessions")
                            Text("Which are working and which have finished, from the status files Claude Code keeps on this Mac. Hop doesn\u{2019}t read the conversations.")
                        }
                        if claude { Toggle("Say when one finishes or needs you", isOn: $claudeNews) }
                    }
                    if GitHubWatcher.isThere {
                        Section("GitHub") {
                            Toggle(isOn: $github) {
                                Text("Show your pull requests and runs")
                                Text("Through the gh command and its sign-in, every couple of minutes, and more often while checks run. It changes something there only when you pick Re-run Failed Checks or Mark as Read. Hop never sees your password or token.")
                            }
                            if github {
                                Toggle(isOn: $githubNews) {
                                    Text("Say when checks finish, a release is out or someone wants your review")
                                    Text("Checks count when they\u{2019}re for your own pull requests and pushes.")
                                }
                                ClaudeNewsSettings()
                            }
                        }
                    }
                    Section("Mini PC") {
                        LabeledContent {
                            TextField("Address", text: $miniPC, prompt: Text("name@minipc.local")).labelsHidden().frame(width: 190).autocorrectionDisabled()
                        } label: {
                            Text("Your mini PC\u{2019}s address")
                            Text("For a page in System about a Linux computer on your network: how busy it is, and its processes, services and containers. Hop looks over SSH with your key, and changes something there only when you pick it.")
                        }
                        if !miniPC.isEmpty, MiniPC.cleaned(miniPC) == nil {
                            note("That isn\u{2019}t an address. Use your name on it, an @ and its name or IP address, or a name from your SSH settings.")
                        }
                        if MiniPC.cleaned(miniPC) != nil {
                            Toggle(isOn: $miniPCNews) {
                                Text("Say when something\u{2019}s wrong there")
                                Text("It goes offline, a service, homebase app or backup fails, the disk is almost full, it runs hot, or it needs a restart. Hop looks every five minutes for this.")
                            }
                        }
                    }
                    if MiniPC.cleaned(miniPC) != nil {
                        Section("Shared Clipboard") {
                            Toggle(isOn: $sharesClipboard) {
                                Text("Use one clipboard on this Mac and your mini PC")
                                Text("Text you copy on one can be pasted on the other, over SSH. Not what a password manager marks as private, but anything else you copy goes, so turn this on only if you trust everyone who uses the mini PC.")
                            }
                            switch ClipboardShare.shared.state {
                            case .off: EmptyView()
                            case .on: note("Connected.")
                            case .connecting: note("Connecting\u{2026}")
                            case .waiting: note("Not connected. Hop tries again every half minute. Someone has to be logged in to the desktop there.")
                            case .needsHop: note("This needs Hop 1.10 or later on the mini PC.")
                            }
                        }
                    }
                    Section("Displays") {
                        Toggle(isOn: $brightnessKeys) {
                            Text("Brightness keys change the monitor the pointer is on")
                            Text("For external monitors Hop can change. On the built-in display they do what they always did.")
                        }
                        if brightnessKeys, !isAllowed { note("Allow Hop under Privacy & Security \u{25B8} Accessibility for this to work.") }
                    }
                    Section("Notifications") {
                        Toggle(isOn: $notifications) {
                            Text("Keep recent notifications")
                            Text(isAllowed ? "Other apps\u{2019} as their banners come up, and Hop\u{2019}s own, for two days. What they say is kept only while Hop is open, and never written to disk."
                                 : "Hop\u{2019}s own. To keep other apps\u{2019} as their banners come up, allow Hop under Accessibility. Kept only while Hop is open.")
                        }
                        if notifications {
                            ForEach(notKept) { rule in
                                LabeledContent {
                                    Button("Keep Again") {
                                        NotificationWatcher.keepAgain(rule)
                                        notKept = NotificationWatcher.notKept()
                                    }
                                } label: {
                                    Text(rule.fullName)
                                    Text("Not kept in the island")
                                }
                            }
                            note(notKept.isEmpty ? "To leave some out, right-click one in the island and choose Don\u{2019}t Keep." : "These still show when they come up. They\u{2019}re only left out of the island\u{2019}s list.")
                        }
                    }
                    homeRow
                    allTools
                    Section {
                        Text("The island\u{2019}s shortcuts are on the Shortcuts tab.").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard isAllowed != AXIsProcessTrusted() else { return }
            isAllowed.toggle()
            changed()
        }
        .onChange(of: brightnessKeys) {
            if brightnessKeys, !isAllowed { Paster.requestPermission() }
            changed()
        }
        // Chosen on the island, which can be open at the same time.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            let now = NotificationWatcher.notKept()
            if now != notKept { notKept = now }
        }
        .onChange(of: MiniPC.cleaned(miniPC) == nil) { load(); changed() }
        .onChange(of: miniPCNews) { changed() }
        .onChange(of: sharesClipboard) { changed() }
        // Another address, not only one or none.
        .onChange(of: MiniPC.cleaned(miniPC)) { if sharesClipboard { changed() } }
        .onChange(of: [isOn, hides, fits, media, opensForFiles, claude, github, notifications, lowBattery]) { changed() }
    }

    private var opening: some View {
        Section("Opening") {
            Toggle("Open it by resting the pointer on it", isOn: $opensOnHover)
            if opensOnHover {
                Picker("Wait first", selection: $wait) {
                    Text("Hardly at all").tag(0.05)
                    Text("A moment").tag(IslandController.usualWait)
                    Text("Half a second").tag(0.5)
                    Text("A second").tag(1.0)
                }
            }
            Toggle("Tap on the trackpad when it opens", isOn: $taps)
            Toggle("Hide it when an app is full screen", isOn: $hides)
        }
    }

    private var beside: some View {
        Section {
            ForEach(Island.Activity.Kind.groups.filter { $0.name != "github" || GitHubWatcher.isThere }, id: \.name) { group in
                Toggle(group.title, isOn: Binding(get: { !quiet.contains(group.name) }, set: { on in
                    if on { quiet.remove(group.name) } else { quiet.insert(group.name) }
                    save(Array(quiet).sorted(), Island.Activity.Kind.quietKey)
                }))
            }
            Toggle(isOn: $fits) {
                Text("Make room for the menu bar")
                Text("The island moves to one side, or shrinks to a symbol, so it doesn\u{2019}t cover menus and icons. Swipe left on it to pull it out over an app\u{2019}s menus anyway. Off, it always spreads to both sides.")
            }
            if fits, !isAllowed {
                LabeledContent {
                    Button("Allow\u{2026}") { Paster.requestPermission() }
                } label: {
                    Text("Hop can\u{2019}t see what\u{2019}s in the menu bar")
                    Text("It needs Accessibility for that. Until then only a symbol shows, on the left.")
                }
            }
        } header: {
            Text("Beside the Camera")
        } footer: {
            note("The island widens for these while they\u{2019}re going on, one at a time, the first in this list first. Turned off, they still have a card when you open it.")
        }
    }

    /// Where the island's Playlists page looks.
    @ViewBuilder private var musicApp: some View {
        Picker(selection: $app) {
            ForEach(MusicApp.allCases.filter { $0.isInstalled || $0 == .music }) { Text($0.name).tag($0.rawValue) }
        } label: {
            Text("Your music app")
            Text("Where playlists and recent songs on the Music page come from.")
        }
        if app == MusicApp.spotify.rawValue, MusicApp.spotify.isInstalled {
            ForEach(spotify) { playlist in
                LabeledContent(playlist.title) {
                    Button("Remove") { keep(spotify.filter { $0.id != playlist.id }) }
                }
            }
            LabeledContent {
                TextField("Name", text: $newName, prompt: Text("Name")).labelsHidden().frame(width: 110)
                TextField("Link", text: $newLink, prompt: Text("Link")).labelsHidden().frame(width: 130)
                Button("Add") {
                    guard let id = MusicPick.spotify(newLink) else { return }
                    keep(spotify.filter { $0.id != id } + [.init(id: id, title: newName.trimmingCharacters(in: .whitespaces))])
                    (newName, newLink) = ("", "")
                }
                .disabled(newName.allSatisfy(\.isWhitespace) || MusicPick.spotify(newLink) == nil)
            } label: {
                Text("Add a playlist")
                Text("Spotify doesn\u{2019}t tell other apps which you have. Copy its link there: Share \u{25B8} Copy link to playlist.")
            }
        }
    }

    private func keep(_ playlists: [MusicPick]) {
        spotify = playlists
        MusicPicks.save(playlists, MusicPicks.spotifyPlaylistsKey)
    }

    private var homeRow: some View {
        Section("First Page") {
            ForEach(home.indices, id: \.self) { place in
                Picker("Button \(place + 1)", selection: Binding(get: { home[place] }, set: { tool in
                    // One that's there already swaps places.
                    if let other = home.firstIndex(of: tool) { home[other] = home[place] }
                    home[place] = tool
                    save(home.map(\.rawValue), IslandTool.homeKey)
                })) {
                    ForEach(IslandTool.allCases.filter { $0.parent == nil && $0.isAvailable }) { label($0).tag($0) }
                    ForEach(IslandTool.allCases.filter { parent in IslandTool.allCases.contains { $0.parent == parent } }) { parent in
                        Section("In \(parent.title)") { ForEach(IslandTool.allCases.filter { $0.parent == parent && $0.isAvailable }) { label($0).tag($0) } }
                    }
                }
            }
        }
    }

    private func label(_ tool: IslandTool) -> some View {
        Label { Text(tool.title) } icon: { icon(tool) }
    }

    private var allTools: some View {
        Section {
            ForEach(tools.filter { $0.parent == nil && !$0.isInCorner }) { tool in
                let inside = tools.filter { $0.parent == tool }
                toolRow(tool, inside)
                if opened.contains(tool) {
                    ForEach(inside) { insideRow($0, of: tool) }
                }
            }
        } header: {
            Text("All Tools")
        } footer: {
            HStack {
                note("Some tools have others on their page: Choose\u{2026} says which. One that\u{2019}s off keeps its shortcut.")
                Spacer()
                Button("Use Defaults") {
                    for key in [IslandTool.orderKey, IslandTool.hiddenKey, IslandTool.homeKey] { UserDefaults.standard.removeObject(forKey: key) }
                    load()
                    changed()
                }
            }
        }
    }

    private func toolRow(_ tool: IslandTool, _ inside: [IslandTool]) -> some View {
        let isOpen = opened.contains(tool)
        return HStack(spacing: 10) {
            icon(tool).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.title)
                if !inside.isEmpty { Text(summary(tool, inside)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            if !inside.isEmpty {
                Button(isOpen ? "Done" : "Choose\u{2026}") { withAnimation(.easeOut(duration: 0.15)) { opened.formSymmetricDifference([tool]) } }
                    .controlSize(.small)
                    .accessibilityLabel(isOpen ? "Hide what\u{2019}s in \(tool.title)" : "Choose what\u{2019}s in \(tool.title)")
            }
            arrows(tool)
            Toggle("Show \(tool.title)", isOn: Binding(get: { isShown(tool) }, set: { show(tool, $0, inside) }))
                .labelsHidden()
                // An empty page would have nothing to say.
                .disabled(isShown(tool) && tools.filter { $0.parent == nil && !$0.isInCorner && isShown($0) }.count == 1)
        }
    }

    /// A checkbox, so it doesn't look like another tool with a tile of its own.
    private func insideRow(_ tool: IslandTool, of parent: IslandTool) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { !hidden.contains(tool) }, set: { show(tool, $0, []) })) {
                HStack(spacing: 8) {
                    icon(tool).frame(width: 24)
                    Text(tool.title)
                }
            }
            .toggleStyle(.checkbox)
            Spacer(minLength: 8)
            // System's boxes have their places.
            if parent != .system { arrows(tool) }
        }
        .padding(.leading, 34)
        .disabled(hidden.contains(parent))
    }

    /// Whether it has a tile: one that's only a place for others needs some.
    private func isShown(_ tool: IslandTool) -> Bool {
        IslandTool.top(tools.filter { !hidden.contains($0) }).contains(tool)
    }

    private func summary(_ tool: IslandTool, _ inside: [IslandTool]) -> String {
        if hidden.contains(tool) { return "Off, with everything in it" }
        let on = inside.filter { !hidden.contains($0) }
        guard !on.isEmpty else { return isShown(tool) ? "Nothing else on its page" : "Off, as nothing in it is on" }
        return (isShown(tool) && tool.page != .screen && tool.page != .controls ? "Also has " : "") + on.map(\.title).formatted(.list(type: .and))
    }

    private func show(_ tool: IslandTool, _ isOn: Bool, _ inside: [IslandTool]) {
        if isOn { hidden.remove(tool) } else { hidden.insert(tool) }
        // Turned on with nothing in it, it still wouldn't show.
        if isOn, !isShown(tool) { hidden.subtract(inside) }
        save(hidden.map(\.rawValue).sorted(), IslandTool.hiddenKey)
    }

    private func icon(_ tool: IslandTool) -> some View {
        Group {
            if let mark = IslandSymbol.mark(tool.symbol) { Image(nsImage: mark) } else { Image(systemName: tool.symbol) }
        }
    }

    private func arrows(_ tool: IslandTool) -> some View {
        HStack(spacing: 2) {
            move(tool, by: -1, "chevron.up", "Move Up")
            move(tool, by: 1, "chevron.down", "Move Down")
        }
    }

    /// Past the one before or after it on the same page.
    private func move(_ tool: IslandTool, by step: Int, _ symbol: String, _ name: String) -> some View {
        let together = tools.filter { $0.parent == tool.parent }, next = (together.firstIndex(of: tool) ?? 0) + step
        return Button {
            guard let here = tools.firstIndex(of: tool), let there = tools.firstIndex(of: together[next]) else { return }
            tools.swapAt(here, there)
            save(tools.map(\.rawValue), IslandTool.orderKey)
        } label: {
            Image(systemName: symbol).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!together.indices.contains(next))
        .help(name)
        .accessibilityLabel("\(name): \(tool.title)")
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary) }

    private func save(_ value: [String], _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        changed()
    }

    private func load() {
        notKept = NotificationWatcher.notKept()
        quiet = Set(UserDefaults.standard.stringArray(forKey: Island.Activity.Kind.quietKey) ?? [])
        home = IslandTool.chosenHome()
        tools = IslandTool.chosen(withHidden: true)
        hidden = Set((UserDefaults.standard.stringArray(forKey: IslandTool.hiddenKey) ?? []).compactMap { IslandTool(rawValue: $0) })
    }
}
