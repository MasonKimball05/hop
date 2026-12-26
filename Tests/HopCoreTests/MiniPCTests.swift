import Foundation
import Testing
@testable import HopCore

@Suite struct MiniPCTests {
    static let answer = """
    @@name
    minipc
    @@system
    Ubuntu 26.04 LTS
    @@uptime
    273120.55 1080000.11
    @@cores
    4
    @@stat
    cpu  1000 0 500 8000 100 0 0 0 0 0
    @@processes
    top - 10:00:01 up 3 days,  3:52,  1 user,  load average: 0.10, 0.20, 0.30
    Tasks: 210 total,   1 running, 209 sleeping,   0 stopped,   0 zombie
    %Cpu(s): 10.0 us,  5.0 sy,  0.0 ni, 85.0 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st
    MiB Mem :  15800.0 total,   9000.0 free,   3000.0 used,   3800.0 buff/cache
    MiB Swap:   4096.0 total,   4096.0 free,      0.0 used.  12000.0 avail Mem

        PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
       2101 me        20   0 5000000 812000 200000 S 142.0   5.0   3:20.11 Web Content
       2200 mason-k+  20   0 5000000 912000 200000 S   0.0   6.0   0:00.02 Idle
       3999 me        20   0   12000   4000   3000 R   2.0   0.0   0:00.02 top
          1 root      20   0  170000  12000   8000 S   0.0   0.1   0:05.00 systemd
    @@stat
    cpu  1060 0 540 8290 110 0 0 0 0 0
    @@memory
    MemTotal:       16000000 kB
    MemFree:         9000000 kB
    MemAvailable:   12000000 kB
    Buffers:          300000 kB
    Cached:          3000000 kB
    @@disk
    /dev/nvme0n1p2 500000000000 100000000000 300000000000      25% /
    @@temperature
    nvme 38850
    coretemp 51000
    acpitz 27800
    @@restart
    yes
    @@services
    cron.service loaded active running Regular background program processing daemon
    backup.service loaded failed failed Nightly backup
    ssh.service  loaded active running OpenBSD Secure Shell server
    @@own
    default.target.wants
    homebase.service
    @@yours
    homebase.service loaded active running homebase: supervises the apps hosted on this machine
    pipewire.service loaded active running PipeWire Multimedia Service
    @@docker
    old|exited|Exited (0) 2 days ago|alpine
    web|running|Up 3 hours (healthy)|nginx:latest
    @@dockerok
    @@end
    """

    @Test func readsAnAnswer() throws {
        let pc = try #require(MiniPC(answer: "a banner from ssh\n" + Self.answer))
        #expect(pc.name == "minipc" && pc.system == "Ubuntu 26.04 LTS" && pc.cores == 4 && pc.needsRestart)
        #expect(MiniPC.length(try #require(pc.uptime)) == "3 days")
        // 100 of 400 ticks were spent on something.
        #expect(abs(try #require(pc.processor) - 0.25) < 0.001)
        #expect(pc.memory == 0.25 && pc.memoryTotal == 16_384_000_000)
        #expect(pc.diskFree == 300e9 && pc.diskUsed == 0.25)
        #expect(pc.temperature == 51)
        #expect(pc.processes == [.init(id: 2101, user: "me", name: "Web Content", cpu: 142, memory: 5), .init(id: 2200, user: "mason-k\u{2026}", name: "Idle", cpu: 0, memory: 6), .init(id: 1, user: "root", name: "systemd", cpu: 0, memory: 0.1)])
        // Yours comes before the computer's, and the desktop's own is left out.
        #expect(pc.services.map(\.name) == ["backup", "homebase", "cron", "ssh"] && pc.services.map(\.hasFailed) == [true, false, false, false])
        #expect(pc.services.map(\.isYours) == [false, true, false, false])
        #expect(pc.services[0].about == "Nightly backup")
        #expect(pc.docker == .there && pc.containers.map(\.name) == ["web", "old"])
        #expect(pc.containers[0].status == "Up 3 hours (healthy)" && pc.containers[0].isRunning && !pc.containers[1].isRunning)
    }

    @Test func leavesOutWhatIsNotThere() throws {
        let bare = try #require(MiniPC(answer: "@@name\nbox\n@@stat\n@@processes\n@@stat\n@@docker\n@@dockerno\n@@end"))
        #expect(bare.name == "box" && bare.processor == nil && bare.memory == nil && bare.diskUsed == nil && bare.temperature == nil)
        #expect(bare.docker == .notAllowed && bare.processes.isEmpty && !bare.needsRestart)
        #expect(MiniPC(answer: "@@name\nbox\n@@docker\n@@end")?.docker == .missing)
        // The connection dropped halfway.
        #expect(MiniPC(answer: String(Self.answer.prefix(600))) == nil && MiniPC(answer: "") == nil)
    }

    @Test func onlyGoesToAddresses() {
        for good in ["minipc", " me@minipc.local ", "me@192.168.1.20", "me@fe80::1", "my-box_2"] { #expect(MiniPC.arguments(asking: good) != nil, "\(good)") }
        for bad in ["", "-oProxyCommand=x", "me@-oProxyCommand=x", "a b", "me@", "@box", "a@b@c", "box;ls", "box'", "$(ls)"] { #expect(MiniPC.arguments(asking: bad) == nil, "\(bad)") }
        #expect(MiniPC.link(to: "me@minipc")?.absoluteString == "ssh://me@minipc" && MiniPC.link(to: "fe80::1")?.absoluteString == "ssh://[fe80::1]")
        #expect(MiniPC.link(to: "-x") == nil)
    }

    @Test func neverAsksOrTrustsByItself() throws {
        let arguments = try #require(MiniPC.arguments(asking: "me@minipc"))
        #expect(arguments.contains("BatchMode=yes") && arguments.contains("StrictHostKeyChecking=yes"))
        #expect(arguments.suffix(3).first == "--" && arguments[arguments.count - 2] == "me@minipc")
        // It's sent between single quotes.
        #expect(!MiniPC.script.contains("'"))
    }

    @Test func readsHomebaseAndUpdates() throws {
        let more = """
        @@own
        web.service
        @@yours
        web.service loaded inactive dead My site
        dbus.service loaded inactive dead D-Bus
        @@updates

        467 updates can be applied immediately.
        342 of these updates are standard security updates.
        3 additional security updates can be applied with ESM Apps.
        @@homebase
        {"apps":[{"name":"a","title":"A","state":"running","restarts":0},{"name":"b","title":"","state":"crashed","restarts":3,"message":"exited"}]}
        @@end
        """
        let pc = try #require(MiniPC(answer: more))
        #expect(pc.updates == 467 && pc.securityUpdates == 342)
        #expect(pc.homebase.map(\.displayName) == ["b", "A"])
        #expect(pc.services.map(\.name) == ["web"] && pc.services[0].isYours && !pc.services[0].isRunning && !pc.services[0].hasFailed)
        #expect(MiniPC(answer: "@@homebase\n<html>\n@@end")?.homebase.isEmpty == true)
    }

    @Test func stopsWhatKeepsCrashing() throws {
        let pc = try #require(MiniPC(answer: "@@own\nweb.service\n@@yours\nweb.service loaded activating auto-restart Web\n@@docker\ndb|restarting|Restarting (1) 5 seconds ago|postgres\nold|exited|Exited (0) 2 days ago|busybox\n@@dockerok\n@@homebase\n{\"apps\":[{\"name\":\"a\",\"title\":\"\",\"state\":\"backoff\",\"restarts\":4},{\"name\":\"b\",\"title\":\"\",\"state\":\"external\",\"restarts\":0}]}\n@@end"))
        #expect(pc.services.map(\.canStop) == [true] && !pc.services[0].isRunning)
        #expect(pc.containers.map(\.canStop) == [true, false] || pc.containers.map(\.canStop) == [false, true])
        #expect(pc.homebase.first { $0.name == "a" }?.canStop == true && pc.homebase.first { $0.name == "b" }?.canStop == false)
    }

    @Test func changesOnlyPlainNames() {
        #expect(MiniPC.arguments(.restart, .service, "homebase", on: "me@box")?.last == "systemctl --user restart -- homebase.service")
        #expect(MiniPC.arguments(.stop, .container, "web_1", on: "me@box")?.last == "docker stop -- web_1")
        #expect(MiniPC.arguments(.start, .homebase, "web", on: "me@box")?.last?.hasSuffix("/api/apps/web/start") == true)
        for bad in ["", "-x", "..", "a;b", "a b", "$(x)", "a/b", "a'b", "a\nb"] { #expect(MiniPC.arguments(.stop, .container, bad, on: "me@box") == nil, "\(bad)") }
        #expect(MiniPC.arguments(.stop, .container, "web", on: "-x") == nil)
    }

    @Test func tellsWhatIsWrongOnce() throws {
        var news = MiniPCNews(), pc = try #require(MiniPC(answer: Self.answer))
        let start = Date(timeIntervalSince1970: 0)
        // What's already so when Hop starts isn't news.
        #expect(news.look(at: pc, now: start).isEmpty)
        pc.homebase = [.init(name: "web", title: "Web", state: "crashed"), .init(name: "off", title: "Off", state: "stopped")]
        pc.temperature = 95
        #expect(news.look(at: pc, now: start + 60).map(\.text) == ["Web crashed on minipc"])
        #expect(news.look(at: pc, now: start + 120).map(\.id) == ["heat"])
        let bad = pc
        (pc.homebase, pc.temperature) = ([], 50)
        #expect(news.look(at: pc, now: start + 180).isEmpty && news.look(at: bad, now: start + 240).isEmpty)
        #expect(news.look(at: pc, now: start + 5000).isEmpty && news.look(at: bad, now: start + 5060).map(\.id) == ["homebase:web"])
    }

    @Test func sendsTextOnlyAsInput() throws {
        let arguments = try #require(MiniPC.arguments(sendingTo: "me@minipc"))
        #expect(arguments.suffix(3) == ["--", "me@minipc", "exec hop receive"] && arguments.contains("BatchMode=yes"))
        #expect(MiniPC.arguments(sendingTo: "-oProxyCommand=x") == nil)
        #expect(MiniPC.sendingTrouble(status: 0, "") == nil)
        #expect(MiniPC.sendingTrouble(status: 1, "Hop isn\u{2019}t open there")?.contains("open") == true)
        #expect(MiniPC.sendingTrouble(status: 127, "sh: 1: exec: hop: not found")?.contains("installed") == true)
    }

    @Test func saysWhatWentWrong() {
        #expect(MiniPC.trouble("No ED25519 host key is known for minipc and you have requested strict checking.\nHost key verification failed.") == .unknown)
        #expect(MiniPC.trouble("@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @\nHost key verification failed.") == .changed)
        #expect(MiniPC.trouble("me@minipc: Permission denied (publickey,password).") == .refused)
        #expect(MiniPC.trouble("ssh: Could not resolve hostname minipc: nodename nor servname provided") == .notFound)
        #expect(MiniPC.trouble("ssh: connect to host minipc port 22: Connection refused") == .noSSH)
        #expect(MiniPC.trouble("ssh: connect to host minipc port 22: Operation timed out") == .unreachable)
        #expect(MiniPC.trouble("") == .odd)
    }

    @Test func saysHowLong() {
        #expect(MiniPC.length(59) == "0 min" && MiniPC.length(3600) == "1 h" && MiniPC.length(18_720) == "5 h 12 min" && MiniPC.length(47 * 3600) == "47 h")
    }

    @Test func sendsFilesByNameOnly() throws {
        let name = "it\u{2019}s; rm $(x) '1'.txt", arguments = try #require(MiniPC.arguments(sendingFile: name, size: 5, to: "me@box"))
        #expect(!arguments.last!.contains("rm $") && arguments.last!.hasSuffix(" 5"))
        #expect(!MiniPC.taking.contains("'"))
        #expect(MiniPC.arguments(sendingFile: "a/b", size: 1, to: "me@box") == nil && MiniPC.arguments(sendingFile: String(repeating: "\u{2019}", count: 90), size: 1, to: "me@box") == nil)
    }

    /// What runs there, run here in a folder of its own.
    @Test func takesAFileWhole() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        func take(_ name: String, _ text: String, size: Int) throws -> Int32 {
            let process = Process(), typed = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/python3")
            process.arguments = ["-c", MiniPC.taking, name.utf8.map { String(format: "%02x", $0) }.joined(), String(size)]
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            (process.standardInput, process.standardOutput, process.standardError) = (typed, Pipe(), Pipe())
            try process.run()
            try typed.fileHandleForWriting.write(contentsOf: Data(text.utf8))
            try typed.fileHandleForWriting.close()
            process.waitUntilExit()
            return process.terminationStatus
        }
        #expect(try take("a.txt", "one", size: 3) == 0 && take("a.txt", "two", size: 3) == 0 && take("../.b", "x", size: 1) == 0)
        #expect(try take("half.txt", "on", size: 3) != 0)
        let folder = home.appendingPathComponent("Downloads")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["a 2.txt", "a.txt", "b"])
        #expect(try String(contentsOf: folder.appendingPathComponent("a.txt"), encoding: .utf8) == "one")
    }

    @Test func logsBackupsAndCommands() throws {
        let zone = try #require(TimeZone(identifier: "UTC"))
        #expect(MiniPC.log(#"[{"seq":1,"time":"2026-12-26T03:30:00.123456789Z","stream":"out","text":"hello"},{"seq":2,"time":"2026-12-26T03:30:01Z","stream":"err","text":"oh"}]"#, timeZone: zone) == "03:30:00  hello\n03:30:01  oh")
        #expect(MiniPC.log("null") == "" && MiniPC.log("<html>") == nil)
        #expect(MiniPC.arguments(logOf: "web-1.x", on: "me@box")?.last?.contains("/api/apps/web-1.x/logs") == true)
        #expect(["", "../x", "a b", "a;b", "-a"].allSatisfy { MiniPC.arguments(logOf: $0, on: "me@box") == nil })
        #expect(MiniPC.arguments(running: "0123456789ab", savedOn: "me@box")?.last?.hasSuffix("hop run 0123456789ab") == true)
        #expect(["", "echo hi", "0123456789AB", "0123456789a;"].allSatisfy { MiniPC.arguments(running: $0, savedOn: "me@box") == nil })

        let apps = #"{"apps":[{"name":"a","title":"A","state":"running","restarts":0}],"extra":{"backups":{"apps":{"a":{"last_good":"2026-12-26T03:30:00.5-06:00","error":"disk full"},"b":{"last_good":"0001-01-01T00:00:00Z"}}}}}"#
        func pc(_ hop: String) throws -> MiniPC {
            let commands = #"[{"id":"0123456789ab","name":"b","text":"true"},{"id":"ffffffffffff","name":"A","text":"x"},{"id":"rm -rf","name":"c","text":"x"}]"#
            let parts = "@@homebase\n\(apps)\n@@hop\nVERSION = \"\(hop)\"\n@@commands\n\(commands)\n@@end"
            return try #require(MiniPC(answer: Self.answer.replacing("@@end", with: parts)))
        }
        let new = try pc("1.10.0")
        #expect(new.homebase.map(\.name) == ["a"] && new.backups["a"]?.words() == "Backup failed: disk full" && new.backups["b"]?.words() == "Not backed up yet")
        #expect(new.hop == "1.10.0" && new.commands.map(\.name) == ["A", "b"])
        // The Hop before that would open its window instead.
        #expect(try pc("1.9.0").commands.isEmpty)
        let now = Date.now
        #expect([600, 5 * 3600, 72 * 3600].map { MiniPC.Backup(lastGood: now - $0, problem: nil).words(now: now) } == ["Backed up just now", "Backed up 5 h ago", "Backed up 3 days ago"])
    }

    @Test func saysWhenItsGone() throws {
        var news = MiniPCNews()
        let pc = try #require(MiniPC(answer: Self.answer)), start = Date.now
        // It never answered: not set up yet, maybe.
        #expect(news.missed(now: start) == nil && news.missed(now: start + 600) == nil)
        _ = news.look(at: pc)
        #expect(news.missed(now: start) == nil && news.isUnsure && news.missed(now: start + 5) == nil)
        #expect(news.missed(now: start + 60)?.text == "minipc went offline" && news.missed(now: start + 400) == nil && !news.isUnsure)
        #expect(news.look(at: pc).first?.text == "minipc is back" && news.look(at: pc).isEmpty)
        // Asleep in between, or one that failed by itself: nothing to say.
        _ = news.missed(now: start)
        news.forgive()
        #expect(news.missed(now: start + 600) == nil)
        #expect(!news.look(at: pc).contains { $0.id == "back" })
    }
}
