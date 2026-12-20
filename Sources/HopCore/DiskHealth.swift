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
    /// Bytes, over the disk's whole life.
    public var written: Int64?
    public var read: Int64?
    public var powerCycles: Int?
    public var hoursOn: Int?

    public var hasDetails: Bool { [life, temperature, powerCycles, hoursOn].contains { $0 != nil } || written != nil || read != nil }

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
        // Units of a thousand 512-byte blocks, as NVMe counts them.
        func bytes(_ key: String) -> Int64? {
            number(key).flatMap { let (bytes, over) = Int64($0).multipliedReportingOverflow(by: 512_000); return over ? nil : bytes }
        }
        written = bytes("DATA_UNITS_WRITTEN_0")
        read = bytes("DATA_UNITS_READ_0")
        powerCycles = number("POWER_CYCLES_0")
        hoursOn = number("POWER_ON_HOURS_0")
    }
}
