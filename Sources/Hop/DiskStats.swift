import AppKit
import HopCore
import IOKit

/// The disks on this Mac, for the island's Disks page. Read only while that's showing, and
/// off the main thread, as a disk can take a while to wake.
@MainActor @Observable
final class DiskStats {
    struct Disk: Identifiable, Equatable, Sendable {
        let volume: URL
        let name: String
        let format: String?
        let isInternal: Bool
        let canEject: Bool
        let total: Int64
        /// What you could fill, as Finder counts it: with what macOS would clear to make room.
        let available: Int64
        let purgeable: Int64
        /// "disk3s1s1"
        let device: String?
        var id: String { volume.path }
        var used: Double { total > 0 ? 1 - Double(available) / Double(total) : 0 }
    }

    struct Sample: Equatable { var read: Double; var written: Double }

    private(set) var disks: [Disk] = []
    /// By disk, once it's been asked.
    private(set) var health: [Disk.ID: DiskHealth] = [:]
    /// Bytes a second, oldest first.
    private(set) var samples: [Sample] = []
    private var chosen: Disk.ID?
    nonisolated static let mostSamples = 60

    @ObservationIgnored private var last: (id: Disk.ID, read: UInt64, written: UInt64, at: ContinuousClock.Instant)?
    @ObservationIgnored private var asked: Set<Disk.ID> = []

    var disk: Disk? { disks.first { $0.id == chosen } ?? disks.first }

    func choose(_ disk: Disk) {
        guard disk.id != self.disk?.id else { return }
        chosen = disk.id
        samples = []
        last = nil
    }

    /// Until the task is cancelled.
    func watch() async {
        var round = 0
        while !Task.isCancelled {
            if round % 5 == 0 { disks = await Task.detached { Self.find() }.value }
            round += 1
            if let disk {
                await measure(disk)
                if asked.insert(disk.id).inserted { Task { await ask(disk) } }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func measure(_ disk: Disk) async {
        guard let device = disk.device, let now = await Task.detached(operation: { Self.traffic(device) }).value,
              disk.id == self.disk?.id else { return }
        let at = ContinuousClock.now
        if let last, last.id == disk.id, now.read >= last.read, now.written >= last.written {
            let seconds = (at - last.at) / .seconds(1)
            if seconds > 0.1 {
                samples.append(.init(read: Double(now.read - last.read) / seconds, written: Double(now.written - last.written) / seconds))
                if samples.count > Self.mostSamples { samples.removeFirst(samples.count - Self.mostSamples) }
            }
        }
        last = (disk.id, now.read, now.written, at)
    }

    private func ask(_ disk: Disk) async {
        let output = if let device = disk.device { try? await Shell.run("/usr/sbin/diskutil", ["info", "-plist", device]) } else { String?.none }
        health[disk.id] = output.flatMap { DiskHealth(diskutil: Data($0.utf8)) } ?? DiskHealth()
    }

    /// Disks in and plugged into this Mac; not network ones, which can hang when they're away.
    nonisolated static func find() -> [Disk] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeLocalizedFormatDescriptionKey, .volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
                                         .volumeIsLocalKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        return volumes.compactMap { volume in
            guard let values = try? volume.resourceValues(forKeys: keys), values.volumeIsLocal == true, let total = values.volumeTotalCapacity, total > 0 else { return nil }
            let free = Int64(values.volumeAvailableCapacity ?? 0)
            // Zero on formats with nothing to clear.
            let available = max(values.volumeAvailableCapacityForImportantUsage ?? 0, free)
            let isInternal = values.volumeIsInternal == true
            return Disk(volume: volume, name: values.volumeName ?? volume.lastPathComponent, format: values.volumeLocalizedFormatDescription, isInternal: isInternal,
                        canEject: !isInternal && (values.volumeIsEjectable == true || values.volumeIsRemovable == true),
                        total: Int64(total), available: available, purgeable: available - free, device: device(of: volume))
        }
    }

    private nonisolated static func device(of volume: URL) -> String? {
        var info = statfs()
        guard statfs(volume.path, &info) == 0 else { return nil }
        let from = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return from.hasPrefix("/dev/") ? String(from.dropFirst(5)) : nil
    }

    /// Bytes read and written since the disk came up: the whole disk the volume is on.
    nonisolated static func traffic(_ device: String) -> (read: UInt64, written: UInt64)? {
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, device))
        // Up from the volume, through its container, to the drive itself.
        while entry != 0 {
            if IOObjectConformsTo(entry, "IOBlockStorageDriver") != 0 {
                defer { IOObjectRelease(entry) }
                guard let counts = IORegistryEntryCreateCFProperty(entry, "Statistics" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any],
                      let read = counts["Bytes (Read)"] as? NSNumber, let written = counts["Bytes (Write)"] as? NSNumber else { return nil }
                return (read.uint64Value, written.uint64Value)
            }
            var parent: io_registry_entry_t = 0
            let found = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = found == KERN_SUCCESS ? parent : 0
        }
        return nil
    }
}
