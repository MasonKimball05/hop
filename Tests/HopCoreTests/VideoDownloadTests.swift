import Foundation
import Testing
@testable import HopCore

@Suite struct VideoDownloadTests {
    let page = URL(string: "https://www.youtube.com/watch?v=abc")!

    @Test func onlyWebLinksCount() {
        #expect(VideoDownload.link(" https://youtu.be/abc\n")?.absoluteString == "https://youtu.be/abc")
        for text in ["file:///etc/passwd", "ytsearch:cats", "--exec=ls", "https://a.com b", "youtube", "http://localhost/x", ""] {
            #expect(VideoDownload.link(text) == nil, "\(text)")
        }
        #expect(VideoDownload.link(fromCommand: "Download youtube.com/watch?v=abc")?.absoluteString == "https://youtube.com/watch?v=abc")
        #expect(VideoDownload.link(fromCommand: "download https://vimeo.com/1")?.host == "vimeo.com")
        for text in ["download", "download report", "download report.pdf", "download file://a.b/c", "https://vimeo.com/1"] {
            #expect(VideoDownload.link(fromCommand: text) == nil, "\(text)")
        }
        #expect(VideoDownload.site(page) == "youtube.com")
    }

    @Test func readsAVideoAndOffersWhatItHas() throws {
        let json = """
        {"title": "Zoo", "uploader": "jawed", "duration": 3723, "webpage_url": "https://www.youtube.com/watch?v=abc", "formats": [
         {"vcodec": "none", "acodec": "mp4a"}, {"vcodec": "avc1.4d", "height": 1080}, {"vcodec": "avc1.4d", "height": 720},
         {"vcodec": "avc1.4d", "height": 144}, {"vcodec": "vp9", "height": 2160}]}
        """
        guard case .video(let video) = try VideoDownload.found(in: Data(json.utf8), at: page) else { Issue.record("not a video"); return }
        #expect(video.details == "jawed \u{00B7} 1:02:03" && !video.isLive)
        #expect(video.choices == [.video(maxHeight: nil), .mkv(maxHeight: nil), .video(maxHeight: 720), .audio(.m4a), .audio(.mp3)])
        let song = #"{"title": "Song", "formats": [{"vcodec": "none"}]}"#
        guard case .video(let audio) = try VideoDownload.found(in: Data(song.utf8), at: page) else { Issue.record("not a video"); return }
        #expect(audio.url == page && audio.choices == [.audio(.m4a), .audio(.mp3)])
    }

    @Test func readsAPlaylistWithoutWhatIsntAVideo() throws {
        let json = """
        {"_type": "playlist", "title": "Talks", "entries": [{"_type": "url", "title": "One", "url": "https://youtu.be/1"},
         {"_type": "url", "ie_key": "YoutubeTab", "title": "Shorts", "url": "https://youtube.com/@a/shorts"}, {"title": "No link"}]}
        """
        guard case .playlist(let list) = try VideoDownload.found(in: Data(json.utf8), at: page) else { Issue.record("not a playlist"); return }
        #expect(list.title == "Talks" && list.videos.map(\.title) == ["One"])
        #expect(throws: VideoDownload.Problem.self) { try VideoDownload.found(in: Data(#"{"_type": "playlist", "entries": []}"#.utf8), at: page) }
        #expect(throws: VideoDownload.Problem.self) { try VideoDownload.found(in: Data("oops".utf8), at: page) }
    }

    @Test func theLinkIsAlwaysLastAndNeverAnOption() {
        let folder = URL(filePath: "/tmp/x")
        for choice in [VideoDownload.Choice.video(maxHeight: 720), .mkv(maxHeight: nil), .audio(.mp3)] {
            let arguments = VideoDownload.arguments(for: choice, of: page, into: folder)
            #expect(arguments.suffix(2) == ["--", page.absoluteString] && arguments.first == "--ignore-config")
        }
        #expect(VideoDownload.arguments(for: .video(maxHeight: 720), of: page, into: folder).contains { $0.contains("[height<=?720]") })
        #expect(VideoDownload.arguments(for: .audio(.mp3), of: page, into: folder).contains("mp3"))
    }

    @Test func followsProgress() {
        #expect(VideoDownload.Progress(line: "HOPDL|downloading|50|200|NA|avc1") == .init(stage: "Downloading video", percent: 25))
        #expect(VideoDownload.Progress(line: "HOPDL|downloading|50|NA|100.5|none")?.percent == 49)
        #expect(VideoDownload.Progress(line: "HOPDL|downloading|50|NA|NA|none") == .init(stage: "Downloading audio", percent: nil))
        #expect(VideoDownload.Progress(line: "HOPDL|finished|50|50|NA|avc1")?.percent == 100)
        #expect(VideoDownload.Progress(line: "[Merger] Merging formats into \"x\"")?.percent == nil)
        #expect(VideoDownload.Progress(line: "[youtube] abc: Downloading webpage") == nil)
        #expect(VideoDownload.error(in: "WARNING: x\nERROR: [youtube] abc: Video unavailable\n") == "Video unavailable")
        #expect(VideoDownload.error(in: "WARNING: x") == nil)
    }

    @Test func movesTheFileWithoutReplacingOne() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "hop-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appending(path: "work"), folder = root.appending(path: "Videos")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        for expected in ["A [1].mp4", "A [1] 2.mp4"] {
            try Data("film".utf8).write(to: work.appending(path: "A [1].mp4"))
            try Data("much longer".utf8).write(to: work.appending(path: "A [1].f1.mp4.part"))
            #expect(try VideoDownload.moveResult(from: work, to: folder)[0].lastPathComponent == expected)
        }
        #expect(throws: VideoDownload.Problem.self) { try VideoDownload.moveResult(from: work, to: folder) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test func asksForSubtitlesTheVideoHas() throws {
        let json = """
        {"title": "Zoo", "formats": [{"vcodec": "avc1", "height": 720}], "subtitles": {"en": [{"name": "English"}], "live_chat": [{}]},
         "automatic_captions": {"el-orig": [{"name": "Greek (Original)"}], "fr": [{"name": "French"}], "de": [{"name": "German"}]}}
        """
        guard case .video(let video) = try VideoDownload.found(in: Data(json.utf8), at: page) else { Issue.record("not a video"); return }
        #expect(video.subtitles.map(\.code) == ["en"] && video.captions.map(\.name) == ["French", "German", "Greek (Original)"] && video.hasSpoken)
        let wanted = VideoDownload.Subtitles(languages: ["en", "fr", "ja"], spoken: true, saving: .inside)
        let used = wanted.inside(video)
        #expect(used.languages == ["en", "fr"] && used.spoken && used.summary == "Spoken Language and 2 more")
        func arguments(_ subtitles: VideoDownload.Subtitles, _ choice: VideoDownload.Choice) -> [String] {
            VideoDownload.arguments(for: choice, of: page, subtitles: subtitles, into: URL(filePath: "/tmp/x"))
        }
        let film = arguments(used, .mkv(maxHeight: 1440))
        #expect(film.contains("en,fr,.*-orig") && film.contains("--embed-subs") && film.contains { $0.contains("[height<=?1440]") } && film.suffix(2).first == "--")
        // Sound has nowhere for them, so they stay files.
        #expect(!arguments(used, .audio(.opus)).contains("--embed-subs") && used.keepsFiles(for: .audio(.opus)) && !used.keepsFiles(for: .mkv(maxHeight: nil)))
        #expect(!arguments(.none, .video(maxHeight: nil)).contains("--write-subs"))
        #expect(!arguments(.none, .audio(.wav)).contains("--embed-thumbnail"))
        #expect(VideoDownload.error(in: "ERROR: Unable to download video subtitles for 'de': HTTP Error 429: Too Many Requests")?.contains("subtitles") == true)
    }

    @Test func subtitlesKeepTheirVideosName() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "hop-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appending(path: "work"), folder = root.appending(path: "Videos")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        func fill() throws {
            try Data("film".utf8).write(to: work.appending(path: "A [1].mp4"))
            try Data("longer than the film".utf8).write(to: work.appending(path: "A [1].en.srt"))
        }
        try fill()
        #expect(try VideoDownload.moveResult(from: work, to: folder, keepingSubtitles: true).map(\.lastPathComponent) == ["A [1].mp4", "A [1].en.srt"])
        // Only the subtitles are left there, and still both get the new name.
        try FileManager.default.removeItem(at: folder.appending(path: "A [1].mp4"))
        try fill()
        #expect(try VideoDownload.moveResult(from: work, to: folder, keepingSubtitles: true).map(\.lastPathComponent) == ["A [1] 2.mp4", "A [1] 2.en.srt"])
        try fill()
        #expect(try VideoDownload.moveResult(from: work, to: folder).map(\.lastPathComponent) == ["A [1].mp4"])
    }

    @Test func captionsThatScrollShowOneAtATime() {
        func srt(_ times: [(Int, Int)]) -> String {
            times.enumerated().map { "\($0 + 1)\n00:00:\(String(format: "%02d", $1.0)),000 --> 00:00:\(String(format: "%02d", $1.1)),000\nline \($0)\n" }.joined(separator: "\n")
        }
        let fixed = VideoDownload.unscrolled(srt([(0, 4), (2, 6), (4, 8), (6, 10)]))
        #expect(fixed?.contains("00:00:00,000 --> 00:00:02,000\nline 0") == true && fixed?.contains("00:00:06,000 --> 00:00:10,000\nline 3") == true)
        #expect(VideoDownload.unscrolled(srt([(0, 2), (2, 4), (4, 7), (6, 8)])) == nil)
        #expect(VideoDownload.unscrolled("not subtitles") == nil)
    }
}
