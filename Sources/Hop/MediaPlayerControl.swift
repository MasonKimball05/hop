import AppKit
import HopCore

/// Sees and controls what Media Player is playing, through the commands it offers (as plain
/// Apple events, so no script is compiled). Versions without them are left alone, and it's
/// only asked while it's open, as an event would start it.
struct MediaPlayerControl: Sendable {
    static let bundleID = "com.masonkimball.MediaPlayer"
    static let changed = bundleID + ".media-changed"

    enum Failure: Error, Equatable {
        case notAllowed, noAnswer
        /// In its own words.
        case refused(String)
    }

    struct Picks: Equatable, Sendable { var recent: [MusicPick], playlists: [MusicPick] }

    /// Who's asked; checks ask themselves.
    var target: @Sendable () -> NSAppleEventDescriptor = { NSAppleEventDescriptor(bundleIdentifier: bundleID) }

    // MARK: Whether it can

    @MainActor static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    /// Where the one that's open is.
    @MainActor private static var running: URL? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.bundleURL }

    /// macOS doesn't let an app in the background bring itself forward, so Hop does it.
    @MainActor static func bringForward() {
        guard let app = running else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    /// Going by the dictionary in the app: the one that's open, where there are several.
    @MainActor static var isOffered: Bool {
        guard let installed = MediaPlayerApp.url else { return false }
        let app = running ?? installed
        return (try? String(contentsOf: app.appending(path: "Contents/Resources/MediaPlayer.sdef"), encoding: .utf8))?.contains("code=\"MdPlNwPl\"") == true
    }

    // MARK: What it says

    /// What it's on, and how it's going through its playlist; an empty answer is nothing.
    func nowPlaying() async throws -> (media: Media, modes: PlayModes)? {
        let said = try await records("NwPl", ["ID  ", "Ettl", "Eart", "Ealb", "Esta", "Epos", "Edur", "Erat", "Ecan", "Eshf", "Erpt", "Ekin"]).first
        return said.flatMap { said in Media(mediaPlayer: said).map { ($0, PlayModes(mediaPlayer: said)) } }
    }

    /// The cover in a song's file, or a still from a video. Nil when there's none.
    func cover(_ item: String) async -> Data? { try? await ask("CvMd", item, timeout: 10) { $0.data } }

    func picks() async throws -> Picks {
        let codes = ["ID  ", "Ettl", "Epos", "Edur", "Ekin", "Ecnt"]
        let recent = try await records("RcMd", codes).compactMap(MusicPick.init(recent:))
        return Picks(recent: recent, playlists: try await records("LsPl", codes).compactMap(MusicPick.init(playlist:)))
    }

    // MARK: What it does

    func send(_ control: Media.Control, item: String, seconds: Double = 0) async throws {
        try await ask(Eclipse.command(control), item, control == .seek ? ["Eato": String(seconds)] : [:]) { _ in }
    }

    func change(_ change: PlayModes.Change, item: String) async throws {
        switch change {
        case .shuffle(let isOn): try await ask("ShMd", item, ["Eato": isOn ? "on" : "off"]) { _ in }
        case .repeats(let mode): try await ask("RpMd", item, ["Eato": mode.rawValue]) { _ in }
        case .favorite: break // it has none
        }
    }

    /// Plays one of its recent files or playlists.
    func play(_ pick: MusicPick, shuffled: Bool? = nil) async throws {
        try await ask("OpMd", pick.id, shuffled == true ? ["Eshf": "on"] : [:], timeout: 15) { _ in }
    }

    // MARK: Asking

    /// `read` takes what's wanted out of the answer.
    private func ask<Answer: Sendable>(_ command: String, _ item: String? = nil, _ extra: [String: String] = [:], timeout: TimeInterval = 5,
                                       read: @escaping @Sendable (NSAppleEventDescriptor) -> Answer) async throws -> Answer {
        let target = target
        return try await Task.detached {
            let event = NSAppleEventDescriptor(eventClass: Self.code("MdPl"), eventID: Self.code(command), targetDescriptor: target(),
                                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let item { event.setParam(NSAppleEventDescriptor(string: item), forKeyword: AEKeyword(keyDirectObject)) }
            for (key, value) in extra { event.setParam(NSAppleEventDescriptor(string: value), forKeyword: Self.code(key)) }
            let reply: NSAppleEventDescriptor
            do { reply = try event.sendEvent(options: [.waitForReply], timeout: timeout) } catch let error as NSError {
                throw error.code == Int(errAEEventNotPermitted) ? Failure.notAllowed : .noAnswer
            }
            if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
                throw reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue.map(Failure.refused) ?? .noAnswer
            }
            return read(reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) ?? .null())
        }.value
    }

    private func records(_ command: String, _ codes: [String]) async throws -> [[String: String]] {
        try await ask(command) { list in
            guard list.descriptorType == DescType(typeAEList), list.numberOfItems > 0 else { return [] }
            return (1...list.numberOfItems).compactMap { list.atIndex($0) }.map { record in
                Dictionary(uniqueKeysWithValues: codes.compactMap { name in record.forKeyword(Self.code(name))?.stringValue.map { (name, $0) } })
            }
        }
    }

    static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}

/// What to carry on watching, and the playlists saved in Media Player, for the island.
@MainActor @Observable
final class VideoPicks {
    private(set) var state = MusicPicks.State.loading
    private(set) var picks = MediaPlayerControl.Picks(recent: [], playlists: [])
    @ObservationIgnored private let control = MediaPlayerControl()

    func load() async {
        guard MediaPlayerControl.isRunning else { return state = .closed }
        switch await Task.detached(operation: { PlayerEvents.access(MediaPlayerControl.bundleID) }).value {
        case .notRunning: state = .closed
        case .denied, .notAsked: state = .blocked
        case .allowed:
            let found = try? await control.picks()
            guard !Task.isCancelled else { return }
            // Open, but not answering yet.
            guard let found else { return state = .closed }
            (picks, state) = (found, .ready)
        }
    }

    func openApp() async {
        guard let url = MediaPlayerApp.url else { return }
        state = .loading
        state = await MusicPicks.open(url) { [weak self] in await self?.load(); return self?.state ?? .closed }
    }

    func play(_ pick: MusicPick, shuffled: Bool?) {
        Task {
            do {
                try await control.play(pick, shuffled: shuffled)
                MediaPlayerControl.bringForward()
            } catch { MediaController.say(error, from: "Media Player") }
        }
    }

    func pretend(_ picks: MediaPlayerControl.Picks) { (self.picks, state) = (picks, .ready) }
}
