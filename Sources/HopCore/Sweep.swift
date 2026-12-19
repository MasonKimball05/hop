import Foundation

/// Sweep, which finds things to clean up. Hop shows what its last scan found (Sweep
/// writes that to hop.json) and opens it at a section; choosing and cleaning are
/// always done in Sweep.
public enum Sweep {
    public static let bundleIDs = ["local.sweep.cleanup"]
    public static let defaultFile = URL.applicationSupportDirectory.appending(path: "Sweep/hop.json")

    public struct Summary: Codable, Equatable, Sendable {
        public struct Section: Codable, Equatable, Sendable {
            public let id: String
            public let title: String
            public let symbol: String
            public let bytes: Int64
            public let items: Int

            public init(id: String, title: String, symbol: String, bytes: Int64, items: Int) {
                (self.id, self.title, self.symbol, self.bytes, self.items) = (id, title, symbol, bytes, items)
            }
        }

        public let scanned: Date
        /// What Sweep rates safe to clean without a look.
        public let safeBytes: Int64
        public let sections: [Section]

        public init(scanned: Date, safeBytes: Int64, sections: [Section]) {
            (self.scanned, self.safeBytes, self.sections) = (scanned, safeBytes, sections)
        }
    }

    public static func summary(from data: Data) -> Summary? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Summary.self, from: data)
    }

    /// Opens Sweep at a section, or its overview.
    public static func showLink(_ section: String? = nil) -> URL {
        var parts = URLComponents(string: "sweep://show")!
        if let section { parts.queryItems = [URLQueryItem(name: "section", value: section)] }
        return parts.url!
    }
    public static let scanLink = URL(string: "sweep://scan")!

    public static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
