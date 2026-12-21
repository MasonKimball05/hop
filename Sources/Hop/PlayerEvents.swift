import AppKit
import HopCore

/// Music and Spotify, through the commands they offer scripts. Sent to the running app by
/// its process, so nothing here can start one that isn't open. Each call waits for an
/// answer, so none is made on the main thread.
enum PlayerEvents {
    enum Access { case allowed, denied, notAsked, notRunning }
    enum Failure: Error { case notAllowed, failed }

    static let musicID = "com.apple.Music", spotifyID = "com.spotify.client"

    static func bundleID(_ source: Media.Source) -> String? {
        switch source {
        case .music: musicID
        case .spotify: spotifyID
        case .mediaPlayer: MediaPlayerControl.bundleID
        case .eclipse: nil
        }
    }

    private static func target(_ bundleID: String) -> NSAppleEventDescriptor? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { !$0.isTerminated }
            .map { NSAppleEventDescriptor(processIdentifier: $0.processIdentifier) }
    }

    /// Whether macOS lets Hop control it. `asking` has macOS ask you, if it hasn't yet.
    static func access(_ bundleID: String, asking: Bool = false) -> Access {
        guard let target = target(bundleID), let address = target.aeDesc else { return .notRunning }
        switch Int(AEDeterminePermissionToAutomateTarget(address, code("****"), code("****"), asking)) {
        case Int(noErr): return .allowed
        case Int(errAEEventNotPermitted): return .denied
        case -1744: return .notAsked // errAEEventWouldRequireUserConsent
        default: return .notRunning
        }
    }

    // MARK: Reading

    static func position(_ bundleID: String) -> Double? { (try? get(property("pPos"), bundleID))?.doubleValue }

    /// What Music is on now, for when Hop starts after the song did.
    static func music() -> Media? {
        let track = property("pTrk")
        func text(_ name: String) -> String? { (try? get(property(name, of: track), musicID))?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        guard let state = (try? get(property("pPlS"), musicID))?.enumCodeValue, state == code("kPSP") || state == code("kPSp"), let name = text("pnam") else { return nil }
        let length = (try? get(property("pDur", of: track), musicID))?.doubleValue
        return Media(id: .music, title: name, artist: text("pArt"), album: text("pAlb"), isPlaying: state == code("kPSP"),
                     duration: length.flatMap { $0 > 0 ? $0 : nil }, position: position(musicID), track: text("pPIS") ?? name)
    }

    static func spotify() -> Media? {
        let track = property("pTrk")
        func text(_ name: String) -> String? { (try? get(property(name, of: track), spotifyID))?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        guard let state = (try? get(property("pPlS"), spotifyID))?.enumCodeValue, state == code("kPSP") || state == code("kPSp"), let name = text("pnam") else { return nil }
        let length = (try? get(property("pDur", of: track), spotifyID))?.doubleValue
        return Media(id: .spotify, title: name, artist: text("pArt"), album: text("pAlb"), isPlaying: state == code("kPSP"),
                     duration: length.map { $0 / 1000 }, position: position(spotifyID), track: text("ID  ") ?? name)
    }

    static func musicCover() -> Data? {
        let first = object("cArt", "indx", .init(int32: 1), of: property("pTrk"))
        return (try? get(property("pRaw", of: first), musicID))?.data
    }

    static func spotifyCover() -> URL? {
        (try? get(property("aUrl", of: property("pTrk")), spotifyID))?.stringValue.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    // MARK: Shuffle, repeat and favorite

    private static let repeats: [PlayModes.Repeat: String] = [.off: "kRpO", .one: "kRp1", .all: "kAll"]

    static func modes(_ bundleID: String) -> PlayModes {
        guard bundleID == musicID else { return spotifyModes() }
        func truth(_ object: NSAppleEventDescriptor) -> Bool? {
            (try? get(object, musicID)).flatMap { $0.descriptorType == typeTrue || $0.descriptorType == typeFalse || $0.descriptorType == typeBoolean ? $0.booleanValue : nil }
        }
        let mode = (try? get(property("pRpt"), musicID))?.enumCodeValue
        let song = property("pTrk"), track = (try? get(property("pPIS", of: song), musicID))?.stringValue
        return PlayModes(shuffles: truth(property("pShE")), repeats: repeats.first { code($0.value) == mode }?.key,
                         isFavorite: track == nil ? nil : truth(property("pLov", of: song)), track: track)
    }

    /// `track`: the song a favorite is meant for. It may be on to the next by now.
    static func change(_ change: PlayModes.Change, to bundleID: String, track: String) throws {
        guard bundleID == musicID else { return try changeSpotify(change) }
        switch change {
        case .shuffle(let isOn): try set(property("pShE"), to: .init(boolean: isOn))
        case .repeats(let mode): try set(property("pRpt"), to: .init(enumCode: code(repeats[mode] ?? "")))
        case .favorite(let isOne):
            let song = property("pTrk")
            guard try get(property("pPIS", of: song), musicID)?.stringValue == track else { throw Failure.failed }
            try set(property("pLov", of: song), to: .init(boolean: isOne))
        }
    }

    private static func set(_ object: NSAppleEventDescriptor, to value: NSAppleEventDescriptor) throws {
        let event = try event("core", "setd", musicID)
        event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
        event.setParam(value, forKeyword: code("data"))
        _ = try reply(event, timeout: 60)
    }

    /// In the words Spotify offers scripts. Asked only once it's open, as a script could open it.
    private static func spotify(_ line: String) throws -> String {
        guard target(spotifyID) != nil else { throw Failure.failed }
        let lines = ["with timeout of 20 seconds", "tell application id \"\(spotifyID)\"", line, "end tell", "end timeout"]
        let script = Process(), output = Pipe()
        script.executableURL = URL(filePath: "/usr/bin/osascript")
        script.arguments = lines.flatMap { ["-e", $0] }
        script.standardOutput = output
        script.standardError = output
        try script.run()
        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        script.waitUntilExit()
        guard script.terminationStatus == 0 else { throw said.contains("-1743") ? Failure.notAllowed : Failure.failed }
        return said
    }

    private static func spotifyModes() -> PlayModes {
        let said = (try? spotify("return {shuffling, repeating}"))?.components(separatedBy: ", ") ?? []
        guard said.count == 2 else { return PlayModes() }
        return PlayModes(shuffles: Bool(said[0]), repeats: Bool(said[1]).map { $0 ? .all : .off })
    }

    private static func changeSpotify(_ change: PlayModes.Change) throws {
        switch change {
        case .shuffle(let isOn): _ = try spotify("set shuffling to \(isOn)")
        case .repeats(let mode): _ = try spotify("set repeating to \(mode != .off)")
        case .favorite: throw Failure.failed
        }
    }

    // MARK: Playlists

    /// Those you made or added, in Music's order; not its own lists, like the whole library.
    static func playlists() -> [MusicPick] {
        let all = every("cPly")
        func list(_ name: String) -> [NSAppleEventDescriptor] { (try? items(property(name, of: all))) ?? [] }
        let ids = list("ID  "), names = list("pnam"), kinds = list("pSpK"), lengths = list("pDur")
        guard names.count == ids.count, kinds.count == ids.count else { return [] }
        return ids.indices.compactMap { index in
            guard kinds[index].enumCodeValue == code("kNon"), let name = names[index].stringValue, !name.isEmpty else { return nil }
            let seconds = lengths.count == ids.count ? Int(lengths[index].int32Value) : 0
            return MusicPick(id: String(ids[index].int32Value), title: name, detail: seconds >= 60 ? Focus.length(seconds / 60) : nil)
        }
    }

    /// What was played last of what's in the library; Music doesn't say what else was.
    static func recentSongs(most: Int) -> [MusicPick] {
        let all = every("cTrk", of: library)
        guard let ids = try? items(property("ID  ", of: all)), let dates = try? items(property("pPlD", of: all)), ids.count == dates.count else { return [] }
        return MusicPick.latest(dates.map { $0.descriptorType == code("ldt ") ? $0.dateValue : nil }, most: most).compactMap { index in
            let id = ids[index].int32Value
            func text(_ name: String) -> String? { (try? get(property(name, of: song(id)), musicID))?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
            return text("pnam").map { MusicPick(id: String(id), title: $0, detail: text("pArt")) }
        }
    }

    private static var library: NSAppleEventDescriptor { object("cLiP", "indx", .init(int32: 1), of: .null()) }
    private static func song(_ id: Int32) -> NSAppleEventDescriptor { object("cTrk", "ID  ", .init(int32: id), of: library) }

    /// What to have Music play. Shuffled, a playlist starts from any song in it: Music would
    /// start with the first otherwise.
    static func target(of pick: MusicPick, shuffled: Bool?) throws -> NSAppleEventDescriptor {
        guard let id = Int32(pick.id) else { throw Failure.failed }
        guard let shuffled else { return song(id) }
        let playlist = object("cPly", "ID  ", .init(int32: id), of: .null())
        return shuffled ? object("cTrk", "indx", ordinal("any "), of: playlist) : playlist
    }

    static func playMusic(_ pick: MusicPick, shuffled: Bool?) throws {
        let target = try target(of: pick, shuffled: shuffled)
        if let shuffled { try set(property("pShE"), to: .init(boolean: shuffled)) }
        let event = try event("hook", "Play", musicID)
        event.setParam(target, forKeyword: AEKeyword(keyDirectObject))
        _ = try reply(event, timeout: 60)
    }

    // MARK: Controls

    static func send(_ control: Media.Control, to bundleID: String, seconds: Double = 0) throws {
        if control == .seek {
            let event = try event("core", "setd", bundleID)
            event.setParam(property("pPos"), forKeyword: AEKeyword(keyDirectObject))
            event.setParam(.init(double: seconds), forKeyword: code("data"))
            _ = try reply(event, timeout: 60)
            return
        }
        // Music's "back" goes to the start of the song first, as its own button does.
        let commands: [Media.Control: String] = bundleID == musicID ? [.toggle: "PlPs", .next: "Next", .previous: "Back"]
            : [.toggle: "PlPs", .next: "Next", .previous: "Prev"]
        // Long enough to answer macOS's question, the first time.
        _ = try reply(event(bundleID == musicID ? "hook" : "spfy", commands[control] ?? "", bundleID), timeout: 60)
    }

    // MARK: Apple events

    private static func event(_ suite: String, _ command: String, _ bundleID: String) throws -> NSAppleEventDescriptor {
        guard let target = target(bundleID) else { throw Failure.failed }
        return NSAppleEventDescriptor(eventClass: code(suite), eventID: code(command), targetDescriptor: target,
                                      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    static func get(_ object: NSAppleEventDescriptor, _ bundleID: String, timeout: TimeInterval = 3) throws -> NSAppleEventDescriptor? {
        let event = try event("core", "getd", bundleID)
        event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
        return try reply(event, timeout: timeout).paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
    }

    private static func reply(_ event: NSAppleEventDescriptor, timeout: TimeInterval) throws -> NSAppleEventDescriptor {
        do {
            let reply = try event.sendEvent(options: [.waitForReply], timeout: timeout)
            if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
                throw number == Int32(errAEEventNotPermitted) ? Failure.notAllowed : Failure.failed
            }
            return reply
        } catch let error as NSError where error.code == Int(errAEEventNotPermitted) { throw Failure.notAllowed }
    }

    /// Each of a list Music answers with. A big library takes a moment.
    private static func items(_ object: NSAppleEventDescriptor) throws -> [NSAppleEventDescriptor] {
        guard let list = try get(object, musicID, timeout: 15), list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { list.atIndex($0) }
    }

    private static func every(_ kind: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor { object(kind, "indx", ordinal("all "), of: container) }

    private static func ordinal(_ name: String) -> NSAppleEventDescriptor {
        withUnsafeBytes(of: code(name)) { NSAppleEventDescriptor(descriptorType: code("abso"), bytes: $0.baseAddress, length: 4) } ?? .null()
    }

    static func property(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        object("prop", "prop", .init(typeCode: code(name)), of: container)
    }

    private static func object(_ kind: String, _ form: String, _ which: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: code(kind)), forKeyword: code("want"))
        record.setDescriptor(.init(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(which, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}
