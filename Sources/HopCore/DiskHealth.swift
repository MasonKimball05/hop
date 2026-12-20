import Foundation

/// What a disk says about its own condition (SMART), from `diskutil info -plist`. Which
/// details there are varies by disk; many external ones give none.
public struct DiskHealth: Equatable, Sendable {
    /// "Verified", "Failing", or nil when the disk can't say.
    public var status: String?
    /// Percent of its rated life left.
    public var life: Int?
    /// Celsius.
    public var temperature: Int?

    /// Nil when it doesn't say either way.
    public var isWell: Bool? {
        if life == 0 { return false }
        return status.map { $0 == "Verified" } ?? life.map { _ in true }
    }

    /// Nothing known.
    public init() {}

    public init?(diskutil data: Data) {
        guard let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        status = (info["SMARTStatus"] as? String).flatMap { $0 == "Not Supported" || $0.isEmpty ? nil : $0 }
        let details = info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? { (details[key] as? NSNumber)?.intValue }
        // Can pass 100 on a disk that has outlived its rating.
        life = number("PERCENTAGE_USED").map { max(0, 100 - $0) }
        // In kelvin.
        temperature = number("TEMPERATURE").flatMap { $0 > 200 ? $0 - 273 : nil }
    }
}
