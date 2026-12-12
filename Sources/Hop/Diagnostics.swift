import AppKit
import HopCore

/// Hop's log and bug reports: writes the log's first line at launch, notices when Hop
/// quit unexpectedly last time and offers to report it, and opens a GitHub issue filled
/// in with the versions (Report a Problem…).
@MainActor
enum Diagnostics {
    static let lastLaunchKey = "diagnostics.lastLaunch"

    static var log: HopLog { .shared }

    static func start() {
        let defaults = UserDefaults.standard
        log.info("\(Build.description) started \u{00B7} macOS \(macOS) \u{00B7} \(chip)")
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.prefix(25).joined(separator: " | ")
            HopLog.shared.error("Uncaught exception \(exception.name.rawValue): \(exception.reason ?? "") \u{00B7} \(stack)")
        }

        // Only reports written since the last launch are news; none on the first launch.
        let since = defaults.object(forKey: lastLaunchKey) as? Date
        defaults.set(Date(), forKey: lastLaunchKey)
        guard let since, let bundleID = Bundle.main.bundleIdentifier,
              let crash = CrashReports.latest(for: bundleID, since: since) else { return }
        log.error("Quit unexpectedly last time (Hop \(crash.version ?? "?")): \(crash.file.lastPathComponent)")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if offerReport() { reportProblem(crash: crash) }
        }
    }

    /// Asks whether to report a crash; true for yes.
    static func offerReport() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Hop quit unexpectedly last time"
        alert.informativeText = "Sorry about that. Reporting it on GitHub helps get it fixed: Hop fills in its version and your Mac\u{2019}s, and shows you the crash report and its log to attach if you like."
        alert.addButton(withTitle: "Report a Problem\u{2026}")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Opens a new GitHub issue with the versions filled in, and shows the log (and the
    /// crash report, after a crash) in Finder to attach. Nothing is sent by itself.
    static func reportProblem(crash: CrashReports.Report? = nil) {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let body = ProblemReport.body(hopVersion: Build.version, build: build, macOS: macOS, chip: chip, crashed: crash != nil)
        guard let url = ProblemReport.url(title: crash == nil ? "" : "Hop quit unexpectedly", body: body) else { return }
        log.info("Report a Problem opened")
        NSWorkspace.shared.open(url)
        var files = [log.file]
        if let crash { files.append(crash.file) }
        NSWorkspace.shared.activateFileViewerSelecting(files.filter { FileManager.default.fileExists(atPath: $0.path) })
    }

    static func showLog() {
        if !FileManager.default.fileExists(atPath: log.file.path) { log.info("Log opened") }
        NSWorkspace.shared.activateFileViewerSelecting([log.file])
    }

    static var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        let brand = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return brand.isEmpty ? arch : "\(brand) (\(arch))"
    }
}
