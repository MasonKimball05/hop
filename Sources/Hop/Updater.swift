import AppKit
import HopCore
import Security

/// Keeps Hop up to date from its GitHub releases. Checks a little after launch and then
/// once a day; a newer version gets a prompt (Install and Relaunch, Later, Skip This
/// Version), or, with "Install updates automatically" on, installs itself the next time
/// nothing of Hop's is open.
///
/// An update is installed only when the new app is signed by the same Developer ID team
/// as this one, so a tampered download can't replace Hop. Builds without a Developer ID
/// (ad hoc), copies running from a read-only place, and Hop Dev never install anything:
/// the first two are offered the release page, and Hop Dev doesn't check at all.
@MainActor
final class Updater {
    static let shared = Updater()

    static let checkKey = "updates.check"
    static let autoKey = "updates.auto"
    private static let skippedKey = "updates.skipped"
    private static let lastCheckKey = "updates.lastCheck"
    /// Set just before an automatic install relaunches Hop, to say so once it's back.
    private static let installedKey = "updates.installed"

    /// Set by the app delegate: whether something's going on that a relaunch would cut
    /// off (a window open, Claude answering).
    var isBusy: () -> Bool = { false }

    private var checking = false
    private var installing = false
    private var loop: Task<Void, Never>?

    private init() {
        UserDefaults.standard.register(defaults: [Self.checkKey: true])
    }

    /// Starts the daily check; called once at launch.
    func start() {
        guard !Build.isDev else { return }
        if let version = UserDefaults.standard.string(forKey: Self.installedKey) {
            UserDefaults.standard.removeObject(forKey: Self.installedKey)
            if version == Build.version { Toast.show("Hop updated to \(version)", symbol: "arrow.down.circle.fill") }
        }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                await self?.checkIfDue()
                // Hourly, so a Mac that slept through the day still checks soon after.
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    private func checkIfDue() async {
        guard UserDefaults.standard.bool(forKey: Self.checkKey) else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 23 * 3600 else { return }
        await check(userInitiated: false)
    }

    /// Looks for a newer release. Asked for (Check for Updates), it always says what it
    /// found; on its own it stays quiet unless there's something to install.
    func check(userInitiated: Bool) async {
        if Build.isDev {
            if userInitiated { inform("Hop Dev doesn\u{2019}t update itself", "It\u{2019}s built from your checkout; run make dev to rebuild it.") }
            return
        }
        guard !checking, !installing else { return }
        checking = true
        defer { checking = false }

        let release: Updates.Release
        do {
            release = try await latest()
            UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
        } catch {
            HopLog.shared.error("Update check failed: \(error.localizedDescription)")
            if userInitiated { inform("Couldn\u{2019}t check for updates", error.localizedDescription) }
            return
        }
        guard Updates.isNewer(release.version, than: Build.version) else {
            if userInitiated { Toast.show("Hop \(Build.version) is the latest version") }
            return
        }
        if !userInitiated && UserDefaults.standard.string(forKey: Self.skippedKey) == release.version { return }

        if !userInitiated && UserDefaults.standard.bool(forKey: Self.autoKey) && installProblem() == nil {
            // Waits for a quiet moment rather than closing what's open; the hourly loop
            // comes back, and checks again since this one didn't count as done.
            guard !isBusy() else {
                UserDefaults.standard.removeObject(forKey: Self.lastCheckKey)
                return
            }
            await install(release, automatic: true)
        } else {
            prompt(release)
        }
    }

    private func latest() async throws -> Updates.Release {
        var request = URLRequest(url: Updates.latestURL, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Hop", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let release = Updates.parse(data) else {
            throw Failure("GitHub didn\u{2019}t list a release Hop can install. Try again later, or look at the releases page.")
        }
        return release
    }

    // MARK: Prompt

    private var window: UpdateWindow?

    private func prompt(_ release: Updates.Release) {
        let model = UpdateModel(release: release, problem: installProblem())
        model.install = { [weak self, weak model] in
            guard let self, let model else { return }
            Task { await self.install(release, automatic: false, model: model) }
        }
        model.later = { [weak self] in self?.window?.close() }
        model.skip = { [weak self] in
            UserDefaults.standard.set(release.version, forKey: Self.skippedKey)
            self?.window?.close()
        }
        window?.close()
        window = UpdateWindow(model: model)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Install

    /// Why this copy can't install updates itself, if it can't; said in the prompt,
    /// which then offers the release page instead.
    private func installProblem() -> String? {
        let app = Bundle.main.bundleURL
        if app.path.contains("/AppTranslocation/") {
            return "Move Hop to your Applications folder first; it can\u{2019}t update itself where it is."
        }
        if !FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) {
            return "Hop can\u{2019}t write to the folder it\u{2019}s in, so download it from the release page."
        }
        if Self.teamID(of: app) == nil {
            return "This copy of Hop wasn\u{2019}t signed with a Developer ID, so it can\u{2019}t check the download; get it from the release page."
        }
        return nil
    }

    private func install(_ release: Updates.Release, automatic: Bool, model: UpdateModel? = nil) async {
        guard !installing else { return }
        installing = true
        defer { installing = false }
        model?.state = .installing
        do {
            let app = Bundle.main.bundleURL
            let newApp = try await download(release, near: app)
            try verify(newApp, version: release.version, against: app)
            // Something may have opened while it downloaded; an automatic install waits.
            if automatic && isBusy() {
                try? FileManager.default.removeItem(at: newApp.deletingLastPathComponent())
                UserDefaults.standard.removeObject(forKey: Self.lastCheckKey)
                return
            }
            _ = try FileManager.default.replaceItemAt(app, withItemAt: newApp)
            try? FileManager.default.removeItem(at: newApp.deletingLastPathComponent())
            if automatic { UserDefaults.standard.set(release.version, forKey: Self.installedKey) }
            HopLog.shared.info("Installed Hop \(release.version)\(automatic ? " automatically" : ""); relaunching")
            Self.relaunch(app)
        } catch {
            HopLog.shared.error("Installing Hop \(release.version) failed: \(error.localizedDescription)")
            // An automatic install tries again tomorrow; nothing was changed.
            model?.state = .failed("\(error.localizedDescription) Hop wasn\u{2019}t changed.")
        }
    }

    /// Downloads and unzips the release next to the installed app (on the same disk,
    /// so the swap is a rename), and returns the Hop.app inside.
    private func download(_ release: Updates.Release, near app: URL) async throws -> URL {
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                 appropriateFor: app, create: true)
        let (file, response) = try await URLSession.shared.download(from: release.zipURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("The download didn\u{2019}t come through.") }
        let zip = folder.appending(path: "Hop.zip")
        try FileManager.default.moveItem(at: file, to: zip)
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, folder.path]
        try unzip.run()
        await Task.detached { unzip.waitUntilExit() }.value
        let newApp = folder.appending(path: "Hop.app")
        guard unzip.terminationStatus == 0, FileManager.default.fileExists(atPath: newApp.path) else {
            throw Failure("The download wasn\u{2019}t a Hop app.")
        }
        return newApp
    }

    /// The new app must be Hop, the version the release says, and validly signed by the
    /// same Developer ID team as the running one.
    private func verify(_ newApp: URL, version: String, against app: URL) throws {
        let info = Bundle(url: newApp)?.infoDictionary
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == version else {
            throw Failure("The download isn\u{2019}t Hop \(version).")
        }
        guard let team = Self.teamID(of: app) else { throw Failure("This copy of Hop has no Developer ID to check against.") }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(Bundle.main.bundleIdentifier ?? "")\""
        guard SecStaticCodeCreateWithPath(newApp as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), requirement) == errSecSuccess
        else { throw Failure("The download isn\u{2019}t signed by Hop\u{2019}s developer, so it wasn\u{2019}t installed.") }
    }

    /// The Developer ID team that signed the app at `url`, if any (nil for ad hoc).
    static func teamID(of url: URL) -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Opens the new Hop once this one has quit: a small shell script waits for this
    /// process to end (it outlives Hop), then opens the app.
    /// Quits Hop and opens `app` once this process is gone (after an update, or a
    /// settings import).
    static func relaunch(_ app: URL = Bundle.main.bundleURL) {
        let script = Process()
        script.executableURL = URL(filePath: "/bin/sh")
        script.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\"",
                            String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? script.run()
        NSApp.terminate(nil)
    }

    private func inform(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
