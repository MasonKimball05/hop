import CoreGraphics
import Testing
@testable import HopCore

/// The island beside the camera, kept off the menus and icons in the menu bar.
@Suite struct IslandRoomTests {
    private let notch = CGRect(x: 663.5, y: 950, width: 185, height: 32)
    /// Claude's menus, and icons with macOS's arrow for hidden ones first.
    private let crowded: [ClosedRange<Double>] = [10...44, 347...396, 893.5...911.5, 925...949, 1348...1492]

    private func edges(_ stage: Island.Stage, lifted: Bool = false, _ room: Island.Sides) -> ClosedRange<Double> {
        let size = Island.size(stage, notch: notch.size, lifted: lifted, room: room), middle = notch.midX + Island.shift(stage, lifted: lifted, room: room)
        return (middle - size.width / 2)...(middle + size.width / 2)
    }

    @Test func theArrowForHiddenIconsIsNeverCovered() {
        let room = Island.room(beside: notch, taken: crowded)
        #expect(Island.layout(in: room) == .left)
        for lifted in [false, true] {
            #expect(edges(.beside, lifted: lifted, room).upperBound < 893.5)
            #expect(edges(.rest, lifted: lifted, room).upperBound < 893.5)
        }
        #expect(edges(.beside, room) == 563.5...848.5) // still right up to the notch's other side
    }

    @Test func itUsesWhateverIsFree() {
        func layout(_ left: Double, _ right: Double) -> Island.Layout { Island.layout(in: .init(left: left, right: right)) }
        #expect(layout(300, 300) == .split)
        #expect(layout(300, 40) == .left)
        #expect(layout(50, 300) == .right)
        #expect(layout(50, 20) == .symbolLeft)
        #expect(layout(10, 40) == .symbolRight)
        #expect(layout(10, 10) == .none)
        // Never past what's free, with the pointer on it either.
        for left in stride(from: 0.0, through: 140, by: 7) {
            for right in stride(from: 0.0, through: 140, by: 7) {
                let shape = edges(.beside, lifted: true, .init(left: left, right: right))
                #expect(shape.lowerBound >= notch.minX - left - 0.001 && shape.upperBound <= notch.maxX + right + 0.001)
            }
        }
    }

    @Test func menusCanReachPastTheNotch() {
        // A long menu bar carries on at the other side of the camera.
        let room = Island.room(beside: notch, taken: [10...650, 860...900, 1348...1492])
        #expect(Island.layout(in: room) == .none)
        #expect(Island.size(.beside, notch: notch.size, room: room) == notch.size)
    }

    @Test func whenTheIconsCantBeSeenTheirSideIsLeftAlone() {
        #expect(Island.layout(in: Island.room(beside: notch, taken: [])) == .symbolLeft)
        #expect(Island.layout(in: Island.room(beside: notch, taken: [10...655])) == .none)
    }

    @Test func thePointerAndTheWindowFollowTheShape() {
        let room = Island.Sides(left: 300, right: 41), shift = Island.shift(.beside, room: room), size = Island.size(.beside, notch: notch.size, room: room)
        #expect(Island.isOn(CGPoint(x: 570, y: 960), size: size, notch: notch, shift: shift))
        #expect(!Island.isOn(CGPoint(x: 900, y: 960), size: size, notch: notch, shift: shift))
        #expect(Island.window(size, notch: notch, shift: shift, roomy: false).maxX <= 849)
        #expect(Island.shift(.open(.home, cards: 0), room: room) == 0)
    }
}
