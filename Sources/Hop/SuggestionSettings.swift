import HopCore
import SwiftUI

/// Something that can go in a related group.
struct Relatable: Hashable {
    let key: String
    let title: String
    /// A command's symbol; an app shows its own icon.
    var symbol: String?

    /// What to call a key whose app is gone: "app:/Applications/Safari.app" is Safari.
    static func name(_ key: String) -> String {
        let rest = String(key.split(separator: ":", maxSplits: 1).last ?? Substring(key))
        return key.hasPrefix("app:") ? URL(filePath: rest).deletingPathExtension().lastPathComponent : rest
    }
}

/// Settings ▸ Launcher: the suggestions at the top of the launcher, what they go by, and
/// forgetting what they're based on.
struct SuggestionSettings: View {
    let settings: SettingsModel
    @AppStorage(HabitStore.onKey) private var on = true
    @State private var asking = false
    @State private var trust: [Clue: Double]?
    @State private var focusTrust: Double?

    var body: some View {
        Section {
            Toggle("Suggest apps and commands", isOn: $on)
            if on, let trust {
                ForEach(Clue.allCases, id: \.self) { clue in bar(clue.title, trust[clue] ?? 0) }
                if let focusTrust { bar("In a focus session, what you use in those", focusTrust) }
            }
            LabeledContent("What Hop has learned") {
                if trust == nil {
                    Text("Nothing yet").foregroundStyle(.secondary)
                } else {
                    Button("Forget\u{2026}") { asking = true }
                }
            }
            .confirmationDialog("Forget which apps you use when, and together?", isPresented: $asking) {
                Button("Forget", role: .destructive) {
                    settings.forgetHabits()
                    reload()
                }
            } message: {
                Text("Suggestions start over. Related apps stay. This can\u{2019}t be undone.")
            }
        } header: {
            Text("Suggestions")
        } footer: {
            Text("An empty launcher starts with what you\u{2019}re likely to want. The percentages are how far Hop trusts each clue, learned from which ones foresee what you open. It keeps counts of which apps you use at which hours and together, only on this Mac; they fade over a month or so, and are never sent to Claude or included in a backup.")
        }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
    }

    private func reload() {
        trust = settings.trust()
        focusTrust = settings.focusTrust()
    }

    private func bar(_ title: String, _ value: Double) -> some View {
        LabeledContent(title) {
            ProgressView(value: min(max(value, 0), 1)).frame(width: 120)
            Text(value.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
    }
}

/// Settings ▸ Launcher: groups of apps to suggest together, each a row of icons.
struct RelatedSettings: View {
    let settings: SettingsModel
    @AppStorage(HabitStore.onKey) private var on = true
    @State private var related = RelatedApps.load()
    @State private var choices = KeyChoices()

    var body: some View {
        Section {
            if related.groups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.on.square.dashed").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("No groups yet").font(.headline)
                    Text("Put apps you use for the same thing together, like an editor, its terminal and GitHub Desktop.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    newGroup
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            ForEach(Array(related.groups.enumerated()), id: \.offset) { index, group in
                HStack(alignment: .top, spacing: 10) {
                    KeyChips(keys: group, choices: choices, addTitle: group.count < 2 ? "Add what goes with it" : "Add",
                             add: { key in change { $0.add(key, to: index) } }, remove: { key in change { $0.remove(key, from: index) } })
                    RemoveGroupButton(titles: group.map { choices.item($0).title }) { change { $0.groups.remove(at: index) } }
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                Text("Related apps")
                Spacer()
                if !related.groups.isEmpty { newGroup }
            }
        } footer: {
            Text("While one app in a group is open, Hop suggests the others first. The app in front counts before ones behind it, and these never fade.")
        }
        .disabled(!on)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
    }

    private var newGroup: some View {
        KeyPicker(choices: choices, leavingOut: []) { key in change { $0.groups.append([key]) } } label: { NewGroupLabel() }
    }

    private func change(_ edit: (inout RelatedApps) -> Void) {
        withAnimation(.snappy(duration: 0.2)) { edit(&related) }
        related.save()
    }

    private func reload() {
        related = RelatedApps.load()
        choices = KeyChoices(settings.relatable())
    }
}

/// Settings ▸ Launcher: what leads the launcher during focus sessions.
struct FocusSettings: View {
    let settings: SettingsModel
    @State private var kept = FocusApps.load()
    @State private var choices = KeyChoices()
    /// Eclipse's Spaces, offered as names.
    @State private var spaces: [String] = []

    var body: some View {
        Section {
            if kept.groups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "timer").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("Nothing kept for focus sessions yet").font(.headline)
                    Text("Choose what to have at hand while you focus, for every session or just ones with a name, like \u{201C}calc\u{201D}.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    newGroup
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            ForEach(Array(kept.groups.enumerated()), id: \.offset) { index, group in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        TextField("Sessions named", text: name(index), prompt: Text("Every session"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                        if !spaces.isEmpty {
                            Menu("Eclipse Space") {
                                ForEach(spaces, id: \.self) { space in Button(space) { name(index).wrappedValue = space } }
                            }
                            .fixedSize()
                        }
                        Spacer()
                        RemoveGroupButton(titles: group.keys.map { choices.item($0).title }) { change { $0.groups.remove(at: index) } }
                    }
                    KeyChips(keys: group.keys, choices: choices, addTitle: "Add",
                             add: { key in change { $0.groups[index].keys.append(key) } },
                             remove: { key in change {
                                 $0.groups[index].keys.removeAll { $0 == key }
                                 if $0.groups[index].keys.isEmpty { $0.groups.remove(at: index) }
                             } })
                    Toggle("Open these apps when the session starts", isOn: opens(index))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .disabled(!group.keys.contains { $0.hasPrefix("app:") })
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                Text("Focus sessions")
                Spacer()
                if !kept.groups.isEmpty { newGroup }
            }
        } footer: {
            Text("These lead the launcher and Hop\u{2019}s menu during a focus session (\u{201C}focus 45m calc\u{201D}). The name is the session\u{2019}s label\(spaces.isEmpty ? "" : " or Eclipse Space, and sessions started in Eclipse count too"). In a session, \u{2318}K pins a result for ones like it.")
        }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
    }

    private var newGroup: some View {
        KeyPicker(choices: choices, leavingOut: []) { key in change { $0.groups.append(.init(keys: [key])) } } label: { NewGroupLabel() }
    }

    private func opens(_ index: Int) -> Binding<Bool> {
        Binding {
            kept.groups.indices.contains(index) && kept.groups[index].opens
        } set: { opens in
            guard kept.groups.indices.contains(index) else { return }
            kept.groups[index].opens = opens
            kept.save()
        }
    }

    private func name(_ index: Int) -> Binding<String> {
        Binding {
            kept.groups.indices.contains(index) ? kept.groups[index].name : ""
        } set: { name in
            guard kept.groups.indices.contains(index) else { return }
            kept.groups[index].name = name
            kept.save()
        }
    }

    private func change(_ edit: (inout FocusApps) -> Void) {
        withAnimation(.snappy(duration: 0.2)) { edit(&kept) }
        kept.save()
    }

    private func reload() {
        kept = FocusApps.load()
        choices = KeyChoices(settings.relatable())
        let file = Eclipse.folder.appending(path: "session.json")
        spaces = Integrations.isOn(.eclipse) ? (try? Data(contentsOf: file)).flatMap(Eclipse.session(from:))?.spaces.map(\.name) ?? [] : []
    }
}

// MARK: Choosing apps and commands

/// The apps and commands that can go in a group.
struct KeyChoices {
    var apps: [Relatable] = []
    var commands: [Relatable] = []

    init() {}
    init(_ all: (apps: [Relatable], commands: [Relatable])) { (apps, commands) = all }

    func item(_ key: String) -> Relatable {
        (apps + commands).first { $0.key == key } ?? Relatable(key: key, title: Relatable.name(key), symbol: key.hasPrefix("app:") ? nil : "command")
    }
}

/// A menu of everything that can go in a group, less what's already in it.
private struct KeyPicker<Label: View>: View {
    let choices: KeyChoices
    let leavingOut: [String]
    let pick: (String) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            Section("Apps") { buttons(choices.apps) }
            Menu("Commands") { buttons(choices.commands) }
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func buttons(_ items: [Relatable]) -> some View {
        ForEach(items.filter { !leavingOut.contains($0.key) }, id: \.self) { item in
            Button(item.title) { pick(item.key) }
        }
    }
}

private struct NewGroupLabel: View {
    var body: some View { Label("New Group", systemImage: "plus").font(.system(size: 12, weight: .medium)) }
}

/// A group's apps and commands as chips, with one to add more.
private struct KeyChips: View {
    let keys: [String]
    let choices: KeyChoices
    let addTitle: String
    let add: (String) -> Void
    let remove: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(keys, id: \.self) { key in RelatedChip(item: choices.item(key)) { remove(key) } }
            KeyPicker(choices: choices, leavingOut: keys, pick: add) {
                Label(addTitle, systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: RelatedChip.height)
                    .overlay(Capsule().strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    .contentShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RemoveGroupButton: View {
    let titles: [String]
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .frame(height: RelatedChip.height)
            .help("Remove this group")
            .accessibilityLabel("Remove the group with \(titles.formatted())")
    }
}

/// An app or command in a group: its icon and name, and a button to take it out.
private struct RelatedChip: View {
    static let height: CGFloat = 30
    let item: Relatable
    let remove: () -> Void
    @State private var hovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if let symbol = item.symbol {
                IconTile(symbol: symbol, color: theme.tile, size: 20)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: String(item.key.dropFirst("app:".count))))
                    .resizable()
                    .frame(width: 20, height: 20)
            }
            Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 14, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(hovered ? 1 : 0.45)
            .help("Remove from this group")
            .accessibilityLabel("Remove \(item.title) from this group")
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: Self.height)
        .background(.primary.opacity(hovered ? 0.12 : 0.07), in: .capsule)
        .onHover { hovered = $0 }
    }
}
