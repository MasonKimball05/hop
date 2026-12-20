import Foundation

/// Whether Claude Code is signed in, from `claude auth status`.
public enum ClaudeSignIn: Equatable, Sendable {
    /// Couldn't tell (an older Claude Code without the command, or it took too long).
    /// Never shown as signed out.
    case unknown
    case signedIn
    case signedOut

    /// Reads only whether it's signed in. The output also has the account's email and
    /// organization, which Hop has no use for and never keeps. Signed out exits with an
    /// error but still prints its answer, so the exit status isn't looked at.
    public static func parse(_ output: Data) -> ClaudeSignIn {
        struct Status: Decodable { let loggedIn: Bool }
        guard let status = try? JSONDecoder().decode(Status.self, from: output) else { return .unknown }
        return status.loggedIn ? .signedIn : .signedOut
    }
}

/// Everything setup shows as done or not, as plain values, so any state of a Mac can be
/// made up for a test or a preview.
public struct SetupState: Equatable, Sendable {
    public enum Permission: Equatable, Sendable { case notAsked, allowed, denied }

    /// What Ask Claude is still missing, the first one to fix.
    public enum AskNeed: Equatable, Sendable { case claudeCode, signIn, screenRecording }

    public var claudePath: String?
    public var signIn = ClaudeSignIn.unknown
    public var hasHomebrew = false
    public var screenAllowed = false
    /// Screen Recording was asked for since Hop opened; macOS applies it on relaunch.
    public var screenAsked = false
    public var accessibilityAllowed = false
    public var microphone = Permission.notAsked
    public var speech = Permission.notAsked
    public var notifications = Permission.notAsked
    public var spotlightHasCommandSpace = true
    public var launcherIsCommandSpace = false
    public var launchAtLogin = false
    public var autoUpdate = false
    /// Without a camera notch there's no island, and setup doesn't bring it up.
    public var hasNotch = true
    public var showsIsland = true
    public var islandOpensOnHover = false
    public var integrations: [Integration] = []
    public var integrationsOff: Set<Integration> = []
    public var projectsFolder = "~/Developer"
    public var notesFolder = "~/Documents/Hop Notes"

    public init() {}

    public var askNeed: AskNeed? {
        if claudePath == nil { return .claudeCode }
        if signIn == .signedOut { return .signIn }
        return screenAllowed ? nil : .screenRecording
    }

    /// Asking out loud takes both: the microphone, and turning speech into text.
    public var voice: Permission {
        if microphone == .denied || speech == .denied { return .denied }
        return microphone == .allowed && speech == .allowed ? .allowed : .notAsked
    }

    /// Made-up Macs, for Hop Dev's Setup Screens menu.
    public static let examples: [(name: String, state: SetupState)] = {
        var new = SetupState()
        new.hasHomebrew = true
        var noHomebrew = new
        noHomebrew.hasHomebrew = false

        var ready = new
        ready.claudePath = "/opt/homebrew/bin/claude"
        ready.signIn = .signedIn
        ready.screenAllowed = true
        ready.accessibilityAllowed = true
        ready.microphone = .allowed
        ready.speech = .allowed
        ready.notifications = .allowed
        ready.launchAtLogin = true
        ready.autoUpdate = true
        ready.integrations = Integration.allCases
        ready.spotlightHasCommandSpace = false
        ready.launcherIsCommandSpace = true

        var signedOut = ready
        signedOut.signIn = .signedOut
        var relaunch = ready
        relaunch.screenAllowed = false
        relaunch.screenAsked = true
        var denied = ready
        denied.screenAllowed = false
        denied.accessibilityAllowed = false
        denied.microphone = .denied
        denied.notifications = .denied
        var both = ready
        both.spotlightHasCommandSpace = true
        var free = ready
        free.launcherIsCommandSpace = false
        var noNotch = new
        noNotch.hasNotch = false
        return [
            ("New Mac", new), ("New Mac Without a Notch", noNotch),
            ("New Mac Without Homebrew", noHomebrew),
            ("Claude Code Signed Out", signedOut), ("Waiting for a Relaunch", relaunch),
            ("Permissions Turned Off", denied), ("\u{2318}Space: Hop and Spotlight Both Have It", both),
            ("\u{2318}Space: Free", free), ("Everything Set Up", ready),
        ]
    }()
}
