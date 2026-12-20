import Testing
@testable import HopCore

@Suite struct SwipeTests {
    private func way(_ steps: [(Double, Double)]) -> [Swipe.Way] {
        var swipe = Swipe()
        return steps.compactMap { swipe.move(x: $0.0, y: $0.1) }
    }

    @Test func goesOneWayOnce() {
        #expect(way(Array(repeating: (6, 0.5), count: 20)) == [.right])
        #expect(way(Array(repeating: (-6, -1), count: 20)) == [.left])
        #expect(way(Array(repeating: (0, 5), count: 20)) == [.down])
        // Back the other way without lifting isn't another.
        #expect(way(Array(repeating: (0, -5), count: 5) + Array(repeating: (9, 0), count: 20)) == [.up])
    }

    @Test func crookedOrTinyIsNotSideways() {
        #expect(way(Array(repeating: (4, 5), count: 10)) == [.down])
        #expect(way([(20, 0)]) == [])
    }

    @Test func eachBeginsAgain() {
        var swipe = Swipe()
        #expect(swipe.move(x: 40, y: 0) == .right)
        swipe.begin()
        #expect(swipe.way == nil && swipe.move(x: -40, y: 0) == .left)
    }
}
