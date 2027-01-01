import AppKit
import HopCore
import SwiftUI

@MainActor @Observable
final class IslandModel {
    /// Something to say, with buttons: one beside it ("Show"), or a row under it when
    /// there's a choice to make.
    struct Message {
        var text: String
        var symbol: String
        var choices: [FocusNextPanel.Choice] = []
        var asks = false
        /// Whose it is, for taking it down.
        var id: String?

        /// The room it needs under the camera. A long one gets more lines.
        var size: CGSize {
            func measure(_ text: String, _ weight: NSFont.Weight, within width: CGFloat) -> CGSize {
                NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: weight)])
                    .boundingRect(with: CGSize(width: width, height: 200), options: [.usesLineFragmentOrigin, .usesFontLeading]).size
            }
            let words = measure(text, .medium, within: Self.widest)
            let button = asks ? 24 : choices.reduce(0) { $0 + measure($1.title, .semibold, within: 200).width + 34 }
            return CGSize(width: max((words.width + button + 84).rounded(.up), asks ? 530 : 0),
                          height: max(42, words.height.rounded(.up) + 26) + (asks ? 40 : 0))
        }
        static let widest = 460.0
    }

    var notch = CGSize(width: 185, height: 32)
    var stage = Island.Stage.rest
    var isOpen = false
    /// What it's open on; Home each time it's opened.
    var page = Island.Page.home
    /// How long the Timer page is set to.
    var minutes = Focus.defaultMinutes
    /// The pointer is on it.
    var isPointed = false
    /// A little bigger, for the pointer.
    var isLifted = false
    var activities: [Island.Activity] = []
    var message: Message?
    /// A choice that hasn't been made: it's shown for a while, then waits beside the camera.
    var offer: Message?
    /// Put away inside the notch, to see what's in the menu bar, until it's opened or
    /// you start something in Hop.
    var isTucked = false
    /// What's being dictated, while it is.
    var words: DictateAnywhere.Words?

    /// Files being dragged, while they are.
    struct Drop: Equatable {
        var files: [URL]
        var places: [Shelf.Drop]
        var isNear = false
        /// The place they're over.
        var over: Int?
    }
    var drop: Drop?
    /// What All Tools and Home's row have, as chosen in Settings.
    var tools = IslandTool.allCases
    var homeTools = IslandTool.home
    /// Files kept, and Claude Code's sessions.
    var shelf: ShelfStore?
    var claude: ClaudeWatcher?
    var github: GitHubWatcher?
    var notifications: NotificationWatcher?
    var desk: DownloadDesk?
    var displays: DisplayControl?
    var miniPC: MiniPCWatcher?
    @ObservationIgnored var received: (Shelf.Drop, [URL]) -> Void = { _, _ in }

    /// What's playing elsewhere; none in checks that don't need it.
    var player: MediaController?

    @ObservationIgnored var open: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var tuck: () -> Void = {}
    @ObservationIgnored var search: () -> Void = {}
    @ObservationIgnored var go: (Island.Page) -> Void = { _ in }
    /// What each tool's tile in All Tools shows under its name.
    var shortcuts: [IslandTool: String] = [:]
    @ObservationIgnored var setShortcut: (IslandTool) -> Void = { _ in }
    @ObservationIgnored var use: (IslandTool) -> Void = { _ in }
    @ObservationIgnored var startFocus: (Int) -> Void = { _ in }
    @ObservationIgnored var eject: (URL) -> Void = { _ in }
    @ObservationIgnored var cleanUp: () -> Void = {}
    @ObservationIgnored var takeBreak: () -> Void = {}
    /// For this many minutes, or nil until it's turned off.
    @ObservationIgnored var keepAwake: (Int?) -> Void = { _ in }
    @ObservationIgnored var settings: () -> Void = {}
    @ObservationIgnored var finishDictating: () -> Void = {}
    /// A card was clicked, or its button.
    @ObservationIgnored var show: (Island.Activity.Kind) -> Void = { _ in }
    @ObservationIgnored var stop: (Island.Activity.Kind) -> Void = { _ in }
    @ObservationIgnored var dismiss: () -> Void = {}

    func choose(_ tool: IslandTool) {
        if let page = tool.page { return go(page) }
        close()
        use(tool)
    }

    var atRest: [Island.Activity] { (offer.map { [Island.Activity(.over, $0.text)] } ?? []) + activities }

    var wanted: Island.Stage {
        Island.stage(isOpen: isOpen, message: message?.size, dictating: words != nil, dropping: drop.map { $0.isNear ? $0.places.count : 0 },
                     isWaiting: offer != nil && !isTucked, page: page, count: count,
                     headings: headings, activities: isTucked && !isOpen ? [] : activities)
    }
    private var count: Int {
        switch page {
        case .menu: IslandTool.top(tools).count
        case .shelf: shelf?.files.count ?? 0
        case .claude: claude?.sessions.count ?? 0
        case .github: githubGroups.reduce(0) { $0 + $1.rows.count }
        case .githubItem: github?.detail?.checks.count ?? 0
        case .notifications: notifications?.items.count ?? 0
        case .download: desk?.jobs.count ?? 0
        case .screen: tools.count { $0.parent == .screen }
        case .displays: displays?.rows ?? 0
        case .controls: tools.count { $0.parent == .controls }
        case .system: tools.contains(.miniPC) ? 1 : 0
        default: 0
        }
    }
    private var headings: Int {
        switch page {
        case .claude: ClaudeSession.headings(claude?.sessions ?? [])
        // One more for the line that brings back what was dismissed.
        case .github: githubGroups.count + (github?.dismissedCount ?? 0 > 0 ? 1 : 0)
        case .download: desk?.videos.isEmpty != false ? 0 : desk?.isPlaylist == true ? 2 : 1
        default: 0
        }
    }
    private var githubGroups: [GitHubActivity.Group] { github?.groups ?? [] }
    var wantsLift: Bool { isPointed && (wanted == .rest || wanted == .beside) }
    /// What's free on each side of the notch, so it covers nothing in the menu bar.
    var room = Island.Sides.open
    var size: CGSize { Island.size(stage, notch: notch, lifted: isLifted, room: room) }
    var shift: CGFloat { Island.shift(stage, lifted: isLifted, room: room) }
}

/// The shape and what's in it. The top is always plain black, to meet the camera; the
/// theme's colours come in below it.
struct IslandView: View {
    let model: IslandModel
    @AppStorage(Theme.key) private var themeName = Theme.standard.rawValue
    /// Watched so the custom theme's colours show as soon as they change.
    @AppStorage(Theme.customKey) private var customTheme = ""
    private var theme: Theme { Theme(rawValue: themeName) ?? .standard }

    var body: some View {
        let size = model.size, isTall = size.height > model.notch.height + Island.lift.height + 1
        let radius: CGFloat = isTall ? 28 : model.isLifted ? 18 : 10
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
        ZStack(alignment: .top) {
            shape.fill(.black)
            if isTall, !theme.gradient.isEmpty {
                LinearGradient(colors: theme.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(0.3)
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
                    .padding(.top, model.notch.height)
                    .transition(.opacity)
            }
            content
            if model.isLifted {
                // The theme's colour glowing up from the bottom, and along the edge. Inside
                // the shape, so the window needn't cover more of the menu bar.
                let colors = theme.gradient.isEmpty ? [theme.accent, theme.accent] : theme.gradient
                let across = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                ZStack {
                    shape.fill(across).opacity(0.55)
                        .mask(LinearGradient(colors: [.clear, .black], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: .bottom))
                    shape.strokeBorder(across, lineWidth: 2)
                        .mask(LinearGradient(colors: [.clear, .black], startPoint: UnitPoint(x: 0.5, y: 0.2), endPoint: UnitPoint(x: 0.5, y: 0.8)))
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        .contentShape(shape)
        .shadow(color: .black.opacity(model.stage.isOpen ? 0.4 : 0), radius: 16, y: 6)
        .onTapGesture {
            if model.words != nil { model.finishDictating() } else if !model.isOpen, model.message?.asks != true { model.open() }
        }
        .contextMenu {
            // Its pages have menus of their own.
            if !model.isOpen, model.words == nil {
                Button("Open") { model.open() }
                if model.stage != .rest { Button("Tuck Away") { model.tuck() } }
                Button("Island Settings\u{2026}") { model.settings() }
            }
        }
        .offset(x: model.shift)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.theme, theme)
        .environment(\.colorScheme, .dark)
        .symbolRenderingMode(.monochrome)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hop\u{2019}s island")
    }

    @ViewBuilder private var content: some View {
        switch model.stage {
        case .rest: Color.clear
        case .beside:
            let layout = Island.layout(in: model.room)
            if let activity = Island.beside(model.atRest), layout != .none {
                Group {
                    if layout == .split {
                        HStack(spacing: 0) {
                            symbol(of: activity)
                            Spacer()
                            // Up to the camera's edge and no further.
                            value(of: activity).frame(maxWidth: layout.sides.right - (activity.words == nil ? 14 : 8), alignment: .trailing)
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, activity.words == nil ? 14 : 8)
                    } else {
                        // Together at the outer end: what's left over is black beside the black camera.
                        let isLeft = layout == .left || layout == .symbolLeft, isSmall = layout == .symbolLeft || layout == .symbolRight
                        HStack(spacing: 7) {
                            symbol(of: activity)
                            if !isSmall { value(of: activity) }
                        }
                        .padding(isLeft ? .leading : .trailing, isSmall ? 10 : 14)
                        .frame(width: max(layout.sides.left, layout.sides.right), alignment: isLeft ? .leading : .trailing)
                        .frame(maxWidth: .infinity, alignment: isLeft ? .leading : .trailing)
                    }
                }
                .foregroundStyle(theme.accent)
                .frame(height: model.notch.height)
                .transition(.opacity)
            }
        case .message:
            if let message = model.message {
                said(message).transition(Self.arrive)
            }
        case .dictating:
            if let words = model.words {
                DictationView(words: words)
                    .frame(height: Island.dictationHeight - 8)
                    .padding(.top, model.notch.height)
                    .transition(Self.arrive)
            }
        case .dropping(let places): dropping(places > 0).transition(Self.arrive)
        case .open(let page, _, _): self.page(page).id(page).transition(Self.arrive)
        }
    }

    @ViewBuilder private func symbol(of activity: Island.Activity) -> some View {
        if activity.kind == .music, let player = model.player, let media = player.shown, let cover = player.cover(media) {
            IslandCover(image: cover, size: 22)
        } else {
            IslandSymbol(name: activity.kind.symbol, size: 13, weight: .semibold)
        }
    }

    @ViewBuilder private func value(of activity: Island.Activity) -> some View {
        if let value = activity.words ?? activity.value {
            Text(value).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        } else {
            switch activity.kind {
            case .music: MovingBars()
            case .over: Text("Next?").font(.system(size: 12.5, weight: .semibold))
            default: Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative)
            }
        }
    }

    /// Comes out of the notch rather than just appearing.
    private static let arrive = AnyTransition.opacity.combined(with: .scale(scale: 0.92, anchor: .top))

    @ViewBuilder private func dropping(_ isNear: Bool) -> some View {
        Group {
            if isNear, let drop = model.drop {
                HStack(spacing: 8) {
                    ForEach(Array(drop.places.enumerated()), id: \.offset) { index, place in
                        IslandDropPlace(place: place, files: drop.files, isOver: drop.over == index)
                    }
                }
                .frame(height: Island.dropHeight)
                .padding(.horizontal, 12)
                .padding(.top, Island.underCamera)
            } else {
                Label("Drop here", systemImage: "tray.and.arrow.down.fill")
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(theme.accent)
                    .frame(height: 30)
            }
        }
        .padding(.top, model.notch.height)
    }

    private func said(_ message: IslandModel.Message) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                IslandSymbol(name: message.symbol, size: 13).foregroundStyle(theme.accent)
                Text(message.text).fontWeight(.medium).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                if message.asks {
                    Spacer(minLength: 0)
                    Button { model.dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                } else {
                    ForEach(message.choices) { choice in
                        Button { model.dismiss(); choice.run() } label: {
                            Text(choice.title).fontWeight(.semibold).foregroundStyle(theme.accent)
                                .padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if message.asks {
                HStack(spacing: 8) {
                    ForEach(message.choices) { choice in
                        Button { model.dismiss(); choice.run() } label: {
                            Label(choice.title, systemImage: choice.symbol)
                                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(.white.opacity(0.12), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        // The last can name what the session was for; the rest are short.
                        .fixedSize(horizontal: choice.id != message.choices.last?.id, vertical: false)
                        .help(choice.title)
                    }
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 20)
        .frame(height: message.size.height - 4)
        .padding(.top, model.notch.height)
    }

    private var home: some View {
        VStack(spacing: 0) {
            Button { model.close(); model.search() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    Text("Search with Hop")
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 15)
                .frame(height: Island.searchHeight)
                .background(.white.opacity(0.08), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            ForEach(model.activities.prefix(Island.mostCards)) { activity in
                Group {
                    if activity.kind == .music, let player = model.player, let media = player.shown {
                        IslandMusicCard(player: player, media: media) { model.go(.music) }
                    } else {
                        IslandCard(activity: activity, show: { if let page = activity.kind.page { model.go(page) } else { model.close(); model.show(activity.kind) } }, stop: { model.close(); model.stop(activity.kind) })
                    }
                }
                .padding(.top, Island.cardGap)
            }
            HStack(spacing: 6) {
                ForEach(model.homeTools) { tool in
                    IslandTile(title: tool.title, symbol: tool.symbol, isOn: tool.isOn(model.activities), hasBack: false) { model.choose(tool) }
                        .contextMenu { Button(model.shortcuts[tool] == nil ? "Set Shortcut\u{2026}" : "Change Shortcut\u{2026}") { model.close(); model.setShortcut(tool) } }
                }
                IslandTile(title: "All Tools", symbol: "square.grid.2x2", hasBack: false) { model.go(.menu) }
            }
            .frame(height: 56)
            .frame(height: Island.buttonsHeight)
        }
    }

    private func page(_ page: Island.Page) -> some View {
        VStack(spacing: 0) {
            // On either side of the camera.
            HStack(spacing: 6) {
                if page != .home {
                    corner("Back", "chevron.left") { model.go(page.back) }
                    Text(page.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                if let notifications = model.notifications, NotificationWatcher.isOn, page != .notifications {
                    corner(notifications.hasUnseen ? "Notifications, new ones" : "Notifications", notifications.hasUnseen ? "bell.badge" : "bell") { model.go(.notifications) }
                }
                corner("Tuck Away", "chevron.up") { model.tuck() }
                corner("Settings", "gearshape") { model.close(); model.settings() }
            }
            .frame(height: model.notch.height)
            .padding(.horizontal, -4)
            Group {
                switch page {
                case .home: home
                case .menu: IslandMenu(model: model)
                case .music: if let player = model.player { IslandMusic(model: model, player: player) }
                case .playlists: if let player = model.player { IslandPlaylists(model: model, player: player) }
                case .shelf: if let shelf = model.shelf { IslandShelf(model: model, shelf: shelf) }
                case .claude: if let claude = model.claude { IslandClaude(model: model, claude: claude) }
                case .github: if let github = model.github { IslandGitHub(model: model, github: github) }
                case .githubItem: if let github = model.github { IslandGitHubItem(model: model, github: github) }
                case .notifications: if let notifications = model.notifications { IslandNotifications(model: model, watcher: notifications) }
                case .download: if let desk = model.desk { IslandDownload(model: model, desk: desk) }
                case .timer: IslandTimer(model: model)
                case .system: IslandSystem(model: model)
                case .disks: IslandDisks(model: model)
                case .network: IslandNetwork(model: model)
                case .battery: IslandBattery(model: model)
                case .windows: IslandWindows(model: model)
                case .screen: IslandMenu(model: model, parent: .screen)
                case .controls: IslandMenu(model: model, parent: .controls)
                case .displays: if let displays = model.displays { IslandDisplays(displays: displays) }
                case .awake: IslandAwake(model: model)
                case .miniPC: if let miniPC = model.miniPC { IslandMiniPC(model: model, watcher: miniPC) }
                }
            }
            .padding(.top, Island.underCamera)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
    }

    private func corner(_ name: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

extension Island.Page {
    /// Where Back goes.
    var back: Island.Page {
        switch self {
        case .home, .menu, .notifications: .home
        case .playlists: .music
        case .githubItem: .github
        case .download: .shelf
        case .disks, .network, .battery, .miniPC: .system
        case .displays, .awake: .controls
        case .windows: .screen
        default: .menu
        }
    }

    var title: String {
        switch self {
        case .home: "Hop"
        case .menu: "All Tools"
        case .music: "Music"
        case .playlists: "Play"
        case .shelf: "Files"
        case .claude: "Claude Code"
        case .github, .githubItem: "GitHub"
        case .notifications: "Notifications"
        case .download: "Download"
        case .timer: "Timer"
        case .system: "System"
        case .disks: "Disks"
        case .network: "Network"
        case .battery: "Battery"
        case .windows: "Move Window"
        case .screen: "Screen Tools"
        case .controls: "Controls"
        case .displays: "Displays"
        case .awake: "Keep Awake"
        case .miniPC: "Mini PC"
        }
    }
}

private struct IslandCard: View {
    let activity: Island.Activity
    let show: () -> Void
    let stop: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 11) {
            IslandSymbol(name: activity.kind.symbol, size: 14, weight: .medium)
                .foregroundStyle(theme.accent)
                .frame(width: 34, height: 34)
                .background(theme.accent.opacity(0.17), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: activity.progress == nil ? 2 : 7) {
                HStack(spacing: 8) {
                    Text(activity.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    if activity.progress != nil, let more = activity.detail {
                        Text(more).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                }
                if let progress = activity.progress {
                    IslandBar(progress: progress)
                } else if let detail = activity.detail {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let value = activity.value, ![.awake, .claude, .shelf].contains(activity.kind) { Text(value).monospacedDigit().foregroundStyle(.secondary) }
            if let ending = activity.kind.ending {
                Button(action: stop) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(ending)
                .accessibilityLabel(ending)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Island.cardHeight)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: show)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show in Hop", show)
    }
}

/// Little bars that move while something plays. Core Animation moves them, so Hop does no
/// work for them however long they're up.
private struct MovingBars: View {
    @State private var up = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array([0.45, 1, 0.65, 0.85].enumerated()), id: \.offset) { index, height in
                Capsule()
                    .frame(width: 2.5, height: 13)
                    .scaleEffect(y: still ? height : up ? height : 0.25)
                    .animation(still ? nil : .easeInOut(duration: 0.42 + Double(index) * 0.09).repeatForever(), value: up)
            }
        }
        .onAppear { up = true }
        .accessibilityHidden(true)
    }
}

extension Island.Activity.Kind {
    var symbol: String {
        switch self {
        case .over: "checkmark.circle.fill"
        case .focus: "timer"
        case .rest: "cup.and.saucer.fill"
        case .convert: "arrow.triangle.2.circlepath"
        case .download: "arrow.down.circle.fill"
        case .claude: ClaudeMark.standIn
        case .github: GitHubMark.standIn
        case .music: "music.note"
        case .awake: "mug.fill"
        case .shelf: "tray.full.fill"
        }
    }

    /// For one with a page of its own in the island.
    var page: Island.Page? {
        switch self {
        case .music: .music
        case .claude: .claude
        case .github: .github
        case .download: .download
        case .shelf: .shelf
        default: nil
        }
    }

    /// What its card's button does, for those that have one. Files are cancelled on their
    /// page, where there can be several.
    var ending: String? {
        switch self {
        case .focus: "End Focus and Log It"
        case .rest: "End Break"
        case .awake: "Let Mac Sleep"
        default: nil
        }
    }
}
