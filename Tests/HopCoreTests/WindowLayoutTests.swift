import CoreGraphics
import Testing
@testable import HopCore

@Suite struct WindowLayoutTests {
    /// A 1440×900 main display whose usable area starts under a 25-point menu bar and
    /// stops above a 75-point Dock, in Accessibility's coordinates.
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 800)
    let window = CGRect(x: 100, y: 100, width: 600, height: 400)

    @Test func halvesAndQuarters() {
        #expect(WindowLayout.leftHalf.frame(in: visible, current: window) == CGRect(x: 0, y: 25, width: 720, height: 800))
        #expect(WindowLayout.rightHalf.frame(in: visible, current: window) == CGRect(x: 720, y: 25, width: 720, height: 800))
        #expect(WindowLayout.topHalf.frame(in: visible, current: window) == CGRect(x: 0, y: 25, width: 1440, height: 400))
        #expect(WindowLayout.bottomHalf.frame(in: visible, current: window) == CGRect(x: 0, y: 425, width: 1440, height: 400))
        #expect(WindowLayout.bottomRight.frame(in: visible, current: window) == CGRect(x: 720, y: 425, width: 720, height: 400))
    }

    @Test func thirdsCoverTheScreen() {
        let left = WindowLayout.leftThird.frame(in: visible, current: window)!
        let middle = WindowLayout.centerThird.frame(in: visible, current: window)!
        let right = WindowLayout.rightThird.frame(in: visible, current: window)!
        #expect(left.minX == 0 && right.maxX == 1440)
        #expect(left.width == 480 && middle.minX == 480 && right.minX == 960)
        #expect(WindowLayout.rightTwoThirds.frame(in: visible, current: window) == CGRect(x: 480, y: 25, width: 960, height: 800))
    }

    @Test func maximizeAndCenter() {
        #expect(WindowLayout.maximize.frame(in: visible, current: window) == visible)
        #expect(WindowLayout.center.frame(in: visible, current: window) == CGRect(x: 420, y: 225, width: 600, height: 400))
        // A window bigger than the screen is shrunk to fit as it's centered.
        let huge = CGRect(x: 0, y: 0, width: 3000, height: 2000)
        #expect(WindowLayout.center.frame(in: visible, current: huge) == visible)
        let almost = WindowLayout.almostMaximize.frame(in: visible, current: window)!
        #expect(almost.width == 1296 && almost.midX == visible.midX)
        #expect(WindowLayout.nextDisplay.frame(in: visible, current: window) == nil)
    }

    @Test func flipsBetweenAppKitAndAccessibility() {
        // AppKit: the main display's usable area starts 75 points up (the Dock).
        let appKit = CGRect(x: 0, y: 75, width: 1440, height: 800)
        #expect(WindowLayout.flip(appKit, mainHeight: 900) == visible)
        #expect(WindowLayout.flip(visible, mainHeight: 900) == appKit)
    }

    @Test func movesToAnotherDisplayKeepingItsPlace() {
        // A 2560×1440 display to the right of the main one.
        let other = CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        let moved = WindowLayout.move(WindowLayout.leftHalf.frame(in: visible, current: window)!, from: visible, to: other)
        #expect(moved == CGRect(x: 1440, y: 0, width: 1280, height: 1415))
        // Never ends up larger than, or outside, the new screen.
        let small = CGRect(x: -800, y: 0, width: 800, height: 600)
        let into = WindowLayout.move(CGRect(x: 0, y: 25, width: 1440, height: 800), from: visible, to: small)
        #expect(small.contains(into))
    }

    @Test func picksTheScreenHoldingMostOfTheWindow() {
        let screens = [visible, CGRect(x: 1440, y: 0, width: 2560, height: 1415)]
        #expect(WindowLayout.screen(holding: CGRect(x: 1300, y: 100, width: 600, height: 400), among: screens) == 1)
        #expect(WindowLayout.screen(holding: window, among: screens) == 0)
        #expect(WindowLayout.screen(holding: CGRect(x: 9000, y: 9000, width: 10, height: 10), among: screens) == 0)
    }
}
