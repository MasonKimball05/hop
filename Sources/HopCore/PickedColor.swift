import Foundation

/// A colour picked off the screen, in the ways people write one. Parts are sRGB, 0 to 1.
public struct PickedColor: Equatable, Sendable {
    public let red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        func part(_ value: Double) -> Double { min(max(value, 0), 1) }
        (self.red, self.green, self.blue) = (part(red), part(green), part(blue))
    }

    private var bytes: [Int] { [red, green, blue].map { Int(($0 * 255).rounded()) } }

    public var hex: String { "#" + bytes.map { String(format: "%02X", $0) }.joined() }
    public var rgb: String { "rgb(\(bytes.map(String.init).joined(separator: ", ")))" }
    public var swiftUI: String {
        func text(_ value: Double) -> String { String(format: "%.3f", value) }
        return "Color(red: \(text(red)), green: \(text(green)), blue: \(text(blue)))"
    }
    public var hsl: String {
        let high = max(red, green, blue), low = min(red, green, blue), range = high - low
        let light = (high + low) / 2
        guard range > 0 else { return "hsl(0, 0%, \(Int((light * 100).rounded()))%)" }
        let saturation = range / (1 - abs(2 * light - 1))
        var hue = high == red ? (green - blue) / range : high == green ? (blue - red) / range + 2 : (red - green) / range + 4
        if hue < 0 { hue += 6 }
        return "hsl(\(Int((hue * 60).rounded()) % 360), \(Int((saturation * 100).rounded()))%, \(Int((light * 100).rounded()))%)"
    }

    public var formats: [(name: String, text: String)] { [("HEX", hex), ("RGB", rgb), ("HSL", hsl), ("SwiftUI", swiftUI)] }
}
