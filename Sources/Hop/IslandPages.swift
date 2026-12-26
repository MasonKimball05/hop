import AppKit
import HopCore
import SwiftUI

/// What's on the island's All Tools page, in order. The first few are on Home too.
enum IslandTool: String, CaseIterable, Identifiable {
    case timer, music
    case files, convert, download
    case system, disks, network, battery, miniPC
    case askClaude, claudeCode, github, notifications, dictate
    case screen, copyText, askArea, explain, menus, pickColor, windows
    case clipboard, snippets
    case controls, displays, keepAwake, darkMode, microphone, sleepDisplays, lock

    /// The tool whose page this is on, for those that aren't on All Tools themselves.
    var parent: IslandTool? {
        switch self {
        case .convert, .download: .files
        case .disks, .network, .battery, .miniPC: .system
        case .copyText, .askArea, .explain, .menus, .pickColor, .windows: .screen
        case .displays, .keepAwake, .darkMode, .microphone, .sleepDisplays, .lock: .controls
        default: nil
        }
    }

    /// Opened from the bell at the top of every page, so it isn't a tile on All Tools.
    var isInCorner: Bool { self == .notifications }

    /// What's on All Tools, of `tools`: not what's inside another, or a page that would be empty.
    static func top(_ tools: [IslandTool]) -> [IslandTool] {
        tools.filter { tool in tool.parent == nil && !tool.isInCorner && (![.screen, .controls].contains(tool) || tools.contains { $0.parent == tool }) }
    }

    static let home: [IslandTool] = [.timer, .askClaude, .dictate, .system]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timer: "Timer"
        case .system: "System"
        case .screen: "Screen Tools"
        case .controls: "Controls"
        case .files: "Files"
        case .claudeCode: "Claude Code"
        case .github: "GitHub"
        case .notifications: "Notifications"
        case .disks: "Disks"
        case .network: "Network"
        case .battery: "Battery"
        case .miniPC: "Mini PC"
        case .windows: "Move Window"
        case .displays: "Displays"
        case .keepAwake: "Keep Awake"
        case .explain: "Explain Text"
        case .menus: "Search Menus"
        case .music: "Music"
        case .clipboard: "Clipboard"
        case .askClaude: "Ask Claude"
        case .dictate: "Dictate"
        case .copyText: "Copy Text"
        case .askArea: "Ask About Area"
        case .convert: "Convert"
        case .download: "Download"
        case .pickColor: "Pick Color"
        case .snippets: "Snippets"
        case .darkMode: "Dark Mode"
        case .microphone: "Mute Mic"
        case .sleepDisplays: "Screen Off"
        case .lock: "Lock"
        }
    }

    var symbol: String {
        switch self {
        case .timer: "timer"
        case .system: "gauge.with.dots.needle.50percent"
        case .screen: "viewfinder"
        case .controls: "switch.2"
        case .files: "tray.full"
        case .claudeCode: ClaudeMark.standIn
        case .github: GitHubMark.standIn
        case .notifications: "bell"
        case .disks: "internaldrive"
        case .network: "network"
        case .battery: "battery.75percent"
        case .miniPC: "server.rack"
        case .windows: "rectangle.split.2x2"
        case .displays: "sun.max"
        case .keepAwake: "mug"
        case .explain: "text.magnifyingglass"
        case .menus: "filemenu.and.selection"
        case .music: "music.note"
        case .clipboard: "doc.on.clipboard"
        case .askClaude: "sparkles"
        case .dictate: "mic"
        case .copyText: "text.viewfinder"
        case .askArea: "rectangle.dashed.and.paperclip"
        case .convert: "arrow.triangle.2.circlepath"
        case .download: "arrow.down.circle"
        case .pickColor: "eyedropper"
        case .snippets: "text.quote"
        case .darkMode: "circle.lefthalf.filled"
        case .microphone: "mic.slash"
        case .sleepDisplays: "display"
        case .lock: "lock"
        }
    }

    /// For a tool that opens inside the island.
    var page: Island.Page? {
        switch self {
        case .timer: .timer
        case .system: .system
        case .screen: .screen
        case .controls: .controls
        case .music: .music
        case .files: .shelf
        case .claudeCode: .claude
        case .github: .github
        case .notifications: .notifications
        case .download: .download
        case .disks: .disks
        case .network: .network
        case .battery: .battery
        case .miniPC: .miniPC
        case .windows: .windows
        case .displays: .displays
        case .keepAwake: .awake
        default: nil
        }
    }

    /// Hop's own shortcut for the same thing, for those that have one.
    var action: ShortcutAction? {
        switch self {
        case .askClaude: .ask
        case .dictate: .dictate
        case .copyText: .copyText
        case .askArea: .askArea
        case .explain: .explain
        default: nil
        }
    }

    /// What the others' shortcuts are kept under, with the launcher results' (`Bindings`).
    var key: String { Self.keyPrefix + rawValue }
    static let keyPrefix = "island:", openKey = "island:open"

    init?(key: String) {
        guard key.hasPrefix(Self.keyPrefix) else { return nil }
        self.init(rawValue: String(key.dropFirst(Self.keyPrefix.count)))
    }

    static func title(forKey key: String) -> String? {
        key == openKey ? "Open the Island" : IslandTool(key: key)?.title
    }

    /// Everything here that can be given a shortcut of its own.
    static var keys: [String] { [openKey] + allCases.filter { $0.action == nil }.map(\.key) }

    /// Offered in Settings rather than set from the start: anything set works in every
    /// app, so it's taken from whichever app had it.
    static let suggested: [String: Shortcut] = {
        func keys(_ code: Int, _ letter: String) -> Shortcut { .init(keyCode: code, modifiers: Shortcut.control | Shortcut.option, key: letter) }
        return [openKey: keys(34, "I"), timer.key: keys(17, "T"), system.key: keys(1, "S"), disks.key: keys(32, "U"), network.key: keys(31, "O"), battery.key: keys(4, "H"), windows.key: keys(5, "G"), menus.key: keys(3, "F"), music.key: keys(38, "J"), files.key: keys(37, "L"), claudeCode.key: keys(16, "Y"), github.key: keys(12, "Q"), keepAwake.key: keys(40, "K"), clipboard.key: keys(11, "B"),
                convert.key: keys(15, "R"), download.key: keys(13, "W"), pickColor.key: keys(35, "P"), snippets.key: keys(45, "N"), microphone.key: keys(46, "M")]
    }()

    // MARK: As chosen in Settings

    static let orderKey = "island.tools", hiddenKey = "island.toolsHidden", homeKey = "island.home"

    /// Whether there's anything here for it.
    var isAvailable: Bool {
        switch self {
        case .battery: BatteryStats.isThere
        case .miniPC: MiniPCWatcher.address != nil
        case .github: GitHubWatcher.isThere
        case .notifications: NotificationWatcher.isOn
        default: true
        }
    }

    /// All Tools, in your order; `withHidden` for Settings, which shows them all.
    static func chosen(_ defaults: UserDefaults = .standard, withHidden: Bool = false) -> [IslandTool] {
        Island.arranged(allCases.map(\.rawValue), order: defaults.stringArray(forKey: orderKey) ?? [],
                        hidden: withHidden ? [] : defaults.stringArray(forKey: hiddenKey) ?? []).compactMap { IslandTool(rawValue: $0) }.filter(\.isAvailable)
    }

    /// The four on Home.
    static func chosenHome(_ defaults: UserDefaults = .standard) -> [IslandTool] {
        let saved = (defaults.stringArray(forKey: homeKey) ?? []).compactMap { IslandTool(rawValue: $0) }
        return saved.count == home.count && Set(saved).count == home.count ? saved : home
    }

    /// What each tile in All Tools shows under its name.
    static func shortcuts(_ defaults: UserDefaults = .standard) -> [IslandTool: String] {
        let hop = Shortcuts.load(from: defaults), own = Bindings.load(from: defaults)
        return Dictionary(uniqueKeysWithValues: allCases.compactMap { tool in
            (tool.action.map { hop[$0] ?? nil } ?? own.shortcut(for: tool.key)).map { (tool, $0.display) }
        })
    }

    /// What's going on that this is about, so its tile can light up.
    func isOn(_ activities: [Island.Activity]) -> Bool {
        activities.contains { activity in
            switch self {
            case .timer: activity.kind == .focus || activity.kind == .rest
            case .keepAwake, .controls: activity.kind == .awake
            case .music: activity.kind == .music && !activity.isQuiet
            case .files: [.shelf, .convert, .download].contains(activity.kind)
            case .claudeCode: activity.kind == .claude
            case .github: activity.kind == .github
            case .convert: activity.kind == .convert
            case .download: activity.kind == .download
            default: false
            }
        }
    }
}

/// Every tool, as tiles.
struct IslandMenu: View {
    let model: IslandModel
    /// For the page of a tool that's only a place for others.
    var parent: IslandTool?

    private var tools: [IslandTool] { parent.map { parent in model.tools.filter { $0.parent == parent } } ?? IslandTool.top(model.tools) }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Island.cardGap), count: parent == nil ? Island.menuColumns : Island.toolColumns(tools.count)), spacing: Island.cardGap) {
            ForEach(tools) { tool in
                IslandTile(title: tool.title, symbol: tool.symbol, shortcut: model.shortcuts[tool], isOn: tool.isOn(model.activities)) { model.choose(tool) }
                    .contextMenu { Button(model.shortcuts[tool] == nil ? "Set Shortcut\u{2026}" : "Change Shortcut\u{2026}") { model.close(); model.setShortcut(tool) } }
                    .frame(height: Island.tileHeight)
            }
        }
    }
}

struct IslandTile: View {
    let title: String
    let symbol: String
    var shortcut: String?
    var isOn = false
    var hasBack = true
    let act: () -> Void
    @State private var isPointed = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: act) {
            VStack(spacing: 4) {
                IslandSymbol(name: symbol, size: 17).frame(height: 22)
                    .foregroundStyle(isOn || isPointed ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.primary.opacity(0.85)))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(isPointed ? .primary : .secondary)
                if let shortcut {
                    Text(shortcut).font(.system(size: 9.5)).foregroundStyle(.secondary).opacity(0.8).lineLimit(1)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(isPointed ? 0.16 : hasBack ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                if isOn { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.accent.opacity(0.7)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isPointed = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(shortcut ?? "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A button with words on it, filled for the main one.
struct IslandButton: View {
    let title: String
    var isMain = false
    let act: () -> Void
    @State private var isPointed = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: act) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(isMain ? AnyShapeStyle(theme.onAccent) : AnyShapeStyle(.primary))
                .padding(.horizontal, isMain ? 14 : 8)
                .frame(minHeight: 32)
                .frame(maxWidth: isMain ? nil : .infinity)
                .background(isMain ? AnyShapeStyle(theme.accent.opacity(isPointed ? 0.85 : 1)) : AnyShapeStyle(.white.opacity(isPointed ? 0.2 : 0.1)), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { isPointed = $0 }
    }
}

// MARK: Timer

/// Starts a focus session, or shows the one going.
struct IslandTimer: View {
    let model: IslandModel
    @Environment(\.theme) private var theme

    var body: some View {
        if let going = model.activities.first(where: { $0.kind == .focus || $0.kind == .rest }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(going.value ?? "").font(.system(size: 34, weight: .semibold)).monospacedDigit()
                    Text(going.title).foregroundStyle(.secondary).lineLimit(1)
                }
                IslandBar(progress: going.progress ?? 0)
                HStack(spacing: 8) {
                    IslandButton(title: going.kind.ending ?? "End") { model.close(); model.stop(going.kind) }
                    if going.kind == .focus { IslandButton(title: "Take a Break") { model.close(); model.takeBreak() } }
                }
            }
        } else {
            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Focus.length(model.minutes)).font(.system(size: 26, weight: .semibold)).monospacedDigit()
                    Spacer()
                    IslandButton(title: "Start", isMain: true) { model.close(); model.startFocus(model.minutes) }
                }
                MinuteRuler(minutes: Binding(get: { model.minutes }, set: { model.minutes = $0 }))
                HStack(spacing: 8) {
                    ForEach([15, 25, 45, 60], id: \.self) { minutes in
                        IslandButton(title: minutes == 60 ? "1 h" : "\(minutes) min") { model.minutes = minutes }
                    }
                    IslandButton(title: "Break") { model.close(); model.takeBreak() }
                }
            }
        }
    }
}

/// Tick marks to drag under a pointer, five minutes apart.
private struct MinuteRuler: View {
    @Binding var minutes: Int
    /// Where the drag started, and how far between the ticks it is now.
    @State private var start: Int?
    @State private var offset = 0.0
    @Environment(\.theme) private var theme
    private static let spacing = 13.0

    var body: some View {
        Canvas { context, size in
            let middle = size.width / 2
            for value in stride(from: Island.minutes.lowerBound, through: Island.minutes.upperBound, by: 5) {
                let x = middle + (Double(value - minutes) / 5) * Self.spacing + offset
                guard (0...size.width).contains(x) else { continue }
                let isLong = value % 15 == 0
                let height = isLong ? 18.0 : 11
                let tick = Path(roundedRect: CGRect(x: x - 1, y: 2 + (18 - height) / 2, width: 2, height: height), cornerRadius: 1)
                // Fading out to the sides.
                context.fill(tick, with: .color(.white.opacity((isLong ? 0.75 : 0.4) * (1 - abs(x - middle) / middle))))
            }
            context.fill(Path(roundedRect: CGRect(x: middle - 1.5, y: 0, width: 3, height: 22), cornerRadius: 1.5), with: .color(theme.accent))
        }
        .frame(height: 22)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { drag in
                let from = start ?? minutes
                start = from
                let exact = Double(from) - drag.translation.width / Self.spacing * 5
                let next = Island.snapped(exact)
                if next != minutes {
                    minutes = next
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                offset = min(max((Double(next) - exact) / 5, -0.5), 0.5) * Self.spacing
            }
            .onEnded { _ in start = nil; offset = 0 })
        .accessibilityElement()
        .accessibilityLabel("Length")
        .accessibilityValue(Focus.length(minutes))
        .accessibilityAdjustableAction { minutes = Island.snapped(Double(minutes + ($0 == .increment ? 5 : -5))) }
    }
}

struct IslandBar: View {
    let progress: Double
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { space in
            Capsule().fill(.white.opacity(0.16))
            Capsule()
                .fill(theme.gradient.isEmpty ? AnyShapeStyle(theme.accent) : AnyShapeStyle(LinearGradient(colors: theme.gradient, startPoint: .leading, endPoint: .trailing)))
                .frame(width: space.size.width * min(max(progress, 0), 1))
        }
        .frame(height: 5)
    }
}

// MARK: Keep Awake

struct IslandAwake: View {
    let model: IslandModel

    var body: some View {
        let awake = model.activities.first { $0.kind == .awake }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(awake == nil ? "Your Mac can go to sleep" : "Keeping your Mac awake").font(.system(size: 15, weight: .semibold))
                Text(awake?.detail ?? "Pick how long to keep it and its screen on.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach([30, 60, 120, 300], id: \.self) { minutes in
                    IslandButton(title: minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h") { model.keepAwake(minutes) }
                }
                if awake == nil {
                    IslandButton(title: "No Limit") { model.keepAwake(nil) }
                } else {
                    IslandButton(title: "Turn Off", isMain: true) { model.stop(.awake) }
                }
            }
        }
    }
}

// MARK: System

struct IslandSystem: View {
    let model: IslandModel
    @State private var stats = SystemStats()

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                part("Processor", "cpu", stats.processor.map(Self.percent), stats.processor).gridCellColumns(2)
                part("Memory", "memorychip", stats.memory.map(Self.percent), stats.memory).gridCellColumns(2)
                part("Battery", Self.batterySymbol(stats.battery),
                     stats.battery.map { "\($0.percent)%" } ?? "None", stats.battery.map { Double($0.percent) / 100 })
                    .modifier(Leads(to: stats.battery == nil ? nil : .battery, model)).gridCellColumns(2)
            }
            GridRow {
                part("Free Space", "internaldrive", stats.disk.map { "\(Int((Double($0.free) / 1e9).rounded())) GB" }, stats.disk?.share).modifier(Leads(to: .disks, model)).gridCellColumns(3)
                VStack(alignment: .leading, spacing: 4) {
                    Label("Network", systemImage: "network").font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Label(stats.network.map { Island.rate($0.down) } ?? "\u{2013}", systemImage: "arrow.down")
                        Label(stats.network.map { Island.rate($0.up) } ?? "\u{2013}", systemImage: "arrow.up").foregroundStyle(.secondary)
                    }
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .labelStyle(.titleAndIcon)
                    .frame(height: 32)
                }
                .modifier(Box())
                .modifier(Leads(to: .network, model))
                .gridCellColumns(3)
            }
            if model.tools.contains(.miniPC) {
                HStack(spacing: 8) {
                    Image(systemName: IslandTool.miniPC.symbol).foregroundStyle(.secondary)
                    Text("Mini PC").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                .modifier(IslandBox(height: Island.sessionHeight))
                .modifier(Leads(to: .miniPC, model))
                .gridCellColumns(6)
            }
        }
        .task { await stats.watch() }
    }

    private static func batterySymbol(_ battery: SystemStats.Battery?) -> String {
        guard let battery else { return "battery.0percent" }
        return battery.isCharging ? "battery.100percent.bolt" : "battery.\(min(max((battery.percent + 12) / 25, 0), 4) * 25)percent"
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private func part(_ title: String, _ symbol: String, _ value: String?, _ share: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value ?? "\u{2013}").font(.system(size: 18, weight: .semibold)).monospacedDigit()
            IslandBar(progress: share ?? 0)
        }
        .modifier(Box())
        .accessibilityElement(children: .combine)
    }

    /// Click it for the page with the rest.
    private struct Leads: ViewModifier {
        let tool: IslandTool?
        let model: IslandModel
        init(to tool: IslandTool?, _ model: IslandModel) { (self.tool, self.model) = (tool, model) }

        func body(content: Content) -> some View {
            if let tool, model.tools.contains(tool) {
                Button { model.choose(tool) } label: { content.contentShape(Rectangle()) }.buttonStyle(.plain).help("Show \(tool.title)")
                    .contextMenu { Button(model.shortcuts[tool] == nil ? "Set Shortcut\u{2026}" : "Change Shortcut\u{2026}") { model.close(); model.setShortcut(tool) } }
            } else { content }
        }
    }

    private struct Box: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 72)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
