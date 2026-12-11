import HopCore
import SwiftUI

/// Settings ▸ Launcher: picking up where you left off, the menu bar's pins in order,
/// and every alias, quick key and shortcut given to a result.
struct LauncherSettings: View {
    let settings: SettingsModel
    @AppStorage(LauncherModel.resumeKey) private var resume = true
    @AppStorage(LauncherPanel.screenKey) private var screen = "window"
    @AppStorage(LauncherModel.clickKey) private var click = "single"
    @State private var pins = Pins([])
    @State private var bindings = Bindings()
    @State private var titles: [String: String] = [:]

    var body: some View {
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
            if pins.keys.isEmpty {
                LabeledContent("Pinned to the menu bar") {
                    Text("None yet: \u{2318}K \u{25B8} Pin to Menu Bar on a result").foregroundStyle(.secondary)
                }
            } else {
                ForEach(Array(pins.keys.enumerated()), id: \.element) { index, key in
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
            ForEach(bindings.keys.sorted { title($0) < title($1) }, id: \.self) { key in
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
            Text("\u{2318}K on an app, command, window layout, quicklink, snippet or extension command pins it to the menu bar, or gives it an alias to type, a quick key (\u{2325} and a letter while the launcher is open) or a shortcut that works anywhere. \u{2318}1\u{2013}\u{2318}9 run the first nine results; Tab fills in the selected one.")
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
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
        titles[key] ?? String(key.split(separator: ":", maxSplits: 1).last ?? Substring(key))
            .replacingOccurrences(of: "/Applications/", with: "").replacingOccurrences(of: ".app", with: "")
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
