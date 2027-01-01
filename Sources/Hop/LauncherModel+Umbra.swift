import AppKit
import HopCore

/// The Umbra page: its devices, workspaces and snippets, each opened there.
extension LauncherModel {
    static let umbraSymbol = "apple.terminal"

    func umbraRows() -> [Row] {
        let filter = query.trimmingCharacters(in: .whitespaces)
        loadUmbra()
        guard let links = umbra, !links.devices.isEmpty || !links.workspaces.isEmpty || !links.snippets.isEmpty else {
            return [Row(id: "umbra-open", title: "Open Umbra", subtitle: "Its devices and workspaces show here once it lists some",
                        icon: .symbol(Self.umbraSymbol, .systemIndigo), actionName: "Open") { [unowned self] in goToUmbra(nil) }]
        }
        func shown(_ words: String) -> Bool { filter.isEmpty || words.localizedCaseInsensitiveContains(filter) }
        let workspaces = links.workspaces.filter { shown("\($0.name) \($0.detail)") }.enumerated().map { index, one in
            workspaceRow(one, section: index == 0 ? "Workspaces" : nil)
        }
        let devices = links.devices.filter { shown($0.name) }.enumerated().map { index, one in
            deviceRow(one, section: index == 0 ? "Devices" : nil)
        }
        let snippets = links.snippets.filter { shown($0.name) }.enumerated().map { index, one in
            snippetRow(one, section: index == 0 ? "Snippets" : nil)
        }
        return workspaces + devices + snippets
    }

    private func workspaceRow(_ one: Umbra.Workspace, section: String? = nil, from: String = "") -> Row {
        Row(id: "umbra:" + one.link.absoluteString, title: one.name, subtitle: from + one.detail, icon: .symbol("rectangle.stack", .systemIndigo), actionName: "Open in Umbra",
            action: { [unowned self] in goToUmbra(one.link) }, section: section)
    }

    private func deviceRow(_ one: Umbra.Device, section: String? = nil) -> Row {
        Row(id: "umbra:" + one.link.absoluteString, title: one.name, subtitle: "A terminal there, in Umbra", icon: .symbol("desktopcomputer", .systemIndigo),
            accessory: one.isOnline.map { $0 ? "On" : "Off" }, actionName: "Open in Umbra", action: { [unowned self] in goToUmbra(one.link) },
            actions: [RowAction(title: "Show Its Files in Umbra", symbol: "folder") { [unowned self] in goToUmbra(one.files) }], section: section)
    }

    private func snippetRow(_ one: Umbra.Snippet, section: String? = nil) -> Row {
        Row(id: "umbra:" + one.link.absoluteString, title: one.name, subtitle: "Umbra snippet, to copy or run there", icon: .symbol("text.page", .systemIndigo),
            actionName: "Show in Umbra", action: { [unowned self] in goToUmbra(one.link) }, section: section)
    }

    /// For the main search: a few whose names match, once there's enough typed to mean one.
    func umbraRows(for text: String) -> [Row] {
        guard text.count > 1, let umbra else { return [] }
        func best<T>(_ all: [T], _ name: (T) -> String) -> [T] {
            all.compactMap { one in FuzzyMatcher.score(text, in: name(one)).map { (one, $0) } }.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
        }
        return best(umbra.workspaces, \.name).map { workspaceRow($0, from: $0.detail.isEmpty ? "Umbra workspace" : "Umbra workspace \u{00B7} ") } + best(umbra.devices, \.name).map { deviceRow($0) }
            + best(umbra.snippets, \.name).map { snippetRow($0) }
    }

    func loadUmbra() { umbra = Self.umbraLinks(umbraFile) }

    /// What Umbra lists now; nil without Umbra, or with it turned off.
    static func umbraLinks(_ file: URL = Umbra.defaultFile) -> Umbra.Links? {
        Integrations.isOn(.umbra) ? (try? Data(contentsOf: file)).flatMap(Umbra.links) : nil
    }

    static let umbraFocusKey = "umbra.focusWorkspace"

    /// Opens the tabs chosen for this focus session, behind what you're using.
    func openUmbraWorkspace(forFocus label: String?, setting: String = UserDefaults.standard.string(forKey: umbraFocusKey) ?? "") {
        guard let one = Self.umbraLinks(umbraFile)?.workspace(forFocus: label, setting: setting) else { return }
        openUmbraBehind(one.link)
    }

    func goToUmbra(_ link: URL?) {
        hide()
        openUmbra(link)
    }

    /// To Umbra itself, whatever else might claim its links; nil only opens it.
    static func openInUmbra(_ link: URL?, behind: Bool = false) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !behind
        guard let app = Integrations.umbra else { return Toast.show("Umbra isn\u{2019}t on this Mac any more", symbol: "exclamationmark.triangle") }
        if let link {
            NSWorkspace.shared.open([link], withApplicationAt: app, configuration: configuration) { _, _ in }
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        }
    }
}
