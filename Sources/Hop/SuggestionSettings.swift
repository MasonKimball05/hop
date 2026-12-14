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

    var body: some View {
        Section {
            Toggle("Suggest apps and commands", isOn: $on)
            if on, let trust {
                ForEach(Clue.allCases, id: \.self) { clue in
                    LabeledContent(clue.title) {
                        ProgressView(value: min(max(trust[clue] ?? 0, 0), 1)).frame(width: 120)
                        Text((trust[clue] ?? 0).formatted(.percent.precision(.fractionLength(0))))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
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
                    trust = settings.trust()
                }
            } message: {
                Text("Suggestions start over. Related apps stay. This can\u{2019}t be undone.")
            }
        } header: {
            Text("Suggestions")
        } footer: {
            Text("An empty launcher starts with what you\u{2019}re likely to want. The percentages are how far Hop trusts each clue, learned from which ones foresee what you open. It keeps counts of which apps you use at which hours and together, only on this Mac; they fade over a month or so, and are never sent to Claude or included in a backup.")
        }
        .onAppear { trust = settings.trust() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in trust = settings.trust() }
    }
}

/// Settings ▸ Launcher: groups of apps to suggest together, each a row of icons.
struct RelatedSettings: View {
    let settings: SettingsModel
    @AppStorage(HabitStore.onKey) private var on = true
    @State private var related = RelatedApps.load()
    @State private var apps: [Relatable] = []
    @State private var commands: [Relatable] = []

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
                    FlowLayout(spacing: 6) {
                        ForEach(group, id: \.self) { key in
                            RelatedChip(item: item(key)) { change { $0.remove(key, from: index) } }
                        }
                        picker(leavingOut: group) { key in change { $0.add(key, to: index) } } label: {
                            Label(group.count < 2 ? "Add what goes with it" : "Add", systemImage: "plus")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .frame(height: RelatedChip.height)
                                .overlay(Capsule().strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                                .contentShape(Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { change { $0.groups.remove(at: index) } } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .frame(height: RelatedChip.height)
                        .help("Remove this group")
                        .accessibilityLabel("Remove the group with \(group.map { item($0).title }.formatted())")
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
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
    }

    private var newGroup: some View {
        picker(leavingOut: []) { key in change { $0.groups.append([key]) } } label: {
            Label("New Group", systemImage: "plus").font(.system(size: 12, weight: .medium))
        }
    }

    /// A menu of everything that can go in a group, less what's already in it.
    private func picker(leavingOut group: [String], pick: @escaping (String) -> Void, @ViewBuilder label: () -> some View) -> some View {
        Menu {
            Section("Apps") { choices(apps, leavingOut: group, pick) }
            Menu("Commands") { choices(commands, leavingOut: group, pick) }
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func choices(_ items: [Relatable], leavingOut group: [String], _ pick: @escaping (String) -> Void) -> some View {
        ForEach(items.filter { !group.contains($0.key) }, id: \.self) { item in
            Button(item.title) { pick(item.key) }
        }
    }

    private func item(_ key: String) -> Relatable {
        (apps + commands).first { $0.key == key } ?? Relatable(key: key, title: Relatable.name(key), symbol: key.hasPrefix("app:") ? nil : "command")
    }

    private func change(_ edit: (inout RelatedApps) -> Void) {
        withAnimation(.snappy(duration: 0.2)) { edit(&related) }
        related.save()
    }

    private func reload() {
        related = RelatedApps.load()
        (apps, commands) = settings.relatable()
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
