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
            "PERCENTAGE_USED": 1, "TEMPERATURE": 311]]))
        #expect(disk.status == "Verified" && disk.life == 99 && disk.temperature == 38 && disk.isWell == true)
    }

    @Test func diskThatDoesntSay() throws {
        let disk = try #require(try health(["SMARTStatus": "Not Supported"]))
        #expect(disk.status == nil && disk.isWell == nil)
        #expect(DiskHealth(diskutil: Data("no such disk".utf8)) == nil)
    }

    @Test func wornOutDisk() throws {
        let worn = try #require(try health(["SMARTStatus": "Verified", "SMARTDeviceSpecificKeysMayVaryNotGuaranteed": ["PERCENTAGE_USED": 130]]))
        #expect(worn.life == 0 && worn.isWell == false)
        #expect(try health(["SMARTStatus": "Failing"])?.isWell == false)
    }
}
