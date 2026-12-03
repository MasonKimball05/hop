import Foundation

/// Which build this is. `make dev` makes Hop Dev, the checkout as its own app, to try
/// changes before they ship; it marks itself in the menu bar and never updates itself.
enum Build {
    static let isDev = Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// "Hop 0.7.0", or "Hop Dev 0.7.0-dev (c7c4c3b+)" with the commit it was built
    /// from (+ when there were changes not yet committed).
    static var description: String {
        guard isDev else { return "Hop \(version)" }
        let commit = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "Hop Dev \(version) (\(commit))"
    }
}
