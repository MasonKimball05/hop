import Foundation
import Testing
@testable import HopCore

@Suite struct SetupStateTests {
    @Test(arguments: [
        (#"{"loggedIn": true, "email": "someone@example.com", "orgName": "Example"}"#, ClaudeSignIn.signedIn),
        (#"{"loggedIn": false, "authMethod": "none"}"#, .signedOut),
        // An older Claude Code, or anything else unexpected, is never called signed out.
        ("error: unknown command 'auth'", .unknown), ("", .unknown), ("{}", .unknown), (#"{"loggedIn": "no"}"#, .unknown),
    ])
    func readsOnlyWhetherClaudeIsSignedIn(output: String, expected: ClaudeSignIn) {
        #expect(ClaudeSignIn.parse(Data(output.utf8)) == expected)
    }

    @Test func asksForOneThingAtATimeInTheOrderTheyAreNeeded() {
        var state = SetupState()
        #expect(state.askNeed == .claudeCode)
        state.claudePath = "/opt/homebrew/bin/claude"
        state.signIn = .signedOut
        #expect(state.askNeed == .signIn)
        state.signIn = .unknown
        #expect(state.askNeed == .screenRecording)
        state.screenAllowed = true
        #expect(state.askNeed == nil)
    }

    @Test func voiceNeedsBothPermissions() {
        var state = SetupState()
        #expect(state.voice == .notAsked)
        state.microphone = .allowed
        #expect(state.voice == .notAsked)
        state.speech = .denied
        #expect(state.voice == .denied)
        state.speech = .allowed
        #expect(state.voice == .allowed)
    }

    @Test func claudeRunsWithoutAnotherSessionsVariables() {
        #expect(ClaudeCLI.environment(["CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "PATH": "/bin"]) == ["PATH": "/bin"])
    }
}
