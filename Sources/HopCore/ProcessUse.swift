import Foundation

/// What each process is using, as macOS's own command-line tools print it.
public enum ProcessUse {
    public struct Traffic: Equatable, Sendable {
        public var down: UInt64, up: UInt64
        public init(down: UInt64, up: UInt64) { (self.down, self.up) = (down, up) }
    }

    /// `nettop -P -x -J bytes_in,bytes_out`: "Claude Helper.40227,17379341,13906967," a line.
    public static func traffic(nettop text: String) -> [Int32: Traffic] {
        var all: [Int32: Traffic] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count >= 4, let up = UInt64(parts[parts.count - 2]), let down = UInt64(parts[parts.count - 3]) else { continue }
            let name = parts[..<(parts.count - 3)].joined(separator: ",")
            guard let dot = name.lastIndex(of: "."), let process = Int32(name[name.index(after: dot)...]) else { continue }
            all[process] = Traffic(down: down, up: up)
        }
        return all
    }

    /// Bytes a second each has moved since `before`. Ones that are new, or whose count started
    /// over as a connection closed, are left out.
    public static func rates(from before: [Int32: Traffic], to now: [Int32: Traffic], seconds: Double) -> [Int32: (down: Double, up: Double)] {
        guard seconds > 0 else { return [:] }
        return now.reduce(into: [:]) { all, item in
            guard let was = before[item.key], item.value.down >= was.down, item.value.up >= was.up, item.value != was else { return }
            all[item.key] = (Double(item.value.down - was.down) / seconds, Double(item.value.up - was.up) / seconds)
        }
    }

    /// `top -l 2 -stats pid,power,command`: the second reading, as the first has no power yet.
    public static func power(top text: String) -> [Int32: Double] {
        var all: [Int32: Double] = [:], isListing = false
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            if words.first == "PID" { (all, isListing) = ([:], true); continue }
            if line.hasPrefix("Processes:") { isListing = false }
            guard isListing, words.count >= 3, let process = Int32(words[0]), let power = Double(words[1]), words[2] != "top" else { continue }
            all[process] = power
        }
        return all
    }
}

/// What macOS's `networkQuality -c` measured.
public struct SpeedTestResult: Equatable, Sendable {
    /// Bits a second.
    public let down: Double, up: Double
    /// Milliseconds.
    public let delay: Double?

    public init?(json text: String) {
        guard let start = text.firstIndex(of: "{"), let info = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [String: Any],
              let down = (info["dl_throughput"] as? NSNumber)?.doubleValue, let up = (info["ul_throughput"] as? NSNumber)?.doubleValue, down > 0 || up > 0 else { return nil }
        (self.down, self.up) = (down, up)
        delay = (info["base_rtt"] as? NSNumber)?.doubleValue
    }

    /// "14.5 Mbps", "940 Mbps", "2.3 Gbps"
    public static func words(_ bits: Double) -> String {
        let mega = bits / 1e6
        return mega >= 1000 ? String(format: "%.1f Gbps", mega / 1000) : mega < 100 ? String(format: "%.1f Mbps", mega) : "\(Int(mega.rounded())) Mbps"
    }
}

/// The battery, from what it says about itself in the I/O Registry.
public struct BatteryInfo: Equatable, Sendable {
    public var percent: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    public var isFull: Bool
    /// Until it's empty, or full while it's charging; nil while macOS is working it out.
    public var minutes: Int?
    /// Watts going in, or out when it's less than zero.
    public var power: Double?
    /// Watts the whole Mac is using.
    public var system: Double?
    /// Percent of what it held when new.
    public var health: Int?
    public var cycles: Int?

    public init?(registry info: [String: Any]) {
        func number(_ key: String, _ from: [String: Any]) -> Double? { (from[key] as? NSNumber)?.doubleValue }
        guard let now = number("CurrentCapacity", info), let most = number("MaxCapacity", info), most > 0 else { return nil }
        percent = min(100, Int((now / most * 100).rounded()))
        isCharging = info["IsCharging"] as? Bool ?? false
        isPluggedIn = info["ExternalConnected"] as? Bool ?? false
        isFull = info["FullyCharged"] as? Bool ?? false
        let left = number("TimeRemaining", info).map { Int($0) }
        minutes = left.flatMap { (1..<6000).contains($0) && (isCharging || !isPluggedIn) ? $0 : nil }
        // Millivolts and milliamps.
        if let volts = number("Voltage", info), let amps = number("InstantAmperage", info) ?? number("Amperage", info), abs(amps) < 50_000 { power = volts * amps / 1e6 }
        system = number("SystemLoad", info["PowerTelemetryData"] as? [String: Any] ?? [:]).flatMap { $0 > 0 && $0 < 1_000_000 ? $0 / 1000 : nil }
        // In its own record on newer versions of macOS.
        let details = info["BatteryData"] as? [String: Any] ?? [:]
        func either(_ key: String) -> Double? { number(key, details) ?? number(key, info) }
        if let holds = either("NominalChargeCapacity") ?? either("AppleRawMaxCapacity"), let new = either("DesignCapacity"), new > 0, holds > 0 {
            health = min(100, Int((holds / new * 100).rounded()))
        }
        cycles = number("CycleCount", info).map { Int($0) }
    }

    /// The health macOS itself gives, as `system_profiler SPPowerDataType` prints it; it's
    /// steadier than the battery's own numbers.
    public static func health(profiler text: String) -> Int? {
        text.split(separator: "\n").first { $0.contains("Maximum Capacity:") }.flatMap { Int($0.filter(\.isNumber)) }.flatMap { (1...100).contains($0) ? $0 : nil }
    }

    /// "About 3 h 26 min left"
    public var words: String {
        let time = minutes.map { $0 < 60 ? "\($0) min" : $0 % 60 == 0 ? "\($0 / 60) h" : "\($0 / 60) h \($0 % 60) min" }
        if isCharging { return time.map { "Full in about \($0)" } ?? "Charging" }
        if isPluggedIn { return isFull || percent >= 100 ? "Full, and plugged in" : "Plugged in, not charging" }
        return time.map { "About \($0) left" } ?? "On battery"
    }
}
