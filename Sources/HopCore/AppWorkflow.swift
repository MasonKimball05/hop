import Foundation

/// The kind of work an app is for, and what usually goes with it: a starting point for
/// suggestions until Hop has learned what you use together.
public struct AppWorkflow: Equatable, Sendable {
    public enum Kind: Sendable {
        case coding, writing, design, browsing

        /// Commands that go with it, by name, most useful first.
        public var commands: [String] {
            switch self {
            case .coding: ["Ask Claude", "Watch for Coding Errors", "Repos", "Ports"]
            case .writing: ["Ask Claude", "Explain Selection", "Snippets"]
            case .design: ["Ask Claude", "Ask About Area"]
            case .browsing: ["Ask Claude", "Explain Selection"]
            }
        }
    }

    /// What it does in that work, so a suggestion has one of each, not four editors.
    public enum Role: Int, CaseIterable, Sendable { case git, editor, terminal, other }

    public let kind: Kind
    public let role: Role

    public init(_ kind: Kind, _ role: Role = .other) {
        self.kind = kind
        self.role = role
    }

    /// From an app's bundle ID, or failing that the category it gives itself
    /// (`LSApplicationCategoryType`); nil for an app that says nothing about the work.
    public init?(bundleID: String?, category: String?) {
        let id = bundleID ?? ""
        if let known = Self.known[id] {
            self = known
        } else if id.hasPrefix("com.jetbrains."), id != "com.jetbrains.toolbox" {
            self.init(.coding, .editor)
        } else {
            switch category {
            case "public.app-category.developer-tools": self.init(.coding)
            case "public.app-category.graphics-design", "public.app-category.photography": self.init(.design)
            default: return nil
            }
        }
    }

    private static let known: [String: AppWorkflow] = {
        var out: [String: AppWorkflow] = [:]
        func add(_ workflow: AppWorkflow, _ ids: String...) { ids.forEach { out[$0] = workflow } }
        add(AppWorkflow(.coding, .git), "com.github.GitHubClient", "com.DanPristupov.Fork", "com.fournova.Tower3", "com.torusknot.SourceTreeNotMAS")
        add(AppWorkflow(.coding, .editor), "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.apple.dt.Xcode",
            "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4", "com.google.android.studio")
        add(AppWorkflow(.coding, .terminal), "com.apple.Terminal", "com.googlecode.iterm2", "com.github.wez.wezterm",
            "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty")
        add(AppWorkflow(.writing), "com.microsoft.Word", "com.apple.iWork.Pages", "com.apple.Notes", "md.obsidian", "notion.id",
            "net.shinyfrog.bear", "com.literatureandlatte.scrivener3", "com.apple.TextEdit", "com.microsoft.Powerpoint", "com.apple.iWork.Keynote")
        add(AppWorkflow(.browsing), "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser",
            "com.microsoft.edgemac", "com.brave.Browser", "com.masonkimball.eclipse", "com.masonkimball.eclipse.dev")
        return out
    }()

    /// What usually goes with this app, as shares adding up to 1: a guess to start from,
    /// which real use replaces (see `Suggestions`).
    func usualCompany(among apps: [String: AppWorkflow], used: [String: Double]) -> [String: Double] {
        // Each one down the list a little less likely than the one before.
        func shares(_ keys: [String]) -> [String: Double] {
            Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, pow(0.85, Double($0))) })
        }
        let all = shares(companions(among: apps, used: used)).merging(shares(kind.commands.map { "cmd:" + $0 }).mapValues { $0 * 0.7 }) { a, _ in a }
        let sum = all.values.reduce(0, +)
        return all.mapValues { $0 / sum }
    }

    /// Other apps for the same work, one of each role in turn, the most used first.
    /// Nothing for browsing, where one browser doesn't call for another. A terminal
    /// doesn't call for another terminal either, but one editor often does: a different
    /// project, or a different language.
    func companions(among apps: [String: AppWorkflow], used: [String: Double]) -> [String] {
        guard kind != .browsing else { return [] }
        var byRole = Role.allCases.map { role in
            apps.filter { $0.value.kind == kind && $0.value.role == role && !(role == .terminal && self.role == .terminal) }.keys
                .sorted { (used[$0] ?? 0) != (used[$1] ?? 0) ? (used[$0] ?? 0) > (used[$1] ?? 0) : $0 < $1 }
        }
        var out: [String] = []
        while out.count < Suggestions.appLimit, byRole.contains(where: { !$0.isEmpty }) {
            for index in byRole.indices where !byRole[index].isEmpty { out.append(byRole[index].removeFirst()) }
        }
        return Array(out.prefix(Suggestions.appLimit))
    }
}
