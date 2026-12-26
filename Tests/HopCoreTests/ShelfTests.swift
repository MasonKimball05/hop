import Foundation
import Testing
@testable import HopCore

@Suite struct ShelfTests {
    private func file(_ name: String) -> URL { URL(filePath: "/tmp/\(name)") }

    @Test func newestFirstAndOnce() {
        #expect(Shelf.adding([file("b"), file("c")], to: [file("a"), file("b")]) == [file("b"), file("c"), file("a")])
        #expect(Shelf.adding((0..<60).map { file("\($0)") }, to: []).count == Shelf.most)
    }

    @Test func whereFilesCanGo() {
        #expect(Shelf.drops(count: 1, canConvert: true, canAsk: true) == [.keep, .convert, .ask])
        #expect(Shelf.drops(count: 1, canConvert: false, canAsk: true) == [.keep, .ask])
        #expect(Shelf.drops(count: 3, canConvert: true, canAsk: true) == [.keep])
        #expect(Shelf.drops(count: 1, canConvert: false, canAsk: true, canSend: true) == [.keep, .ask, .send] && Shelf.drops(count: 3, canConvert: true, canAsk: true, canSend: true) == [.keep, .send])
        #expect(Shelf.drops(count: 0, canConvert: true, canAsk: true).isEmpty)
        #expect(Shelf.place(at: 0, width: 300, count: 3) == 0 && Shelf.place(at: 150, width: 300, count: 3) == 1 && Shelf.place(at: 300, width: 300, count: 3) == 2)
        #expect(Shelf.place(at: -1, width: 300, count: 3) == nil && Shelf.place(at: 5, width: 300, count: 0) == nil)
    }

    @Test func disks() {
        #expect(Shelf.disk(of: "/Volumes/Backup/a/b.txt") == "/Volumes/Backup")
        #expect(Shelf.disk(of: "/Users/me/b.txt") == nil)
    }
}

@Suite struct ClaudeSessionTests {
    private func session(_ id: String, _ status: String?, at seconds: Double = 1000, name: String = "Fix it") throws -> ClaudeSession? {
        var info: [String: Any] = ["pid": 42, "sessionId": id, "cwd": "/Users/me/hop", "name": name, "statusUpdatedAt": seconds * 1000]
        info["status"] = status
        return ClaudeSession(json: try JSONSerialization.data(withJSONObject: info))
    }

    @Test func readsItsFile() throws {
        let busy = try #require(try session("a", "busy"))
        #expect(busy.state == .working && busy.title == "Fix it" && busy.folder == "hop" && busy.since == Date(timeIntervalSince1970: 1000))
        #expect(try session("a", "idle")?.state == .idle && session("a", "waiting")?.state == .waiting)
        #expect(try session("a", nil) == nil && session("a", "idle", name: "")?.title == "hop")
        #expect(ClaudeSession(json: Data("{}".utf8)) == nil)
    }

    @Test func opensItsOwnSession() throws {
        func link(_ host: String, _ entry: String = "claude-desktop") throws -> String? {
            ClaudeSession(json: try JSONSerialization.data(withJSONObject: ["pid": 42, "sessionId": "a", "cwd": "/x", "status": "idle", "entrypoint": entry, "hostSessionId": host]))?.link?.absoluteString
        }
        let id = "local_626a4f58-39ed-47a1-a72d-0f6fa337de5b"
        #expect(try link(id) == "claude://code/continue?session=\(id)")
        #expect(try link(id, "cli") == nil && link("last") == nil && link("local_x&folder=/") == nil)
    }

    @Test func groupedByWhatTheyreDoing() throws {
        let all = try [#require(try session("a", "idle", at: 1)), #require(try session("b", "busy", at: 5)), #require(try session("c", "idle", at: 9)), #require(try session("d", "waiting", at: 2))]
        let groups = ClaudeSession.groups(all)
        #expect(groups.map(\.name) == ["Needs you", "Working", "Finished"] && groups.map { $0.sessions.map(\.id) } == [["d"], ["b"], ["c", "a"]])
        // One group needs no heading.
        #expect(ClaudeSession.headings(all) == 3 && ClaudeSession.headings([all[0], all[2]]) == 0 && ClaudeSession.headings([]) == 0)
        let later = Date(timeIntervalSince1970: 5 + 360)
        #expect(all[0].words(now: later, isUnderHeading: true) == "6 min ago" && all[1].words(now: later, isUnderHeading: true) == "6 min")
        // A long list scrolls instead of going down the screen.
        #expect(Island.sessionsHeight(2, headings: 0) == 94 && Island.sessionsHeight(2, headings: 2) == 138)
        #expect(Island.sessionsHeight(7, headings: 0) == Island.sessionsHeight(40, headings: 3))
    }

    @Test func tellsWhenALongOneIsDone() throws {
        let busy = try #require(try session("a", "busy", at: 1000)), again = try #require(try session("a", "busy", at: 1020))
        let quick = try #require(try session("a", "idle", at: 1010)), done = try #require(try session("a", "idle", at: 1040)), needs = try #require(try session("a", "waiting", at: 1001))
        #expect(ClaudeSession.news(from: [busy], to: [quick]).isEmpty)
        #expect(ClaudeSession.news(from: [busy], to: [done]) == [done] && ClaudeSession.news(from: [busy], to: [needs]) == [needs])
        #expect(ClaudeSession.news(from: [], to: [done]).isEmpty && ClaudeSession.news(from: [done], to: [done]).isEmpty)
        #expect(ClaudeSession.carried([again], from: [busy]) == [busy])
        #expect(done.words(now: Date(timeIntervalSince1970: 1040 + 7200)) == "Finished 2 h ago" && busy.words(now: Date(timeIntervalSince1970: 1400)) == "Working, 6 min")
        #expect(try ClaudeSession.sorted([done, #require(try session("b", "busy", at: 5)), #require(try session("c", "waiting", at: 1))]).map(\.id) == ["c", "b", "a"])
    }
}
