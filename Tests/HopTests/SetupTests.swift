import AppKit
import SwiftUI
import Testing
@testable import Hop
@testable import HopCore

@MainActor
@Suite(.serialized) struct SetupTests {
    /// Everything in a preview can be clicked without changing a setting or asking macOS
    /// for anything.
    @Test func previewsChangeNothing() {
        let defaults = UserDefaults.standard
        let keys = ["claudePath", "reposFolder", "notesFolder", Updater.checkKey, Updater.autoKey, WelcomeWindow.resumeKey,
                    WelcomeWindow.shownKey, Shortcuts.defaultsKey, IslandController.onKey, IslandController.hoverKey] + Integration.allCases.map(\.offKey)
        let before = keys.map { defaults.object(forKey: $0) as? NSObject }
        let clipboard = NSPasteboard.general.changeCount
        for (_, state) in SetupState.examples {
            let model = WelcomeModel(preview: state)
            model.settings = SettingsModel()
            model.check()
            model.checkSlowly()
            model.allowScreen()
            model.relaunch()
            model.allowAccessibility()
            model.allowVoice()
            model.allowNotifications()
            model.chooseClaude()
            model.copyInstallCommand()
            model.openClaudePage()
            model.copySignInCommand()
            model.useCommandSpace()
            model.openKeyboardShortcuts()
            model.importSettings()
            model.setLaunchAtLogin(false)
            model.setAutoUpdate(true)
            model.setIntegration(.daybook, on: false)
            model.setIsland(false)
            model.setIslandHover(true)
            model.chooseProjectsFolder()
            model.chooseNotesFolder()
            #expect(model.state == state)
        }
        #expect(keys.map { defaults.object(forKey: $0) as? NSObject } == before)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    @Test func setupWearsTheThemeOnceMakeItYoursIsDone() {
        let model = WelcomeModel(preview: SetupState())
        let sunset = WelcomeModel.Look(theme: "sunset", solidity: 0.5), ocean = WelcomeModel.Look(theme: "ocean", solidity: 0)
        model.go(to: 1, chosen: sunset)
        model.go(to: 2, chosen: sunset)
        model.go(to: 1, chosen: sunset)   // back without Continue
        #expect(model.look == nil)
        model.go(to: 2, chosen: sunset)
        model.go(to: 3, chosen: sunset)
        #expect(model.look == sunset)
        model.go(to: 2, chosen: sunset)
        model.go(to: 1, chosen: ocean)    // changed, but not continued from
        #expect(model.look == sunset)
        model.go(to: 2, chosen: ocean)
        model.go(to: 3, chosen: ocean)
        #expect(model.look == ocean)
        model.restart()
        #expect(model.look == nil && model.step == 0)
    }

    @Test func mainButtonTextIsWhiteOnEveryBuiltInTheme() {
        for theme in Theme.builtIn { #expect(theme.onAccent == .white, "\(theme.name)") }
    }

    @Test func theSetupScreensMenuOpensSomethingForEachItem() throws {
        let previews = SetupPreviews(settings: SettingsModel())
        let menu = try #require(previews.menuItem().submenu)
        let items = menu.items.filter { !$0.isSectionHeader }
        #expect(items.count == SetupState.examples.count + 11)
        #expect(items.allSatisfy { $0.target === previews && $0.action != nil })
        #expect(Updates.parse(Data(SetupPreviews.release.utf8))?.version == "9.9.9")
    }

    /// A stand-in for Claude Code that prints `output` and exits the way it does.
    private func signIn(_ script: String, timeout: TimeInterval = 5) async throws -> ClaudeSignIn {
        let file = FileManager.default.temporaryDirectory.appending(path: "hop-claude-\(UUID().uuidString)")
        try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        defer { try? FileManager.default.removeItem(at: file) }
        return await SetupCheck.signIn(file, timeout: timeout)
    }

    @Test func theSignInCheckReadsTheAnswerWhateverTheExitStatus() async throws {
        #expect(try await signIn(#"[ "$*" = "auth status" ] && echo '{"loggedIn": true}'"#) == .signedIn)
        #expect(try await signIn(#"echo '{"loggedIn": false}'; exit 1"#) == .signedOut)
        #expect(try await signIn("echo unknown command >&2; exit 1") == .unknown)
        #expect(try await signIn("exec sleep 30", timeout: 0.3) == .unknown)
        #expect(await SetupCheck.signIn(URL(filePath: "/nonexistent/claude")) == .unknown)
    }
}

@MainActor @Suite struct IslandSetupTests {
    @Test func theIslandHasAStepOnlyOnAMacWithANotch() {
        var state = SetupState()
        #expect(WelcomeModel(preview: state).steps == [.setUp, .extras, .makeItYours, .island, .tryIt])
        state.hasNotch = false
        let model = WelcomeModel(preview: state)
        #expect(model.steps == [.setUp, .extras, .makeItYours, .tryIt])
        model.step = 3
        #expect(model.page == .tryIt)
    }

    @Test func theTourShowsEachPartOfTheIsland() {
        let model = IslandModel()
        func stage(_ part: IslandTour.Part) -> Island.Stage { IslandTour.set(model, to: part); return model.stage }
        #expect(stage(.beside) == .beside)
        #expect(stage(.open) == .open(.home, cards: 1))
        if case .message = stage(.message) {} else { Issue.record("no message") }
        #expect(stage(.files) == .dropping(3))
        #expect(stage(.beside) == .beside) // nothing left over from the others
        // They all fit in the picture.
        for part in IslandTour.Part.allCases { #expect(Island.size(stage(part), notch: model.notch).height * IslandTour.scale <= IslandTour.height) }
    }

    /// The lid closed and opened again: the island has to come back.
    @Test func theIslandNoticesTheNotchComingAndGoing() {
        let island = IslandController()
        let isWanted = IslandController.isOn(IslandController.onKey) && IslandController.notchScreen != nil
        #expect(island.screensChanged() == isWanted)
        island.update()
        #expect(!island.screensChanged()) // up where it should be, or nowhere to be
    }

    @Test func aSongNeedsPermissionOnlyWhenItsOwnPlayerIsBlocked() {
        let player = MediaController(), music = MediaController.Blocked(id: PlayerEvents.musicID, name: "Music")
        func song(_ source: Media.Source) -> Media { Media(id: source, title: "A", artist: nil, album: nil, isPlaying: true, duration: nil, position: nil, track: "a") }
        player.pretend([song(.music), song(.spotify)], blocked: [music])
        #expect(player.blocked(song(.music)) == music)
        #expect(player.blocked(song(.spotify)) == nil && player.blocked(song(.eclipse(tab: "1"))) == nil)
    }
}
