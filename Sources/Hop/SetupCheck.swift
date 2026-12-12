import CoreGraphics
import Foundation
import HopCore

/// Asks Claude Code whether it's signed in (`claude auth status`, which doesn't ask the
/// model anything), off the main thread.
enum SetupCheck {
    static func signIn(_ claude: URL, timeout: TimeInterval = 5) async -> ClaudeSignIn {
        await Task.detached {
            let process = Process()
            process.executableURL = claude
            process.arguments = ["auth", "status"]
            process.environment = ClaudeCLI.environment()
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            let output = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return .unknown }
            let pid = process.processIdentifier
            let stop = DispatchWorkItem { kill(pid, SIGKILL) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            stop.cancel()
            return ClaudeSignIn.parse(data)
        }.value
    }

    /// Claude Code was seen signed in, at this path; not asked again until Hop restarts.
    @MainActor private static var signedInAt: URL?

    /// What Ask Claude is missing, checked when its window opens.
    @MainActor static func askNeed() async -> SetupState.AskNeed? {
        var state = SetupState()
        state.screenAllowed = CGPreflightScreenCaptureAccess()
        if let claude = ClaudeCLI.locate(override: UserDefaults.standard.string(forKey: "claudePath")) {
            state.claudePath = claude.path
            state.signIn = signedInAt == claude ? .signedIn : await signIn(claude)
            if state.signIn == .signedIn { signedInAt = claude }
        }
        return state.askNeed
    }
}
