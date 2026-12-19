import CoreAudio

/// Mutes the microphone the Mac is using, for every app.
@MainActor
enum Microphone {
    /// What its level was, for ones that can only be turned down.
    private static var level: (device: AudioDeviceID, volume: Float32)?

    /// Whether it's muted after switching, or nil when this microphone can't be.
    static func toggle() -> Bool? {
        guard let device = current() else { return nil }
        var muted: UInt32 = 0
        if read(device, kAudioDevicePropertyMute, &muted) {
            var next: UInt32 = muted == 0 ? 1 : 0
            if write(device, kAudioDevicePropertyMute, &next) { return next == 1 }
        }
        var volume: Float32 = 0
        guard read(device, kAudioDevicePropertyVolumeScalar, &volume) else { return nil }
        if volume > 0 {
            var none: Float32 = 0
            guard write(device, kAudioDevicePropertyVolumeScalar, &none) else { return nil }
            level = (device, volume)
            return true
        }
        var back = level.flatMap { $0.device == device ? $0.volume : nil } ?? 0.75
        return write(device, kAudioDevicePropertyVolumeScalar, &back) ? false : nil
    }

    private static func current() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T: BitwiseCopyable>(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var address = address(selector), size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(device, &address) else { return false }
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
    }

    private static func write<T: BitwiseCopyable>(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var address = address(selector), settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }
}
