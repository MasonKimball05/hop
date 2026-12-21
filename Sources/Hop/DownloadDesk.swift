import AppKit
import HopCore

/// The island's Download page: the link on it, what's there, and what's been picked. It
/// stays as it was while the island is closed. Looks links up apart from the launcher, so
/// neither stops the other's.
@MainActor @Observable
final class DownloadDesk {
    private(set) var jobs: [VideoDownloader.Job] = []
    private(set) var link: URL?
    private(set) var state: VideoDownloader.LookUp?
    /// Of a playlist's videos, by their place in it.
    var picked: Set<Int> = []
    /// Nil is the best there is.
    var height: Int?
    /// Under the button, when there was nothing to paste.
    private(set) var problem: String?
    var format = DownloadOptions.format { didSet { if format != oldValue { DownloadOptions.format = format; height = nil } } }
    var subtitles = DownloadOptions.subtitles { didSet { DownloadOptions.subtitles = subtitles } }
    var after = DownloadOptions.after { didSet { DownloadOptions.after = after } }

    /// The page needs another size.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored var chooseFolder: () -> Void = {}
    @ObservationIgnored var readClipboard: () -> String? = { NSPasteboard.general.string(forType: .string) }
    @ObservationIgnored private let looker: VideoDownloader
    @ObservationIgnored private(set) var downloads: VideoDownloader

    init(_ downloads: VideoDownloader) {
        self.downloads = downloads
        looker = VideoDownloader(downloads.setup)
        looker.changed = { [weak self] in self?.looked() }
        sync()
    }

    var isReady: Bool { downloads.isReady }
    var folder: URL { downloads.setup.folder() }

    var videos: [VideoDownload.Video] {
        switch state {
        case .found(.video(let video)): video.isLive ? [] : [video]
        case .found(.playlist(let list)): list.videos
        default: []
        }
    }
    var isPlaylist: Bool { if case .found(.playlist) = state { true } else { false } }

    /// Something with no picture can only be sound.
    var usedFormat: DownloadOptions.Format { !isPlaylist && videos.first?.hasVideo == false && format.isVideo ? .m4a : format }

    /// What's offered under the best: the video's own sizes, or for a playlist the usual
    /// ones, as the most each can be.
    var heights: [Int] {
        guard usedFormat.isVideo else { return [] }
        guard !isPlaylist, let video = videos.first else { return [2160, 1440, 1080, 720, 480, 360].filter { $0 <= 1080 || usedFormat == .mkv } }
        return best(video)
    }
    /// MP4 is for what plays anywhere, so it has those sizes, unless there are none.
    private func best(_ video: VideoDownload.Video) -> [Int] { usedFormat == .mp4 && !video.h264Heights.isEmpty ? video.h264Heights : video.heights }

    var usedSubtitles: VideoDownload.Subtitles { isPlaylist ? subtitles : videos.first.map(subtitles.inside) ?? .none }

    func sync() { if jobs != downloads.jobs { jobs = downloads.jobs } }

    /// The page came up: what's set in the launcher meanwhile counts here too.
    func refresh() {
        sync()
        problem = nil
        if format != DownloadOptions.format { format = DownloadOptions.format }
        if subtitles != DownloadOptions.subtitles { subtitles = DownloadOptions.subtitles }
        if after != DownloadOptions.after { after = DownloadOptions.after }
    }

    func paste() {
        guard let url = readClipboard().flatMap({ VideoDownload.link($0) }) else {
            problem = "Copy a link to a video first"
            return
        }
        look(at: url)
    }

    func look(at url: URL?) {
        problem = nil
        looker.lookUp(nil) // so the same link is asked about again
        looker.lookUp(url)
        (link, height, picked) = (url, nil, [])
        looked()
    }

    func tryAgain() { look(at: link) }

    private func looked() {
        state = looker.lookUp?.state
        if case .found(.playlist(let list)) = state { picked = Set(list.videos.indices) }
        changed()
    }

    func download() {
        let wanted = isPlaylist ? videos.indices.filter(picked.contains).map { videos[$0] } : videos
        guard !wanted.isEmpty else { return }
        downloads.download(wanted, as: usedFormat.choice(maxHeight: height), subtitles: usedSubtitles, after: after)
        look(at: nil)
    }

    func stop() { looker.lookUp(nil) }
}
