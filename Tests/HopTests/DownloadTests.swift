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
            *subs) echo "{\"title\": \"Zoo\", \"webpage_url\": \"$last\", \"formats\": [{\"vcodec\": \"avc1\", \"height\": 1080}, {\"vcodec\": \"vp9\", \"height\": 2160}], \"subtitles\": {\"en\": [{\"name\": \"English\"}]}, \"automatic_captions\": {\"en-orig\": [{\"name\": \"English (Original)\"}]}}";;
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
        try await wait("the choices") { model.rows.count > 3 }
        #expect(model.rows[0].section == "Zoo \u{00B7} 0:19")
        #expect(model.rows.map(\.title).prefix(4) == ["Video, 720p", "Just the Sound, M4A", "Just the Sound, MP3", "Other Formats\u{2026}"])
        model.performSelected()
        #expect(model.query.isEmpty && model.downloads.active.count == 1)
        try await wait("the file") { model.downloads.active.isEmpty }
        #expect(model.selectedRow?.actionName == "Play" && model.selectedRow?.fileURL?.lastPathComponent == "Zoo.mp4")
        #expect(files(saved) == ["Zoo.mp4"])
        try await wait("its folder to go") { files(root.appending(path: "work")).isEmpty }
    }

    @Test func aPlaylistRunsTwoAtATimeAndKeepsEveryFile() async throws {
        let model = try model()
        model.enter(.command(LauncherModel.downloadPage))
        model.query = "v.test/a/list"
        try await wait("the list") { model.rows.contains { $0.title == "Three" } }
        #expect(model.rows[0].title == "Download All 3 Videos" && model.rows.contains { $0.title == "One" })
        model.performSelected()
        #expect(model.downloads.jobs.filter { $0.state == .waiting }.count == 1)
        #expect(model.rows.map(\.title) == ["Download Another", "One", "Two", "Three"])
        try await wait("all three") { model.downloads.active.isEmpty }
        #expect(files(saved) == ["Zoo 2.mp4", "Zoo 3.mp4", "Zoo.mp4"])
    }

    @Test func cancellingLeavesNothingAndFailingSaysWhy() async throws {
        let model = try model()
        model.enter(.command(LauncherModel.downloadPage))
        model.query = "https://v.test/slow"
        try await wait("the choices") { model.rows.count > 3 }
        model.performSelected()
        try await wait("progress") { model.selectedRow?.accessory == "25%" }
        // In the main search too, while it's going.
        model.enter(.search)
        #expect(model.rows.contains { $0.id == "downloading" && $0.accessory == "25%" })
        model.enter(.command(LauncherModel.downloadPage))
        model.moveSelection(1)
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
        #expect(model.rows.last?.subtitle == "Video unavailable" && model.rows.last?.actionName == "Try Again" && files(saved).isEmpty)
    }

    /// It used to show only what was done, with no way on from there.
    @Test func anotherAfterOneIsDone() async throws {
        let model = try model()
        var copied: String?
        model.readClipboard = { copied }
        model.enter(.command(LauncherModel.downloadPage))
        #expect(model.rows.map(\.id) == ["page-prompt"])
        try await get("https://v.test/1ok", with: model)
        model.enter(.command(LauncherModel.downloadPage))
        #expect(model.rows.map(\.title) == ["Download Another", "Zoo"] && model.selection == 0)
        model.performSelected()
        #expect(model.query.isEmpty && model.message == "Copy a link to a video first")
        copied = "https://v.test/2ok"
        model.performSelected()
        #expect(model.query == copied)
        try await get("https://v.test/2ok", with: model)
        // Copied with the page up, and one that's been downloaded already.
        model.addClip("https://v.test/3ok")
        #expect(model.rows.first?.title == "Use the Link You Copied")
        model.addClip("https://v.test/2ok")
        #expect(model.rows.first?.title == "Download the Link You Copied Again")
        model.selection = 0
        model.performSelected()
        try await get("https://v.test/2ok", with: model)
        #expect(model.downloads.jobs.count == 3)
    }

    private func get(_ link: String, with model: LauncherModel) async throws {
        model.query = link
        try await wait("the choices") { model.rows.first?.id.hasPrefix("download-as") == true }
        model.performSelected()
        #expect(model.selectedRow?.id.hasPrefix("job:") == true)
        try await wait("the file") { model.downloads.active.isEmpty }
    }

    @Test func theIslandsPageDownloadsToo() async throws {
        let model = try model(), desk = DownloadDesk(model.downloads)
        defer { for key in [DownloadOptions.formatKey, DownloadOptions.languagesKey, DownloadOptions.spokenKey, DownloadOptions.savingKey] { UserDefaults.standard.removeObject(forKey: key) } }
        model.workChanged = { desk.sync() }
        var copied: String?
        desk.readClipboard = { copied }
        desk.paste()
        #expect(desk.problem != nil && desk.state == nil)
        copied = "https://v.test/a/list"
        desk.paste()
        #expect(desk.state == .looking && desk.problem == nil)
        // The launcher's own look-up leaves it alone.
        model.enter(.command(LauncherModel.downloadPage))
        try await wait("the list") { desk.videos.count == 3 }
        #expect(desk.isPlaylist && desk.picked == [0, 1, 2] && desk.heights.first == 1080)
        desk.picked = [0, 2]
        desk.format = .mkv
        desk.height = 720
        desk.subtitles = .init(languages: ["en"], saving: .both)
        #expect(desk.heights.first == 2160 && DownloadOptions.subtitles.languages == ["en"])
        desk.download()
        #expect(desk.jobs.map(\.video.title) == ["One", "Three"] && desk.jobs.allSatisfy { $0.choice == .mkv(maxHeight: 720) && $0.subtitles.languages == ["en"] })
        #expect(desk.state == nil && desk.videos.isEmpty)
        try await wait("both") { desk.downloads.active.isEmpty }
        // One with no subtitles isn't asked for any.
        desk.look(at: URL(string: "https://v.test/ok"))
        try await wait("the video") { desk.videos.count == 1 }
        #expect(desk.usedSubtitles.isEmpty && desk.heights == [720])
    }

    @Test func afterwardsItPlaysAndSendsWhatAskedForIt() async throws {
        let model = try model(), downloads = model.downloads
        var played: [[String]] = [], sent: [String] = []
        downloads.play = { played.append($0.map(\.lastPathComponent)) }
        downloads.send = { file in
            sent.append(file.lastPathComponent)
            if sent.count > 1 { throw ServiceError.message("the library already has a file with that name") }
        }
        func video(_ link: String) throws -> VideoDownload.Video {
            guard case .video(let video) = try VideoDownload.found(in: Data("{}".utf8), at: URL(string: link)!) else { throw CocoaError(.featureUnsupported) }
            return video
        }
        downloads.download([try video("https://v.test/1ok"), try video("https://v.test/gone"), try video("https://v.test/2ok")], as: .audio(.flac), after: .init(plays: true, isSent: true))
        try await wait("all of it") { downloads.active.isEmpty && downloads.sending.isEmpty && sent.count == 2 }
        #expect(played.count == 1 && played.first?.count == 2) // together, at the end
        #expect(downloads.jobs.filter { $0.sending == .done }.count == 1)
        #expect(downloads.jobs.contains { $0.sending == .failed("The library already has a file with that name.") })
    }

    @Test func cancellingTheLastPlaysWhatsDone() async throws {
        let downloads = try model().downloads
        var played = 0
        downloads.play = { played += $0.count }
        for (link, json) in [("1ok", "{}"), ("slow", "{}")] {
            guard case .video(let video) = try VideoDownload.found(in: Data(json.utf8), at: URL(string: "https://v.test/\(link)")!) else { return }
            downloads.download([video], as: .audio(.m4a), after: .init(plays: true))
        }
        try await wait("the first") { downloads.active.count == 1 }
        #expect(played == 0)
        downloads.remove(try #require(downloads.active.first).id)
        #expect(played == 1)
    }

    @Test func theLaunchersOptions() async throws {
        defer { for key in [DownloadOptions.languagesKey, DownloadOptions.spokenKey, DownloadOptions.savingKey] { UserDefaults.standard.removeObject(forKey: key) } }
        let model = try model()
        model.enter(.command(LauncherModel.downloadPage))
        model.query = "https://v.test/subs"
        try await wait("the choices") { model.rows.contains { $0.id == "download-subtitles" } }
        func press(_ row: String, _ action: String) throws {
            model.selection = try #require(model.rows.firstIndex { $0.id == row })
            let actions = try #require(model.selectedRow).actions
            try #require(actions.first { $0.title == action }, "\(actions.map(\.title))").run()
        }
        model.selection = try #require(model.rows.firstIndex { $0.id == "download-formats" })
        model.performSelected()
        #expect(model.actionsShown && model.selectedActions.map(\.title) == ["MKV, 4K", "MKV, 1080p", "Sound, Opus", "Sound, FLAC", "Sound, WAV"])
        model.closeActions()
        try press("download-subtitles", "English")
        #expect(model.selectedRow?.id == "download-subtitles" && model.selectedRow?.subtitle == "English")
        try press("download-subtitles", "Spoken Language, Auto-Generated")
        try press("download-subtitles", "Save Both")
        #expect(model.selectedRow?.subtitle == "Spoken Language and 1 more")
        try press("download-formats", "MKV, 4K")
        let job = try #require(model.downloads.jobs.first)
        #expect(job.choice == .mkv(maxHeight: 2160) && job.subtitles == .init(languages: ["en"], spoken: true, saving: .both))
        #expect(model.query.isEmpty && model.selectedRow?.id.hasPrefix("job:") == true)
        try await wait("the file") { model.downloads.active.isEmpty }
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
