import Foundation
import Testing
@testable import HopCore

@Suite struct ProcessUseTests {
    @Test func readsNettop() {
        let text = ",bytes_in,bytes_out,\nClaude Helper .40227,1000,200,\nio.tailscale.ip.99182,5,6,\nodd, name.7,1,2,\nnonsense\n"
        let all = ProcessUse.traffic(nettop: text)
        #expect(all == [40227: .init(down: 1000, up: 200), 99182: .init(down: 5, up: 6), 7: .init(down: 1, up: 2)])
        let rates = ProcessUse.rates(from: all, to: [40227: .init(down: 3000, up: 200), 99182: .init(down: 0, up: 6), 7: .init(down: 1, up: 2), 8: .init(down: 9, up: 9)], seconds: 2)
        #expect(rates.count == 1 && rates[40227]?.down == 1000 && rates[40227]?.up == 0)
    }

    @Test func readsTopsSecondReading() {
        let text = "Processes: 9 total\nPID    POWER COMMAND\n1 0.0 a\n\nProcesses: 9 total\nLoad Avg: 1\nPID    POWER COMMAND\n1196   98.6  steam_osx\n9 6.7 top\n40245  3.3   Claude Helper (R\n"
        #expect(ProcessUse.power(top: text) == [1196: 98.6, 40245: 3.3])
    }

    @Test func readsASpeedTest() throws {
        let result = try #require(SpeedTestResult(json: #"{"dl_throughput": 14531959, "ul_throughput": 2300000000, "base_rtt": 91.6}"#))
        #expect(SpeedTestResult.words(result.down) == "14.5 Mbps" && SpeedTestResult.words(result.up) == "2.3 Gbps" && result.delay == 91.6)
        #expect(SpeedTestResult(json: "no network") == nil && SpeedTestResult(json: "{}") == nil)
    }

    @Test func readsTheBattery() throws {
        var info: [String: Any] = ["CurrentCapacity": 73, "MaxCapacity": 100, "IsCharging": false, "ExternalConnected": false, "TimeRemaining": 206, "Voltage": 12000,
                                   "InstantAmperage": -750, "CycleCount": 308, "PowerTelemetryData": ["SystemLoad": 10440], "BatteryData": ["DesignCapacity": 6249, "NominalChargeCapacity": 5734]]
        let battery = try #require(BatteryInfo(registry: info))
        #expect(battery.percent == 73 && battery.health == 92 && battery.cycles == 308 && battery.power == -9 && battery.system == 10.44)
        #expect(battery.words == "About 3 h 26 min left")
        // While macOS works it out.
        info["TimeRemaining"] = 65535
        #expect(BatteryInfo(registry: info)?.words == "On battery")
        info["ExternalConnected"] = true
        #expect(BatteryInfo(registry: info)?.words == "Plugged in, not charging")
        info["IsCharging"] = true
        info["TimeRemaining"] = 60
        #expect(BatteryInfo(registry: info)?.words == "Full in about 1 h")
        #expect(BatteryInfo(registry: [:]) == nil)
        #expect(BatteryInfo.health(profiler: "  Cycle Count: 308\n  Maximum Capacity: 92%\n") == 92 && BatteryInfo.health(profiler: "None") == nil)
    }
}
