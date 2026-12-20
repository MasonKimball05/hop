import Foundation
import HopCore
import IOKit.ps

/// How busy the Mac is, for the island's System page. Read only while that's showing.
@MainActor @Observable
final class SystemStats {
    struct Battery: Equatable { var percent: Int; var isCharging: Bool }

    private(set) var processor: Double?
    private(set) var memory: Double?
    private(set) var battery: Battery?
    private(set) var disk: (free: Int64, share: Double)?
    /// Bytes a second.
    private(set) var network: (down: Double, up: Double)?

    @ObservationIgnored private var ticks: [UInt32]?
    @ObservationIgnored private var traffic: (down: UInt64, up: UInt64, at: ContinuousClock.Instant)?

    /// Reads it again every couple of seconds until the task is cancelled.
    func watch() async {
        // What's since the last reading would be an average of the time it wasn't showing.
        (ticks, traffic) = (nil, nil)
        read()
        try? await Task.sleep(for: .milliseconds(400))
        while !Task.isCancelled {
            read()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func read() {
        if let now = Self.processorTicks() {
            if let before = ticks { processor = Island.busyShare(from: before, to: now) ?? processor }
            ticks = now
        }
        memory = Self.memoryUsed()
        battery = Self.readBattery()
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        if let values = try? URL(filePath: "/System/Volumes/Data").resourceValues(forKeys: keys),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity, total > 0 {
            disk = (free, 1 - Double(free) / Double(total))
        }
        if let now = Self.trafficSoFar() {
            let at = ContinuousClock.now
            if let before = traffic, now.down >= before.down, now.up >= before.up {
                let seconds = (at - before.at) / .seconds(1)
                if seconds > 0.1 { network = (Double(now.down - before.down) / seconds, Double(now.up - before.up) / seconds) }
            }
            traffic = (now.down, now.up, at)
        }
    }

    /// Ticks spent on user, system, idle and nice work since the Mac started.
    private static func processorTicks() -> [UInt32]? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
    }

    /// As Activity Monitor counts it: apps' memory, wired and compressed.
    private static func memoryUsed() -> Double? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let apps = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        let pages = apps + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        return min(1, Double(pages * UInt64(getpagesize())) / Double(ProcessInfo.processInfo.physicalMemory))
    }

    private static func readBattery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = about[kIOPSCurrentCapacityKey] as? Int, let most = about[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
            return Battery(percent: now * 100 / most, isCharging: about[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    /// Bytes in and out over Wi-Fi and Ethernet since they came up. Not VPNs, whose
    /// traffic goes over one of those too.
    private static func trafficSoFar() -> (down: UInt64, up: UInt64)? {
        // The 64-bit counts; getifaddrs has 32-bit ones, which start over every 4 GB.
        var path: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&path, 6, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&path, 6, &buffer, &length, nil, 0) == 0 else { return nil }
        var down: UInt64 = 0, up: UInt64 = 0
        buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil,
                       String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self).hasPrefix("en") {
                        down += message.ifm_data.ifi_ibytes
                        up += message.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (down, up)
    }
}
