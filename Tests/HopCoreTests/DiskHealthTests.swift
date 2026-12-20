import Foundation
import Testing
@testable import HopCore

@Suite struct DiskHealthTests {
    private func health(_ info: [String: Any]) throws -> DiskHealth? {
        DiskHealth(diskutil: try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
    }

    /// Numbers from a MacBook Pro's own disk.
    @Test func internalDisk() throws {
        let disk = try #require(try health(["SMARTStatus": "Verified", "SMARTDeviceSpecificKeysMayVaryNotGuaranteed": [
            "PERCENTAGE_USED": 1, "TEMPERATURE": 311, "DATA_UNITS_WRITTEN_0": 86_344_080, "DATA_UNITS_READ_0": 440_753_138,
            "POWER_CYCLES_0": 207, "POWER_ON_HOURS_0": 1469]]))
        #expect(disk.status == "Verified" && disk.life == 99 && disk.temperature == 38 && disk.powerCycles == 207 && disk.hoursOn == 1469)
        #expect(disk.written == 44_208_168_960_000 && disk.read == 225_665_606_656_000 && disk.hasDetails)
    }

    @Test func diskThatDoesntSay() throws {
        let disk = try #require(try health(["SMARTStatus": "Not Supported"]))
        #expect(disk.status == nil && !disk.hasDetails)
        #expect(DiskHealth(diskutil: Data("no such disk".utf8)) == nil)
    }

    @Test func wornOutDisk() throws {
        #expect(try health(["SMARTDeviceSpecificKeysMayVaryNotGuaranteed": ["PERCENTAGE_USED": 130]])?.life == 0)
    }
}
