import Foundation

/// DDC/CI, how a Mac asks a monitor for one of its settings and changes it, over the video
/// cable. Only the messages; sending them is `LightHardware`'s.
public enum DDC {
    public static let address: UInt32 = 0x37, offset: UInt32 = 0x51
    public static let brightness: UInt8 = 0x10, contrast: UInt8 = 0x12, volume: UInt8 = 0x62
    public static let answerLength = 11

    /// Changes nothing: the monitor gets an answer ready.
    public static func question(_ code: UInt8) -> [UInt8] { checked([0x82, 0x01, code]) }

    public static func change(_ code: UInt8, to value: Int) -> [UInt8] {
        let value = UInt16(clamping: value)
        return checked([0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    /// What it's at, and the most it goes to. Nil for an answer that's garbled, about
    /// something else, or that it doesn't have this setting.
    public static func answer(_ bytes: [UInt8], about code: UInt8) -> (now: Int, most: Int)? {
        guard bytes.count == answerLength, bytes[1] == 0x88, bytes[2] == 0x02, bytes[3] == 0, bytes[4] == code,
              bytes.dropLast().reduce(0x50, ^) == bytes[10] else { return nil }
        let most = Int(bytes[6]) << 8 | Int(bytes[7]), now = Int(bytes[8]) << 8 | Int(bytes[9])
        return most > 0 && now <= most ? (now, most) : nil
    }

    /// It answered that it doesn't have this setting, so there's no use asking again.
    public static func refuses(_ bytes: [UInt8], _ code: UInt8) -> Bool {
        bytes.count == answerLength && bytes[2] == 0x02 && bytes[3] != 0 && bytes[4] == code && bytes.dropLast().reduce(0x50, ^) == bytes[10]
    }

    private static func checked(_ bytes: [UInt8]) -> [UInt8] { bytes + [bytes.reduce(0x6E ^ 0x51, ^)] }

    /// Who made a monitor and which it is, as in the description it sends, to tell which of
    /// macOS's displays it is.
    public struct Identity: Equatable, Sendable {
        public let vendor, model, serial: UInt32
        public init(vendor: UInt32, model: UInt32, serial: UInt32) { (self.vendor, self.model, self.serial) = (vendor, model, serial) }

        public init?(edid: Data) {
            let bytes = [UInt8](edid)
            guard bytes.count >= 128, bytes.starts(with: [0, 255, 255, 255, 255, 255, 255, 0]) else { return nil }
            vendor = UInt32(bytes[8]) << 8 | UInt32(bytes[9])
            model = UInt32(bytes[11]) << 8 | UInt32(bytes[10])
            serial = (12...15).reversed().reduce(0) { $0 << 8 | UInt32(bytes[$1]) }
        }
    }

    /// Which of `displays` each of `monitors` is, by their places. Two of a kind are told apart
    /// by serial number, and left out if they can't be: it's better than dimming the wrong one.
    public static func pair(_ monitors: [Identity?], with displays: [Identity]) -> [Int: Int] {
        var found: [Int: Int] = [:]
        for (place, display) in displays.enumerated() {
            let same = monitors.indices.filter { monitors[$0] == display }
            let alike = monitors.indices.filter { monitors[$0]?.vendor == display.vendor && monitors[$0]?.model == display.model }
            let twins = displays.count { $0.vendor == display.vendor && $0.model == display.model }
            if same.count == 1, displays.count(where: { $0 == display }) == 1 { found[place] = same[0] } else if alike.count == 1, twins == 1 { found[place] = alike[0] }
        }
        // One of each and it didn't say who it is.
        if found.isEmpty, displays.count == 1, monitors.count == 1, monitors[0] == nil { found[0] = 0 }
        return found
    }
}
