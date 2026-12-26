import AppKit

/// The brightness keys change the monitor the pointer is on, where macOS only ever changes the
/// built-in display. Off until you turn it on; macOS asks for Accessibility for it.
@MainActor
final class BrightnessKeys {
    nonisolated static let key = "displays.keys"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Takes a step on `display`, or says it isn't one of Hop's, so macOS gets the key.
    var press: (_ display: UInt32, _ step: Double) -> Bool = { _, _ in false }
    var pointer: () -> UInt32? = {
        var display: CGDirectDisplayID = 0, count: UInt32 = 0
        guard let place = CGEvent(source: nil)?.location, CGGetDisplaysWithPoint(place, 1, &display, &count) == .success, count > 0 else { return nil }
        return display
    }
    private var tap: Tap?
    /// The key that's down and was taken, so its release is too.
    private var held: Bool?

    /// False when macOS doesn't allow it yet.
    @discardableResult
    func update(_ isOn: Bool) -> Bool {
        guard isOn != (tap != nil) else { return true }
        tap?.stop()
        (tap, held) = (nil, nil)
        guard isOn else { return true }
        guard Paster.isAllowed else { return false }
        tap = Tap { press, isFine in
            DispatchQueue.main.sync { MainActor.assumeIsolated { [weak self] in self?.take(press, isFine: isFine) ?? false } }
        }
        return tap != nil
    }

    /// Every key passes here, on a thread of its own: only the brightness keys wait for Hop.
    private final class Tap: @unchecked Sendable {
        private let take: @Sendable (Press, Bool) -> Bool
        private var port: CFMachPort?
        private let lock = NSLock()
        private var isStopped = false

        init?(_ take: @escaping @Sendable (Press, Bool) -> Bool) {
            self.take = take
            // Only the special keys, and plain ones for the keyboards that send these that way.
            let kinds: CGEventMask = 1 << 14 | 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
            let callback: CGEventTapCallBack = { _, type, event, me in
                let tap = Unmanaged<Tap>.fromOpaque(me!).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    tap.start()
                    return Unmanaged.passUnretained(event)
                }
                guard let press = BrightnessKeys.read(type, event) else { return Unmanaged.passUnretained(event) }
                return tap.take(press, event.flags.contains([.maskShift, .maskAlternate])) ? nil : Unmanaged.passUnretained(event)
            }
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: kinds, callback: callback,
                                               userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
            self.port = port
            // The thread keeps this alive for as long as macOS may call it.
            let thread = Thread { [self] in
                CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, self.port, 0), .commonModes)
                while !lock.withLock({ isStopped }) { CFRunLoopRunInMode(.defaultMode, 1, false) }
                CFMachPortInvalidate(self.port)
            }
            thread.name = "Brightness keys"
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        private func start() { if let port, !lock.withLock({ isStopped }) { CGEvent.tapEnable(tap: port, enable: true) } }

        func stop() {
            lock.withLock { isStopped = true }
            if let port { CGEvent.tapEnable(tap: port, enable: false) }
        }
    }

    struct Press: Equatable { let isUp: Bool, isDown: Bool }

    /// A brightness key, or nil for any other, which goes on untouched.
    nonisolated static func read(_ type: CGEventType, _ event: CGEvent) -> Press? {
        if type == .keyDown || type == .keyUp {
            return switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 144: Press(isUp: true, isDown: type == .keyDown)
            case 145: Press(isUp: false, isDown: type == .keyDown)
            default: nil
            }
        }
        guard type.rawValue == 14, let special = NSEvent(cgEvent: event), special.subtype.rawValue == 8 else { return nil }
        return read(data: special.data1)
    }

    /// Which of the special keys, then whether it's down, packed into one number.
    nonisolated static func read(data: Int) -> Press? {
        let code = data >> 16 & 0xFFFF, state = data >> 8 & 0xFF
        guard code == 2 || code == 3, state == 0x0A || state == 0x0B else { return nil }
        return Press(isUp: code == 2, isDown: state == 0x0A)
    }

    func take(_ press: Press, isFine: Bool) -> Bool {
        guard press.isDown else {
            defer { held = nil }
            return held == press.isUp
        }
        // As far as macOS goes with each press, and with Shift and Option.
        let step = (press.isUp ? 1.0 : -1) / (isFine ? 64 : 16)
        guard let display = pointer(), self.press(display, step) else { held = nil; return false }
        held = press.isUp
        return true
    }
}
