import HopCore
import SwiftUI

/// Settings ▸ Launcher: picking up where you left off, the menu bar's pins in order,
/// and every alias, quick key and shortcut given to a result.
struct LauncherSettings: View {
    let settings: SettingsModel
    @AppStorage(LauncherModel.resumeKey) private var resume = true
    @AppStorage(LauncherPanel.screenKey) private var screen = "window"
    @AppStorage(LauncherModel.clickKey) private var click = "single"
    // Read before the first draw: filled in afterwards, while the tab was still sliding in,
    // the form could show a row twice.
    @State private var pins = Pins.load()
    @State private var bindings = Bindings.load()
    @State private var titles: [String: String] = [:]

    @ViewBuilder var body: some View {
        Section {
            Picker("Open on", selection: $screen) {
                Text("The display you\u{2019}re working on").tag("window")
                Text("The display with the pointer").tag("pointer")
            }
            Picker("Open a result with", selection: $click) {
                Text("A single click").tag("single")
                Text("A double click (one click selects)").tag("double")
            }
            Toggle("Reopen where you left off, within 30 seconds", isOn: $resume)
            ForEach(bindings.keys.filter { !$0.hasPrefix(IslandTool.keyPrefix) }.sorted { title($0) < title($1) }, id: \.self) { key in
                HStack {
                    Text(title(key))
                    Spacer()
                    if let alias = bindings.alias(for: key) { tag(alias, "Alias") }
                    if let letter = bindings.quickKey(for: key) { tag("\u{2325}" + letter.uppercased(), "Quick key") }
                    if let shortcut = bindings.shortcut(for: key) { tag(shortcut.display, "Shortcut") }
                    Button("Remove") {
                        bindings.removeAll(for: key)
                        bindings.save()
                        settings.bindingsChanged()
                    }
                    .buttonStyle(.borderless)
                }
            }
        } header: {
            Text("Launcher")
        } footer: {
            Text("Right-click or \u{2318}K on an app, command, window layout, quicklink, snippet or extension command pins it to the top of Hop and its menu bar menu, or gives it an alias to type, a quick key (\u{2325} and a letter while the launcher is open) or a shortcut that works anywhere. \u{2318}1\u{2013}\u{2318}9 run the first nine results; Tab fills in the selected one.")
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
        Section("Pinned") { pinned }
    }

    /// All the pins as one row of the form, so it never adds or removes rows itself.
    private var pinned: some View {
        VStack(spacing: 8) {
            if pins.keys.isEmpty {
                Text("None yet: right-click a result \u{25B8} Pin")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(pins.keys.enumerated()), id: \.element) { index, key in
                if index > 0 { Divider() }
                HStack {
                    Image(systemName: "pin.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(title(key))
                    Spacer()
                    Button { change { $0.move(key, by: -1) } } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .accessibilityLabel("Move \(title(key)) up")
                    Button { change { $0.move(key, by: 1) } } label: { Image(systemName: "chevron.down") }
                        .disabled(index == pins.keys.count - 1)
                        .accessibilityLabel("Move \(title(key)) down")
                    Button("Unpin") { change { $0.unpin(key) } }
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func tag(_ text: String, _ kind: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium).monospaced())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.primary.opacity(0.07), in: .capsule)
            .accessibilityLabel("\(kind) \(text)")
    }

    private func title(_ key: String) -> String {
        titles[key] ?? Relatable.name(key)
    }

    private func change(_ edit: (inout Pins) -> Void) {
        edit(&pins)
        pins.save()
    }

    private func reload() {
        pins = Pins.load()
        bindings = Bindings.load()
        titles = settings.titles(Array(Set(pins.keys).union(bindings.keys)))
    }
}
