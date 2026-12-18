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
        #expect(video.choices == [.video(maxHeight: nil), .sharpest, .video(maxHeight: 720), .audio(.m4a), .audio(.mp3)])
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
        for choice in [VideoDownload.Choice.video(maxHeight: 720), .sharpest, .audio(.mp3)] {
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
            #expect(try VideoDownload.moveResult(from: work, to: folder).lastPathComponent == expected)
        }
        #expect(throws: VideoDownload.Problem.self) { try VideoDownload.moveResult(from: work, to: folder) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }
}
