import AppKit
import HopCore

/// What's playing in Music, Spotify, Eclipse and Media Player, for the island.
///
/// Each says when something changes, so nothing is polled but the position, and that only
/// while its page is showing. Music and Spotify tell every app the song; the cover, the
/// position and the buttons need macOS's permission to control them, which is asked for
/// when you press something, never just because a song came on. Eclipse and Media Player only
/// say that something changed, and Hop asks them what.
@MainActor @Observable
final class MediaController {
    static let onKey = "island.media"
    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }

    /// An open player Hop can't control yet.
    struct Blocked: Identifiable, Equatable { let id: String; let name: String }

    /// The latest to start first.
    private(set) var all: [Media] = []
    private(set) var covers: [String: NSImage] = [:]
    private(set) var blocked: [Blocked] = []
    private var chosen: Media.Source?
    /// Only known while the Music page shows.
    private var modes: [Media.Source: PlayModes] = [:]
    /// Goes up with each change, so an answer from before it isn't shown after it.
    @ObservationIgnored private var modeChanges = 0

    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private var listener: Listener?
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var askingPlayer: Task<Void, Never>?
    @ObservationIgnored private let mediaPlayer = MediaPlayerControl()
    @ObservationIgnored private var stale: Task<Void, Never>?
    @ObservationIgnored private var paused = PausedMedia()
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// One at a time: of two quick jumps, the second has to come last.
    @ObservationIgnored private var seeking: Task<Void, Never>?

    /// When what's playing is to stop, if you've said.
    private(set) var pausing: PauseLater?
    @ObservationIgnored private var pauser: Task<Void, Never>?

    /// What the island shows.
    var shown: Media? { Media.shown(all, chosen: chosen) }
    func cover(_ media: Media) -> NSImage? { covers[media.track] }
    /// The player this is in, when macOS hasn't let Hop control it, so it has no cover.
    func blocked(_ media: Media) -> Blocked? { blocked.first { $0.id == PlayerEvents.bundleID(media.id) } }

    func modes(_ media: Media) -> PlayModes {
        var modes = modes[media.id] ?? PlayModes()
        if modes.track != media.track { modes.isFavorite = nil }
        return modes
    }

    func choose(_ media: Media) { chosen = media.id; changed() }

    /// Starts or stops, going by the setting.
    func update(_ isOn: Bool) {
        guard isOn != (listener != nil) else { return }
        if isOn {
            listener = Listener(self)
            look()
        } else {
            listener?.stop()
            listener = nil
            asking?.cancel()
            askingPlayer?.cancel()
            stale?.cancel()
            keeping?.cancel()
            keeping = nil
            all = []
            paused = PausedMedia()
            covers = [:]
            modes = [:]
            blocked = []
            pauseLater(nil)
            changed()
        }
    }

    /// Asks every open player Hop may ask, for what was already playing.
    func look() {
        guard listener != nil else { return }
        Task {
            var blocked: [Blocked] = []
            for (id, name, source) in [(PlayerEvents.musicID, "Music", Media.Source.music), (PlayerEvents.spotifyID, "Spotify", .spotify)] {
                switch await Task.detached(operation: { PlayerEvents.access(id) }).value {
                case .allowed:
                    let now = await Task.detached { source == .music ? PlayerEvents.music() : PlayerEvents.spotify() }.value
                    set(now.map { [$0] } ?? [], from: { $0 == source })
                    // The song may have started before Hop was allowed to ask for its cover.
                    all.filter { $0.id == source }.forEach { loadCover($0) }
                case .denied, .notAsked: blocked.append(Blocked(id: id, name: name))
                case .notRunning: set([], from: { $0 == source })
                }
            }
            if EclipseControl.canControlMedia, let id = EclipseControl.app?.bundleID {
                let access = await Task.detached { PlayerEvents.access(id) }.value
                if access == .denied || access == .notAsked { blocked.append(Blocked(id: id, name: "Eclipse")) }
            }
            let offersPlayer = MediaPlayerControl.isRunning && MediaPlayerControl.isOffered
            if offersPlayer {
                let access = await Task.detached { PlayerEvents.access(MediaPlayerControl.bundleID) }.value
                if access == .denied || access == .notAsked { blocked.append(Blocked(id: MediaPlayerControl.bundleID, name: "Media Player")) }
            }
            if blocked != self.blocked { self.blocked = blocked }
            lookAtEclipse()
            if offersPlayer { lookAtPlayer() }
        }
    }

    /// Keeps the position right while its page shows: moving within a song isn't announced.
    func watch() async {
        paused.startOver()
        look()
        if let media = shown { await readModes(media) }
        var turn = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            turn += 1
            guard !Task.isCancelled, let media = shown else { continue }
            if media.id == .mediaPlayer { lookAtPlayer() } else if let id = PlayerEvents.bundleID(media.id) {
                await readPosition(id, media.id)
                // Asking Spotify takes a script, so less often.
                if media.id == .music || modes[media.id] == nil || turn % 5 == 0 { await readModes(media) }
            } else { lookAtEclipse() }
        }
    }

    // MARK: Hearing

    fileprivate func heard(_ media: Media?, from source: Media.Source) {
        var media = media
        let isNew = !all.contains { $0.id == source }
        // The same song, playing on or paused: from where it had got to, until it's asked.
        if let old = all.first(where: { $0.id == source }), old.track == media?.track, media?.position == nil { media?.position = old.position(at: .now) }
        set(media.map { [$0] } ?? [], from: { $0 == source })
        guard media != nil, let id = PlayerEvents.bundleID(source) else { return }
        Task {
            await readPosition(id, source)
            // It may have opened since Hop last looked at what it may control.
            guard isNew, !blocked.contains(where: { $0.id == id }) else { return }
            let access = await Task.detached { PlayerEvents.access(id) }.value
            if access == .denied || access == .notAsked, !blocked.contains(where: { $0.id == id }) { blocked.append(Blocked(id: id, name: source.name)) }
        }
    }

    fileprivate func lookAtEclipse() {
        asking?.cancel()
        asking = Task {
            // Several changes can come at once.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, listener != nil else { return }
            // Busy, say: what it said before stands, and it's asked again.
            for wait in [0, 5, 20] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                let playing = await EclipseControl.nowPlaying()
                guard !Task.isCancelled else { return }
                if let playing { return set(playing, from: { if case .eclipse = $0 { true } else { false } }) }
            }
        }
    }

    fileprivate func lookAtPlayer() {
        askingPlayer?.cancel()
        askingPlayer = Task {
            try? await Task.sleep(for: .milliseconds(120))
            for wait in [0, 5, 20] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, listener != nil, MediaPlayerControl.isRunning, MediaPlayerControl.isOffered else { return }
                let access = await Task.detached { PlayerEvents.access(MediaPlayerControl.bundleID) }.value
                guard access == .allowed else {
                    let id = MediaPlayerControl.bundleID
                    if access != .notRunning, !Task.isCancelled, !blocked.contains(where: { $0.id == id }) { blocked.append(Blocked(id: id, name: "Media Player")) }
                    return
                }
                let before = modeChanges
                guard let now = try? await mediaPlayer.nowPlaying() as (media: Media, modes: PlayModes)?? else { continue }
                guard !Task.isCancelled else { return }
                // Pressed since it was asked, it would say what it was before.
                if before == modeChanges, modes[.mediaPlayer] != now?.modes { modes[.mediaPlayer] = now?.modes }
                return set((now?.media).map { [$0] } ?? [], from: { $0 == .mediaPlayer })
            }
        }
    }

    fileprivate func quit(_ bundleID: String) {
        blocked.removeAll { $0.id == bundleID }
        if Eclipse.bundleIDs.contains(bundleID) { return lookAtEclipse() }
        set([], from: { PlayerEvents.bundleID($0) == bundleID })
    }

    private func set(_ new: [Media], from isTheirs: (Media.Source) -> Bool) {
        guard listener != nil else { return }
        let now = Media.updated(all, with: paused.keeping(new, from: isTheirs, now: .now), from: isTheirs)
        defer { dropStale() }
        if now.count == all.count, zip(all, now).allSatisfy({ $0.isSame(as: $1) }) {
            if now != all { all = now } // a fresher position, and no news
            return
        }
        // Something that just started is what you want to see, whatever was picked before.
        if let first = now.first, first.isPlaying, all.first(where: { $0.id == first.id })?.isPlaying != true { chosen = nil }
        all = now
        covers = covers.filter { track, _ in now.contains { $0.track == track } }
        now.forEach { loadCover($0) }
        changed()
        keepAskingEclipse()
    }

    /// Paused and left: it goes after a while.
    private func dropStale() {
        stale?.cancel()
        guard let next = paused.next(all) else { return }
        stale = Task {
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            all.removeAll { paused.isOver($0, now: .now) }
            keepAskingEclipse()
            changed()
            dropStale()
        }
    }

    /// Eclipse stops watching its pages ten minutes after it was last asked, and would miss
    /// the next song in a long mix; so ask now and then while it has something.
    private func keepAskingEclipse() {
        let hasTabs = all.contains { if case .eclipse = $0.id { true } else { false } }
        guard hasTabs != (keeping != nil) else { return }
        keeping?.cancel()
        keeping = !hasTabs ? nil : Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(240))
                if !Task.isCancelled { lookAtEclipse() }
            }
        }
    }

    private func readPosition(_ bundleID: String, _ source: Media.Source) async {
        let position = await Task.detached { PlayerEvents.access(bundleID) == .allowed ? PlayerEvents.position(bundleID) : nil }.value
        guard let position, let index = all.firstIndex(where: { $0.id == source }) else { return }
        all[index].position = position
        all[index].asOf = .now
    }

    private func readModes(_ media: Media) async {
        // Media Player says with what's playing.
        guard media.id != .mediaPlayer, let id = PlayerEvents.bundleID(media.id) else { return }
        let before = modeChanges
        let now = await Task.detached { PlayerEvents.access(id) == .allowed ? PlayerEvents.modes(id) : nil }.value
        guard let now, before == modeChanges, !Task.isCancelled, now != modes[media.id] else { return }
        modes[media.id] = now
    }

    // MARK: Covers

    private func loadCover(_ media: Media) {
        let track = media.track
        guard covers[track] == nil, loading.insert(track).inserted else { return }
        Task {
            defer { loading.remove(track) }
            // A song that has only just started may not have its cover yet.
            for wait in [0, 1.5, 4, 10] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard all.contains(where: { $0.track == track }) else { return }
                let data: Data?
                switch media.id {
                case .music: data = await Task.detached { PlayerEvents.access(PlayerEvents.musicID) == .allowed ? PlayerEvents.musicCover() : nil }.value
                case .spotify:
                    let url = await Task.detached { PlayerEvents.access(PlayerEvents.spotifyID) == .allowed ? PlayerEvents.spotifyCover() : nil }.value
                    data = if let url { await Self.fetch(url) } else { nil }
                case .mediaPlayer: data = await mediaPlayer.cover(track)
                case .eclipse:
                    guard let url = media.cover else { return }
                    data = await Self.fetch(url)
                }
                // It may be on to the next song by now, and this that one's cover.
                guard all.contains(where: { $0.id == media.id && $0.track == track }) else { return }
                if let image = data.flatMap(NSImage.init(data:)), image.isValid {
                    covers[track] = image
                    return
                }
            }
        }
    }

    /// Without cookies or anything kept, as the address comes from a web page.
    private static func fetch(_ url: URL) async -> Data? {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8_000_000 else { return nil }
        return data
    }

    // MARK: Controls

    func send(_ control: Media.Control, to media: Media, seconds: Double = 0) {
        // Shown at once; what the player says next puts it right.
        if let index = all.firstIndex(where: { $0.id == media.id }), control == .toggle || control == .seek {
            all[index].position = control == .seek ? seconds : all[index].position(at: .now)
            all[index].asOf = .now
            if control == .toggle { all[index].isPlaying.toggle() }
            changed()
        }
        let before = control == .seek ? seeking : nil
        let task = Task {
            await before?.value
            if case .eclipse(let tab) = media.id {
                if await !EclipseControl.control(control, tab: tab, seconds: seconds) { refused(media) }
                return
            }
            if media.id == .mediaPlayer {
                do { try await mediaPlayer.send(control, item: media.track, seconds: seconds) } catch {
                    Self.say(error, from: media.id.name)
                    refused(media)
                }
                return
            }
            guard let id = PlayerEvents.bundleID(media.id) else { return }
            let wasBlocked = blocked.contains { $0.id == id }
            do {
                try await Task.detached { try PlayerEvents.send(control, to: id, seconds: seconds) }.value
                // Just allowed, maybe: now the cover and position can be read.
                if wasBlocked || covers[media.track] == nil { look() }
            } catch PlayerEvents.Failure.notAllowed {
                Self.explainPermission(media.id == .music ? "Music" : "Spotify")
                refused(media)
            } catch { refused(media) }
        }
        if control == .seek { seeking = task }
    }

    /// By shortcut, from any app: the video the island shows, or else the first there is.
    func jump(_ seconds: Double) {
        guard let media = shown.flatMap({ $0.canJump ? $0 : nil }) ?? all.first(where: \.canJump), let place = media.jumped(by: seconds, at: .now) else {
            return Toast.show("No video to move through", symbol: "film")
        }
        send(.seek, to: media, seconds: place)
    }

    // MARK: Pausing later

    func pauseLater(_ when: PauseLater?) {
        pauser?.cancel()
        pausing = when
        guard let when else { return }
        pauser = Task {
            var looked = false
            while !Task.isCancelled {
                switch when.step(all, now: .now) {
                case .callOff: return pausing = nil
                case .wait(let seconds):
                    looked = false
                    try? await Task.sleep(for: .seconds(seconds))
                    // It may have been moved along, or be on to another.
                    if case .ending = when, !Task.isCancelled { look() }
                case .pause:
                    // It can only be told to play or pause, so be sure which it's doing.
                    if case .at = when, !looked {
                        looked = true
                        look()
                        try? await Task.sleep(for: .seconds(1.5))
                        continue
                    }
                    for media in all where media.isPlaying && media.can.contains(.toggle) {
                        if case .ending(let id, _) = when, media.id != id { continue }
                        send(.toggle, to: media)
                    }
                    return pausing = nil
                }
            }
        }
    }

    /// Speed, captions or a like, for the page in one of Eclipse's tabs.
    func set(_ extra: Media.Extra, to value: String, for media: Media) {
        guard case .eclipse(let tab) = media.id, media.extras.contains(extra) else { return }
        if let index = all.firstIndex(where: { $0.id == media.id }) {
            all[index].apply(extra, value, now: .now)
            changed()
        }
        Task { if await !EclipseControl.set(extra, to: value, tab: tab) { refused(media) } }
    }

    func change(_ change: PlayModes.Change, for media: Media) {
        guard let id = PlayerEvents.bundleID(media.id) else { return }
        modeChanges += 1
        modes[media.id, default: PlayModes()].apply(change)
        let mine = modeChanges
        if media.id == .mediaPlayer {
            Task {
                do { try await mediaPlayer.change(change, item: media.track) } catch { Self.say(error, from: media.id.name) }
                if mine == modeChanges { lookAtPlayer() }
            }
            return
        }
        Task {
            do { try await Task.detached { try PlayerEvents.change(change, to: id, track: media.track) }.value } catch PlayerEvents.Failure.notAllowed {
                Self.explainPermission(media.id.name)
            } catch { HopLog.shared.error("\(media.id.name) wouldn't change shuffle, repeat or favorite") }
            // What it says now, whether or not it did it; unless another was pressed meanwhile.
            guard mine == modeChanges else { return }
            await readModes(media)
        }
    }

    /// It didn't do it: the button goes back to what it was, and the player is asked again.
    func refused(_ before: Media) {
        if let index = all.firstIndex(where: { $0.id == before.id }), all[index].track == before.track {
            all[index] = before
            changed()
        }
        look()
    }

    /// Has macOS ask whether Hop may control it.
    func allow(_ player: Blocked) {
        Task {
            let access = await Task.detached { PlayerEvents.access(player.id, asking: true) }.value
            if access == .denied { Self.explainPermission(player.name) }
            loading = []
            look()
            all.forEach { loadCover($0) }
        }
    }

    /// Why Media Player didn't do something.
    static func say(_ error: Error, from name: String) {
        switch error as? MediaPlayerControl.Failure {
        case .notAllowed: explainPermission(name)
        case .refused(let why): Toast.show(String(why.trimmingCharacters(in: .punctuationCharacters).prefix(120)), symbol: "exclamationmark.circle")
        default: Toast.show("\(name) didn\u{2019}t answer", symbol: "exclamationmark.circle")
        }
    }

    static func explainPermission(_ name: String) {
        Toast.show("Allow Hop to control \(name): System Settings \u{25B8} Privacy & Security \u{25B8} Automation", symbol: "lock.fill")
    }

    /// Brings the player, or the tab, to the front.
    func show(_ media: Media) {
        if case .eclipse(let tab) = media.id { return EclipseControl.show(tab: tab) }
        guard let id = PlayerEvents.bundleID(media.id) else { return }
        Self.open(id)
    }

    static func open(_ bundleID: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    /// For Hop Dev's made-up states and for checks.
    func pretend(_ media: [Media], covers: [String: NSImage] = [:], blocked: [Blocked] = [], modes: [Media.Source: PlayModes] = [:]) {
        self.blocked = blocked
        self.modes = modes
        all = media
        self.covers = covers
        changed()
    }
}

/// Distributed notifications wait while an app is in the background, as Hop always is,
/// unless they're asked for at once; only this older way of listening can ask.
@MainActor
private final class Listener: NSObject {
    private weak var controller: MediaController?

    init(_ controller: MediaController) {
        self.controller = controller
        super.init()
        let center = DistributedNotificationCenter.default()
        for (name, action) in [("com.apple.Music.playerInfo", #selector(music)), ("com.spotify.client.PlaybackStateChanged", #selector(spotify)),
                               (Eclipse.mediaChanged, #selector(eclipse)), (MediaPlayerControl.changed, #selector(mediaPlayer))] {
            center.addObserver(self, selector: action, name: .init(name), object: nil, suspensionBehavior: .deliverImmediately)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(quit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func music(_ note: Notification) { controller?.heard(Media(music: note.userInfo ?? [:]), from: .music) }
    @objc private func spotify(_ note: Notification) {
        let media = Media(spotify: note.userInfo ?? [:])
        if let media { MusicPicks.heard(media) }
        controller?.heard(media, from: .spotify)
    }
    @objc private func eclipse(_ note: Notification) { controller?.lookAtEclipse() }
    @objc private func mediaPlayer(_ note: Notification) { controller?.lookAtPlayer() }
    @objc private func quit(_ note: Notification) {
        guard let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier else { return }
        controller?.quit(id)
    }
}
