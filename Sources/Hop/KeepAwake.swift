import Foundation
import HopCore
import IOKit.pwr_mgt

/// Keeps the Mac and its screen from going to sleep by themselves. macOS drops it if Hop
/// quits. Closing the lid still sleeps a MacBook.
@MainActor
final class KeepAwake {
    enum Until {
        case stopped
        case date(Date)
        /// While something goes on ("downloads finish").
        case done(String, isOver: @MainActor () -> Bool)
    }

    private(set) var until: Until?
    var changed: () -> Void = {}
    private var assertion = IOPMAssertionID(0)
    private var timer: Timer?

    var isOn: Bool { until != nil }

    /// "until 3:40 PM"
    var summary: String? {
        switch until {
        case nil: nil
        case .stopped: "until you turn it off"
        case .date(let date): "until " + date.formatted(date: .omitted, time: .shortened)
        case .done(let what, _): "until " + what
        }
    }

    /// False when macOS turned it down.
    @discardableResult
    func start(_ until: Until) -> Bool {
        if !isOn {
            guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                              "Hop: Keep Awake" as CFString, &assertion) == kIOReturnSuccess else { return false }
        }
        self.until = until
        timer?.invalidate()
        timer = nil
        switch until {
        case .stopped: break
        case .date, .done:
            // Looked at now and then rather than set for the time, which would be late
            // after the Mac was asleep anyway (the lid, or the Sleep command).
            let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        changed()
        return true
    }

    func check(now: Date = .now) {
        switch until {
        case .date(let date) where now >= date: stop()
        case .done(_, let isOver) where isOver(): stop()
        default: break
        }
    }

    func stop() {
        guard isOn else { return }
        IOPMAssertionRelease(assertion)
        until = nil
        timer?.invalidate()
        timer = nil
        changed()
    }
}
