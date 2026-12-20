import AppKit
import HopCore

// Aliases, quick keys (⌥ and a letter in the launcher) and shortcuts that work
// anywhere, given to a result from ⌘K; ⌘1–⌘9; Tab; Paste as Plain Text.
extension LauncherModel {
    // MARK: ⌘K

    func bindingActions(_ row: Row) -> [RowAction] {
        let alias = bindings.alias(for: row.id), letter = bindings.quickKey(for: row.id), shortcut = bindings.shortcut(for: row.id)
        return [
            RowAction(title: alias.map { "Change Alias (\($0))\u{2026}" } ?? "Add Alias\u{2026}", symbol: "character.cursor.ibeam") { [unowned self] in
                enter(.setAlias(row.id, row.title))
                query = alias ?? ""
            },
            RowAction(title: letter.map { "Change Quick Key (\u{2325}\($0.uppercased()))\u{2026}" } ?? "Set Quick Key\u{2026}", symbol: "option") { [unowned self] in
                enter(.setQuickKey(row.id, row.title))
            },
            RowAction(title: shortcut.map { "Change Shortcut (\($0.display))\u{2026}" } ?? "Set Shortcut\u{2026}", symbol: "command") { [unowned self] in
                enter(.setShortcut(row.id, row.title))
            },
        ]
    }

    // MARK: Setting them

    func aliasRows(key: String, title: String) -> [Row] {
        var out: [Row] = []
        let text = query.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
            var trial = bindings
            do {
                try trial.setAlias(text, for: key, otherKeywords: takenKeywords)
                out.append(Row(id: "alias-save", title: "Save \u{201C}\(text.lowercased())\u{201D} as the alias", subtitle: "Typing it shows \(title) first",
                               icon: .symbol("checkmark.circle.fill", .systemGreen), actionName: "Save") { [unowned self] in
                    save(trial, "\u{201C}\(text.lowercased())\u{201D} now finds \(title)", symbol: "character.cursor.ibeam")
                })
            } catch {
                out.append(Row(id: "alias-problem", title: describe(error), icon: .symbol("exclamationmark.triangle", .systemOrange)))
            }
        }
        if let alias = bindings.alias(for: key) {
            out.append(removeRow("Remove the alias \u{201C}\(alias)\u{201D}") { try $0.setAlias(nil, for: key) })
        }
        if out.isEmpty {
            out.append(Row(id: "alias-help", title: "One word, like \u{201C}ff\u{201D} for Firefox", subtitle: "Typed on its own, it puts \(title) first",
                           icon: .symbol("character.cursor.ibeam")))
        }
        return out
    }

    func quickKeyRows(key: String, title: String) -> [Row] {
        var out = [Row(id: "quick-help", title: "Press a letter or digit", subtitle: "Then \u{2325} and that key runs \(title) while the launcher is open",
                       icon: .symbol("option"))]
        if let letter = bindings.quickKey(for: key) {
            out.append(removeRow("Remove the quick key \u{2325}\(letter.uppercased())") { try $0.setQuickKey(nil, for: key) })
        }
        return out
    }

    func shortcutRows(key: String, title: String) -> [Row] {
        var out = [Row(id: "shortcut-help", title: "Press the shortcut", subtitle: "With \u{2303}, \u{2325} or \u{2318}, or a function key. It runs \(title) from any app. Escape to cancel.",
                       icon: .symbol("command"))]
        if let shortcut = bindings.shortcut(for: key) {
            out.append(removeRow("Remove the shortcut \(shortcut.display)") { try? $0.setShortcut(nil, for: key) })
        }
        return out
    }

    private func removeRow(_ title: String, _ change: @escaping (inout Bindings) throws -> Void) -> Row {
        Row(id: "binding-remove", title: title, icon: .symbol("minus.circle"), actionName: "Remove") { [unowned self] in
            var changed = bindings
            try? change(&changed)
            save(changed, "Removed", symbol: "minus.circle")
        }
    }

    private func save(_ changed: Bindings, _ message: String, symbol: String) {
        bindings = changed
        bindings.save()
        bindingsChanged()
        enter(.search)
        Toast.show(message, symbol: symbol)
    }

    private func describe(_ error: Error) -> String {
        guard let problem = error as? Bindings.Problem else { return error.localizedDescription }
        if case .taken(let other) = problem {
            return "Already used for \(IslandTool.title(forKey: other) ?? rows(forKeys: [other]).first?.title ?? "another result")"
        }
        return problem.description
    }

    // MARK: Keys

    /// A key pressed in the launcher, before the search field sees it. True when it
    /// was used: recorded, a quick key, ⌘1–⌘9 or Tab. `modifiers` are Carbon's, as
    /// `Shortcut` keeps them; `characters` is what the key types without modifiers.
    func handleKey(keyCode: Int, modifiers: Int, characters: String?) -> Bool {
        let escapeKey = 53, delete = [51, 117], tab = 48
        switch mode {
        case .setShortcut(let key, let title):
            if keyCode == escapeKey { escape(); return true }
            if delete.contains(keyCode) { record { try $0.setShortcut(nil, for: key) } done: { "Removed the shortcut for \(title)" }; return true }
            let shortcut = Shortcut.pressed(keyCode: keyCode, modifiers: modifiers, characters: characters)
            if Self.passThrough(keyCode, modifiers) { return false }
            let hop = ShortcutAction.allCases.compactMap { Shortcuts.load()[$0] ?? nil }
            var trial = bindings
            do {
                try trial.setShortcut(shortcut, for: key, hopShortcuts: hop)
            } catch {
                message = describe(error)
                return true
            }
            guard shortcutIsFree(shortcut) else {
                message = "Another app already has \(shortcut.display); try a different one"
                return true
            }
            save(trial, "\(shortcut.display) runs \(title) from any app", symbol: "keyboard")
            return true
        case .setQuickKey(let key, let title):
            if keyCode == escapeKey { escape(); return true }
            if delete.contains(keyCode) { record { try $0.setQuickKey(nil, for: key) } done: { "Removed the quick key for \(title)" }; return true }
            if Self.passThrough(keyCode, modifiers) { return false }
            guard let letter = characters, !letter.isEmpty else { return true }
            record { try $0.setQuickKey(letter, for: key) } done: { "\u{2325}\(letter.uppercased()) runs \(title) in the launcher" }
            return true
        case .setAlias:
            return false // everything types, quick keys' letters included
        default: break
        }

        let command = modifiers & Shortcut.command != 0, option = modifiers & Shortcut.option != 0
        let control = modifiers & Shortcut.control != 0, shift = modifiers & Shortcut.shift != 0
        let onlyCommand = command && !option && !control && !shift
        let key = characters?.lowercased()
        // ⌘/ (⌘? with shift on some layouts): every key the launcher knows.
        if command, !option, !control, key == "/" || key == "?" {
            closeActions()
            mode == .keys ? enter(.search) : enter(.keys)
            return true
        }
        // ⌘↩: the second thing it can do (Show in Finder, Copy…).
        if onlyCommand, [36, 76].contains(keyCode), !actionsShown {
            if let second = secondaryAction {
                actedAt = .now
                rememberSearch()
                second.run()
            }
            return true
        }
        // ⌘C: copies the result's answer, path, link or text, unless text in the field is selected.
        if onlyCommand, key == "c", !actionsShown, !fieldHasSelection(), let text = selectedRow?.copyText {
            actedAt = .now
            copy(text)
            hide()
            Toast.show("Copied", symbol: "doc.on.doc")
            return true
        }
        // ⌘Z just after a delete puts it back; otherwise it undoes typing as usual.
        if onlyCommand, key == "z", pendingUndo != nil {
            undoDelete()
            return true
        }
        // ↑ at the top of an empty search: the last search something was chosen from.
        if keyCode == 126, modifiers == 0, mode == .search, query.isEmpty, selection == 0, !actionsShown, let last = lastSearch {
            query = last
            return true
        }
        // ⌘1…⌘9 run that row. Key codes, not characters, so it works on any layout.
        if command, !option, !control, let number = Self.digitKeys[keyCode], !actionsShown {
            guard rows.indices.contains(number - 1) else { return true }
            selection = number - 1
            performSelected()
            return true
        }
        // ⌥ and a letter runs what that letter was given; any other ⌥ key types as usual
        // (⌥E for an accent, ⌥2 for ™).
        if option, !command, !control, let letter = characters?.lowercased(), let key = bindings.key(forQuickKey: letter) {
            // From the main search, whatever list is showing: a command that types
            // into the field (Search Files) should land there.
            closeActions()
            if mode != .search { enter(.search) }
            runQuickKey(key)
            return true
        }
        // Tab fills in a result, not an answer or a web search.
        if keyCode == tab, modifiers == 0, !actionsShown, case .search = mode, let row = selectedRow,
           row.completion != nil || Pins.canPin(row.id) {
            query = row.completion ?? row.title
            return true
        }
        return false
    }

    /// Return and the arrows, unmodified, still work the list while recording, so
    /// "Remove…" can be chosen.
    static func passThrough(_ keyCode: Int, _ modifiers: Int) -> Bool {
        modifiers == 0 && [36, 76, 125, 126].contains(keyCode)
    }

    /// Number-row key codes, by the digit they type on a US keyboard.
    static let digitKeys: [Int: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    private func record(_ change: (inout Bindings) throws -> Void, done: () -> String) {
        var changed = bindings
        do {
            try change(&changed)
            save(changed, done(), symbol: "keyboard")
        } catch {
            message = describe(error)
        }
    }

    /// Runs the result a quick key was given, as if chosen from the list.
    func runQuickKey(_ key: String) {
        guard let row = rows(forKeys: [key]).first, let action = row.action else {
            message = "That quick key\u{2019}s result isn\u{2019}t here any more (an app removed, or an extension off)"
            return
        }
        actedAt = .now
        if let usage = usageKey(row) { record(usage) }
        action()
    }

    /// ⌘↩: the result's own next action (Show in Finder, Copy), not Hop's pin and
    /// shortcut actions, which stay in ⌘K.
    var secondaryAction: RowAction? { selectedRow?.action == nil ? nil : selectedRow?.actions.first }

    // MARK: ⌘/

    func keyRows() -> [Row] {
        func row(_ key: String, _ title: String, _ subtitle: String? = nil) -> Row {
            Row(id: "key:" + key + title, title: title, subtitle: subtitle, icon: .symbol("keyboard"), accessory: key)
        }
        var out = [
            row("\u{21A9}", "Open or run the selected result"),
            row("\u{2318}\u{21A9}", "Its second action", "Show in Finder for files and apps, Copy for text"),
            row("\u{2318}K", "Everything it can do", "Pin, alias, quick key, shortcut and more; right-clicking a result does the same"),
            row("\u{2318}C", "Copy it", "An answer, a file\u{2019}s path, a link, a clip"),
            row("\u{2318}1\u{2013}9", "Run one of the first nine results", "Hold \u{2318} to see the numbers"),
            row("\u{21E5}", "Fill in the selected result", "\u{201C}Search Files\u{201D} becomes \u{201C}f \u{201D}"),
            row("\u{2191}", "Bring back your last search", "In an empty search field"),
            row("\u{2318}\u{232B}", "Delete a clip or snippet", "\u{2318}Z straight after puts it back"),
            row("\u{2325}A\u{2013}Z", "Your quick keys", "\u{2318}K \u{25B8} Set Quick Key\u{2026} on a result"),
            row("esc", "Clear, go back, close"),
        ]
        let quick = bindings.quickKeys.sorted { $0.key < $1.key }
        let titles = Dictionary(rows(forKeys: quick.map(\.value)).map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        out += quick.map { letter, key in row("\u{2325}" + letter.uppercased(), titles[key] ?? key, "Your quick key") }
        out += ShortcutAction.allCases.compactMap { action in
            (Shortcuts.load()[action] ?? nil).map { row($0.display, action.title, "From any app") }
        }
        let filter = query.trimmingCharacters(in: .whitespaces).lowercased()
        return filter.isEmpty ? out : out.filter { "\($0.title) \($0.subtitle ?? "") \($0.accessory ?? "")".lowercased().contains(filter) }
    }

    // MARK: Paste as Plain Text

    /// Pastes what's on the clipboard as text alone, dropping fonts, colours and links.
    func pastePlainText() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            message = "There\u{2019}s no text on the clipboard"
            return
        }
        hide()
        paste(text)
    }
}
