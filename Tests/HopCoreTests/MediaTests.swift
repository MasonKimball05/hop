import Foundation
import Testing
@testable import HopCore

@Suite struct MediaTests {
    private let now = Date(timeIntervalSince1970: 1000)

    /// As Music sent it.
    @Test func music() throws {
        let info: [AnyHashable: Any] = ["Album": "ARK", "Artist": "Gareth Coker", "Name": "Ice Titan (Extinction)", "PersistentID": NSNumber(value: 3_559_880_222_181_668_145 as Int64),
                                        "Player State": "Playing", "Total Time": NSNumber(value: 137_210)]
        let song = try #require(Media(music: info, now: now))
        #expect(song.title == "Ice Titan (Extinction)" && song.artist == "Gareth Coker" && song.isPlaying && song.duration == 137.21 && song.position == nil)
        #expect(song.track == "31673C337613B531") // as its scripting gives it
        #expect(Media(music: ["Player State": "Stopped"]) == nil && Media(music: [:]) == nil)
    }

    @Test func spotify() throws {
        let song = try #require(Media(spotify: ["Name": "Song", "Player State": "Paused", "Duration": NSNumber(value: 200_000), "Playback Position": NSNumber(value: 12.5), "Track ID": "spotify:track:1"], now: now))
        #expect(!song.isPlaying && song.duration == 200 && song.position(at: now + 30) == 12.5 && song.track == "spotify:track:1")
    }

    @Test func eclipse() throws {
        var said = ["ID  ": "t1", "Ettl": "Blue in Green", "Eart": "Miles Davis", "Ealb": "", "Esta": "playing", "Epos": "83.20", "Edur": "337.00", "Ecan": "toggle next seek fly",
                    "Eimg": "https://example.com/a.jpg"]
        let song = try #require(Media(eclipse: said, now: now))
        #expect(song.id == .eclipse(tab: "t1") && song.album == nil && song.can == [.toggle, .next, .seek])
        #expect(song.position(at: now + 10) == 93.2 && song.position(at: now + 1000) == 337)
        for bad in ["http://example.com/a.jpg", "file:///etc/passwd", "javascript:1"] {
            said["Eimg"] = bad
            #expect(Media(eclipse: said)?.cover == nil)
        }
        said["Edur"] = ""; said["Epos"] = "nan"
        #expect(Media(eclipse: said)?.duration == nil && Media(eclipse: said)?.position == nil)
        #expect(Media(eclipse: ["Ettl": "No tab"]) == nil)
    }

    @Test func whichShows() {
        func media(_ id: Media.Source, _ plays: Bool) -> Media { Media(id: id, title: "x", isPlaying: plays, track: "x") }
        let song = media(.music, true), tab = media(.eclipse(tab: "a"), true)
        var all = Media.updated([], with: [song], from: { $0 == .music })
        // What starts goes first; pausing it leaves it where it was, and the other shows.
        all = Media.updated(all, with: [tab], from: { $0 != .music })
        #expect(all.map(\.id) == [tab.id, song.id] && Media.shown(all, chosen: nil)?.id == tab.id)
        #expect(Media.shown(all, chosen: .music)?.id == .music)
        all = Media.updated(all, with: [media(tab.id, false)], from: { $0 != .music })
        #expect(all.map(\.id) == [tab.id, song.id] && Media.shown(all, chosen: nil)?.id == .music)
        // Gone: its tab closed.
        #expect(Media.updated(all, with: [], from: { $0 != .music }).map(\.id) == [.music])
        #expect(Media.shown([], chosen: .music) == nil)
    }

    @Test func pausedMusicTakesNoRoom() {
        var music = Island.Activity(.music, "Song")
        #expect(Island.stage(isOpen: false, message: nil, dictating: false, activities: [music]) == .beside)
        music.isQuiet = true
        #expect(Island.stage(isOpen: false, message: nil, dictating: false, activities: [music]) == .rest)
        #expect(Island.beside([music, .init(.awake, "Awake")])?.kind == .awake)
        #expect(Island.stage(isOpen: true, message: nil, dictating: false, activities: [music]) == .open(.home, cards: 1))
    }

    @Test func atDoubleSpeed() throws {
        let said = ["ID  ": "t1", "Ettl": "Talk", "Esta": "playing", "Epos": "10", "Edur": "3600", "Erat": "2"]
        #expect(Media(eclipse: said, now: now)?.position(at: now + 120) == 250)
        for bad in ["", "0", "nan", "-1"] {
            #expect(Media(eclipse: said.merging(["Erat": bad]) { $1 }, now: now)?.position(at: now + 120) == 130)
        }
    }

    @Test func whatAVideoPageOffers() throws {
        let said = ["ID  ": "t1", "Ettl": "Talk", "Esta": "playing", "Epos": "95", "Edur": "100", "Ecan": "toggle seek speed captions like", "Ecap": "off", "Elik": ""]
        var talk = try #require(Media(eclipse: said, now: now))
        #expect(talk.extras == [.speed, .captions, .like] && talk.can == [.toggle, .seek] && talk.hasCaptions == false && talk.isLiked == nil)
        #expect(talk.canJump && talk.jumped(by: 10, at: now) == 100 && talk.jumped(by: -10, at: now + 2) == 87 && talk.jumped(by: -200, at: now) == 0)
        // Twice as fast from here on, not from when it was last asked.
        talk.apply(.speed, "2", now: now + 1)
        #expect(talk.speed == 2 && talk.position(at: now + 2) == 98)
        talk.apply(.like, "on", now: now); talk.apply(.captions, "on", now: now)
        #expect(talk.isLiked == true && talk.hasCaptions == true)
        #expect(Media.speeds.map(\.description) == ["0.25", "0.5", "0.75", "1.0", "1.25", "1.5", "1.75", "2.0"])
        // An Eclipse from before these, a live stream, a song, and Media Player.
        let old = try #require(Media(eclipse: ["ID  ": "t1", "Ettl": "Talk", "Ecan": "toggle seek"]))
        #expect(old.extras.isEmpty && !old.canJump && !Media(id: .music, title: "x", isPlaying: true, duration: 200, track: "x").canJump)
        #expect(Media(mediaPlayer: said)?.extras == [])
    }

    @Test func linksToAVideo() throws {
        func video(_ page: String) throws -> Media { try #require(Media(eclipse: ["ID  ": "t1", "Ettl": "Talk", "Esta": "paused", "Epos": "755.9", "Edur": "900", "pURL": page])) }
        for page in ["https://www.youtube.com/watch?list=PL1&v=aB-9_x&si=me&t=3", "https://music.youtube.com/watch?v=aB-9_x", "https://m.youtube.com/shorts/aB-9_x"] {
            let video = try video(page)
            #expect(video.link?.absoluteString == "https://www.youtube.com/watch?v=aB-9_x" && video.link(at: now)?.absoluteString == "https://youtu.be/aB-9_x?t=755")
        }
        // A small player going on over YouTube's front page.
        for page in ["https://www.youtube.com/", "https://www.youtube.com/watch?v=", "https://www.youtube.com/watch?v=a%26b", "file:///etc/passwd", "javascript:1", ""] { #expect(try video(page).link == nil) }
        let other = try video("https://vimeo.com/123?utm_source=x")
        #expect(other.link?.absoluteString == "https://vimeo.com/123" && other.link(at: now) == nil)
        // Not YouTube, whatever it's called.
        #expect(try video("https://notyoutube.com/watch?v=abc").link(at: now) == nil)
    }

    @Test func chapters() throws {
        var said = ["ID  ": "t1", "Ettl": "Talk", "Esta": "playing", "Epos": "94", "Edur": "900", "Ecan": "seek mini", "Emin": "off", "Echp": "0\tIntro\n95.5\tPlanting\tseeds\nnan\tBad\n-1\tBad\nBad\n300\tWatering"]
        let talk = try #require(Media(eclipse: said, now: now))
        #expect(talk.chapters.map(\.title) == ["Intro", "Planting\tseeds", "Watering"] && talk.extras == [.mini] && talk.isMini == false)
        #expect(talk.chapter(at: now)?.title == "Intro" && talk.chapter(at: now + 2)?.start == 95.5 && talk.chapter(at: now + 800)?.title == "Watering")
        said["Ecan"] = "toggle" // nothing to jump with
        #expect(Media(eclipse: said)?.chapters == [])
    }

    @Test func pausingLater() {
        let first = PauseLater.at(now + 60)
        #expect(first.step([], now: now) == .wait(60) && first.step([], now: now + 60) == .pause)
        var video = Media(id: .eclipse(tab: "a"), title: "Talk", isPlaying: true, duration: 100, position: 0, asOf: now, track: "x")
        let ending = PauseLater.ending(video.id, title: "Talk")
        #expect(ending.step([video], now: now) == .wait(30) && ending.step([video], now: now + 80) == .wait(10) && ending.step([video], now: now + 95) == .wait(2))
        #expect(ending.step([video], now: now + 99) == .pause)
        video.speed = 2
        #expect(ending.step([video], now: now + 49.5) == .pause)
        video.isPlaying = false
        #expect(ending.step([video], now: now + 99) == .wait(5))
        video.title = "The next one"
        #expect(ending.step([video], now: now) == .callOff && ending.step([], now: now) == .callOff)
    }

    private func tab(_ id: String, _ plays: Bool, at position: Double? = 100, asOf: Date) -> Media {
        Media(id: .eclipse(tab: id), title: "x", isPlaying: plays, duration: 3600, position: position, asOf: asOf, track: "x")
    }

    /// Asked again, with nothing new but the time.
    @Test func timePassingIsNoNews() {
        #expect(tab("a", false, asOf: now).isSame(as: tab("a", false, asOf: now + 240)))
        #expect(tab("a", true, asOf: now).isSame(as: tab("a", true, at: 341, asOf: now + 240)))
        #expect(!tab("a", true, asOf: now).isSame(as: tab("a", true, asOf: now + 240))) // it got stuck, or went back
        #expect(!tab("a", false, asOf: now).isSame(as: tab("a", false, at: 500, asOf: now + 240)))
        #expect(!tab("a", true, asOf: now).isSame(as: tab("a", false, asOf: now)))
        #expect(!tab("a", true, at: nil, asOf: now).isSame(as: tab("a", true, at: 0, asOf: now)))
    }

    @Test func pausedAndLeftItGoes() {
        var paused = PausedMedia()
        let eclipse: (Media.Source) -> Bool = { $0 != .music }
        func ask(_ after: Double, _ tabs: [Media]) -> [String] {
            paused.keeping(tabs, from: eclipse, now: now + after).map { if case .eclipse(let tab) = $0.id { tab } else { "" } }
        }
        let left = tab("left", false, asOf: now), playing = tab("playing", true, asOf: now)
        // Asking again every few minutes doesn't put it off, nor does another tab.
        #expect(ask(0, [left]) == ["left"] && ask(240, [left, playing]) == ["left", "playing"])
        #expect(paused.next([left, playing]) == now + 600)
        _ = paused.keeping([], from: { $0 == .music }, now: now + 300)
        #expect(ask(601, [left, playing]) == ["playing"] && paused.isOver(left, now: now + 601))
        #expect(ask(900, [left]).isEmpty) // and it stays gone
        // Until it plays again, or you open the page.
        #expect(ask(1000, [tab("left", true, asOf: now)]) == ["left"] && ask(1001, [left]) == ["left"])
        #expect(ask(1700, [left]).isEmpty)
        paused.startOver()
        #expect(ask(1701, [left]) == ["left"])
    }

    @Test func clock() { #expect(Media.clock(187.9) == "3:07" && Media.clock(3765) == "1:02:45" && Media.clock(-1) == "0:00") }
}

@Suite struct PlayModesTests {
    @Test func repeatGoesRound() {
        #expect(PlayModes.next(after: .off, in: .music) == .all && PlayModes.next(after: .all, in: .music) == .one && PlayModes.next(after: .one, in: .music) == .off)
        #expect(PlayModes.next(after: .all, in: .spotify) == .off)
    }

    @Test func changesOnlyWhatWasPressed() {
        var modes = PlayModes(shuffles: false, repeats: .off, isFavorite: nil)
        modes.apply(.shuffle(true))
        modes.apply(.repeats(.one))
        #expect(modes == PlayModes(shuffles: true, repeats: .one, isFavorite: nil))
    }
}
