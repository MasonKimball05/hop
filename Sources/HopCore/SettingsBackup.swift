import Foundation

/// A `.hopsettings` file: Hop's settings, quicklinks, snippets and extensions, to move to
/// a new Mac or keep before a reinstall.
///
/// Importing one is treated as opening a file from anywhere, since it could have come
/// from someone else: the same keys are left out going in as coming out, extensions come
/// in turned off, nothing can point Hop at a different `claude` to run, and extension
/// files can only land inside the Extensions folder.
public struct SettingsBackup: Codable, Equatable, Sendable {
    public static let fileExtension = "hopsettings"
    public static let currentFormat = 1

    public var format: Int
    public var hopVersion: String
    public var exported: Date
    /// Hop's preferences, as a binary property list (they hold dates and data, which
    /// JSON doesn't).
    public var preferences: Data
    /// quicklinks.json and snippets.json, by name.
    public var files: [String: Data]
    public var extensions: [ExtensionFile]

    public struct ExtensionFile: Codable, Equatable, Sendable {
        /// Relative to the Extensions folder: "Weather/forecast.sh", "hello.sh".
        public var path: String
        public var contents: Data
        public var executable: Bool

        public init(path: String, contents: Data, executable: Bool) {
            self.path = path
            self.contents = contents
            self.executable = executable
        }
    }

    /// The configuration files in Hop's Application Support folder that come along.
    public static let fileNames = ["quicklinks.json", Snippets.fileName, AskPrompts.fileName]

    /// Limits, so a backup stays a settings file: per extension file, and in all.
    static let fileLimit = 2 * 1024 * 1024
    static let totalLimit = 25 * 1024 * 1024

    // MARK: Which preferences

    /// Left out both ways: what's about this Mac or this run rather than a choice
    /// (update checks, what's been read, window places), what turns extensions on, and
    /// which `claude` to run.
    static let excludedKeys: Set<String> = [
        "focusSession", "updates.lastCheck", "updates.installed", "updates.skipped",
        "welcomeShown", "welcomeResume", "diagnostics.lastLaunch", "whatsNew.seenVersion", "settings.tab",
        "eclipseOpenedItems", "eclipseSeenChanges",
        "extensions.enabled", "claudePath", "integrationsHidden",
        "island.githubDismissed", "displays.levels",
        // Where Hop signs in with your key: that's for you to type, not for a file to say.
        "island.miniPC",
        // Nor may one send what you copy to another computer.
        "clipboard.shared",
        // Nor change Claude Code's settings and use up your plan.
        "claudeNews.on",
    ]
    static let excludedPrefixes = ["NS", "Apple", "com.apple.", "WebKit", "MSApp"]

    public static func keeps(_ key: String) -> Bool {
        !excludedKeys.contains(key) && !excludedPrefixes.contains { key.hasPrefix($0) }
    }

    public static func filtered(_ preferences: [String: Any]) -> [String: Any] {
        preferences.filter { keeps($0.key) }
    }

    /// Preferences that send Hop's requests to a server, named in the import dialog.
    public static let serverKeys = ["homebaseURL": "homebase", "jobTrackerURL": "Job Tracker", "shelfURL": "shelf library"]

    // MARK: Making one

    public init(hopVersion: String, exported: Date = Date(), preferences: [String: Any],
                configFolder: URL, extensionsFolder: URL) throws {
        format = Self.currentFormat
        self.hopVersion = hopVersion
        // Whole seconds, as the file stores it.
        self.exported = Date(timeIntervalSince1970: exported.timeIntervalSince1970.rounded(.down))
        self.preferences = try PropertyListSerialization.data(fromPropertyList: Self.filtered(preferences), format: .binary, options: 0)
        var files: [String: Data] = [:]
        for name in Self.fileNames {
            if let data = try? Data(contentsOf: configFolder.appending(path: name)) { files[name] = data }
        }
        self.files = files
        extensions = try Self.collect(extensionsFolder)
    }

    /// Every regular file under the Extensions folder; links and hidden files are skipped.
    static func collect(_ folder: URL) throws -> [ExtensionFile] {
        let manager = FileManager.default
        guard let walker = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                                              options: [.skipsHiddenFiles]) else { return [] }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        var out: [ExtensionFile] = []
        var total = 0
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values?.isSymbolicLink != true, values?.isRegularFile == true else { continue }
            let full = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard full.hasPrefix(base) else { continue }
            let size = values?.fileSize ?? 0
            guard size <= fileLimit else { throw BackupError("\(url.lastPathComponent) in Extensions is too big to include (over 2 MB)") }
            total += size
            guard total <= totalLimit else { throw BackupError("The Extensions folder is too big to include (over 25 MB)") }
            out.append(ExtensionFile(path: String(full.dropFirst(base.count)), contents: try Data(contentsOf: url),
                                     executable: manager.isExecutableFile(atPath: url.path)))
        }
        return out.sorted { $0.path < $1.path }
    }

    // MARK: Reading one

    public static func decode(_ data: Data) throws -> SettingsBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: SettingsBackup
        do {
            backup = try decoder.decode(SettingsBackup.self, from: data)
        } catch {
            throw BackupError("That isn\u{2019}t a Hop settings file")
        }
        guard backup.format <= currentFormat else {
            throw BackupError("It was made by a newer Hop (\(backup.hopVersion)); update Hop first")
        }
        for file in backup.extensions where safePath(file.path) == nil {
            throw BackupError("It has an extension file in a place Hop won\u{2019}t write to: \(file.path)")
        }
        guard backup.files.keys.allSatisfy(fileNames.contains) else { throw BackupError("It has files Hop doesn\u{2019}t know") }
        return backup
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// The preferences it would set, filtered again (the file may have been edited).
    public func importedPreferences() throws -> [String: Any] {
        guard let plist = try PropertyListSerialization.propertyList(from: preferences, format: nil) as? [String: Any] else {
            throw BackupError("Its settings couldn\u{2019}t be read")
        }
        return Self.filtered(plist)
    }

    /// The extensions it holds: top-level folder or file names.
    public var extensionNames: [String] {
        Array(Set(extensions.compactMap { $0.path.split(separator: "/").first.map(String.init) })).sorted()
    }

    /// A relative path that stays inside the folder it's written to: no leading "/",
    /// no "..", nothing hidden, nothing empty.
    static func safePath(_ path: String) -> [String]? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." && !$0.hasPrefix(".") }) else { return nil }
        return parts
    }

    // MARK: Writing one back

    /// Writes its files: quicklinks and snippets into `configFolder`, extensions into
    /// `extensionsFolder`. Anything it replaces is moved into `setAside` first, not
    /// deleted. Preferences are the caller's (they go into user defaults).
    public func restoreFiles(configFolder: URL, extensionsFolder: URL, setAside: URL) throws {
        let manager = FileManager.default
        func putAside(_ url: URL, as name: String) throws {
            guard manager.fileExists(atPath: url.path) else { return }
            let target = setAside.appending(path: name)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: url, to: target)
        }
        try manager.createDirectory(at: configFolder, withIntermediateDirectories: true)
        for (name, data) in files where Self.fileNames.contains(name) {
            let url = configFolder.appending(path: name)
            try putAside(url, as: name)
            try data.write(to: url)
        }
        // Each extension it brings replaces one of the same name as a whole.
        for name in extensionNames {
            try putAside(extensionsFolder.appending(path: name), as: "Extensions/" + name)
        }
        for file in extensions {
            guard let parts = Self.safePath(file.path) else { continue }
            let url = parts.reduce(extensionsFolder) { $0.appending(path: $1) }
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.contents.write(to: url)
            try manager.setAttributes([.posixPermissions: file.executable ? 0o755 : 0o644], ofItemAtPath: url.path)
        }
    }

    public struct BackupError: Error, LocalizedError, Equatable {
        public let message: String
        init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }
}
