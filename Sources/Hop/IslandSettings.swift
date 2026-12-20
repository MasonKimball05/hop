import HopCore
import SwiftUI

/// Settings ▸ Island: how it opens, what it shows, and which tools it has.
struct IslandSettings: View {
    let changed: () -> Void
    @AppStorage(IslandController.onKey) private var isOn = true
    @AppStorage(IslandController.hoverKey) private var opensOnHover = false
    @AppStorage(IslandController.waitKey) private var wait = IslandController.usualWait
    @AppStorage(IslandController.tapKey) private var taps = true
    @AppStorage(IslandController.fullScreenKey) private var hides = true
    @AppStorage(IslandController.messagesKey) private var messages = true
    @AppStorage(IslandController.messageTimeKey) private var messageTime = 1.0
    @AppStorage(IslandController.dragKey) private var opensForFiles = true
    @AppStorage(MediaController.onKey) private var media = true
    @AppStorage(ClaudeWatcher.onKey) private var claude = true
    @AppStorage(ClaudeWatcher.newsKey) private var claudeNews = true
    @State private var quiet: Set<String> = []
    @State private var home = IslandTool.home
    @State private var tools = IslandTool.allCases
    @State private var hidden: Set<IslandTool> = []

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
                        Text("What\u{2019}s going on sits beside the camera, and messages drop out of it; click or scroll down on it for more. It uses your theme\u{2019}s colors.")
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
                    }
                    Section("Music") {
                        Toggle(isOn: $media) {
                            Text("Show what\u{2019}s playing")
                            Text("From Music, Spotify and Eclipse, with its cover and buttons. macOS asks before Hop can control each one.")
                        }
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
        .onChange(of: [isOn, hides, media, opensForFiles, claude]) { changed() }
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
            ForEach(Island.Activity.Kind.groups, id: \.name) { group in
                Toggle(group.title, isOn: Binding(get: { !quiet.contains(group.name) }, set: { on in
                    if on { quiet.remove(group.name) } else { quiet.insert(group.name) }
                    save(Array(quiet).sorted(), Island.Activity.Kind.quietKey)
                }))
            }
        } header: {
            Text("Beside the Camera")
        } footer: {
            note("The island widens for these while they\u{2019}re going on, one at a time, the first in this list first, and only where nothing\u{2019}s in the menu bar already. Turned off, they still have a card when you open it.")
        }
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
                    ForEach(IslandTool.allCases) { label($0).tag($0) }
                }
            }
        }
    }

    private func label(_ tool: IslandTool) -> some View {
        Label { Text(tool.title) } icon: {
            if tool.symbol == ClaudeMark.standIn, let mark = ClaudeMark.image { Image(nsImage: mark) } else { Image(systemName: tool.symbol) }
        }
    }

    private var allTools: some View {
        Section {
            ForEach(Array(tools.enumerated()), id: \.element) { place, tool in
                HStack {
                    label(tool)
                    Spacer()
                    move(tool, place, by: -1, "chevron.up", "Move Up")
                    move(tool, place, by: 1, "chevron.down", "Move Down")
                    Toggle("Show \(tool.title)", isOn: Binding(get: { !hidden.contains(tool) }, set: { on in
                        if on { hidden.remove(tool) } else { hidden.insert(tool) }
                        save(hidden.map(\.rawValue).sorted(), IslandTool.hiddenKey)
                    }))
                    .labelsHidden()
                    // An empty page would have nothing to say.
                    .disabled(!hidden.contains(tool) && hidden.count == tools.count - 1)
                }
            }
        } header: {
            Text("All Tools")
        } footer: {
            HStack {
                note("A tool that\u{2019}s off keeps its shortcut.")
                Spacer()
                Button("Use Defaults") {
                    for key in [IslandTool.orderKey, IslandTool.hiddenKey, IslandTool.homeKey] { UserDefaults.standard.removeObject(forKey: key) }
                    load()
                    changed()
                }
            }
        }
    }

    private func move(_ tool: IslandTool, _ place: Int, by step: Int, _ symbol: String, _ name: String) -> some View {
        Button {
            tools.swapAt(place, place + step)
            save(tools.map(\.rawValue), IslandTool.orderKey)
        } label: {
            Image(systemName: symbol).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!tools.indices.contains(place + step))
        .help(name)
        .accessibilityLabel("\(name): \(tool.title)")
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary) }

    private func save(_ value: [String], _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        changed()
    }

    private func load() {
        quiet = Set(UserDefaults.standard.stringArray(forKey: Island.Activity.Kind.quietKey) ?? [])
        home = IslandTool.chosenHome()
        tools = IslandTool.chosen(withHidden: true)
        hidden = Set((UserDefaults.standard.stringArray(forKey: IslandTool.hiddenKey) ?? []).compactMap { IslandTool(rawValue: $0) })
    }
}
