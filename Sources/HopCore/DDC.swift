import Foundation

/// DDC/CI, how a Mac asks a monitor for one of its settings and changes it, over the video
/// cable. Only the messages; sending them is `LightHardware`'s.
public enum DDC {
    public static let address: UInt32 = 0x37, offset: UInt32 = 0x51
    public static let brightness: UInt8 = 0x10, contrast: UInt8 = 0x12, volume: UInt8 = 0x62, input: UInt8 = 0x60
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

    // MARK: Which inputs it has

    /// What it's showing: a number for each kind of input, and the most it can be means nothing.
    public static func input(_ bytes: [UInt8]) -> UInt8? {
        guard bytes.count == answerLength, bytes[1] == 0x88, bytes[2] == 0x02, bytes[3] == 0, bytes[4] == input, bytes.dropLast().reduce(0x50, ^) == bytes[10], bytes[9] != 0 else { return nil }
        return bytes[9]
    }

    /// Asks for a piece of the text that says all it can do, from `offset` on.
    public static func capabilities(from offset: Int) -> [UInt8] {
        let offset = UInt16(clamping: offset)
        return checked([0x83, 0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)])
    }

    public static let pieceLength = 38

    /// That piece, empty at the end. Nil if it's garbled or another one.
    public static func piece(_ bytes: [UInt8], from offset: Int) -> [UInt8]? {
        guard bytes.count >= 6, bytes[1] & 0x80 != 0, bytes[2] == 0xE3 else { return nil }
        let length = Int(bytes[1] & 0x7F), end = 2 + length
        guard length >= 3, bytes.count > end, Int(bytes[3]) << 8 | Int(bytes[4]) == offset, bytes[..<end].reduce(0x50, ^) == bytes[end] else { return nil }
        return Array(bytes[5..<end])
    }

    /// From "(prot(monitor)…vcp(02 10 12 60(0F 11 12) …)…)": the ones after 60.
    public static func inputs(in text: String) -> [UInt8] {
        guard let vcp = text.range(of: "vcp", options: .caseInsensitive), let found = text[vcp.upperBound...].firstMatch(of: /(?:^|[\s(])60\s*\(([0-9A-Fa-f\s]*)\)/) else { return [] }
        let codes = found.1.split(whereSeparator: \.isWhitespace)
        // Some leave out the spaces.
        let all = codes.count == 1 && codes[0].count > 2 ? stride(from: 0, to: codes[0].count - 1, by: 2).map { codes[0].dropFirst($0).prefix(2) } : codes
        return all.compactMap { UInt8($0, radix: 16) }.filter { name(ofInput: $0) != nil }
    }

    /// Those with a name everyone gives them; a number would help no one.
    public static func name(ofInput code: UInt8) -> String? {
        switch code {
        case 0x01: "VGA 1"
        case 0x02: "VGA 2"
        case 0x03: "DVI 1"
        case 0x04: "DVI 2"
        case 0x0F: "DisplayPort 1"
        case 0x10: "DisplayPort 2"
        case 0x11: "HDMI 1"
        case 0x12: "HDMI 2"
        case 0x1B: "USB-C"
        default: nil
        }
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
