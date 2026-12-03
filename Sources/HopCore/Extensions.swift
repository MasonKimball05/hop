import CryptoKit
import Foundation

/// Extensions: commands anyone can add to Hop with a script in any language.
///
/// They live in `~/Library/Application Support/Hop/Extensions/`, in two forms:
/// - a folder with an `extension.json` manifest naming one or more commands and the
///   scripts they run;
/// - a single executable script directly in that folder, described by `@hop.` comments
///   at its top (a one-command extension).
///
/// Nothing here runs anything: this is the format, the scan, the fingerprint that says
/// whether an extension changed since it was turned on, and the list output scripts
/// print. docs/extensions.md describes it for people writing extensions.
public enum Extensions {
    public static let manifestName = "extension.json"

    public static var folder: URL { ConfigFile.folder.appending(path: "Extensions") }

    /// Where an extension may keep its own data (caches, settings), outside its folder
    /// so writing there doesn't change its fingerprint.
    public static func dataFolder(for id: String) -> URL {
        ConfigFile.folder.appending(path: "ExtensionData").appending(path: id)
    }

    // MARK: Scanning

    /// Every extension in `folder`, sorted by name, with what's wrong with each.
    /// Folders without a manifest and files without any `@hop.` line are left out:
    /// they're not extensions (a README, a helper script, a scratch folder).
    public static func scan(_ folder: URL = folder) -> [HopExtension] {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                             options: [.skipsHiddenFiles]) else { return [] }
        var found: [HopExtension] = []
        for entry in entries {
            let isFolder = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isFolder {
                let manifest = entry.appending(path: manifestName)
                guard manager.fileExists(atPath: manifest.path) else { continue }
                found.append(loadFolder(entry))
            } else if let script = loadScript(entry) {
                found.append(script)
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func loadFolder(_ folder: URL) -> HopExtension {
        let id = folder.lastPathComponent
        let manifestURL = folder.appending(path: manifestName)
        var problems: [HopExtension.Problem] = []
        var files = [manifestURL]
        let manifest: ExtensionManifest
        do {
            manifest = try JSONDecoder().decode(ExtensionManifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            return HopExtension(id: id, url: folder, isScript: false, name: id, manifest: nil,
                                problems: [.message("\(manifestName): \(describe(error))")], files: files)
        }
        if manifest.commands.isEmpty { problems.append(.message("\(manifestName) lists no commands")) }
        for command in manifest.commands {
            if command.name.trimmingCharacters(in: .whitespaces).isEmpty {
                problems.append(.message("A command has no name"))
            }
            guard let script = resolve(command.run, in: folder) else {
                problems.append(.message("\u{201C}\(command.run)\u{201D} isn\u{2019}t a file inside the extension\u{2019}s folder"))
                continue
            }
            if !files.contains(script) { files.append(script) }
            problems += check(script)
        }
        return HopExtension(id: id, url: folder, isScript: false, name: manifest.name, manifest: manifest,
                            problems: problems, files: files)
    }

    /// A one-file script command, or nil when the file has no `@hop.` lines at all.
    static func loadScript(_ file: URL) -> HopExtension? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 8192)) ?? Data(), as: UTF8.self)
        let fields = headerFields(head)
        guard !fields.isEmpty else { return nil }

        let id = file.lastPathComponent
        var problems = check(file)
        guard let name = fields["name"], !name.isEmpty else {
            problems.insert(.message("No @hop.name line naming the command"), at: 0)
            return HopExtension(id: id, url: file, isScript: true, name: id, manifest: nil, problems: problems, files: [file])
        }
        var argument: ExtensionManifest.Argument?
        if let placeholder = fields["argument"] {
            argument = .init(placeholder: placeholder, required: true)
        } else if let placeholder = fields["optionalArgument"] {
            argument = .init(placeholder: placeholder, required: false)
        }
        var output = ExtensionManifest.Output.toast
        if let raw = fields["output"] {
            if let parsed = ExtensionManifest.Output(rawValue: raw) { output = parsed } else {
                problems.append(.message("@hop.output \u{201C}\(raw)\u{201D} isn\u{2019}t one of \(ExtensionManifest.Output.allNames)"))
            }
        }
        let command = ExtensionManifest.Command(
            name: name, subtitle: fields["subtitle"], symbol: fields["symbol"], color: fields["color"], keyword: fields["keyword"],
            run: id, argument: argument, output: output, timeout: fields["timeout"].flatMap(Double.init))
        let manifest = ExtensionManifest(name: name, description: fields["description"], author: fields["author"],
                                         version: fields["version"], commands: [command])
        return HopExtension(id: id, url: file, isScript: true, name: name, manifest: manifest, problems: problems, files: [file])
    }

    /// `@hop.key value` lines, in any comment style (`#`, `//`, `--`...). The first of
    /// each key wins.
    public static func headerFields(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let at = line.range(of: "@hop.") else { continue }
            let rest = line[at.upperBound...]
            let key = rest.prefix { $0.isLetter || $0.isNumber }
            guard !key.isEmpty else { continue }
            let value = rest.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            if fields[String(key)] == nil { fields[String(key)] = value }
        }
        return fields
    }

    /// A script path from a manifest, as a file inside `folder` (nil if it points
    /// outside, or isn't there).
    static func resolve(_ path: String, in folder: URL) -> URL? {
        guard !path.isEmpty, !path.hasPrefix("/") else { return nil }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        let file = folder.appending(path: path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(base.path + "/") else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else { return nil }
        return file
    }

    private static func check(_ script: URL) -> [HopExtension.Problem] {
        FileManager.default.isExecutableFile(atPath: script.path) ? [] : [.notExecutable(script)]
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): "missing \u{201C}\(key.stringValue)\u{201D}"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            "\u{201C}\(context.codingPath.map(\.stringValue).joined(separator: "."))\u{201D} has the wrong kind of value"
        case DecodingError.dataCorrupted(let context):
            context.codingPath.isEmpty ? "isn\u{2019}t valid JSON" : "\u{201C}\(context.codingPath.map(\.stringValue).joined(separator: "."))\u{201D}: \(context.debugDescription)"
        default: error.localizedDescription
        }
    }

    // MARK: Fingerprint

    /// SHA-256 over every file the extension runs (and its manifest), names included,
    /// so editing, adding or swapping a script changes it.
    public static func fingerprint(of files: [URL]) -> String {
        var hash = SHA256()
        for file in files.sorted(by: { $0.path < $1.path }) {
            hash.update(data: Data(file.lastPathComponent.utf8))
            hash.update(data: Data([0]))
            hash.update(data: (try? Data(contentsOf: file)) ?? Data("missing".utf8))
            hash.update(data: Data([0]))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Matching typed text

    /// "keyword text" or "name text" (case doesn't matter) → which command and the
    /// text after it. The longest match wins, so "Weather Tomorrow paris" picks that
    /// command over "Weather". `of` gives a command's name and keyword.
    public static func match<T>(_ text: String, in commands: [T], of: (T) -> (name: String, keyword: String?)) -> (command: T, argument: String)? {
        let lowered = text.lowercased()
        var best: (command: T, argument: String, length: Int)?
        for command in commands {
            let (name, keyword) = of(command)
            for prefix in [keyword, name].compactMap({ $0?.lowercased() }) where !prefix.isEmpty {
                guard lowered.hasPrefix(prefix + " "), prefix.count > (best?.length ?? 0) else { continue }
                let argument = String(text.dropFirst(prefix.count + 1)).trimmingCharacters(in: .whitespaces)
                best = (command, argument, prefix.count)
            }
        }
        return best.map { ($0.command, $0.argument) }
    }
}

// MARK: - The manifest

/// `extension.json`.
public struct ExtensionManifest: Codable, Equatable, Sendable {
    public var name: String
    public var description: String?
    public var author: String?
    public var version: String?
    public var commands: [Command]

    public init(name: String, description: String? = nil, author: String? = nil, version: String? = nil, commands: [Command]) {
        self.name = name
        self.description = description
        self.author = author
        self.version = version
        self.commands = commands
    }

    public struct Command: Codable, Equatable, Sendable {
        public var name: String
        public var subtitle: String?
        /// An SF Symbol name.
        public var symbol: String?
        /// A colour name for the symbol's tile: red, orange, yellow, green, mint, teal,
        /// cyan, blue, indigo, purple, pink, brown, gray.
        public var color: String?
        /// A short word typed before the argument ("w paris").
        public var keyword: String?
        /// The script, relative to the extension's folder.
        public var run: String
        public var argument: Argument?
        public var output: Output?
        /// Seconds before the script is stopped (default 10, at most 120).
        public var timeout: Double?

        public init(name: String, subtitle: String? = nil, symbol: String? = nil, color: String? = nil, keyword: String? = nil,
                    run: String, argument: Argument? = nil, output: Output? = nil, timeout: Double? = nil) {
            self.name = name
            self.subtitle = subtitle
            self.symbol = symbol
            self.color = color
            self.keyword = keyword
            self.run = run
            self.argument = argument
            self.output = output
            self.timeout = timeout
        }

        public var resolvedOutput: Output { output ?? .toast }
        public var takesArgument: Bool { argument != nil }
        public var needsArgument: Bool { argument.map { $0.required ?? true } ?? false }
        public var resolvedTimeout: Double { min(max(timeout ?? 10, 1), 120) }
    }

    public struct Argument: Codable, Equatable, Sendable {
        public var placeholder: String?
        /// Whether the command can't run without it (default true).
        public var required: Bool?

        public init(placeholder: String? = nil, required: Bool? = nil) {
            self.placeholder = placeholder
            self.required = required
        }
    }

    /// What Hop does with what the script prints.
    public enum Output: String, Codable, CaseIterable, Sendable {
        /// JSON items shown as rows (see `ExtensionList`).
        case list
        /// The first line, in a toast.
        case toast
        /// Copied to the clipboard.
        case copy
        /// Pasted into the app you were using.
        case paste
        /// Shown in a window.
        case window
        /// Nothing (only errors are shown).
        case silent

        static var allNames: String { allCases.map(\.rawValue).joined(separator: ", ") }
    }
}

// MARK: - An extension found on disk

public struct HopExtension: Identifiable, Equatable, Sendable {
    /// Its folder's or file's name.
    public let id: String
    /// The folder, or the script for a one-file extension.
    public let url: URL
    public let isScript: Bool
    public let name: String
    /// Nil when it couldn't be read; `problems` says why.
    public let manifest: ExtensionManifest?
    public let problems: [Problem]
    /// The manifest and every script it runs: what the fingerprint covers.
    public let files: [URL]

    public enum Problem: Equatable, Sendable {
        case message(String)
        case notExecutable(URL)

        public var text: String {
            switch self {
            case .message(let text): text
            case .notExecutable(let url): "\(url.lastPathComponent) isn\u{2019}t executable"
            }
        }
    }

    /// The folder its scripts run in.
    public var folder: URL { isScript ? url.deletingLastPathComponent() : url }

    /// It can be turned on: it was read and nothing is wrong.
    public var isUsable: Bool { manifest != nil && problems.isEmpty }

    public var fingerprint: String { Extensions.fingerprint(of: files) }

    /// Its commands, ready to run.
    public var commands: [ExtensionCommand] {
        guard let manifest else { return [] }
        return manifest.commands.compactMap { spec in
            guard let script = isScript ? url : Extensions.resolve(spec.run, in: url) else { return nil }
            return ExtensionCommand(extensionID: id, extensionName: name, folder: folder, script: script, spec: spec)
        }
    }
}

/// One command of an enabled extension.
public struct ExtensionCommand: Identifiable, Equatable, Hashable, Sendable {
    public let extensionID: String
    public let extensionName: String
    public let folder: URL
    public let script: URL
    public let spec: ExtensionManifest.Command

    public init(extensionID: String, extensionName: String, folder: URL, script: URL, spec: ExtensionManifest.Command) {
        self.extensionID = extensionID
        self.extensionName = extensionName
        self.folder = folder
        self.script = script
        self.spec = spec
    }

    public var id: String { extensionID + "/" + spec.name }

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.spec == b.spec }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - List output

/// What a command with `"output": "list"` prints:
/// `{"items": [{"title": ..., "subtitle": ..., "icon": ..., "accessory": ..., "actions": [...]}], "filter": "hop"}`
public struct ExtensionList: Decodable, Equatable, Sendable {
    public var items: [Item]
    public var filter: Filter

    public enum Filter: String, Decodable, Sendable {
        /// Hop filters the items as you type (the default).
        case hop
        /// Hop runs the script again with what you typed, for a live search.
        case script
    }

    public struct Item: Decodable, Equatable, Sendable {
        public var title: String
        public var subtitle: String?
        /// An SF Symbol name, or the path of an image file.
        public var icon: String?
        public var accessory: String?
        /// The first is what Return does; the rest are in ⌘K.
        public var actions: [Action]

        enum CodingKeys: String, CodingKey { case title, subtitle, icon, accessory, actions }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decode(String.self, forKey: .title)
            subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
            icon = try c.decodeIfPresent(String.self, forKey: .icon)
            accessory = try c.decodeIfPresent(String.self, forKey: .accessory)
            actions = try c.decodeIfPresent([Action].self, forKey: .actions) ?? []
        }
    }

    public struct Action: Decodable, Equatable, Sendable {
        public var title: String
        public var kind: Kind

        public enum Kind: Equatable, Sendable {
            /// A URL (or a file path) to open.
            case open(String)
            case copy(String)
            case paste(String)
            /// Runs the command's script again with this as its argument. If that
            /// prints a list it's shown; otherwise its first line is shown in a toast.
            case run(String)
        }

        enum CodingKeys: String, CodingKey { case title, open, copy, paste, run }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let title = try c.decodeIfPresent(String.self, forKey: .title)
            if let value = try c.decodeIfPresent(String.self, forKey: .open) {
                kind = .open(value)
                self.title = title ?? "Open"
            } else if let value = try c.decodeIfPresent(String.self, forKey: .copy) {
                kind = .copy(value)
                self.title = title ?? "Copy"
            } else if let value = try c.decodeIfPresent(String.self, forKey: .paste) {
                kind = .paste(value)
                self.title = title ?? "Paste"
            } else if let value = try c.decodeIfPresent(String.self, forKey: .run) {
                kind = .run(value)
                self.title = title ?? "Run"
            } else {
                throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath,
                                                        debugDescription: "an action needs one of open, copy, paste or run"))
            }
        }
    }

    enum CodingKeys: String, CodingKey { case items, filter }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([Item].self, forKey: .items)
        filter = try c.decodeIfPresent(Filter.self, forKey: .filter) ?? .hop
    }

    /// Parses a script's output. The error says what's wrong, for the launcher's footer.
    public static func parse(_ output: String) -> Result<ExtensionList, ParseError> {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(ParseError(message: "The script printed nothing")) }
        do {
            return .success(try JSONDecoder().decode(ExtensionList.self, from: Data(trimmed.utf8)))
        } catch DecodingError.keyNotFound(let key, let context) {
            let path = (context.codingPath.map(\.stringValue) + [key.stringValue]).joined(separator: ".")
            return .failure(ParseError(message: "The list is missing \u{201C}\(path)\u{201D}"))
        } catch DecodingError.dataCorrupted(let context) where !context.codingPath.isEmpty {
            return .failure(ParseError(message: "The list\u{2019}s \u{201C}\(context.codingPath.map(\.stringValue).joined(separator: "."))\u{201D}: \(context.debugDescription)"))
        } catch {
            return .failure(ParseError(message: "The script didn\u{2019}t print a list as JSON"))
        }
    }

    public struct ParseError: Error, Equatable, Sendable {
        public let message: String
    }
}
