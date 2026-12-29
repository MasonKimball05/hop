import Foundation

/// The other apps and services Hop works with. Hop does all its general work alone
/// (apps, files, the clipboard, Ask Claude); each of these adds commands only when
/// it's on this Mac, so someone without them never sees a command that can't work.
public enum Integration: String, CaseIterable, Sendable {
    case daybook, eclipse, library, jobTracker, homebase, wort, sweep, umbra

    /// How Hop tells whether it's here.
    public enum Detection: Sendable, Equatable {
        /// An app with one of these bundle identifiers is installed.
        case app([String])
        /// A server whose address is set in Settings (this user defaults key).
        case service(defaultsKey: String)
        /// Both: the app that plays its media, and the server's address.
        case appAndService([String], defaultsKey: String)
    }

    public var name: String {
        switch self {
        case .daybook: "Daybook"
        case .eclipse: "Eclipse"
        case .library: "Library"
        case .jobTracker: "Job Tracker"
        case .homebase: "homebase"
        case .wort: "Wort"
        case .sweep: "Sweep"
        case .umbra: "Umbra"
        }
    }

    /// What it adds to Hop, for Settings.
    public var adds: String {
        switch self {
        case .daybook: "Today\u{2019}s events and tasks, \u{201C}task \u{2026}\u{201D} and \u{201C}log \u{2026}\u{201D}, due dates from a syllabus, focus time logged, the morning brief"
        case .eclipse: "Tabs, Spaces, history and notes from the main search; ask Claude about the page you\u{2019}re reading; control what it\u{2019}s playing"
        case .library: "Search your shelf library and play it in Media Player: \u{201C}play \u{2026}\u{201D}"
        case .jobTracker: "Follow-ups due and new jobs, from Job Tracker"
        case .homebase: "Start, stop and restart the apps homebase runs"
        case .wort: "Save to Wort on German and English translations (\u{2318}K), for your vocabulary"
        case .sweep: "How much there is to clean up, from its last scan; opens Sweep at any section"
        case .umbra: "Open your projects in it, and its devices and workspaces"
        }
    }

    public var detection: Detection {
        switch self {
        case .daybook: .app(["com.masonkimball.Daybook"])
        case .eclipse: .app(Eclipse.bundleIDs)
        case .library: .appAndService(["com.masonkimball.MediaPlayer"], defaultsKey: "shelfURL")
        case .jobTracker: .service(defaultsKey: "jobTrackerURL")
        case .homebase: .service(defaultsKey: "homebaseURL")
        case .wort: .app(["com.masonkimball.wort"])
        case .sweep: .app(Sweep.bundleIDs)
        case .umbra: .app(Umbra.bundleIDs)
        }
    }

    /// The server address setting, for those that have one.
    public var defaultsKey: String? {
        switch detection {
        case .app: nil
        case .service(let key), .appAndService(_, let key): key
        }
    }

    /// The user defaults key for turning it off while it's installed.
    public var offKey: String { "integration.\(rawValue).off" }

    /// Whether it's here, given which bundle identifiers are installed and a way to read
    /// a setting. A server address counts once it's a URL with a host.
    public func isDetected(installed: (String) -> Bool, setting: (String) -> String?) -> Bool {
        func hasServer(_ key: String) -> Bool {
            setting(key).flatMap(URL.init(string:))?.host?.isEmpty == false
        }
        switch detection {
        case .app(let ids): return ids.contains(where: installed)
        case .service(let key): return hasServer(key)
        case .appAndService(let ids, let key): return ids.contains(where: installed) && hasServer(key)
        }
    }
}
