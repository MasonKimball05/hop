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

    private static func get(_ object: NSAppleEventDescriptor, _ bundleID: String) throws -> NSAppleEventDescriptor? {
        let event = try event("core", "getd", bundleID)
        event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
        return try reply(event, timeout: 3).paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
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

    private static func property(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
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
