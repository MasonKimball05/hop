import CoreGraphics
import Foundation

/// The island: Hop's black shape around the camera notch. Here is where it goes and what
/// it shows; drawing it is the app's.
public enum Island {
    /// Where the notch is on a screen, in the screen's coordinates (which count up), from
    /// the menu bar areas macOS says are left and right of it. Nil without a notch.
    public static func notch(screen: CGRect, left: CGRect?, right: CGRect?) -> CGRect? {
        guard let left, let right, left.height > 0, right.minX - left.maxX > 20 else { return nil }
        return CGRect(x: left.maxX, y: screen.maxY - left.height, width: right.minX - left.maxX, height: left.height)
    }

    public enum Page: Sendable { case home, menu, music, playlists, shelf, claude, github, githubItem, notifications, download, timer, system, disks, network, battery, windows, screen, controls, displays, awake, miniPC }

    public enum Stage: Equatable, Sendable {
        /// Just the notch.
        case rest
        /// Something small on each side of the camera.
        case beside
        /// Something to say that drops out of the notch and goes away, with this much room
        /// under the camera.
        case message(CGSize)
        /// The words as you say them.
        case dictating
        /// Files are being dragged: 0 says they can be dropped here, more is that many places
        /// to drop them, once they're close.
        case dropping(Int)
        /// One of its pages, with this many things on it: Home has a card for each thing
        /// going on, All Tools a tile for each tool.
        case open(Page, cards: Int, headings: Int = 0)

        public var isOpen: Bool { if case .open = self { true } else { false } }
        public var isDropping: Bool { if case .dropping = self { true } else { false } }
    }

    /// More cards than this would reach too far down the screen.
    public static let mostCards = 5
    public static let cardHeight = 56.0, cardGap = 8.0, searchHeight = 42.0, buttonsHeight = 70.0, dictationHeight = 60.0
    /// The All Tools page's tiles.
    public static let menuColumns = 4, tileHeight = 68.0
    public static let disksHeight = 274.0, networkHeight = 324.0, batteryHeight = 328.0, windowsHeight = 240.0, musicHeight = 220.0, miniPCHeight = 340.0, playlistsHeight = 284.0
    /// The Files page's tiles, and how many rows of them fit before it scrolls.
    public static let shelfColumns = 5, shelfRows = 2, fileHeight = 84.0
    public static let sessionHeight = 44.0, sessionHeading = 16.0
    /// The row under the GitHub page's list.
    public static let githubButtons = 32.0
    /// The page about one row of it.
    public static let githubHeading = 58.0, checkHeight = 32.0
    public static func githubChecks(_ count: Int) -> Double { count == 0 ? 60 : min(Double(count) * (checkHeight + 4) - 4, 212) }
    /// The Displays page's sliders, of which there can be more than fit.
    public static func displaysList(_ count: Int) -> Double { Double(min(max(count, 1), mostCards)) * (cardHeight + cardGap) - cardGap }
    /// Left clear under a page. One ending in buttons has to keep it, as a list above them
    /// would take it.
    public static let underPage = 16.0
    /// The Download page with a video's options, or a playlist's and the videos in it.
    public static let downloadHeight = 212.0, downloadListHeight = 330.0
    /// How many tiles fit in a row on a tool's own page. More than five go in rows of three.
    public static func toolColumns(_ count: Int) -> Int { count > 5 ? 3 : max(count, 1) }

    /// The Claude Code page's list: all of it while it's short, then enough to show there's
    /// more to scroll to.
    /// A notification's row: who sent it and when, its title, and a line of what it said.
    public static let notificationHeight = 62.0
    public static func notificationsHeight(_ count: Int) -> Double {
        min(Double(count) * (notificationHeight + 6) - 6, 318)
    }
    public static func sessionsHeight(_ count: Int, headings: Int) -> Double {
        min(Double(count) * (sessionHeight + 6) + Double(headings) * (sessionHeading + 6) - 6, 318)
    }
    /// The places to drop a file.
    public static let dropHeight = 84.0

    /// Full rows it takes to fit `count`, and at least one.
    static func rows(_ count: Int, columns: Int) -> Double { Double(max(1, (count + columns - 1) / columns)) }

    /// Kept clear under the camera before what's inside starts.
    public static let underCamera = 8.0

    /// How much bigger the closed shape gets with the pointer on it: enough to see there's
    /// something there to click.
    public static let lift = CGSize(width: 36, height: 14)

    // MARK: Beside the camera

    /// A width on each side of the notch.
    public struct Sides: Equatable, Sendable {
        public var left: Double, right: Double
        public init(left: Double, right: Double) { (self.left, self.right) = (left, right) }
        /// Nothing in the way.
        public static let open = Sides(left: .infinity, right: .infinity)
    }

    public static let unseen = Sides(left: 54, right: 0)

    /// How much of the menu bar is free on each side, from where the menus and icons in it
    /// are. There's always the clock on the right, so nothing found there means they couldn't
    /// be seen: then that side is left alone, and only a symbol goes on the other.
    public static func room(beside notch: CGRect, taken: [ClosedRange<Double>]) -> Sides {
        let gap = 4.0
        let left = taken.filter { $0.lowerBound < notch.minX }.map(\.upperBound).max()
        let right = taken.filter { $0.lowerBound >= notch.maxX }.map(\.lowerBound).min()
        let free = left.map { max(0, notch.minX - $0 - gap) } ?? .infinity
        guard let right else { return Sides(left: min(free, unseen.left), right: unseen.right) }
        return Sides(left: free, right: max(0, right - notch.maxX - gap))
    }

    /// How what's beside the camera is laid out, so it covers nothing in the menu bar.
    public enum Layout: Sendable {
        /// The symbol on the left of the camera and the value on the right.
        case split
        /// Both on one side, where the other is taken.
        case left, right
        /// Only room for the symbol.
        case symbolLeft, symbolRight
        /// No room at all: it stays in the notch, and opens as ever.
        case none

        public var sides: Sides {
            switch self {
            case .split: Sides(left: 66, right: 66)
            case .left: Sides(left: 100, right: 0)
            case .right: Sides(left: 0, right: 100)
            case .symbolLeft: Sides(left: 36, right: 0)
            case .symbolRight: Sides(left: 0, right: 36)
            case .none: Sides(left: 0, right: 0)
            }
        }
    }

    public static func layout(in room: Sides) -> Layout {
        [.split, .left, .right, .symbolLeft, .symbolRight].first { $0.sides.left <= room.left && $0.sides.right <= room.right } ?? .none
    }

    /// Whether what's beside the camera shows whole there, not only its symbol or nothing.
    public static func fits(in room: Sides) -> Bool { [.split, .left, .right].contains(layout(in: room)) }

    /// The room it takes when it's pulled out: enough to show whole, over the menus on the
    /// left if it has to be. Never over the icons on the right.
    public static func pulledOut(_ room: Sides) -> Sides {
        fits(in: room) ? room : Sides(left: max(room.left, Layout.left.sides.left), right: room.right)
    }

    /// How far the middle of the shape is from the middle of the notch.
    public static func shift(_ stage: Stage, lifted: Bool = false, room: Sides = .open) -> Double {
        let sides = closedSides(stage, lifted: lifted, room: room)
        return (sides.right - sides.left) / 2
    }

    private static func closedSides(_ stage: Stage, lifted: Bool, room: Sides) -> Sides {
        guard stage == .rest || stage == .beside else { return Sides(left: 0, right: 0) }
        var sides = stage == .beside ? layout(in: room).sides : Sides(left: 0, right: 0)
        if lifted {
            sides.left += min(lift.width / 2, max(0, room.left - sides.left))
            sides.right += min(lift.width / 2, max(0, room.right - sides.right))
        }
        return sides
    }

    /// How big the shape is at each stage; `lifted` with the pointer on it.
    public static func size(_ stage: Stage, notch: CGSize, lifted: Bool = false, room: Sides = .open) -> CGSize {
        switch stage {
        case .rest, .beside:
            let sides = closedSides(stage, lifted: lifted, room: room)
            return CGSize(width: notch.width + sides.left + sides.right, height: notch.height + (lifted ? lift.height : 0))
        case .message(let room): return CGSize(width: max(room.width, notch.width + 100), height: notch.height + room.height)
        case .dictating: return CGSize(width: max(420, notch.width + 160), height: notch.height + dictationHeight)
        case .dropping(let places):
            guard places > 0 else { return CGSize(width: notch.width + 70, height: notch.height + 36) }
            return CGSize(width: max(Double(places) * 136 + 24, notch.width + 110), height: notch.height + underCamera + dropHeight + 14)
        case .open(let page, let cards, let headings):
            let shown = Double(min(max(cards, 0), mostCards)), below = underPage
            let inside = switch page {
            case .home: searchHeight + shown * (cardHeight + cardGap) + buttonsHeight
            case .menu: rows(cards, columns: menuColumns) * (tileHeight + cardGap) - cardGap + below
            case .music: musicHeight + below
            case .playlists: playlistsHeight + below
            case .screen, .controls: rows(cards, columns: toolColumns(cards)) * (tileHeight + cardGap) - cardGap + below
            case .shelf: cards == 0 ? 136 + below : min(rows(cards, columns: shelfColumns), Double(shelfRows)) * (fileHeight + cardGap) + 32 + below
            case .claude: cards == 0 ? 96 + below : sessionsHeight(cards, headings: headings) + below
            case .github: (cards == 0 ? 96 : sessionsHeight(cards, headings: headings)) + cardGap + githubButtons + below
            case .githubItem: githubHeading + cardGap + githubChecks(cards) + cardGap + githubButtons + below
            case .notifications: (cards == 0 ? 96 + below : notificationsHeight(cards) + cardGap + githubButtons + below)
            // `headings`: 1 for a video's options, 2 for a playlist's; else `cards` downloads.
            case .download: (headings > 0 ? headings > 1 ? downloadListHeight : downloadHeight
                             : (cards == 0 ? 96 : min(sessionsHeight(cards, headings: 0), 244)) + cardGap + githubButtons) + below
            case .timer: 114 + below
            // One more for the way to the mini PC, once there is one.
            case .system: 2 * 72 + cardGap + (cards > 0 ? cardGap + sessionHeight : 0) + below
            case .miniPC: miniPCHeight + below
            case .disks: disksHeight + below
            case .network: networkHeight + below
            case .battery: batteryHeight + below
            case .windows: windowsHeight + below
            // Then its switches and its saved levels.
            case .displays: displaysList(cards) + 2 * (cardGap + githubButtons) + below
            case .awake: 82 + below
            }
            return CGSize(width: max(450, notch.width + 200), height: notch.height + underCamera + inside)
        }
    }

    /// The window around the shape, hanging from the top of the screen. Exactly the shape
    /// while it's closed, so nothing next to it in the menu bar is covered; `growing` or
    /// open, with room for the spring to go past its size and for the shadow. In whole
    /// points, as macOS would round it to; the shape is centered on the notch, not on this, but
    /// for its `shift`.
    public static func window(_ size: CGSize, notch: CGRect, shift: Double = 0, roomy: Bool) -> CGRect {
        let side = roomy ? 36.0 : 0, below = roomy ? 48.0 : 0
        return CGRect(x: notch.midX + shift - size.width / 2 - side, y: notch.maxY - size.height - below,
                      width: size.width + 2 * side, height: size.height + below).integral
    }

    /// Whether the pointer is on a shape of this size, or within `slack` of it. The very top
    /// row of the screen counts, where a pointer pushed up against the edge is.
    public static func isOn(_ pointer: CGPoint, size: CGSize, notch: CGRect, shift: Double = 0, slack: CGFloat = 0) -> Bool {
        abs(pointer.x - notch.midX - shift) <= size.width / 2 + slack
            && pointer.y >= notch.maxY - size.height - slack && pointer.y <= notch.maxY + 1
    }

    // MARK: What's going on

    public struct Activity: Equatable, Identifiable, Sendable {
        /// In the order they're worth showing beside the camera.
        public enum Kind: Int, Sendable, CaseIterable {
            /// A session or break ran out, and what's next hasn't been chosen.
            case over
            case focus, rest, convert, download, github, music, claude, awake, shelf
        }

        public let kind: Kind
        public var title: String
        public var detail: String?
        /// Short, for beside the camera and the end of its card ("24:10").
        public var value: String?
        /// What it says beside the camera, where `value` alone wouldn't explain itself.
        public var words: String?
        /// 0 to 1.
        public var progress: Double?
        /// Has a card, but takes no room beside the camera: music that's paused, or a kind
        /// turned off there in Settings.
        public var isQuiet = false
        public var id: String

        public init(_ kind: Kind, _ title: String, detail: String? = nil, value: String? = nil, progress: Double? = nil, id: String? = nil) {
            self.kind = kind
            self.title = title
            self.detail = detail
            self.value = value
            self.progress = progress.map { min(max($0, 0), 1) }
            self.id = id ?? "\(kind)"
        }
    }

    /// The one that shows beside the camera: the first of the most pressing kind.
    public static func beside(_ activities: [Activity]) -> Activity? {
        activities.filter { !$0.isQuiet }.enumerated().min { ($0.element.kind.rawValue, $0.offset) < ($1.element.kind.rawValue, $1.offset) }?.element
    }

    /// What it looks like now. `isWaiting`: a choice is still to be made. `count`: how much
    /// there is on a page other than Home. `dropping`: see the stage.
    public static func stage(isOpen: Bool, message: CGSize?, dictating: Bool, dropping: Int? = nil, isWaiting: Bool = false, page: Page = .home,
                             count: Int = 0, headings: Int = 0, activities: [Activity]) -> Stage {
        if dictating { return .dictating }
        if let dropping { return .dropping(dropping) }
        if isOpen { return .open(page, cards: page == .home ? min(activities.count, mostCards) : count, headings: [.claude, .github, .download].contains(page) ? headings : 0) }
        if let message { return .message(message) }
        return activities.allSatisfy(\.isQuiet) && !isWaiting ? .rest : .beside
    }

    // MARK: Pages

    /// `all` in the order it was put in, without what's hidden. What's new since then goes
    /// after the one it follows in `all`.
    public static func arranged(_ all: [String], order: [String], hidden: [String]) -> [String] {
        var out = order.filter(all.contains)
        for (index, item) in all.enumerated() where !out.contains(item) {
            let before = index == 0 ? nil : out.firstIndex(of: all[index - 1])
            out.insert(item, at: before.map { $0 + 1 } ?? 0)
        }
        return out.filter { !hidden.contains($0) }
    }

    /// How long the Timer page can make a session.
    public static let minutes = 5...180

    /// To the nearest five minutes.
    public static func snapped(_ exact: Double) -> Int {
        min(max(Int((exact / 5).rounded()) * 5, minutes.lowerBound), minutes.upperBound)
    }

    /// How much of the time between two counts of user, system, idle and nice ticks was
    /// spent busy. The counts start over when they're full.
    public static func busyShare(from before: [UInt32], to now: [UInt32]) -> Double? {
        guard before.count == 4, now.count == 4 else { return nil }
        let spent = zip(now, before).map { Double($0 &- $1) }, all = spent.reduce(0, +)
        return all > 0 ? 1 - spent[2] / all : nil
    }

    /// "2.9 MB/s"
    public static func rate(_ bytes: Double) -> String {
        let kilobytes = max(bytes, 0) / 1000
        if kilobytes < 999.5 { return "\(Int(kilobytes.rounded())) KB/s" }
        return kilobytes < 99_950 ? String(format: "%.1f MB/s", kilobytes / 1000) : "\(Int((kilobytes / 1000).rounded())) MB/s"
    }

    // MARK: Full screen

    /// Whether an app fills the screen, so the island should get out of its way. Up to
    /// macOS 26 the menu bar's own window is gone then. Since, it stays in the list, but the
    /// Dock's, as big as its display, is gone, and the app's windows reach from the camera
    /// down to the bottom edge. Frames count down from the top, as the window list has them.
    /// - Parameter fullScreenBars: the bar macOS keeps ready above a full screen app.
    /// - Parameter hidesMenuBar: always, so it's gone on the desktop too.
    public static func isFullScreen(_ screen: CGRect, menuBars: [CGRect], fullScreenBars: [CGRect] = [], docks: [CGRect], windows: [CGRect], hidesMenuBar: Bool) -> Bool {
        func isHere(_ bar: CGRect) -> Bool { abs(bar.minX - screen.minX) < 1 && abs(bar.minY - screen.minY) < 1 && abs(bar.width - screen.width) < 1 }
        func covers(_ window: CGRect) -> Bool { window.insetBy(dx: -1, dy: -1).contains(screen) }
        if hidesMenuBar ? windows.contains(where: covers) : !menuBars.contains(where: isHere) { return true }
        guard !docks.contains(where: covers) else { return false }
        // The Dock may be on another display, where it says nothing about this one.
        if !docks.isEmpty, !fullScreenBars.contains(where: isHere) { return false }
        // Two apps can share it, side by side.
        let tall = windows.filter { screen.intersects($0) && $0.minY - screen.minY < 45 && abs($0.maxY - screen.maxY) < 2 }
        guard let left = tall.map(\.minX).min(), let right = tall.map(\.maxX).max() else { return false }
        return left < screen.minX + 2 && right > screen.maxX - 2
    }
}
