import Foundation

/// Umbra, the terminal app. Hop opens folders in it, and lists the devices and workspaces it
/// writes to links.json. UmbraNews.swift has the two other files of Umbra's it reads. No link
/// runs a command.
public enum Umbra {
    public static let bundleIDs = ["com.masonkimball.Umbra"]
    public static let defaultFile = URL.applicationSupportDirectory.appending(path: "Umbra/links.json")
    public static let fromLabel = "*"
    /// What tells an Umbra that takes links from an older one.
    public static let link = URL(string: "umbra://open")!

    public struct Device: Equatable, Sendable {
        public let name: String, isOnline: Bool?, link: URL
        /// Its files, in Umbra.
        public var files: URL { Umbra.link("files", [("device", name)]) }
        /// One of its web apps in the browser, through Umbra's own SSH connection.
        public func web(port: Int) -> URL { Umbra.link("web", [("device", name), ("port", String(port))]) }
    }

    public struct Workspace: Equatable, Sendable {
        public let name: String, detail: String, link: URL
    }

    /// Only its name: what it says stays in Umbra, which shows it to copy or run.
    public struct Snippet: Equatable, Sendable {
        public let name: String, link: URL
    }

    public struct Links: Equatable, Sendable {
        public var devices: [Device] = [], workspaces: [Workspace] = [], snippets: [Snippet] = []
        public init() {}

        /// The one at an SSH address, by either of its names: "me@mini" and "mini.local" are both "mini".
        public func device(at address: String, named name: String? = nil) -> Device? {
            func short(_ text: String) -> String {
                let host = text.split(separator: "@").last.map(String.init) ?? text
                // An IP address has no shorter name.
                return (host.contains(where: \.isLetter) && !host.contains(":") ? String(host.prefix { $0 != "." }) : host).lowercased()
            }
            let names = [address, name].compactMap(\.self).filter { !$0.isEmpty }.map(short)
            return names.lazy.compactMap { wanted in devices.first { short($0.name) == wanted } }.first
        }

        /// The workspace a focus session opens: `setting` is one's name, or `fromLabel` for the
        /// one its label names. Nil for never, which it is until you choose.
        public func workspace(forFocus label: String?, setting: String) -> Workspace? {
            guard setting == Umbra.fromLabel else { return setting.isEmpty ? nil : workspaces.first { $0.name == setting } }
            let label = (label ?? "").lowercased(), words = label.split(whereSeparator: \.isWhitespace).map(String.init)
            return workspaces.first { $0.name.lowercased() == label } ?? workspaces.first { words.contains($0.name.lowercased()) }
        }
    }

    struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: any Decoder) { value = try? Value(from: decoder) }
    }

    /// One that can't be read is left out by itself; nil when it isn't Umbra's list at all.
    public static func links(from data: Data) -> Links? {
        struct Item: Decodable { let name: String, link: String, online: Bool?, detail: String? }
        struct File: Decodable { let version: Int, devices: [Lenient<Item>]?, workspaces: [Lenient<Item>]?, snippets: [Lenient<Item>]? }
        guard data.count < 1_000_000, let file = try? JSONDecoder().decode(File.self, from: data), file.version == 1 else { return nil }
        func each<T>(_ items: [Lenient<Item>]?, _ kinds: Set<String> = ["open", "files", "web", "workspace"], _ make: (Item, URL) -> T) -> [T] {
            var seen: Set<URL> = []
            return (items ?? []).compactMap(\.value).compactMap { item in
                guard !item.name.isEmpty, let url = url(item.link, kinds), seen.insert(url).inserted else { return nil }
                return make(item, url)
            }
        }
        var links = Links()
        links.devices = each(file.devices) { Device(name: $0.name, isOnline: $0.online, link: $1) }
        links.workspaces = each(file.workspaces) { Workspace(name: $0.name, detail: $0.detail ?? "", link: $1) }
        links.snippets = each(file.snippets, ["snippet"]) { Snippet(name: $0.name, link: $1) }
        return links
    }

    /// Only the links Umbra said it has: a file mustn't have Hop open anything else.
    static func url(_ text: String, _ kinds: Set<String>) -> URL? {
        URL(string: text).flatMap { $0.scheme?.lowercased() == "umbra" && kinds.contains($0.host() ?? "") ? $0 : nil }
    }

    /// A tab in that folder.
    public static func link(folder: URL) -> URL { link("open", [("folder", folder.path(percentEncoded: false))]) }

    private static func link(_ what: String, _ values: [(name: String, value: String)]) -> URL {
        // Everything but these, so a & or + in a name stays part of it.
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")
        let query = values.map { "\($0.name)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&")
        return URL(string: "umbra://\(what)?\(query)")!
    }
}
