import Foundation
import HopCore
import IOKit.ps

/// Says when the battery is getting low. macOS tells it when the level changes, so it does
/// nothing in between.
@MainActor
final class BatteryWatcher {
    static let onKey = "island.lowBattery"
    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }

    /// The percent that's left.
    var isLow: (Int) -> Void = { _ in }
    private var battery = LowBattery()
    private var source: CFRunLoopSource?

    func update(_ isOn: Bool) {
        guard isOn != (source != nil) else { return }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            self.source = nil
            battery = LowBattery()
            return
        }
        // Lives as long as Hop does, like what it points to.
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let watcher = Unmanaged<BatteryWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.look() }
        }, me)?.takeRetainedValue()
        guard let source else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        look()
    }

    private func look() {
        guard let now = SystemStats.readBattery() else { return }
        if battery.isLow(percent: now.percent, isPluggedIn: now.isCharging) { isLow(now.percent) }
    }
}
