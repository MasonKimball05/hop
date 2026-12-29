import AppKit
import HopCore

/// Which integrations are on: installed (or, for a server, given an address in
/// Settings) and not turned off there. Checked when the launcher, the menu or Settings
/// opens, so installing an app shows its commands the next time you look, and the
/// launcher doesn't look on every keystroke.
///
/// To see Hop as someone without any of them would:
/// `defaults write com.masonkimball.Hop integrationsHidden -bool YES`, seen the next
/// time the launcher or menu opens (`defaults delete …` to undo).
@MainActor
enum Integrations {
    private(set) static var detected: Set<Integration> = check()

    static func refresh() { detected = check() }

    /// For tests: as if exactly these were installed.
    static func pretend(_ installed: Set<Integration>) { detected = installed }

    static func isOn(_ integration: Integration) -> Bool {
        detected.contains(integration) && !UserDefaults.standard.bool(forKey: integration.offKey)
    }

    static func isDetected(_ integration: Integration) -> Bool { detected.contains(integration) }

    /// The Umbra that takes links, if it's here.
    static var umbra: URL? {
        NSWorkspace.shared.urlsForApplications(toOpen: Umbra.link).first { Bundle(url: $0)?.bundleIdentifier.map(Umbra.bundleIDs.contains) ?? false }
    }

    private static func check() -> Set<Integration> {
        if UserDefaults.standard.bool(forKey: "integrationsHidden") { return [] }
        let workspace = NSWorkspace.shared
        return Set(Integration.allCases.filter {
            $0.isDetected(installed: { workspace.urlForApplication(withBundleIdentifier: $0) != nil },
                          setting: { UserDefaults.standard.string(forKey: $0) })
                // An older Umbra doesn't take links, and there's nothing Hop can do with it.
                && ($0 != .umbra || umbra != nil)
        })
    }
}
