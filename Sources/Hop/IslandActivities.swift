import AppKit
import HopCore

extension Island.Activity.Kind {
    /// Kinds that keep to their card, and leave the space beside the camera alone.
    static let quietKey = "island.notBeside"
    /// What Settings offers, each with the kinds it's for. A session that ran out always shows.
    static let groups: [(name: String, title: String, kinds: [Self])] = [
        ("focus", "Focus sessions and breaks", [.focus, .rest]), ("files", "Converting and downloading", [.convert, .download]),
        ("github", "GitHub checks running", [.github]),
        ("music", "What\u{2019}s playing", [.music]), ("claude", "Claude Code working", [.claude]),
        ("awake", "Keep Awake", [.awake]), ("shelf", "How many files are kept", [.shelf])]

    static func quiet(_ defaults: UserDefaults = .standard) -> Set<Self> {
        let names = defaults.stringArray(forKey: quietKey) ?? []
        return Set(groups.filter { names.contains($0.name) }.flatMap(\.kinds))
    }
}

extension Island {
    /// What's going on in Hop: one for each kind, however many files there are.
    @MainActor
    static func activities(focus: FocusTimer.Session?, remaining: Int, conversions: [FileConverter.Job],
                           downloads: [VideoDownloader.Job], awake: KeepAwake.Until?, awakeSummary: String?, media: Media? = nil,
                           claude: [ClaudeSession] = [], github: GitHubActivity? = nil, shelf: [URL] = []) -> [Activity] {
        var all: [Activity] = []
        if let focus {
            let length = focus.end.timeIntervalSince(focus.start)
            all.append(Activity(focus.isResting ? .rest : .focus, focus.isResting ? "Break" : focus.label ?? "Focus", value: Focus.clock(remaining),
                                progress: length > 0 ? 1 - Double(remaining) / length : nil))
        }
        // The lists are newest first, and the oldest goes first.
        let converting = Array(conversions.filter(\.isActive).reversed())
        if let job = converting.first(where: { $0.state != .waiting }) ?? converting.first {
            let percent: Int? = if case .running(let percent) = job.state { percent } else { nil }
            all.append(files(.convert, "\(job.file.lastPathComponent) to \(job.choice.title)", "Converting", percent, others: converting.count - 1))
        }
        let downloading = downloads.filter(\.isActive)
        if let job = downloading.first(where: { $0.state != .waiting }) ?? downloading.first {
            let progress: VideoDownload.Progress? = if case .running(let progress) = job.state { progress } else { nil }
            all.append(files(.download, job.video.title, progress?.stage ?? "Waiting its turn", progress?.percent, others: downloading.count - 1))
        }
        let going = github?.going(now: .now) ?? []
        if let first = going.first {
            var checks = Activity(.github, first.title, detail: going.count > 1 ? "\(first.detail) \u{00B7} \(going.count - 1) more" : first.detail)
            checks.words = going.count > 1 ? "\(going.count) running" : "Running"
            all.append(checks)
        }
        if let media {
            var music = Activity(.music, media.title, detail: media.artist)
            music.isQuiet = !media.isPlaying
            all.append(music)
        }
        // Those that need you are first.
        let busy = claude.filter { $0.state != .idle }
        if let session = busy.first {
            let state = session.state == .waiting ? "Needs you" : "Claude is working"
            var claude = Activity(.claude, session.title, detail: busy.count > 1 ? "\(state) \u{00B7} \(busy.count - 1) more" : state,
                                  value: session.state == .waiting ? "!" : busy.count > 1 ? "\(busy.count)" : nil)
            claude.words = session.state == .waiting ? "Needs you" : busy.count > 1 ? "\(busy.count) working" : "Working"
            all.append(claude)
        }
        if let awake {
            let until: String? = if case .date(let date) = awake { date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) } else { nil }
            all.append(Activity(.awake, "Keeping your Mac awake", detail: awakeSummary?.capitalizedFirst, value: until ?? "On"))
        }
        if !shelf.isEmpty {
            all.append(Activity(.shelf, shelf.count == 1 ? shelf[0].lastPathComponent : "\(shelf.count) files", detail: "Kept in the island", value: "\(shelf.count)"))
        }
        return all
    }

    private static func files(_ kind: Activity.Kind, _ title: String, _ stage: String, _ percent: Int?, others: Int) -> Activity {
        let more = others > 0 ? "\(others) more" : nil
        return Activity(kind, title, detail: percent == nil ? [stage, more].compactMap { $0 }.joined(separator: " \u{00B7} ") : more,
                        value: percent.map { "\($0)%" }, progress: percent.map { Double($0) / 100 })
    }
}
