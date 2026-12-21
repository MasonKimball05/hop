import AppKit
import HopCore
import Testing
@testable import Hop

/// Answers as Media Player does, to the checks' own events.
private final class StandIn: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [String] = []
    var log: [String] { lock.withLock { heard } }

    static let commands = ["NwPl", "PlPs", "NxMd", "PvMd", "SkMd", "ShMd", "RpMd", "CvMd", "RcMd", "LsPl", "OpMd"]

    func start() {
        for name in Self.commands {
            NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(answer(_:reply:)), forEventClass: MediaPlayerControl.code("MdPl"), andEventID: MediaPlayerControl.code(name))
        }
    }
    func stop() {
        for name in Self.commands { NSAppleEventManager.shared().removeEventHandler(forEventClass: MediaPlayerControl.code("MdPl"), andEventID: MediaPlayerControl.code(name)) }
    }

    @objc private func answer(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let name = Self.commands.first { MediaPlayerControl.code($0) == event.eventID } ?? "?"
        func said(_ key: String) -> String? { event.paramDescriptor(forKeyword: MediaPlayerControl.code(key))?.stringValue }
        let item = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue
        lock.withLock { heard.append([name, item, said("Eato"), said("Eshf")].compactMap { $0 }.joined(separator: " ")) }
        func list(_ records: [[String: String]]) -> NSAppleEventDescriptor {
            let list = NSAppleEventDescriptor.list()
            for (index, values) in records.enumerated() {
                let record = NSAppleEventDescriptor.record()
                for (key, value) in values { record.setDescriptor(NSAppleEventDescriptor(string: value), forKeyword: MediaPlayerControl.code(key)) }
                list.insert(record, at: index + 1)
            }
            return list
        }
        let result: NSAppleEventDescriptor? = switch name {
        case "NwPl": list([["ID  ": "A1", "Ettl": "Trip", "Esta": "playing", "Epos": "61.5", "Edur": "3600", "Erat": "1.5", "Ecan": "toggle next seek", "Eshf": "off", "Erpt": "one", "Ekin": "video"]])
        case "RcMd": list([["ID  ": "r1", "Ettl": "Trip", "Epos": "2530", "Edur": "5520", "Ekin": "video"], ["Ettl": "No id"]])
        case "LsPl": list([["ID  ": "p1", "Ettl": "Lectures", "Ecnt": "12"]])
        case "CvMd": NSAppleEventDescriptor(descriptorType: MediaPlayerControl.code("JPEG"), data: Data([0xFF, 0xD8, 0xFF]))
        default: nil
        }
        if let result { reply.setParam(result, forKeyword: AEKeyword(keyDirectObject)) }
        if item == "gone" {
            reply.setParam(NSAppleEventDescriptor(int32: 1000), forKeyword: AEKeyword(keyErrorNumber))
            reply.setParam(NSAppleEventDescriptor(string: "That isn\u{2019}t playing any more."), forKeyword: AEKeyword(keyErrorString))
        }
    }
}

@MainActor @Suite(.serialized) struct MediaPlayerControlTests {
    private let control = MediaPlayerControl(target: { NSAppleEventDescriptor.currentProcess() })

    @Test func saysWhatItsOn() async throws {
        let player = StandIn()
        player.start()
        defer { player.stop() }
        let now = try #require(try await control.nowPlaying())
        #expect(now.media.id == .mediaPlayer && now.media.track == "A1" && now.media.title == "Trip" && now.media.isPlaying && now.media.isVideo)
        #expect(now.media.position == 61.5 && now.media.duration == 3600 && now.media.speed == 1.5 && now.media.can == [.toggle, .next, .seek])
        #expect(now.modes.shuffles == false && now.modes.repeats == .one && now.modes.isFavorite == nil)
        #expect(await control.cover("A1") == Data([0xFF, 0xD8, 0xFF]))
        let picks = try await control.picks()
        #expect(picks.recent.map(\.detail) == ["Stopped at 42:10 of 1:32:00"] && picks.playlists.map(\.detail) == ["12 items"])
    }

    @Test func doesWhatsPressed() async throws {
        let player = StandIn()
        player.start()
        defer { player.stop() }
        try await control.send(.toggle, item: "A1", seconds: 9)
        try await control.send(.seek, item: "A1", seconds: 90.5)
        try await control.change(.shuffle(true), item: "A1")
        try await control.change(.repeats(.all), item: "A1")
        try await control.play(MusicPick(id: "p1", title: "Lectures"), shuffled: true)
        try await control.play(MusicPick(id: "r1", title: "Trip"))
        #expect(player.log == ["PlPs A1", "SkMd A1 90.5", "ShMd A1 on", "RpMd A1 all", "OpMd p1 on", "OpMd r1"])
        await #expect(throws: MediaPlayerControl.Failure.refused("That isn\u{2019}t playing any more.")) { try await control.send(.next, item: "gone") }
    }

    /// 1.4.0, say.
    @Test func aPlayerWithoutTheCommands() async {
        await #expect(throws: MediaPlayerControl.Failure.self) { try await control.nowPlaying() }
        #expect(await control.cover("A1") == nil)
    }

    @Test func repeatsTheWayEachCan() {
        #expect(PlayModes.next(after: .all, in: .mediaPlayer) == .one && PlayModes.next(after: .all, in: .music) == .one && PlayModes.next(after: .all, in: .spotify) == .off)
    }
}
