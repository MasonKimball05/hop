import AppKit
import HopCore

// Search Menus, Keep Awake, Clean Link, Pick Color and Sweep.
extension LauncherModel {
    // MARK: Search Menus

    static let menuPage = CommandPage(name: "Search Menus", word: "menu ", prompt: "Search the menus of the app you were using", symbol: "filemenu.and.selection")

    struct MenuState {
        var app: (pid: pid_t, name: String)?
        var found = AppMenus.Found()
        var isReading = false
    }

    func menuRow(for text: String) -> Row? {
        guard text.lowercased().hasPrefix(Self.menuPage.word) else { return nil }
        let wanted = text.dropFirst(Self.menuPage.word.count).trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return nil }
        return Row(id: "menus", title: "Search \(frontApp()?.name ?? "the App")\u{2019}s Menus for \u{201C}\(wanted)\u{201D}",
                   icon: .symbol(Self.menuPage.symbol, .systemTeal), actionName: "Search") { [unowned self] in
            enter(.command(Self.menuPage))
            query = wanted
        }
    }

    /// Read each time the page opens: menus change with what the app is doing.
    func loadMenus() {
        menuReads += 1
        let number = menuReads
        menus = MenuState(app: frontApp())
        guard let app = menus.app, Paster.isAllowed else { return refresh() }
        menus.isReading = true
        refresh()
        Task {
            let found = await readMenus(app.pid)
            guard menuReads == number else { return }
            menus.found = found
            menus.isReading = false
            if mode == .command(Self.menuPage) { refreshKeepingSelection() }
        }
    }

    func menuRows() -> [Row] {
        guard let app = menus.app else {
            return [Row(id: "menus-none", title: "No app to search", subtitle: "Switch to an app first, then open Hop", icon: .symbol(Self.menuPage.symbol))]
        }
        if menus.isReading { return [Row(id: "menus-wait", title: "Reading \(app.name)\u{2019}s menus\u{2026}", icon: .symbol("hourglass"))] }
        guard !menus.found.items.isEmpty else {
            guard Paster.isAllowed else {
                return [Row(id: "menus-allow", title: "Searching menus needs Accessibility", subtitle: "Allow Hop in Privacy & Security, then try again",
                            icon: .symbol("hand.raised"), actionName: "Allow\u{2026}") { [unowned self] in hide(); Paster.requestPermission() }]
            }
            return [Row(id: "menus-empty", title: "\(app.name) has no menus Hop can read", icon: .symbol(Self.menuPage.symbol))]
        }
        var rows = AppMenuItem.matches(query, in: menus.found.items).map { item in
            Row(id: "menu:\(item.id)", title: (item.isChecked ? "\u{2713} " : "") + item.title,
                subtitle: item.place + (item.isEnabled ? "" : " \u{00B7} greyed out right now"),
                icon: .symbol(item.isEnabled ? "filemenu.and.selection" : "circle.slash", item.isEnabled ? .systemTeal : nil),
                accessory: item.shortcut, actionName: "Choose") { [unowned self] in choose(item, in: app) }
        }
        if rows.isEmpty { return [Row(id: "menus-no-match", title: "Nothing in \(app.name)\u{2019}s menus matches", icon: .symbol(Self.menuPage.symbol))] }
        rows[0].section = app.name
        return rows
    }

    private func choose(_ item: AppMenuItem, in app: (pid: pid_t, name: String)) {
        guard menus.found.elements.indices.contains(item.id) else { return }
        let element = menus.found.elements[item.id]
        hide()
        Task {
            // The app gets the keyboard back first, so items that act on its window can.
            try? await Task.sleep(for: .milliseconds(120))
            switch await AppMenus.press(element) {
            case .done: break
            case .greyedOut: Toast.show("\u{201C}\(item.title)\u{201D} is greyed out in \(app.name) right now", symbol: "circle.slash")
            case .gone: Toast.show("\u{201C}\(item.title)\u{201D} isn\u{2019}t in \(app.name)\u{2019}s menus any more", symbol: "questionmark.circle")
            }
        }
    }

    // MARK: Keep Awake

    static let awakePage = CommandPage(name: "Keep Awake", word: "awake ", prompt: "How long: 2h, 45m, or pick one", symbol: "mug.fill")

    /// With nothing typed, while it's on.
    func awakeRunningRow() -> Row? {
        guard let summary = awake.summary else { return nil }
        return Row(id: "awake-on", title: "Keeping Your Mac Awake", subtitle: summary.prefix(1).uppercased() + summary.dropFirst() + "; Return lets it sleep again",
                   icon: .symbol(Self.awakePage.symbol, .systemBrown), actionName: "Let It Sleep") { [unowned self] in awake.stop(); hide() }
    }

    func awakeRows(for text: String) -> [Row] {
        switch Awake.command(text) {
        case nil: return []
        case .minutes(let minutes)?: return [awakeRow(minutes)]
        case .choose?:
            // "awake" alone in the main search is still the command's name being typed.
            guard mode == .command(Self.awakePage) else { return [] }
            var rows = awakeRunningRow().map { [$0] } ?? []
            rows += [30, 60, 120, 300].map { awakeRow($0) }
            let working = !downloads.active.isEmpty || !conversions.active.isEmpty
            if working {
                rows.append(awakeRow("awake-work", "Until Downloads and Conversions Finish", .done("downloads and conversions finish") { [weak self] in
                    self.map { $0.downloads.active.isEmpty && $0.conversions.active.isEmpty } ?? true
                }))
            }
            if focusStatus() != nil {
                rows.append(awakeRow("awake-focus", "Until This Focus Session Ends", .done("the focus session ends") { [weak self] in self?.focusStatus() == nil }))
            }
            rows.append(awakeRow("awake-on-until", "Until I Turn It Off", .stopped))
            return rows
        }
    }

    private func awakeRow(_ minutes: Int) -> Row {
        awakeRow("awake:\(minutes)", "Keep Awake for \(Focus.length(minutes))", nil, minutes: minutes)
    }

    private func awakeRow(_ id: String, _ title: String, _ until: KeepAwake.Until?, minutes: Int = 0) -> Row {
        Row(id: id, title: title, subtitle: "The screen stays on too; closing a MacBook\u{2019}s lid still puts it to sleep",
            icon: .symbol(Self.awakePage.symbol, .systemBrown), actionName: "Keep Awake") { [unowned self] in
            hide()
            let started = awake.start(until ?? .date(.now.addingTimeInterval(Double(minutes) * 60)))
            Toast.show(started ? "Keeping your Mac awake \(awake.summary ?? "")" : "macOS wouldn\u{2019}t let Hop keep it awake", symbol: Self.awakePage.symbol)
        }
    }

    // MARK: Clean Link and Pick Color

    /// Cleans the link on the clipboard.
    func cleanCopiedLink() {
        guard let cleaned = readClipboard().flatMap(CleanLink.clean) else {
            message = "Copy a link first, then run this"
            return
        }
        guard cleaned.removed > 0 else {
            message = "That link has no tracking to remove"
            return
        }
        copyAndClose(cleaned.link)
        Toast.show("Copied without its tracking", symbol: "link")
    }

    func pickColor() {
        hide()
        NSColorSampler().show { [weak self] picked in
            // Nil when you press Escape.
            guard let color = picked?.usingColorSpace(.sRGB) else { return }
            let found = PickedColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
            MainActor.assumeIsolated { self?.showAgain(.color(found)) }
        }
    }

    func colorRows(_ color: PickedColor) -> [Row] {
        let shown = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
        return color.formats.map { name, text in
            Row(id: "color:" + name, title: text, icon: .symbol("circle.fill", shown), accessory: name, actionName: "Copy",
                action: { [unowned self] in
                    copyAndClose(text)
                    Toast.show("Copied \(text)", symbol: "eyedropper")
                }, copyText: text)
        }
    }

    // MARK: Sweep

    func sweepRows() -> [Row] {
        let filter = query.trimmingCharacters(in: .whitespaces)
        let links = sweepTakesLinks()
        guard let summary = (try? Data(contentsOf: sweepFile)).flatMap(Sweep.summary) else {
            return [Row(id: "sweep-open", title: "Open Sweep", subtitle: "See what there is to clean up; what it finds shows here after its next scan",
                        icon: .symbol(Self.sweepSymbol, .systemMint), actionName: "Open") { [unowned self] in openSweep(Sweep.showLink(), links) }]
        }
        let found = summary.sections.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        var rows = [Row(id: "sweep-open", title: found.isEmpty ? "Nothing to clean up" : "\(Sweep.size(summary.safeBytes)) safe to clean up",
                        subtitle: "Review it in Sweep \u{00B7} scanned \(Self.relative(summary.scanned))", icon: .symbol(Self.sweepSymbol, .systemMint),
                        actionName: "Open Sweep") { [unowned self] in openSweep(Sweep.showLink(), links) }]
        rows += found.enumerated().map { index, section in
            Row(id: "sweep:" + section.id, title: section.title, subtitle: "\(section.items) item\(section.items == 1 ? "" : "s")",
                icon: .symbol(section.symbol, .systemMint), accessory: Sweep.size(section.bytes), actionName: "Show in Sweep",
                action: { [unowned self] in openSweep(Sweep.showLink(section.id), links) }, section: index == 0 ? "What It Found" : nil)
        }
        if links {
            rows.append(Row(id: "sweep-scan", title: "Scan Again", subtitle: "Opens Sweep and looks afresh", icon: .symbol("arrow.clockwise"),
                            actionName: "Scan") { [unowned self] in openSweep(Sweep.scanLink, links) })
        }
        return filter.isEmpty ? rows : rows.filter { $0.title.localizedCaseInsensitiveContains(filter) }
    }

    static let sweepSymbol = "wind"

    /// An older Sweep doesn't take links, so it's just opened.
    private func openSweep(_ link: URL, _ takesLinks: Bool) {
        guard let app = Sweep.bundleIDs.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first else {
            message = "Sweep isn\u{2019}t on this Mac any more"
            return
        }
        hide()
        if takesLinks {
            // To Sweep itself, whatever else might claim its links.
            NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
