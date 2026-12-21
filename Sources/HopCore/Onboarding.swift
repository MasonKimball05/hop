import Foundation

/// What's new in each version, shown once after Hop updates (and from the menu bar).
/// Written here rather than taken from the GitHub release, whose generated notes are
/// empty when changes didn't come through pull requests, so it reads the same offline.
/// Add an entry at the top with each release.
public enum WhatsNew {
    public struct Entry: Equatable, Sendable {
        public let version: String
        public let items: [String]
    }

    public static let entries: [Entry] = [
        Entry(version: "1.6.0", items: [
            "GitHub in the island: your pull requests by what they need, reviews asked of you, and the latest runs. It uses the gh command\u{2019}s sign-in and only reads; without gh it isn\u{2019}t there",
            "While your checks run it says so beside the camera, and a message drops out of the notch when they pass or fail, a release is out, or someone wants your review. Change what it says in Settings \u{25B8} Island",
            "Media Player in the island: what it\u{2019}s playing with a picture from it, the buttons, shuffle and repeat, and under Playlists what you were watching and your saved playlists. This needs the next version of Media Player",
            "Download has its own page in the island: copy a link, paste it there, and pick the format, quality and subtitles, or which of a playlist\u{2019}s videos to get",
            "More ways to save a video: MKV up to the sharpest there is, sound as Opus, FLAC or WAV, and subtitles as separate files, inside the video or both. Hop can play it in Media Player or send a copy to your library when it\u{2019}s done",
            "Download Video always offers the next one, and a link you copied already can be downloaded again another way",
            "The island hides for full screen apps and videos on macOS 27 too",
            "Move Window is in Screen Tools now, to make room",
        ]),
        Entry(version: "1.5.0", items: [
            "Hop\u{2019}s island, around the camera notch: what\u{2019}s going on sits beside the camera, and messages drop out of it. Click it or scroll down on it for search, what\u{2019}s running and your tools",
            "Music: see what\u{2019}s playing in Music or Spotify, with its cover, and play, pause, skip, shuffle, repeat or move along in it. A star makes a song in Music a favorite. Eclipse\u{2019}s tabs show too, with a version of Eclipse that can",
            "Playlists on the Music page starts one of yours, in order or shuffled, or a song you played lately. Choose Music or Spotify for it in Settings, under Island",
            "Files: drag one anywhere and the island opens to keep it at hand, convert it or ask Claude about it. Kept files stay where they are, and drag out again",
            "Claude Code: which sessions are working, which have finished and which need you, and a word when a long one is done. Click one to go to it, or right-click it for its folder",
            "A timer, Keep Awake, your disks, and how busy the processor and memory are",
            "Network: how fast it\u{2019}s going, which apps are using it, and a speed test. Battery: how long is left, what\u{2019}s using it and its health, and a word when it gets down to 20% and 10%",
            "Move Window puts the window you\u{2019}re using in a half, quarter or third of the screen",
            "Screen Tools copies text off the screen, picks a color and more; Controls has Dark Mode, Mute Mic, Lock and others. Right-click a tool for a shortcut that opens it from any app",
            "Choose what it shows, how it opens and which tools it has in Settings \u{25B8} Island, or turn it off there",
            "What sits beside the camera keeps clear of the menus and icons there (with Accessibility allowed). To see more of the menu bar, tuck it into the notch: swipe up or right on it, or click the arrow beside its gear. Swipe left to bring it back",
            "Focus sessions and Eclipse keep in step: ending Hop\u{2019}s session in Eclipse ends it in Hop, one you started in Eclipse yourself is left alone, and Eclipse joins in if you open it partway through. This needs the next version of Eclipse",
        ]),
        Entry(version: "1.4.0", items: [
            "Dictate anywhere: hold \u{2303}\u{2325}D, talk, and let go; the words go where you\u{2019}re typing, in any app. Tap it instead to keep going until you tap again. Change the keys in Settings \u{25B8} Shortcuts",
            "Convert File: videos to MP4, GIF or just the sound, pictures to JPEG, PNG or HEIC, and smaller copies to send. \u{2318}K \u{25B8} Convert\u{2026} on a file works too. Video and sound need ffmpeg (brew install ffmpeg)",
            "Search Menus: type \u{201C}menu export\u{201D} to find and choose anything in the menus of the app you\u{2019}re using",
            "Keep Awake: \u{201C}awake 2h\u{201D}, or until downloads or a focus session finish",
            "Clean Link takes the tracking out of a link you copied, and Pick Color copies any color on the screen",
            "Copy Text from Screen reads a QR code when you drag over just the code",
            "Empty Trash, Eject Disks and Toggle Microphone",
            "With Sweep installed, see what there is to clean up and go straight to it",
        ]),
        Entry(version: "1.3.0", items: [
            "Download Video: paste a link to a video or a playlist, pick a quality or just the sound, and Hop saves it while you get on with something else. It shows up once yt-dlp is installed (brew install yt-dlp ffmpeg)",
            "Choose where they\u{2019}re saved in Settings \u{25B8} Launcher \u{25B8} Downloaded videos",
        ]),
        Entry(version: "1.2.0", items: [
            "Keep apps and commands at hand for focus sessions: choose them in Settings \u{25B8} Launcher \u{25B8} Focus sessions, for every session or just ones called \u{201C}calc\u{201D}, and they lead the launcher and Hop\u{2019}s menu while you focus",
            "A group\u{2019}s apps can open by themselves when its session starts",
            "When a session runs out, take a 5-minute break, add 10 minutes or go again. Type \u{201C}break\u{201D} for one any time",
            "Focus Time adds up what you\u{2019}ve focused on today, this week and last week",
            "During a session, \u{2318}K on any result pins it for sessions like that one",
            "Suggestions learn what you use while you focus",
            "With Eclipse, name a group after a Space; focus sessions you start in Eclipse count too",
            "Make your own / commands for Ask Claude in Settings \u{25B8} Ask Claude; /flashcards and /explain-simply are there to start",
            "Type /web and a question to have Claude search the web for it",
            "Commands that need something typed, like Check Site, Focus Timer and Search Files, open a page of their own that says what to type",
            "Commands you don\u{2019}t use can go: right-click (or \u{2318}K) \u{25B8} Hide from Commands moves one to the bottom of the launcher, and typing still finds it",
        ]),
        Entry(version: "1.1.0", items: [
            "Right-click any result for everything it can do, the same list as \u{2318}K",
            "Hop suggests what you\u{2019}re likely to want: it learns which apps you use at what time of day and together. With VS Code in front, that\u{2019}s GitHub Desktop, your other editors, Ask Claude and Watch for Coding Errors to begin with",
            "Say which apps go together in Settings \u{25B8} Launcher \u{25B8} Related apps, and they\u{2019}re suggested while one of them is open",
            "What it learns is counts kept on this Mac, never sent anywhere; turn it off or make it forget in Settings \u{25B8} Launcher \u{25B8} Suggestions",
            "Pinned results now lead the launcher too, not just the menu bar menu",
            "Watch for Coding Errors can be turned on and off from the launcher",
            "Type / in Ask Claude for commands, many of them Claude Code\u{2019}s own: /model and /effort to change who answers and how hard they think, /usage, /context, /compact, /clear and more. The list narrows as you type",
            "Ask Claude shows tables as tables",
            "Retry asks for an answer again, with another Claude if you like, and \u{2191} brings back your earlier questions",
            "Ask Claude no longer picks up Claude Code\u{2019}s coding instructions, or your hooks and advisor, so each question uses less and it won\u{2019}t say it\u{2019}s only here for software",
        ]),
        Entry(version: "1.0.1", items: [
            "Asking Claude out loud no longer makes Hop quit",
            "Setup has an Extras step: the microphone, notifications, your projects and notes folders, what Hop works with, and automatic updates",
            "Setup checks that Claude Code is signed in, not just installed, and can relaunch Hop after you allow Screen Recording, then picks up where it was",
            "Setup wears the theme you choose in it",
            "Ask Claude says what\u{2019}s missing before you ask, with a button to set it up",
            "Leaving setup or closing Settings while recording a shortcut no longer leaves Hop\u{2019}s shortcuts paused",
            "Reset to Defaults says when a result has to give its shortcut back to Hop, instead of it quietly stopping",
            "Using a pin or a result\u{2019}s shortcut no longer makes the launcher forget where you left off",
            "Quick keys stay out of the way while you type an alias",
        ]),
        Entry(version: "1.0.0", items: [
            "Pin apps, commands, window layouts, quicklinks, snippets and extensions to the top of the menu bar menu: \u{2318}K \u{25B8} Pin to Menu Bar",
            "Give any of them an alias to type (\u{201C}ff\u{201D} for Firefox), a quick key (\u{2325} and a letter while the launcher is open) or a shortcut that works anywhere, from \u{2318}K",
            "\u{2318}1\u{2013}\u{2318}9 run the first nine results (hold \u{2318} to see the numbers), and Tab fills in the selected one",
            "\u{2318}C copies a result, \u{2318}\u{21A9} does its second action, \u{2191} brings back your last search, \u{2318}Z undoes a delete, and \u{2318}/ lists every key",
            "Drag files and apps out of the launcher; typos are forgiven; the launcher opens on the display you\u{2019}re working on",
            "Settings has tabs, and wears your theme and glass, so you see a change as you make it",
            "Make your own themes: Settings \u{25B8} General \u{25B8} New, with a name and your own gradient and highlight colors; save as many as you like",
            "The launcher reopens where you left it if you closed it in the last 30 seconds without choosing anything",
            "Pin clips in clipboard history so they stay at the top, and Paste as Plain Text drops a copy\u{2019}s formatting",
            "Setup in three steps: what Ask Claude needs, then your shortcut, theme and glass, then a few things to try",
            "Use \u{2318}Space for Hop: setup shows whether Spotlight still has it and how to hand it over",
            "Moving to a new Mac? Settings \u{25B8} General \u{25B8} Backup exports your settings, shortcuts, quicklinks, snippets and extensions to one file, and setup can import it",
            "Report a Problem (menu bar, or Settings \u{25B8} General) opens a GitHub issue with the versions filled in; Hop offers it after an unexpected quit",
            "Hop keeps a log of what went wrong (never what you asked or copied) at ~/Library/Logs/Hop",
            "VoiceOver reads launcher results as you move through them",
            "The launcher opens more smoothly, and Hop wakes the Mac less often",
            "This window, after each update",
        ]),
        Entry(version: "0.8.2", items: ["\u{201C}Watching\u{201D} in the Ask Claude header no longer wraps in a narrow window"]),
        Entry(version: "0.8.1", items: ["A Live Folder pinned in several Eclipse Spaces shows once in the menu, not once per Space"]),
        Entry(version: "0.8.0", items: [
            "A new app icon",
            "Themes and a glass setting, from clear to solid, in Settings \u{25B8} Appearance",
            "Window layouts: halves, quarters, thirds, maximize, center, next display, restore",
            "Extensions: your own commands as scripts, off until you turn them on",
        ]),
    ]

    /// The entries newer than `seen`, up to `current`, newest first. Nothing when
    /// nothing was seen before (a new install gets the welcome window instead).
    public static func entries(after seen: String?, upTo current: String, in entries: [Entry] = entries) -> [Entry] {
        guard let seen, Updates.isNewer(current, than: seen) else { return [] }
        return entries.filter { Updates.isNewer($0.version, than: seen) && !Updates.isNewer($0.version, than: current) }
    }
}

/// Whether Spotlight still has ⌘Space, from the system's saved keyboard shortcuts
/// (com.apple.symbolichotkeys, "Show Spotlight search" is number 64). It's only saved
/// once someone changes it, so no entry means it's on, as macOS ships.
public enum SpotlightShortcut {
    public static let id = "64"

    public static func holdsCommandSpace(_ entry: [String: Any]?) -> Bool {
        guard let entry else { return true }
        if let enabled = entry["enabled"] as? Bool, !enabled { return false }
        if let enabled = entry["enabled"] as? Int, enabled == 0 { return false }
        guard let value = entry["value"] as? [String: Any], let parameters = value["parameters"] as? [Int], parameters.count >= 3 else {
            return true
        }
        // Space is key code 49; 1048576 is ⌘ alone.
        return parameters[1] == 49 && parameters[2] == 1_048_576
    }
}
