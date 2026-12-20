import Foundation
import HopCore
import IOKit

/// The battery and what's using it, for the island's Battery page. Read only while that's showing.
@MainActor @Observable
final class BatteryStats {
    struct App: Identifiable, Equatable { let owner: ProcessOwner; let impact: Double; var id: ProcessOwner { owner } }

    private(set) var info: BatteryInfo?
    private(set) var samples: [Double] = []
    private(set) var apps: [App]?
    /// As System Settings has it.
    @ObservationIgnored private var health: Int?

    nonisolated static let isThere = read() != nil

    func watch() async {
        async let apps: Void = watchApps()
        async let health: Void = askHealth()
        while !Task.isCancelled {
            var now = Self.read()
            if let health = self.health { now?.health = health }
            info = now
            if let system = info?.system {
                samples.append(system)
                if samples.count > IslandGraph.most { samples.removeFirst(samples.count - IslandGraph.most) }
            }
            try? await Task.sleep(for: .seconds(2))
        }
        _ = await (apps, health)
    }

    private func askHealth() async {
        guard let output = try? await Shell.run("/usr/sbin/system_profiler", ["SPPowerDataType"]) else { return }
        health = BatteryInfo.health(profiler: output)
        if let health { info?.health = health }
    }

    private func watchApps() async {
        while !Task.isCancelled {
            if let output = try? await Shell.run("/usr/bin/top", ["-l", "2", "-s", "1", "-n", "20", "-o", "power", "-stats", "pid,power,command"]), !Task.isCancelled {
                apps = ProcessOwner.totals(ProcessUse.power(top: output), add: +).map { App(owner: $0.key, impact: $0.value) }
                    .filter { $0.impact >= 1 }.sorted { ($0.impact, $1.owner.name) > ($1.impact, $0.owner.name) }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    nonisolated static func read() -> BatteryInfo? {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0 else { return nil }
        defer { IOObjectRelease(battery) }
        var all: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(battery, &all, nil, 0) == KERN_SUCCESS, let info = all?.takeRetainedValue() as? [String: Any] else { return nil }
        return BatteryInfo(registry: info)
    }
}
