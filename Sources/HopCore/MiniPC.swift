import Foundation

/// A Linux computer on your network, as it says it's doing over SSH. Looking changes nothing: the
/// one script it runs there reads, and never changes anything.
public struct MiniPC: Equatable, Sendable {
    public struct Process: Equatable, Sendable, Identifiable {
        public let id: Int
        public let user: String, name: String
        /// Percent of one core, so it can be over 100, and of all the memory.
        public let cpu: Double, memory: Double
    }

    public struct Service: Equatable, Sendable, Identifiable {
        /// "ssh", without ".service".
        public let name: String
        public let about: String
        public let hasFailed: Bool
        /// Set up by you, under your own account there.
        public var isYours = false
        public var isRunning = true
        /// Or it crashes and is started again and again, so there's something to stop.
        public var canStop = true
        public var id: String { (isYours ? "yours:" : "") + name }
    }

    public struct Container: Equatable, Sendable, Identifiable {
        public let name: String
        public let image: String
        /// "Up 3 hours (healthy)", in Docker's words.
        public let status: String
        public let isRunning: Bool
        /// Or it's paused, or crashes and is started again and again.
        public var canStop: Bool
        public var id: String { name }
    }

    /// Why there are no containers to show, when it isn't that there are none.
    public enum Docker: Equatable, Sendable { case there, missing, notAllowed }

    public var name = ""
    /// "Ubuntu 26.04 LTS"
    public var system = ""
    /// Seconds.
    public var uptime: Double?
    /// Shares, from 0 to 1.
    public var processor: Double?
    public var cores: Int?
    public var memory: Double?
    public var memoryTotal: Double?
    /// The disk it starts from, in bytes.
    public var diskFree: Double?
    public var diskTotal: Double?
    /// Of the processor, in Celsius.
    public var temperature: Double?
    public var needsRestart = false
    /// The busiest first.
    public var processes: [Process] = []
    /// Failed ones first, then yours.
    public var services: [Service] = []
    public var containers: [Container] = []
    public var docker = Docker.missing
    /// What homebase runs there, if it's there.
    public var homebase: [HomebaseClient.App] = []
    /// By an app's name, for those homebase backs up.
    public var backups: [String: Backup] = [:]
    /// The Hop that's there, "1.10.0", and the commands you've saved in it.
    public var hop: String?
    public var commands: [Command] = []

    public struct Backup: Equatable, Sendable {
        /// Nil for not yet.
        public let lastGood: Date?
        /// What went wrong since.
        public let problem: String?

        /// "Backed up 5 h ago"
        public func words(now: Date = .now) -> String {
            if let problem { return "Backup failed: \(problem)" }
            guard let lastGood else { return "Not backed up yet" }
            let hours = Int(now.timeIntervalSince(lastGood)) / 3600
            return hours < 1 ? "Backed up just now" : hours < 48 ? "Backed up \(hours) h ago" : "Backed up \(hours / 24) days ago"
        }
    }

    public struct Command: Equatable, Sendable, Identifiable, Decodable {
        public let id: String, name: String, text: String
    }

    /// Waiting to be installed, and those of them for security.
    public var updates = 0, securityUpdates = 0

    public var diskUsed: Double? {
        guard let diskFree, let diskTotal, diskTotal > 0 else { return nil }
        return 1 - diskFree / diskTotal
    }

    // MARK: Asking

    /// What's run there, for `sh`. Nothing is ever put into it. It has no single quotes, as
    /// it's sent in a pair of them. Each part is on its own, so one a computer doesn't have
    /// leaves out only itself; `top` looks twice, as its first look has no processor use yet, and
    /// the kernel's own threads, which use no memory of their own, are left out.
    static let script = """
    export LC_ALL=C; exec 2>/dev/null
    echo @@name; uname -n
    echo @@system; . /etc/os-release && echo "$PRETTY_NAME"
    echo @@uptime; cat /proc/uptime
    echo @@cores; nproc
    echo @@stat; head -n 1 /proc/stat
    echo @@processes; HOME=/nonexistent XDG_CONFIG_HOME=/nonexistent top -b -n 2 -d 1 -w 200 | awk "/^top -/ { n++ } n == 2 && \\$5 != 0" | head -n 300
    echo @@stat; head -n 1 /proc/stat
    echo @@memory; head -n 5 /proc/meminfo
    echo @@disk; df -P -B1 / | tail -n 1
    echo @@temperature; for d in /sys/class/hwmon/hwmon*; do echo "$(cat "$d/name") $(cat "$d/temp1_input")"; done
    for d in /sys/class/thermal/thermal_zone*; do echo "$(cat "$d/type") $(cat "$d/temp")"; done
    echo @@restart; [ -e /var/run/reboot-required ] && echo yes
    echo @@services; systemctl list-units --type=service --state=running,failed --plain --no-legend --no-pager
    echo @@own; ls "$HOME/.config/systemd/user"
    echo @@yours; systemctl --user list-units --type=service --all --plain --no-legend --no-pager
    echo @@docker; if command -v docker >/dev/null; then docker ps -a --format "{{.Names}}|{{.State}}|{{.Status}}|{{.Image}}" && echo @@dockerok || echo @@dockerno; fi
    echo @@updates; cat /var/lib/update-notifier/updates-available
    echo @@homebase; command -v curl >/dev/null && curl -s -m 3 http://127.0.0.1:8090/api/status; echo
    echo @@hop; cat /usr/share/hop/hop/version.py
    echo @@commands; cat "$HOME/.local/share/hop/commands.json"; echo
    echo @@end
    """

    /// What `ssh` is given to ask `address`; nil for something that isn't an address.
    public static func arguments(asking address: String) -> [String]? { arguments(running: "exec sh -c '\(script)'", on: address) }

    /// And to hand Hop there some text, which it reads as input: it's never part of a command.
    public static func arguments(sendingTo address: String) -> [String]? { arguments(running: "exec hop receive", on: address) }

    public enum Change: String, Sendable { case start, stop, restart }
    public enum Kind: Sendable { case service, container, homebase }

    /// And to start, stop or restart one of your own services, a container or an app of
    /// homebase's; nil for a name that isn't a plain one. The computer's own services want a
    /// password there, which Hop doesn't handle.
    public static func arguments(_ change: Change, _ kind: Kind, _ name: String, on address: String) -> [String]? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-@")
        guard let first = name.first, first != "-", first != ".", name.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        let command = switch kind {
        case .service: "systemctl --user \(change.rawValue) -- \(name).service"
        case .container: "docker \(change.rawValue) -- \(name)"
        case .homebase: "curl -fsS -m 25 -o /dev/null -X POST -H X-Homebase:1 http://127.0.0.1:8090/api/apps/\(name)/\(change.rawValue)"
        }
        return arguments(running: command, on: address)
    }

    /// And to run a command you've saved there. Only which one is sent, never what to run.
    public static func arguments(running id: String, savedOn address: String) -> [String]? {
        guard isCommand(id) else { return nil }
        return arguments(running: "exec hop run \(id)", on: address)
    }

    // MARK: One clipboard

    /// What it ends with when the Hop there is too old for this, or there's none.
    public static let noClipboard: Int32 = 44

    /// An older Hop would take the word for something else and open its window.
    public static func arguments(sharingClipboardWith address: String) -> [String]? {
        arguments(running: "test -f /usr/share/hop/hop/clip.py || exit \(noClipboard); echo @@ready; exec hop clipboard", on: address)
    }

    public enum Heard: Equatable, Sendable { case ready, text(String) }
    private struct Copied: Codable { let text: String }

    public static func heard(_ line: Data) -> Heard? {
        if line == Data("@@ready".utf8) { return .ready }
        guard let text = (try? JSONDecoder().decode(Copied.self, from: line))?.text, clipboardLine(text) != nil else { return nil }
        return .text(text)
    }

    /// Nil for nothing, and for more than is worth sending each time.
    public static func clipboardLine(_ text: String) -> Data? {
        guard text.unicodeScalars.count <= 100_000, !text.allSatisfy(\.isWhitespace) else { return nil }
        return (try? JSONEncoder().encode(Copied(text: text))).map { $0 + [10] }
    }

    private static func isCommand(_ id: String) -> Bool { id.count == 12 && id.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase } }

    /// And for what one of homebase's apps has said lately.
    public static func arguments(logOf app: String, on address: String) -> [String]? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard let first = app.first, first != "-", first != ".", app.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return arguments(running: "exec curl -fsS -m 10 http://127.0.0.1:8090/api/apps/\(app)/logs", on: address)
    }

    /// homebase's answer to that, a line each with its time; nil if it isn't one.
    public static func log(_ answer: String, timeZone: TimeZone = .current) -> String? {
        struct Line: Decodable { let time: String, text: String }
        guard let lines = try? JSONDecoder().decode([Line]?.self, from: Data(answer.utf8)) else { return answer.trimmingCharacters(in: .whitespacesAndNewlines) == "null" ? "" : nil }
        let clock = DateFormatter()
        (clock.locale, clock.timeZone, clock.dateFormat) = (Locale(identifier: "en_US_POSIX"), timeZone, "HH:mm:ss")
        return lines.map { line in (date(line.time).map { clock.string(from: $0) + "  " } ?? "") + line.text }.joined(separator: "\n")
    }

    /// Go's dates have more digits after the second than Foundation takes, and its own word
    /// for never is the year 1.
    static func date(_ text: String) -> Date? {
        guard let date = ISO8601DateFormatter().date(from: text.replacing(/\.\d+/, with: "")), date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }

    /// Takes a file into Downloads there, whole or not at all, and never over another. It
    /// needs no Hop. The name comes as hexadecimal, so nothing in it is read as anything else.
    static let taking = """
    import os, shutil, subprocess, sys, tempfile
    name = os.path.basename(bytes.fromhex(sys.argv[1]).decode()).lstrip(".") or "File"
    try: folder = subprocess.run(["xdg-user-dir", "DOWNLOAD"], capture_output=True, text=True).stdout.strip()
    except OSError: folder = ""
    # It says the home folder when none is set.
    if folder.rstrip("/") in ("", os.path.expanduser("~")): folder = os.path.expanduser("~/Downloads")
    os.makedirs(folder, exist_ok=True)
    handle, part = tempfile.mkstemp(prefix=".hop-", dir=folder)
    try:
        with os.fdopen(handle, "wb") as file: shutil.copyfileobj(sys.stdin.buffer, file)
        if os.path.getsize(part) != int(sys.argv[2]): sys.exit("It stopped halfway")
        os.chmod(part, 0o644)
        start, end = os.path.splitext(name)
        for n in range(1, 1000):
            path = os.path.join(folder, name if n == 1 else f"{start} {n}{end}")
            try: os.link(part, path); break
            except FileExistsError: pass
        else: sys.exit("There are too many with that name")
        print("@@took")
    finally: os.unlink(part)
    """

    public static func arguments(sendingFile name: String, size: Int, to address: String) -> [String]? {
        // 200 letters can be more than the 255 bytes a name may have there.
        guard !name.isEmpty, !name.contains("/"), name.utf8.count <= 240, size >= 0 else { return nil }
        let hex = name.utf8.map { String(format: "%02x", $0) }.joined()
        return arguments(running: "exec python3 -c '\(taking)' \(hex) \(size)", on: address)
    }

    /// The most Hop there takes at once.
    public static let mostText = 100_000

    /// What went wrong with sending; nil when it got there.
    public static func sendingTrouble(status: Int32, _ answer: String) -> String? {
        if status == 0 { return nil }
        if answer.contains("Hop isn") { return "Hop isn\u{2019}t open on your mini PC" }
        if status == 127 || answer.contains("not found") { return "Hop isn\u{2019}t installed on your mini PC" }
        return "Couldn\u{2019}t send it to your mini PC"
    }

    private static func arguments(running command: String, on address: String) -> [String]? {
        guard let address = cleaned(address) else { return nil }
        // Never asks anything, never adds a computer it doesn't know, and opens nothing else.
        let options = ["BatchMode=yes", "StrictHostKeyChecking=yes", "ConnectTimeout=6", "ServerAliveInterval=5", "ServerAliveCountMax=2",
                       "ClearAllForwardings=yes", "ForwardAgent=no", "ForwardX11=no", "PermitLocalCommand=no", "RemoteCommand=none"]
        return ["-T"] + options.flatMap { ["-o", $0] } + ["--", address, command]
    }

    /// "mason@minipc", "minipc.local", or a name from ~/.ssh/config. Nil for anything `ssh`
    /// could take as something other than where to go.
    public static func cleaned(_ address: String) -> String? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-:")
        guard (1...2).contains(parts.count), parts.allSatisfy({ part in
            !part.isEmpty && !part.hasPrefix("-") && part.unicodeScalars.allSatisfy(allowed.contains)
        }) else { return nil }
        return address
    }

    /// Opens a session in the terminal app that takes ssh links.
    public static func link(to address: String) -> URL? {
        guard let address = cleaned(address) else { return nil }
        let parts = address.split(separator: "@")
        let host = parts.last!.contains(":") ? "[\(parts.last!)]" : String(parts.last!)
        return URL(string: "ssh://" + (parts.count == 2 ? "\(parts[0])@" : "") + host)
    }

    // MARK: Reading the answer

    /// Nil if it isn't a whole one, as when the connection dropped.
    public init?(answer: String) {
        var parts: [String: [String]] = [:], part = "", stats: [[Double]] = [], isWhole = false
        for line in answer.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("@@") {
                part = String(line.dropFirst(2))
                if part == "end" { isWhole = true }
                if part == "dockerok" { docker = .there }
                if part == "dockerno" { docker = .notAllowed }
            } else if part == "stat" {
                stats.append(line.split(separator: " ").dropFirst().compactMap { Double($0) })
            } else { parts[part, default: []].append(line) }
        }
        guard isWhole else { return nil }
        func first(_ part: String) -> String? { parts[part]?.first?.trimmingCharacters(in: .whitespaces) }
        name = first("name") ?? ""
        system = first("system") ?? ""
        uptime = first("uptime")?.split(separator: " ").first.flatMap { Double($0) }
        cores = first("cores").flatMap { Int($0) }
        needsRestart = first("restart") == "yes"
        if stats.count == 2 { processor = Self.busy(from: stats[0], to: stats[1]) }

        let sizes = Dictionary((parts["memory"] ?? []).compactMap { line -> (String, Double)? in
            let words = line.split(separator: " ")
            guard words.count >= 2, let kilobytes = Double(words[1]) else { return nil }
            return (String(words[0].dropLast()), kilobytes * 1024)
        }, uniquingKeysWith: { first, _ in first })
        if let total = sizes["MemTotal"], total > 0 {
            memoryTotal = total
            memory = sizes["MemAvailable"].map { min(max(1 - $0 / total, 0), 1) }
        }
        // Its size, used and free, before the percent and where it is.
        if let disk = first("disk")?.split(separator: " "), disk.count >= 6, let used = Double(disk[disk.count - 4]), let free = Double(disk[disk.count - 3]) {
            // Without what's kept for the system, as df counts its percent.
            (diskFree, diskTotal) = (free, used + free)
        }
        temperature = Self.temperature(parts["temperature"] ?? [])
        processes = Self.processes(parts["processes"] ?? [])
        // An account has dozens that are the desktop's: only the ones you added are news, or failed.
        let own = Set((parts["own"] ?? []).map { $0.trimmingCharacters(in: .whitespaces) })
        let yours = Self.services(parts["yours"] ?? []).filter { $0.hasFailed || own.contains($0.name + ".service") }.map { service in
            var service = service
            service.isYours = true
            return service
        }
        func count(_ words: String) -> Int { (parts["updates"] ?? []).first { $0.contains(words) }?.split(separator: " ").first.flatMap { Int($0) } ?? 0 }
        (updates, securityUpdates) = (count("can be applied immediately"), count("standard security update"))
        struct Status: Decodable { let apps: [HomebaseClient.App] }
        let status = Data((parts["homebase"] ?? []).joined(separator: "\n").utf8)
        homebase = ((try? JSONDecoder().decode(Status.self, from: status))?.apps ?? [])
            .sorted { ($0.isRunning ? 1 : 0, $0.displayName.lowercased()) < ($1.isRunning ? 1 : 0, $1.displayName.lowercased()) }
        // By itself, so another shape of these doesn't take the apps with it.
        struct Extra: Decodable {
            struct Inside: Decodable { let backups: Backups? }
            struct Backups: Decodable { let apps: [String: State]? }
            struct State: Decodable { let last_good: String?, error: String? }
            let extra: Inside?
        }
        backups = ((try? JSONDecoder().decode(Extra.self, from: status))?.extra?.backups?.apps ?? [:]).mapValues {
            Backup(lastGood: $0.last_good.flatMap(Self.date), problem: $0.error.flatMap { $0.isEmpty ? nil : $0 })
        }
        hop = first("hop")?.firstMatch(of: /^VERSION = "([0-9.]+)"$/).map { String($0.1) }
        // The first Hop there that can run one.
        if let hop, Updates.isNewer(hop, than: "1.9.0") {
            commands = ((try? JSONDecoder().decode([Command].self, from: Data((parts["commands"] ?? []).joined(separator: "\n").utf8))) ?? [])
                .filter { Self.isCommand($0.id) }.sorted { $0.name.lowercased() < $1.name.lowercased() }
        }
        services = (yours + Self.services(parts["services"] ?? [])).sorted { ($0.hasFailed ? 0 : 1, $0.isYours ? 0 : 1, $0.name.lowercased()) < ($1.hasFailed ? 0 : 1, $1.isYours ? 0 : 1, $1.name.lowercased()) }
        containers = (parts["docker"] ?? []).compactMap { line in
            let words = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            return words.count == 4 ? Container(name: words[0], image: words[3], status: words[2], isRunning: words[1] == "running", canStop: ["running", "restarting", "paused"].contains(words[1])) : nil
        }.sorted { ($0.isRunning ? 0 : 1, $0.name) < ($1.isRunning ? 0 : 1, $1.name) }
    }

    /// The share of the time between two looks at /proc/stat that it wasn't idle or waiting
    /// for a disk.
    static func busy(from: [Double], to: [Double]) -> Double? {
        guard from.count >= 5, to.count == from.count else { return nil }
        // Guests' time, after the eighth, is in the first two as well.
        let spent = zip(from, to).prefix(8).map { $1 - $0 }, all = spent.reduce(0, +)
        return all > 0 ? min(max(1 - (spent[3] + spent[4]) / all, 0), 1) : nil
    }

    /// The processor's own sensor if there's one, or else whichever is there.
    static func temperature(_ lines: [String]) -> Double? {
        let known = ["coretemp", "k10temp", "zenpower", "x86_pkg_temp", "cpu_thermal", "cpu-thermal", "acpitz"]
        let all = lines.compactMap { line -> (rank: Int, value: Double)? in
            let words = line.split(separator: " ")
            guard words.count == 2, let value = Double(words[1]), (1_000...150_000).contains(value), let rank = known.firstIndex(of: String(words[0])) else { return nil }
            return (rank, value / 1000)
        }
        return all.min { $0.rank < $1.rank }?.value
    }

    /// `top`'s list: PID USER PR NI VIRT RES SHR S %CPU %MEM TIME+ COMMAND
    static func processes(_ lines: [String]) -> [Process] {
        guard let heading = lines.firstIndex(where: { $0.split(separator: " ").first == "PID" }) else { return [] }
        let all: [Process] = lines[(heading + 1)...].compactMap { line in
            let words = line.split(separator: " ", maxSplits: 11)
            guard words.count == 12, let id = Int(words[0]), let cpu = Double(words[8]), let memory = Double(words[9]) else { return nil }
            let name = words[11].trimmingCharacters(in: .whitespaces)
            // Hop's own look isn't news.
            return name == "top" ? nil : Process(id: id, user: words[1].hasSuffix("+") ? words[1].dropLast() + "\u{2026}" : String(words[1]), name: name, cpu: cpu, memory: memory)
        }
        return Array(all.sorted { ($0.cpu, $0.memory) > ($1.cpu, $1.memory) }.prefix(40))
    }

    /// UNIT LOAD ACTIVE SUB DESCRIPTION
    static func services(_ lines: [String]) -> [Service] {
        lines.compactMap { line in
            let words = line.split(separator: " ", maxSplits: 4)
            guard words.count >= 4, words[0].hasSuffix(".service") else { return nil }
            let name = String(words[0].dropLast(".service".count))
            return Service(name: name, about: words.count > 4 ? words[4].trimmingCharacters(in: .whitespaces) : "", hasFailed: words[2] == "failed" || words[3] == "failed", isRunning: words[3] == "running",
                           canStop: ["running", "auto-restart", "auto-restart-queued", "start", "start-pre", "start-post"].contains(String(words[3])))
        }
    }

    // MARK: When it can't be asked

    public enum Trouble: Equatable, Sendable {
        /// Not one `ssh` could go to.
        case badAddress
        /// You haven't connected to it from this Mac yet, so there's no knowing it's the one.
        case unknown
        /// It isn't the computer it was: reinstalled, or another one at its address.
        case changed
        /// It didn't take this Mac's key.
        case refused
        /// Nothing by that name.
        case notFound
        /// It's there, but nothing answers for SSH.
        case noSSH
        /// Off, asleep, or on another network.
        case unreachable
        /// It answered, but not with what Hop asked for.
        case odd
    }

    public static func trouble(_ said: String) -> Trouble {
        func says(_ words: String...) -> Bool { words.contains { said.localizedCaseInsensitiveContains($0) } }
        if says("identification has changed") { return .changed }
        if says("host key verification failed", "host key is known") { return .unknown }
        if says("permission denied", "too many authentication failures") { return .refused }
        if says("could not resolve hostname") { return .notFound }
        if says("connection refused") { return .noSSH }
        if says("timed out", "no route to host", "network is unreachable", "host is down", "connection closed", "connection reset", "timeout, server") { return .unreachable }
        return .odd
    }

    // MARK: Words

    /// "3 days", "5 h 12 min"
    public static func length(_ seconds: Double) -> String {
        let minutes = Int(max(seconds, 0)) / 60, hours = minutes / 60
        if hours >= 48 { return "\(hours / 24) days" }
        if hours >= 1 { return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(minutes % 60) min" }
        return "\(minutes) min"
    }
}
