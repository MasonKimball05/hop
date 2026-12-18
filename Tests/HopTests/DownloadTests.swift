import Foundation
import Testing
@testable import Hop
@testable import HopCore

/// Download Video against a stand-in for yt-dlp: no network, and files only in a
/// temporary folder.
@MainActor
@Suite(.serialized) final class DownloadTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "hop-tests-\(UUID().uuidString)")
    var saved: URL { root.appending(path: "Saved") }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// Links end in what should happen: "ok", "list", "gone", "slow".
    private func model(ffmpeg: Bool = true, installed: Bool = true) throws -> LauncherModel {
        let bin = root.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = #"""
        #!/bin/sh
        for last; do :; done
        case "$*" in *" -J "*)
          case "$last" in
            *list) echo '{"_type": "playlist", "title": "Talks", "entries": [{"title": "One", "url": "https://v.test/1ok"}, {"title": "Two", "url": "https://v.test/2ok"}, {"title": "Three", "url": "https://v.test/3ok"}]}';;
            *gone) echo 'ERROR: [x] 1: Video unavailable' >&2; exit 1;;
            *) echo "{\"title\": \"Zoo\", \"duration\": 19, \"webpage_url\": \"$last\", \"formats\": [{\"vcodec\": \"avc1\", \"height\": 720}]}";;
          esac; exit;;
        esac
        while [ "$1" != "-P" ]; do shift; done
        echo partial > "$2/Zoo.mp4.part"
        echo 'HOPDL|downloading|50|200|NA|avc1'
        case "$last" in
          *slow) exec sleep 30;;
          *gone) echo 'ERROR: [x] 1: Video unavailable' >&2; exit 1;;
        esac
        rm "$2/Zoo.mp4.part"; echo film > "$2/Zoo.mp4"
        """#
        for (name, text) in [("yt-dlp", script), ("ffmpeg", "#!/bin/sh\n")] where installed && (name != "ffmpeg" || ffmpeg) {
            let file = bin.appending(path: name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let model = LauncherModel()
        let saved = saved
        model.downloads = VideoDownloader(.init(tools: [bin.path], work: root.appending(path: "work"), folder: { saved }, lookUpPause: .zero))
        model.refresh()
        return model
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "\(what)")
    }

    private func files(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func aPastedLinkOpensThePageAndDownloads() async throws {
        let model = try model()
        model.query = "https://v.test/watch?v=ok"
        #expect(model.rows.first?.id == "download" && model.downloads.lookUp == nil)  // (not asked about yet)
        model.performSelected()
        #expect(model.mode.title == "Download Video" && model.rows.map(\.id) == ["download-wait"])
        try await wait("the choices") { model.rows.count == 3 }
        #expect(model.rows[0].section == "Zoo \u{00B7} 0:19")
        #expect(model.rows.map(\.title) == ["Video, 720p", "Just the Sound, M4A", "Just the Sound, MP3"])
        model.performSelected()
        #expect(model.query.isEmpty && model.downloads.active.count == 1)
        try await wait("the file") { model.downloads.active.isEmpty }
        #expect(model.rows.first?.actionName == "Play" && model.rows.first?.fileURL?.lastPathComponent == "Zoo.mp4")
        #expect(files(saved) == ["Zoo.mp4"])
        try await wait("its folder to go") { files(root.appending(path: "work")).isEmpty }
    }

    @Test func aPlaylistRunsTwoAtATimeAndKeepsEveryFile() async throws {
        let model = try model()
        model.enter(.command(LauncherModel.downloadPage))
        model.query = "v.test/a/list"
        try await wait("the list") { model.rows.count == 6 }
        #expect(model.rows[0].title == "Download All 3 Videos" && model.rows[3].title == "One")
        model.performSelected()
        #expect(model.downloads.jobs.filter { $0.state == .waiting }.count == 1)
        #expect(model.rows.map(\.title) == ["One", "Two", "Three"])
        try await wait("all three") { model.downloads.active.isEmpty }
        #expect(files(saved) == ["Zoo 2.mp4", "Zoo 3.mp4", "Zoo.mp4"])
    }

    @Test func cancellingLeavesNothingAndFailingSaysWhy() async throws {
        let model = try model()
        model.enter(.command(LauncherModel.downloadPage))
        model.query = "https://v.test/slow"
        try await wait("the choices") { model.rows.count == 3 }
        model.performSelected()
        try await wait("progress") { model.rows.first?.accessory == "25%" }
        // In the main search too, while it's going.
        model.enter(.search)
        #expect(model.rows.contains { $0.id == "downloading" && $0.accessory == "25%" })
        model.enter(.command(LauncherModel.downloadPage))
        let cancel = try #require(model.selectedActions.firstIndex { $0.title == "Cancel" })
        model.toggleActions()
        model.performAction(at: cancel)
        #expect(model.downloads.jobs.isEmpty)
        try await wait("its folder to go") { files(root.appending(path: "work")).isEmpty }
        #expect(files(saved).isEmpty)

        model.query = "https://v.test/gone"
        try await wait("the problem") { model.rows.first?.id == "download-problem" }
        #expect(model.rows.first?.title == "Video unavailable")
        let video = try #require(VideoDownload.link("https://v.test/gone").map { try VideoDownload.found(in: Data(#"{"title": "Gone", "url": "https://v.test/gone"}"#.utf8), at: $0) })
        guard case .video(let gone) = video else { Issue.record("not a video"); return }
        model.query = ""
        model.downloads.download([gone], as: .audio(.mp3))
        try await wait("it to fail") { model.downloads.active.isEmpty }
        #expect(model.rows.first?.subtitle == "Video unavailable" && model.rows.first?.actionName == "Try Again" && files(saved).isEmpty)
    }

    @Test func isFoundByWhatPeopleCallIt() throws {
        let model = try model()
        for text in ["youtube downloader", "youtube down", "YouTube", "video downloader", "save video", "yt-dlp", "ytdlp", "youtube downlaoder"] {
            model.query = text
            #expect(model.rows.contains { $0.id == "cmd:Download Video" && $0.title == "Download Video" }, "\(text)")
        }
        model.query = "youtube downloader"
        #expect(model.rows.first?.id == "cmd:Download Video")
        // Not for letters scattered through a name it doesn't show.
        model.query = "ytbr"
        #expect(!model.rows.contains { $0.id == "cmd:Download Video" })
    }

    @Test func withoutTheToolsItSaysWhatToInstall() throws {
        let without = try model(installed: false)
        #expect(!without.commands.contains { $0.name == "Download Video" })
        without.query = "https://v.test/ok"
        #expect(!without.rows.contains { $0.id == "download" })
        without.query = "download https://v.test/ok"
        #expect(without.rows.first?.id == "download")
        var copied = ""
        without.writeClipboard = { copied = $0 }
        without.performSelected()
        #expect(without.rows.map(\.id) == ["download-tools"])
        without.performSelected()
        #expect(copied == "brew install yt-dlp ffmpeg")
        let half = try model(ffmpeg: false)
        #expect(half.commands.contains { $0.name == "Download Video" } && !half.downloads.isReady)
    }
}
