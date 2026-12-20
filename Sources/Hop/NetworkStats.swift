import AppKit
import HopCore
import SystemConfiguration

/// The app a process belongs to, so its helpers count as it.
struct ProcessOwner: Hashable, Sendable {
    let name: String
    /// The app, for its icon.
    let path: String?

    private init(name: String, path: String?) { (self.name, self.path) = (name, path) }

    init?(_ process: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(process, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let full = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        // Steam, say, isn't in a folder named like an app, but macOS knows it as one.
        if !full.contains(".app/"), let app = NSRunningApplication(processIdentifier: process), app.activationPolicy == .regular, let name = app.localizedName {
            self.init(name: name, path: app.bundleURL?.path)
        } else { self.init(path: full) }
    }

    init(path full: String) {
        if let end = full.range(of: ".app/") {
            let app = String(full[..<end.lowerBound]) + ".app"
            self.init(name: URL(filePath: app).deletingPathExtension().lastPathComponent, path: app)
        } else if full.contains("/WebKit.framework/") {
            // Safari's pages, and those other apps show, load through one of macOS's own.
            self.init(name: "Safari and web views", path: nil)
        } else {
            let isSystem = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"].contains(where: full.hasPrefix)
            self.init(name: isSystem ? "macOS" : URL(filePath: full).lastPathComponent, path: nil)
        }
    }

    /// `values` added up by the app each process is part of.
    static func totals<Value>(_ values: [Int32: Value], add: (Value, Value) -> Value) -> [ProcessOwner: Value] {
        values.reduce(into: [:]) { all, item in
            guard let owner = ProcessOwner(item.key) else { return }
            all[owner] = all[owner].map { add($0, item.value) } ?? item.value
        }
    }
}

/// How busy the network is and what's using it, for the island's Network page. Read only
/// while that's showing.
@MainActor @Observable
final class NetworkStats {
    struct Connection: Equatable, Sendable {
        /// "Wi-Fi"
        let name: String
        let address: String?
    }
    struct App: Identifiable, Equatable { let owner: ProcessOwner; let down: Double; let up: Double; var id: ProcessOwner { owner } }
    struct Sample: Equatable { let down: Double; let up: Double }

    /// Nil until it's been looked for; inside, nil when there's none.
    private(set) var connection: Connection??
    private(set) var samples: [Sample] = []
    private(set) var apps: [App]?
    /// Bytes since Hop opened.
    private(set) var total: ProcessUse.Traffic?

    private static var opened: ProcessUse.Traffic?
    /// Where the totals count from.
    static func start() { opened = SystemStats.trafficSoFar().map { .init(down: $0.down, up: $0.up) } }

    func watch() async {
        var last: (ProcessUse.Traffic, ContinuousClock.Instant)?, apps: ([Int32: ProcessUse.Traffic], ContinuousClock.Instant)?, round = 0
        while !Task.isCancelled {
            if let now = SystemStats.trafficSoFar().map({ ProcessUse.Traffic(down: $0.down, up: $0.up) }) {
                let at = ContinuousClock.now
                if let last, now.down >= last.0.down, now.up >= last.0.up {
                    let seconds = (at - last.1) / .seconds(1)
                    if seconds > 0.1 { samples.append(.init(down: Double(now.down - last.0.down) / seconds, up: Double(now.up - last.0.up) / seconds)) }
                    if samples.count > IslandGraph.most { samples.removeFirst(samples.count - IslandGraph.most) }
                }
                last = (now, at)
                if let opened = Self.opened {
                    // Counts start over when Wi-Fi or an adapter comes back.
                    if now.down < opened.down || now.up < opened.up { Self.opened = .init(down: 0, up: 0) }
                    total = .init(down: now.down - Self.opened!.down, up: now.up - Self.opened!.up)
                }
            }
            if round % 5 == 0 { connection = .some(await Task.detached { Self.connected() }.value) }
            if round % 2 == 0, let output = try? await Shell.run("/usr/bin/nettop", ["-n", "-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out", "-t", "external"]) {
                let now = ProcessUse.traffic(nettop: output), at = ContinuousClock.now
                if let before = apps {
                    let rates = ProcessUse.rates(from: before.0, to: now, seconds: (at - before.1) / .seconds(1))
                    self.apps = ProcessOwner.totals(rates) { ($0.down + $1.down, $0.up + $1.up) }
                        .map { App(owner: $0.key, down: $0.value.down, up: $0.value.up) }
                        .filter { $0.down + $0.up >= 500 }
                        .sorted { ($0.down + $0.up, $1.owner.name) > ($1.down + $1.up, $0.owner.name) }
                }
                apps = (now, at)
            }
            round += 1
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The connection in use, and this Mac's address on it.
    private nonisolated static func connected() -> Connection? {
        func state(_ key: String) -> [String: Any]? { SCDynamicStoreCopyValue(nil, key as CFString) as? [String: Any] }
        guard let id = (state("State:/Network/Global/IPv4") ?? state("State:/Network/Global/IPv6"))?["PrimaryInterface"] as? String else { return nil }
        let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        let name = all.first { SCNetworkInterfaceGetBSDName($0) as String? == id }.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? }
        return Connection(name: name ?? (id.hasPrefix("en") ? "Ethernet" : "VPN"), address: (state("State:/Network/Interface/\(id)/IPv4")?["Addresses"] as? [String])?.first)
    }
}

/// macOS's own speed test, against Apple's servers. Carries on if the island closes.
@MainActor @Observable
final class SpeedTest {
    enum State: Equatable { case notYet, running, done(SpeedTestResult), failed }
    static let shared = SpeedTest()
    private(set) var state = State.notYet

    func run() {
        guard state != .running else { return }
        state = .running
        Task {
            let output = try? await Shell.run("/usr/bin/networkQuality", ["-c", "-M", "15"])
            state = output.flatMap(SpeedTestResult.init(json:)).map { .done($0) } ?? .failed
        }
    }
}
