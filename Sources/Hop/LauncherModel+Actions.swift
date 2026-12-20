import AppKit
import HopCore

// ⌘K actions on the selected row, and file search ("f syllabus").
extension LauncherModel {
    // MARK: ⌘K

    /// Everything the selected row can do: what Return does first, then the rest.
    var selectedActions: [RowAction] {
        guard let row = selectedRow else { return [] }
        var out: [RowAction] = []
        if let action = row.action, !row.actionName.isEmpty {
            out.append(RowAction(title: row.actionName, symbol: "return", run: action))
        }
        out += row.actions
        if row.delete != nil {
            out.append(RowAction(title: "Delete", symbol: "trash") { [unowned self] in deleteSelected() })
        }
        if Pins.canPin(row.id) { out += [pinAction(row)] + focusAction(row) + bindingActions(row) }
        if HiddenCommands.canHide(row.id) { out.append(hideAction(row)) }
        return out
    }

    /// ⌘K ▸ Hide from Commands (or Show in Commands): moves a command you don't use out
    /// of the list the launcher opens with, to Hidden Commands at the bottom.
    private func hideAction(_ row: Row) -> RowAction {
        var hidden = HiddenCommands.load()
        if hidden.contains(row.id) {
            return RowAction(title: "Show in Commands", symbol: "eye") { [unowned self] in
                hidden.show(row.id)
                hidden.save()
                refreshKeepingSelection()
                message = "\u{201C}\(row.title)\u{201D} is back in Commands"
            }
        }
        return RowAction(title: "Hide from Commands", symbol: "eye.slash") { [unowned self] in
            hidden.hide(row.id)
            hidden.save()
            let index = selection  // (the next command, not the hidden one at the bottom)
            refreshKeepingSelection()
            if query.isEmpty { selection = min(index, rows.count - 1) }
            message = "Moved \u{201C}\(row.title)\u{201D} to Hidden Commands at the bottom; typing its name still finds it"
        }
    }

    /// ⌘K ▸ Pin (or Unpin): puts the result at the top of the launcher and Hop's menu.
    private func pinAction(_ row: Row) -> RowAction {
        var pins = Pins.load()
        if pins.contains(row.id) {
            return RowAction(title: "Unpin", symbol: "pin.slash") { [unowned self] in
                pins.unpin(row.id)
                pins.save()
                refreshKeepingSelection()
                message = "Unpinned \u{201C}\(row.title)\u{201D}"
            }
        }
        return RowAction(title: "Pin", symbol: "pin") { [unowned self] in
            guard pins.pin(row.id) else {
                message = "Hop holds \(Pins.limit) pins; unpin one first"
                return
            }
            pins.save()
            refreshKeepingSelection()
            message = "Pinned \u{201C}\(row.title)\u{201D} to the top of Hop and of its menu bar menu"
        }
    }

    /// During a focus session, ⌘K ▸ Pin for Calc Sessions: keeps the result at the
    /// top in sessions like this one.
    private func focusAction(_ row: Row) -> [RowAction] {
        guard let session = focusSession else { return [] }
        var kept = FocusApps.load()
        let which = (session.label.map(Focus.logTitle) ?? session.space ?? "Focus") + " Sessions"
        let isKept = kept.keys(for: session).contains(row.id)
        return [RowAction(title: isKept ? "Unpin from \(which)" : "Pin for \(which)", symbol: "timer") { [unowned self] in
            if isKept { kept.remove(row.id, for: session) } else { kept.add(row.id, for: session) }
            kept.save()
            refreshKeepingSelection()
            message = isKept ? "\u{201C}\(row.title)\u{201D} no longer leads focus sessions like this one"
                : "\u{201C}\(row.title)\u{201D} leads Hop and its menu in focus sessions like this one"
        }]
    }

    /// Right-click: selects that row and lists what it can do, as ⌘K does.
    func showActions(at index: Int) {
        guard rows.indices.contains(index) else { return }
        closeActions()
        selection = index
        toggleActions()
    }

    /// A click anywhere in the launcher, before whatever is under it. Outside an open
    /// ⌘K list it closes the list, and that's all it does (true), unless it's a
    /// right-click, which goes on to open the list for the row it's on.
    func clicked(at point: CGPoint, isRightClick: Bool) -> Bool {
        guard actionsShown, !actionsFrame.contains(point) else { return false }
        closeActions()
        return !isRightClick
    }

    func toggleActions() {
        guard !actionsShown else { return closeActions() }
        guard !selectedActions.isEmpty else { return }
        actionSelection = 0
        actionsShown = true
    }

    func closeActions() {
        actionsShown = false
        if downloadsWaiting {
            downloadsWaiting = false
            refreshKeepingSelection()
        }
    }

    func moveActionSelection(_ delta: Int) {
        let count = selectedActions.count
        guard count > 0 else { return }
        actionSelection = min(max(actionSelection + delta, 0), count - 1)
    }

    func performAction(at index: Int? = nil) {
        let actions = selectedActions
        let index = index ?? actionSelection
        guard actions.indices.contains(index) else { return }
        closeActions()
        actedAt = .now
        rememberSearch()
        if index == 0, let row = selectedRow, let key = usageKey(row) { record(key) }
        actions[index].run()
    }

    // MARK: Actions for each kind of row

    func fileActions(_ url: URL) -> [RowAction] {
        [
            RowAction(title: "Show in Finder", symbol: "folder") { [unowned self] in
                hide()
                NSWorkspace.shared.activateFileViewerSelecting([url])
            },
            RowAction(title: "Ask Claude About It", symbol: "sparkles") { [unowned self] in
                hide()
                askAboutFile(url)
            },
            RowAction(title: "Copy File", symbol: "doc.on.doc") { [unowned self] in
                // As a file, to paste into Finder, Mail or Messages.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
                hide()
            },
            RowAction(title: "Copy Path", symbol: "link") { [unowned self] in copyAndClose(url.path) },
        ] + (MediaPlayerApp.offers(url) ? [RowAction(title: "Play in Media Player", symbol: "play.rectangle") { [unowned self] in
            hide()
            MediaPlayerApp.play(url)
        }] : []) + convertActions(url)
    }

    func appActions(_ url: URL) -> [RowAction] {
        var out = [
            RowAction(title: "Show in Finder", symbol: "folder") { [unowned self] in
                hide()
                NSWorkspace.shared.activateFileViewerSelecting([url])
            },
        ]
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL == url }
        if !running.isEmpty {
            out.append(RowAction(title: "Quit", symbol: "xmark.circle") { [unowned self] in
                running.forEach { $0.terminate() }
                hide()
            })
            out.append(RowAction(title: "Force Quit", symbol: "exclamationmark.octagon") { [unowned self] in
                running.forEach { $0.forceTerminate() }
                hide()
            })
        }
        out.append(RowAction(title: "Copy Path", symbol: "link") { [unowned self] in copyAndClose(url.path) })
        return out
    }

    /// Copy, plus Claude rewriting it (the result opens in Ask Claude, to paste).
    func textActions(_ text: String) -> [RowAction] {
        [RowAction(title: "Copy", symbol: "doc.on.doc") { [unowned self] in copyAndClose(text) }]
            + ClaudeCLI.Rewrite.allCases.map { kind in
                RowAction(title: kind.title, symbol: kind.symbol, isClaude: true) { [unowned self] in
                    hide()
                    rewrite(kind, text)
                }
            }
    }

    // MARK: File search

    /// Starts (or stops) a Spotlight search when the query is "f …".
    func searchFilesIfAsked() {
        let asked = isOnConvertPage ? "f " + query : searchText
        guard mode.isSearch, let text = FileSearch.query(fromCommand: asked.trimmingCharacters(in: .whitespaces)) else {
            finder.cancel()
            fileQuery = nil
            return
        }
        guard text != fileQuery else { return }
        fileQuery = text
        fileSearching = true
        fileHits = []
        finder.search(text, convertible: isOnConvertPage) { [weak self] hits in
            guard let self, fileQuery == text else { return }
            fileHits = hits
            fileSearching = false
            refreshKeepingSelection()
        }
    }

    func fileRows() -> [Row] {
        guard let text = fileQuery, !isOnConvertPage else { return [] }
        if fileHits.isEmpty {
            let title = fileSearching ? "Searching for \u{201C}\(text)\u{201D}\u{2026}" : "No files named like \u{201C}\(text)\u{201D}"
            return [Row(id: "files-status", title: title, subtitle: "Names in your home folder, from Spotlight", icon: .symbol("doc.text.magnifyingglass"))]
        }
        let home = NSHomeDirectory()
        return fileHits.map { hit in
            let url = URL(filePath: hit.path)
            let folder = url.deletingLastPathComponent().path.replacingOccurrences(of: home, with: "~")
            return Row(id: "file:" + hit.path, title: hit.name, subtitle: folder, icon: .app(url),
                       accessory: hit.lastUsed.map(Self.relative), actionName: "Open",
                       action: { [unowned self] in open(url) }, actions: fileActions(url), copyText: hit.path, fileURL: url)
        }
    }
}
