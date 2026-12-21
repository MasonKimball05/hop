import Foundation
import HopCore

/// What's done with a video once it's downloaded, beyond saving it.
struct AfterDownload: Equatable {
    var plays = false, isSent = false
}

/// How videos were last downloaded, for the next one. The quality isn't kept: each video
/// has its own.
@MainActor
enum DownloadOptions {
    enum Format: String, CaseIterable {
        case mp4, mkv, m4a, mp3, opus, flac, wav

        var isVideo: Bool { self == .mp4 || self == .mkv }
        var title: String { isVideo ? "Video, \(rawValue.uppercased())" : self == .opus ? "Sound, Opus" : "Sound, \(rawValue.uppercased())" }

        func choice(maxHeight: Int?) -> VideoDownload.Choice {
            switch self {
            case .mp4: .video(maxHeight: maxHeight)
            case .mkv: .mkv(maxHeight: maxHeight)
            default: .audio(VideoDownload.AudioFormat(rawValue: rawValue) ?? .m4a)
            }
        }
    }

    static let formatKey = "downloads.format", languagesKey = "downloads.languages", spokenKey = "downloads.spoken", savingKey = "downloads.subtitleSaving",
               playsKey = "downloads.plays", sentKey = "downloads.sent"

    static var format: Format {
        get { UserDefaults.standard.string(forKey: formatKey).flatMap(Format.init(rawValue:)) ?? .mp4 }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: formatKey) }
    }

    static var subtitles: VideoDownload.Subtitles {
        get {
            let saved = UserDefaults.standard
            return .init(languages: Set(saved.stringArray(forKey: languagesKey) ?? []), spoken: saved.bool(forKey: spokenKey),
                         saving: saved.string(forKey: savingKey).flatMap(VideoDownload.Subtitles.Saving.init(rawValue:)) ?? .files)
        }
        set {
            UserDefaults.standard.set(newValue.languages.sorted(), forKey: languagesKey)
            UserDefaults.standard.set(newValue.spoken, forKey: spokenKey)
            UserDefaults.standard.set(newValue.saving.rawValue, forKey: savingKey)
        }
    }

    static var canPlay: Bool { MediaPlayerApp.url != nil }
    static var canSend: Bool { Integrations.isOn(.library) }

    /// Only what can be done on this Mac.
    static var after: AfterDownload {
        get { .init(plays: canPlay && UserDefaults.standard.bool(forKey: playsKey), isSent: canSend && UserDefaults.standard.bool(forKey: sentKey)) }
        set {
            if canPlay { UserDefaults.standard.set(newValue.plays, forKey: playsKey) }
            if canSend { UserDefaults.standard.set(newValue.isSent, forKey: sentKey) }
        }
    }

    static func title(_ saving: VideoDownload.Subtitles.Saving) -> String {
        switch saving {
        case .files: "As Separate Files"
        case .inside: "Inside the Video"
        case .both: "Both"
        }
    }

    /// "4K", "1080p"
    static func size(_ height: Int) -> String { height == 2160 ? "4K" : "\(height)p" }
}
