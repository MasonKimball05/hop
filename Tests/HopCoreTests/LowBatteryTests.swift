import Testing
@testable import HopCore

@Suite struct LowBatteryTests {
    private func said(_ steps: [(Int, Bool)]) -> [Int] {
        var battery = LowBattery()
        return steps.filter { battery.isLow(percent: $0.0, isPluggedIn: $0.1) }.map(\.0)
    }

    @Test func onceAtEachLevel() {
        #expect(said((5...30).reversed().map { ($0, false) }) == [20, 10])
        // It can go up a little by itself.
        #expect(said([(21, false), (20, false), (21, false), (20, false)]) == [20])
        // Asleep past both.
        #expect(said([(25, false), (8, false), (7, false)]) == [8])
    }

    @Test func pluggingInStartsOver() {
        #expect(said([(21, false), (20, false), (20, true), (30, true), (30, false), (20, false)]) == [20, 20])
        #expect(said([(15, true), (15, false), (14, false)]) == [])
        #expect(said([(21, true), (20, true), (9, true)]) == [])
    }
}
