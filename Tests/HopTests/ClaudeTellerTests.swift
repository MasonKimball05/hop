import Foundation
import HopCore
import Testing
@testable import Hop

@MainActor @Suite struct ClaudeTellerTests {
    /// Stands in for Claude Code.
    private final class Room: @unchecked Sendable {
        var state = "idle", isOpen = true, isWaiting = true, picksUp = true, usage: ClaudeNews.Usage?, sent: [String] = [], asked = 0
        var sessions: [ClaudeSession] {
            guard isOpen else { return [] }
            return [try! ClaudeSession(json: JSONSerialization.data(withJSONObject: ["pid": 5, "sessionId": "abc", "cwd": "/x/app", "status": state]))!]
        }
    }

    private nonisolated static func use(_ percent: Double) -> ClaudeNews.Usage { .init(windows: [.init(name: "5-hour", percent: percent, resets: .now + 3600)]) }

    /// The state of the checks of its two pull requests.
    private func github(_ first: String, _ second: String) throws -> GitHubActivity {
        func pull(_ number: Int, _ state: String) -> String {
            #"{"id":"PR\#(number)","number":\#(number),"title":"T","url":"https://github.com/me/app/pull/\#(number)","headRefName":"fix","updatedAt":"2027-01-15T08:00:00Z","repository":{"nameWithOwner":"me/app"},"commits":{"nodes":[{"commit":{"oid":"a","statusCheckRollup":{"state":"\#(state)"}}}]}}"#
        }
        return try #require(GitHubActivity(json: Data(#"{"data":{"viewer":{"login":"me","repositories":{"nodes":[]}},"mine":{"nodes":[\#(pull(1, first)),\#(pull(2, second))]},"asked":{"nodes":[]}}}"#.utf8)))
    }

    private func with(_ room: Room, on: Bool = true, _ body: @MainActor (ClaudeTeller, UserDefaults, [GitHubActivity.News]) async throws -> Void) async throws {
        let suite = "ClaudeTellerTests.\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(on, forKey: ClaudeTeller.onKey)
        let teller = ClaudeTeller(.init(sessions: { room.sessions }, place: { ClaudeNews.Place(session: $0, repo: "me/app", branch: "fix") }, usage: { room.asked += 1; return room.usage },
                                        isWaiting: { _ in room.isWaiting }, send: { text, _ in if room.picksUp { room.sent.append(text) }; return room.picksUp }), defaults: defaults)
        let failed = try github("FAILURE", "FAILURE")
        teller.activity = { failed }
        let news = GitHubActivity.news(from: try github("PENDING", "PENDING"), looked: .now, to: failed, at: .now)
        #expect(news.count == 2)
        try await body(teller, defaults, news)
    }

    @Test func sendsAllOfItAtOnceWhileTheresRoom() async throws {
        let room = Room()
        room.usage = Self.use(79)
        try await with(room) { teller, _, news in
            await teller.take(news)
            #expect(room.sent.count == 1 && room.sent[0].contains("/pull/1") && room.sent[0].contains("/pull/2") && teller.count == 0)
        }
    }

    @Test func offOrQuietNothingIsAsked() async throws {
        let room = Room()
        room.usage = Self.use(0)
        try await with(room, on: false) { teller, _, news in await teller.take(news) }
        try await with(room) { teller, defaults, news in
            defaults.set(["me/app"], forKey: ClaudeTeller.quietKey)
            await teller.take(news)
        }
        #expect(room.sent.isEmpty && room.asked == 0)
    }

    @Test func waitsForRoomAndSendsOnlyWhatsStillTrue() async throws {
        let room = Room()
        room.usage = Self.use(80)
        try await with(room) { teller, _, news in
            var said: [ClaudeTeller.Said] = []
            teller.said = { said.append($0) }
            await teller.take(news)
            await teller.look()
            #expect(room.sent.isEmpty && teller.count == 2 && said.count == 1 && room.asked == 1) // not again before then
            room.usage = Self.use(3)
            let now = try github("SUCCESS", "FAILURE")
            teller.activity = { now }
            await teller.look(at: .now + 3700)
            #expect(room.sent.count == 1 && !room.sent[0].contains("/pull/1") && room.sent[0].contains("/pull/2") && teller.count == 0 && said.count == 2)
        }
    }

    @Test func notKnowingIsSaidOnceAndHeld() async throws {
        let room = Room()
        try await with(room) { teller, _, news in
            var said: [ClaudeTeller.Said] = []
            teller.said = { said.append($0) }
            await teller.take(news)
            await teller.look(at: .now + 1000)
            #expect(room.sent.isEmpty && teller.count == 2 && said == [.waits(room.sessions[0], usage: nil)] && room.asked == 2)
        }
    }

    @Test func waitsForTheSessionToRest() async throws {
        let room = Room()
        room.usage = Self.use(0)
        room.state = "busy"
        try await with(room) { teller, _, news in
            await teller.take(news)
            (room.state, room.isWaiting) = ("idle", false)
            await teller.look()
            #expect(room.asked == 0)
            (room.isWaiting, room.picksUp) = (true, false)
            await teller.look()
            #expect(room.sent.isEmpty && teller.count == 2)
            // GitHub can't be reached: nobody knows what's still true.
            let now = teller.activity
            (room.picksUp, teller.activity) = (true, { nil })
            await teller.look()
            #expect(room.sent.isEmpty && teller.count == 2)
            teller.activity = now
            await teller.look()
            #expect(room.sent.count == 1 && teller.count == 0)
        }
        room.isOpen = false
        try await with(room) { teller, _, news in await teller.take(news); #expect(teller.count == 0) }
    }

    // MARK: The hook itself, in a folder of its own

    private func inFolder(_ body: @MainActor (ClaudeMailbox, URL) async throws -> Void) async throws {
        let folder = URL.temporaryDirectory.appending(path: "hop mailbox \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(ClaudeMailbox(box: folder.appending(path: "box"), settings: folder.appending(path: "claude/settings.json")), folder)
    }

    @Test func turningItOffLeavesTheSettingsAsTheyWere() async throws {
        try await inFolder { mailbox, folder in
            #expect(mailbox.set(true) && mailbox.isSetUp && mailbox.set(false) && !mailbox.isSetUp)
            // Yours, in another place, and only for you to read.
            let real = folder.appending(path: "dotfiles.json")
            try Data(#"{"model":"opus"}"#.utf8).write(to: real)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
            try FileManager.default.removeItem(at: mailbox.settings)
            try FileManager.default.createSymbolicLink(at: mailbox.settings, withDestinationURL: real)
            #expect(mailbox.set(true) && mailbox.isSetUp)
            #expect(try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o600)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: mailbox.settings.path) == real.path)
            #expect(mailbox.set(false))
            #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: real)) as? [String: String] == ["model": "opus"])
            // Not something to write over.
            try Data("{ oops".utf8).write(to: real)
            #expect(!mailbox.set(true))
            #expect(try String(contentsOf: real, encoding: .utf8) == "{ oops")
        }
    }

    /// Runs the hook's own command the way Claude Code does.
    private func start(_ mailbox: ClaudeMailbox, as entry: String = "cli") throws -> (Process, Pipe) {
        let all = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: mailbox.settings)) as? [String: Any])
        let stop = try #require(((all["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])
        let process = Process(), errors = Pipe(), input = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", try #require(stop.first?["command"] as? String)]
        process.environment = ["PATH": "/usr/bin:/bin", "CLAUDE_CODE_ENTRYPOINT": entry]
        (process.standardError, process.standardInput) = (errors, input)
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(#"{"session_id":"abc-1","hook_event_name":"Stop"}"#.utf8))
        try input.fileHandleForWriting.close()
        return (process, errors)
    }

    @Test func theHookPicksItUpAndEndsWithTwo() async throws {
        try await inFolder { mailbox, _ in
            #expect(mailbox.set(true))
            #expect(await !mailbox.send("early", to: "abc-1")) // nobody there
            let (process, errors) = try start(mailbox)
            defer { process.terminate() }
            for _ in 0..<200 where !mailbox.isWaiting("abc-1") { try await Task.sleep(for: .milliseconds(25)) }
            #expect(!mailbox.isWaiting("abc-2") && !mailbox.isWaiting("../abc-1"))
            #expect(await mailbox.send("Checks failed\n", to: "abc-1", within: 12))
            for _ in 0..<200 where process.isRunning { try await Task.sleep(for: .milliseconds(25)) }
            #expect(!process.isRunning && process.terminationStatus == 2)
            #expect(String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "Checks failed\n" && !mailbox.isWaiting("abc-1"))
        }
    }

    @Test func theHookLeavesScriptsAloneAndGoesWhenItsOff() async throws {
        try await inFolder { mailbox, _ in
            #expect(mailbox.set(true))
            let (script, _) = try start(mailbox, as: "sdk-cli")
            let (process, _) = try start(mailbox)
            defer { process.terminate() }
            for _ in 0..<200 where script.isRunning || !mailbox.isWaiting("abc-1") { try await Task.sleep(for: .milliseconds(25)) }
            #expect(!script.isRunning && script.terminationStatus == 0 && mailbox.isWaiting("abc-1"))
            try FileManager.default.removeItem(at: mailbox.box.appending(path: "on"))
            for _ in 0..<400 where process.isRunning { try await Task.sleep(for: .milliseconds(25)) }
            #expect(!process.isRunning && process.terminationStatus == 0)
        }
    }

    /// One that isn't picked up mustn't turn up later, when it may no longer be so.
    @Test func whatIsntPickedUpIsTakenBack() async throws {
        try await inFolder { mailbox, _ in
            #expect(mailbox.set(true))
            try Data("\(getpid())\n".utf8).write(to: mailbox.box.appending(path: "abc-1.waiting"))
            #expect(await !mailbox.send("late", to: "abc-1", within: 0.5))
            #expect(!FileManager.default.fileExists(atPath: mailbox.box.appending(path: "abc-1.message").path))
        }
    }
}
