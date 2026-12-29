import Foundation

/// What Umbra writes for Hop beside links.json: the terminals open now, and alerts to show.
/// It names a tab as Umbra does.
extension Umbra {
    public static let tabsFile = "tabs-open.json", alertsFile = "alerts.json", shownFile = "alerts-shown.json"

    public struct Tab: Equatable, Sendable {
        /// Its shell's process, for one on this Mac.
        public let process: Int32?, name: String, link: URL
    }

    public struct Alert: Equatable, Identifiable, Sendable {
        public enum Kind: String, Sendable { case finished, failed, needs }
        public let id: String, kind: Kind, name: String, at: Date, link: URL

        public var text: String {
            let what = switch kind { case .finished: "finished"; case .failed: "failed"; case .needs: "needs you" }
            return "\u{201C}\(name)\u{201D} \(what)"
        }

        /// Umbra shows it itself after two seconds, so an older one isn't for Hop any more. Its
        /// time is in whole seconds, rounded down, so one of two seconds can look like three.
        public func isNew(now: Date = .now) -> Bool { abs(now.timeIntervalSince(at)) < 3 }
    }

    /// `app` is the Umbra that wrote it: once that one isn't running, none of it is true.
    public struct Written<Item: Equatable & Sendable>: Equatable, Sendable {
        public let app: Int32, items: [Item]
    }

    public static func tabs(from data: Data) -> Written<Tab>? {
        read(data) { file in
            (file.tabs ?? []).compactMap(\.value).compactMap { tab in
                url(tab.link, ["tab"]).map { Tab(process: tab.pid, name: cleaned(tab.name), link: $0) }
            }
        }
    }

    /// One of a kind Hop doesn't know is left to Umbra.
    public static func alerts(from data: Data) -> Written<Alert>? {
        read(data) { file in
            (file.alerts ?? []).compactMap(\.value).compactMap { alert in
                guard !alert.id.isEmpty, let kind = Alert.Kind(rawValue: alert.kind), let link = url(alert.link, ["tab"]) else { return nil }
                return Alert(id: alert.id, kind: kind, name: cleaned(alert.tab), at: Date(timeIntervalSince1970: alert.time), link: link)
            }
        }
    }

    /// The tab a program runs in: `processes` is it and what started it, the nearest first.
    public static func tab(of processes: [Int32], in written: Written<Tab>) -> Tab? {
        guard processes.contains(written.app) else { return nil }
        return processes.lazy.compactMap { process in written.items.first { $0.process == process } }.first
    }

    /// Tells Umbra which it needn't show, with those already there, such as another Hop's.
    public static func shown(adding ids: [String], to data: Data?) -> Data {
        struct File: Codable { var version = 1, shown: [String] = [] }
        var file = data.flatMap { try? JSONDecoder().decode(File.self, from: $0) } ?? File()
        file.shown = Array((file.shown.filter { !ids.contains($0) } + ids).suffix(20))
        return (try? JSONEncoder().encode(file)) ?? Data()
    }

    private struct File: Decodable {
        struct Tab: Decodable { let name: String, pid: Int32?, link: String }
        struct Alert: Decodable { let id: String, tab: String, kind: String, time: Double, link: String }
        let version: Int, app: Int32, tabs: [Lenient<Tab>]?, alerts: [Lenient<Alert>]?
    }

    private static func read<Item>(_ data: Data, _ items: (File) -> [Item]) -> Written<Item>? {
        guard data.count < 1_000_000, let file = try? JSONDecoder().decode(File.self, from: data), file.version == 1, file.app > 1 else { return nil }
        return Written(app: file.app, items: items(file))
    }

    /// One short line, whatever a program called its tab.
    private static func cleaned(_ name: String) -> String {
        let line = String(name.unicodeScalars.map { CharacterSet.controlCharacters.union(.newlines).contains($0) ? " " : Character($0) }).trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? "Terminal" : line.count > 40 ? line.prefix(39) + "\u{2026}" : line
    }
}
