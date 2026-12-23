import CoreGraphics
import Testing
@testable import HopCore

@Suite struct IslandTests {
    /// A 14-inch MacBook Pro's, as macOS gives it.
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let notch = CGRect(x: 663.5, y: 950, width: 185, height: 32)

    @Test func findsTheNotch() {
        let left = CGRect(x: 0, y: 950, width: 663.5, height: 32), right = CGRect(x: 848.5, y: 950, width: 663.5, height: 32)
        #expect(Island.notch(screen: screen, left: left, right: right) == notch)
        #expect(Island.notch(screen: screen, left: nil, right: nil) == nil)
        #expect(Island.notch(screen: screen, left: .zero, right: .zero) == nil)
        // A second screen, placed to the left and higher up.
        let far = Island.notch(screen: screen.offsetBy(dx: -1512, dy: 200), left: left.offsetBy(dx: -1512, dy: 200), right: right.offsetBy(dx: -1512, dy: 200))
        #expect(far == notch.offsetBy(dx: -1512, dy: 200))
    }

    /// Closed, its window can't cover anything in the menu bar but itself.
    @Test func theWindowIsJustTheShapeWhileClosed() {
        // (A point wider than a notch that starts on half a point.)
        #expect(Island.window(Island.size(.rest, notch: notch.size), notch: notch, roomy: false) == CGRect(x: 663, y: 950, width: 186, height: 32))
        let beside = Island.window(Island.size(.beside, notch: notch.size), notch: notch, roomy: false)
        #expect(beside.height == 32 && beside.midX == notch.midX && beside.maxY == 982 && beside.width == 318)
        let open = Island.window(Island.size(.open(.home, cards: 3), notch: notch.size), notch: notch, roomy: true)
        #expect(open.maxY == 982 && open.midX == notch.midX && open.contains(beside))
    }

    @Test func thePointerLiftsItOnlyWhileClosed() {
        #expect(Island.size(.rest, notch: notch.size, lifted: true) == CGSize(width: 221, height: 46))
        #expect(Island.size(.open(.home, cards: 2), notch: notch.size, lifted: true) == Island.size(.open(.home, cards: 2), notch: notch.size))
    }

    @Test func itGrowsWithWhatsInIt() {
        let heights = (0...7).map { Island.size(.open(.home, cards: $0), notch: notch.size).height }
        #expect(zip(heights, heights.dropFirst()).prefix(5).allSatisfy(<))
        #expect(heights[5] == heights[7] && heights[7] < 500)
    }

    @Test func whatShows() {
        let music = Island.Activity(.music, "Song"), focus = Island.Activity(.focus, "Essay", value: "24:10"), other = Island.Activity(.focus, "Other")
        #expect(Island.beside([music, focus, other]) == focus)
        #expect(Island.beside([]) == nil)
        #expect(Island.stage(isOpen: false, message: nil, dictating: false, activities: []) == .rest)
        #expect(Island.stage(isOpen: false, message: nil, dictating: false, activities: [music]) == .beside)
        #expect(Island.stage(isOpen: false, message: CGSize(width: 300, height: 42), dictating: false, activities: [music]) == .message(CGSize(width: 300, height: 42)))
        #expect(Island.stage(isOpen: true, message: .zero, dictating: true, activities: []) == .dictating)
        #expect(Island.stage(isOpen: true, message: .zero, dictating: false, activities: Array(repeating: music, count: 9)) == .open(.home, cards: 5))
        #expect(Island.Activity(.convert, "x", progress: 1.4).progress == 1)
    }

    @Test func fullScreen() {
        let bar = CGRect(x: 0, y: 0, width: 1512, height: 33), window = CGRect(x: 0, y: 33, width: 1512, height: 949), dock = screen
        func isFull(_ bars: [CGRect], _ docks: [CGRect], _ windows: [CGRect], ready: [CGRect] = [], hides: Bool = false) -> Bool {
            Island.isFullScreen(screen, menuBars: bars, fullScreenBars: ready, docks: docks, windows: windows, hidesMenuBar: hides)
        }
        #expect(!isFull([bar], [dock], [window]))
        #expect(isFull([], [dock], [window]))
        // Another display's menu bar doesn't count.
        #expect(isFull([bar.offsetBy(dx: 1512, dy: 0)], [dock], []))
        // Always hiding the menu bar isn't being full screen.
        #expect(!isFull([], [dock], [window], hides: true))
        #expect(isFull([], [dock], [screen], hides: true) && isFull([], [], [window], hides: true))

        // A video in a browser on macOS 27: the menu bar is still there, and the Dock isn't.
        #expect(isFull([bar], [], [window]) && isFull([bar], [], [window], ready: [bar]))
        let halves = [CGRect(x: 0, y: 33, width: 750, height: 949), CGRect(x: 762, y: 33, width: 750, height: 949)]
        #expect(isFull([bar], [], halves) && !isFull([bar], [], [halves[0]]))
        #expect(!isFull([bar], [], []) && !isFull([bar], [], [CGRect(x: 0, y: 33, width: 1512, height: 853)]))
        // With the Dock on another display, only the bar kept ready here tells.
        let away = dock.offsetBy(dx: 1512, dy: 0)
        #expect(!isFull([bar], [away], [window]) && isFull([bar], [away], [window], ready: [bar]))
        // On its way in, the desktop's bars slide off.
        #expect(isFull([bar.offsetBy(dx: -306, dy: 0)], [], [screen]))
    }

    @Test func everyPageFitsUnderTheCamera() {
        for page in [Island.Page.home, .menu, .music, .playlists, .shelf, .claude, .github, .githubItem, .download, .timer, .system, .disks, .network, .battery, .windows, .screen, .controls, .displays, .awake] {
            let size = Island.size(.open(page, cards: 5), notch: notch.size)
            #expect(size.height > 100 && size.height < 500)
        }
        // Only Home has cards.
        let music = Island.Activity(.music, "Song")
        #expect(Island.stage(isOpen: true, message: nil, dictating: false, page: .menu, count: 22, activities: [music]) == .open(.menu, cards: 22))
        // A sixth tool starts a second row, and fills it.
        #expect(Island.toolColumns(5) == 5 && Island.toolColumns(6) == 3 && Island.toolColumns(0) == 1)
        // Room for every tool, inside the window's drawing.
        #expect(Island.size(.open(.menu, cards: 28), notch: notch.size).height + 48 <= 660)
    }

    @Test func thePointerIsOnTheShapeOnly() {
        let size = Island.size(.rest, notch: notch.size, lifted: true)
        #expect(Island.isOn(CGPoint(x: 756, y: 982), size: size, notch: notch)) // pushed against the top
        #expect(Island.isOn(CGPoint(x: 756, y: 937), size: size, notch: notch))
        #expect(!Island.isOn(CGPoint(x: 756, y: 930), size: size, notch: notch))
        #expect(!Island.isOn(CGPoint(x: 880, y: 970), size: size, notch: notch))
        #expect(Island.isOn(CGPoint(x: 756, y: 934), size: size, notch: notch, slack: 3))
    }

    @Test func minutesSnap() {
        #expect(Island.snapped(27.4) == 25 && Island.snapped(27.6) == 30)
        #expect(Island.snapped(-40) == 5 && Island.snapped(900) == 180)
    }

    @Test func busyShare() {
        #expect(abs(Island.busyShare(from: [10, 10, 100, 0], to: [30, 20, 170, 0])! - 0.3) < 0.0001)
        #expect(Island.busyShare(from: [1, 1, 1, 1], to: [1, 1, 1, 1]) == nil)
        // Started over.
        #expect(Island.busyShare(from: [.max, 0, 0, 0], to: [4, 0, 5, 0]) == 0.5)
    }

    @Test func rates() {
        #expect(Island.rate(2_900) == "3 KB/s" && Island.rate(2_940_000) == "2.9 MB/s")
        #expect(Island.rate(999_700) == "1.0 MB/s" && Island.rate(250_000_000) == "250 MB/s" && Island.rate(-5) == "0 KB/s")
    }

    @Test func filesDraggedComeBeforeWhatsOpen() {
        func stage(_ places: Int?, dictating: Bool = false) -> Island.Stage {
            Island.stage(isOpen: true, message: .zero, dictating: dictating, dropping: places, activities: [])
        }
        #expect(stage(0) == .dropping(0) && stage(3) == .dropping(3) && stage(nil) == .open(.home, cards: 0))
        #expect(stage(3, dictating: true) == .dictating)
        let hint = Island.size(.dropping(0), notch: notch.size), one = Island.size(.dropping(1), notch: notch.size), three = Island.size(.dropping(3), notch: notch.size)
        #expect(hint.height < one.height && one.width < three.width && hint.width > notch.width)
    }

    @Test func toolsKeepYourOrder() {
        let all = ["a", "b", "c", "d"]
        #expect(Island.arranged(all, order: [], hidden: []) == all)
        #expect(Island.arranged(all, order: ["d", "c", "b", "a"], hidden: ["c"]) == ["d", "b", "a"])
        // "b" came in an update, and "x" went.
        #expect(Island.arranged(all, order: ["d", "x", "a", "c"], hidden: []) == ["d", "a", "b", "c"])
    }
}
