import AppKit
import HopCore
import SwiftUI

/// What an extension command's list shows: the items its script printed, or why there
/// are none.
struct ExtensionListState {
    var list: ExtensionList?
    var error: String?
}

/// Extension commands in the launcher: found by name like Hop's own commands, given
/// typed text as their argument ("w paris"), and showing what their scripts print.
extension LauncherModel {
    // MARK: Search rows

    func extensionCommandRow(_ command: ExtensionCommand, id: String) -> Row {
        let spec = command.spec
        let opens = spec.resolvedOutput == .list
        return Row(id: id, title: spec.name, subtitle: spec.subtitle ?? command.extensionName,
                   icon: .symbol(spec.symbol ?? "puzzlepiece.extension.fill", Self.extensionColor(spec.color)),
                   accessory: spec.keyword ?? "Extension", actionName: spec.needsArgument ? "Type \(spec.argument?.placeholder ?? "Text")" : (opens ? "Open" : "Run"),
                   action: { [unowned self] in
                       if spec.needsArgument {
                           query = (spec.keyword ?? spec.name) + " "
                       } else {
                           runExtension(command, argument: nil)
                       }
                   }, actions: extensionActions(command), completion: spec.takesArgument ? (spec.keyword ?? spec.name) + " " : nil)
    }

    /// "Weather: paris" for "w paris", when an extension command takes text.
    func extensionArgumentRow(for text: String) -> Row? {
        let takingText = ExtensionStore.commands.filter(\.spec.takesArgument)
        guard let (command, argument) = Extensions.match(text, in: takingText, of: { ($0.spec.name, $0.spec.keyword) }),
              !argument.isEmpty else { return nil }
        let spec = command.spec
        return Row(id: "extarg:" + command.id, title: "\(spec.name): \(argument)", subtitle: spec.subtitle ?? command.extensionName,
                   icon: .symbol(spec.symbol ?? "puzzlepiece.extension.fill", Self.extensionColor(spec.color)),
                   accessory: command.extensionName, actionName: spec.resolvedOutput == .list ? "Open" : "Run",
                   action: { [unowned self] in runExtension(command, argument: argument) }, actions: extensionActions(command))
    }

    func extensionActions(_ command: ExtensionCommand) -> [RowAction] {
        [
            RowAction(title: "Show Extension in Finder", symbol: "folder") { [unowned self] in
                hide()
                NSWorkspace.shared.activateFileViewerSelecting([command.script])
            },
            RowAction(title: "Turn Off \(command.extensionName)", symbol: "power") { [unowned self] in
                ExtensionStore.turnOff(id: command.extensionID)
                if mode != .search { enter(.search) } else { refresh() }
                Toast.show("Turned off \(command.extensionName)", symbol: "puzzlepiece.extension")
            },
        ]
    }

    // MARK: Running

    func runExtension(_ command: ExtensionCommand, argument: String?) {
        if command.spec.resolvedOutput == .list {
            extensionList = ExtensionListState()
            enter(.extensionList(command, argument))
            loadExtensionList(command, argument: argument)
            return
        }
        hide()
        Task { @MainActor in
            let result = await ExtensionRunner.run(command, argument: argument)
            self.handle(result, of: command)
        }
    }

    private func handle(_ result: ExtensionRunner.Result, of command: ExtensionCommand) {
        let name = command.spec.name
        if let failure = result.failure {
            Self.logExtensionFailure(command, result)
            Toast.show("\(name): \(failure)", symbol: "exclamationmark.triangle.fill")
            return
        }
        let text = result.output.trimmingCharacters(in: .newlines)
        switch command.spec.resolvedOutput {
        case .toast:
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            Toast.show(line.isEmpty ? "Ran \(name)" : line, symbol: command.spec.symbol ?? "checkmark.circle.fill")
        case .copy:
            guard !text.isEmpty else { Toast.show("\(name) printed nothing to copy", symbol: "exclamationmark.triangle.fill"); return }
            copy(text)
            Toast.show("Copied", symbol: "doc.on.doc")
        case .paste:
            guard !text.isEmpty else { Toast.show("\(name) printed nothing to paste", symbol: "exclamationmark.triangle.fill"); return }
            paste(text)
        case .window:
            ExtensionOutputWindow.show(title: name, text: text.isEmpty ? "(It printed nothing.)" : text)
        case .silent, .list:
            break
        }
    }

    /// Runs a list command, after `delay` (to wait for typing to pause), and shows what
    /// it printed if the launcher is still showing that command.
    func loadExtensionList(_ command: ExtensionCommand, argument: String?, delay: Duration = .zero) {
        extensionTask?.cancel()
        isLoading = true
        extensionTask = Task { @MainActor in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            let result = await ExtensionRunner.run(command, argument: argument)
            guard !Task.isCancelled, case .extensionList(let showing, _) = mode, showing.id == command.id else { return }
            isLoading = false
            extensionTask = nil
            if let failure = result.failure {
                Self.logExtensionFailure(command, result)
                extensionList.error = failure
                message = "\(command.spec.name): \(failure)"
            } else {
                switch ExtensionList.parse(result.output) {
                case .success(let list):
                    extensionList = ExtensionListState(list: list)
                    message = nil
                case .failure(let error):
                    extensionList.error = error.message
                    message = error.message
                }
            }
            refreshKeepingSelection()
        }
    }

    /// Stops waiting for a list command's script when the launcher moves on, so its
    /// spinner doesn't stay.
    func stopExtensionRun() {
        guard let task = extensionTask else { return }
        task.cancel()
        extensionTask = nil
        isLoading = false
    }

    /// For lists the script filters itself: runs it again with what's typed.
    func rerunExtensionIfFiltering() {
        guard case .extensionList(let command, let argument) = mode, extensionList.list?.filter == .script else { return }
        let text = query.trimmingCharacters(in: .whitespaces)
        loadExtensionList(command, argument: text.isEmpty ? argument : text, delay: .milliseconds(250))
    }

    func extensionPlaceholder(_ command: ExtensionCommand) -> String {
        if extensionList.list?.filter == .script { return (command.spec.argument?.placeholder).map { "\($0.capitalized)\u{2026}" } ?? "Search\u{2026}" }
        return "Filter \(command.spec.name)\u{2026}"
    }

    // MARK: List rows

    func extensionListRows(_ command: ExtensionCommand) -> [Row] {
        guard let list = extensionList.list else { return [] }
        let text = query.trimmingCharacters(in: .whitespaces)
        let indexed = Array(list.items.enumerated())
        let shown = list.filter == .script || text.isEmpty
            ? indexed
            : Ranking.rank(indexed, query: text, name: { $0.element.title }, key: { "\($0.offset)" }, usage: UsageCounts([:]), limit: 500)
        if shown.isEmpty {
            return [Row(id: "ext-empty", title: text.isEmpty ? "Nothing to show" : "No matches", icon: .symbol("tray"))]
        }
        return shown.map { index, item in
            let actions = item.actions.map { action in
                RowAction(title: action.title, symbol: Self.symbol(for: action.kind)) { [unowned self] in perform(action, of: command) }
            }
            return Row(id: "extitem:\(index):\(item.title)", title: item.title, subtitle: item.subtitle,
                       icon: extensionIcon(item.icon, command: command), accessory: item.accessory,
                       actionName: actions.first?.title ?? "", action: actions.first?.run,
                       actions: Array(actions.dropFirst()))
        }
    }

    private func perform(_ action: ExtensionList.Action, of command: ExtensionCommand) {
        switch action.kind {
        case .open(let target):
            let url = target.hasPrefix("/") || target.hasPrefix("~")
                ? URL(filePath: (target as NSString).expandingTildeInPath)
                : URL(string: target)
            if let url { open(url) } else { message = "\u{201C}\(target)\u{201D} isn\u{2019}t something Hop can open" }
        case .copy(let text):
            copyAndClose(text)
        case .paste(let text):
            hide()
            paste(text)
        case .run(let argument):
            extensionTask?.cancel()
            isLoading = true
            extensionTask = Task { @MainActor in
                let result = await ExtensionRunner.run(command, argument: argument)
                guard !Task.isCancelled else { return }
                isLoading = false
                extensionTask = nil
                if result.failure == nil, case .success(let list) = ExtensionList.parse(result.output) {
                    extensionList = ExtensionListState(list: list)
                    enter(.extensionList(command, argument))
                    return
                }
                hide()
                handle(result, of: ExtensionCommand(extensionID: command.extensionID, extensionName: command.extensionName,
                                                    folder: command.folder, script: command.script,
                                                    spec: { var spec = command.spec; spec.output = .toast; return spec }()))
            }
        }
    }

    /// An item's icon: an image file (a full path, or one in the extension's folder), or
    /// an SF Symbol name; the command's own symbol when it gives none.
    private func extensionIcon(_ icon: String?, command: ExtensionCommand) -> Icon {
        let color = Self.extensionColor(command.spec.color)
        guard let icon, !icon.isEmpty else { return .symbol(command.spec.symbol ?? "puzzlepiece.extension.fill", color) }
        if icon.hasPrefix("/") || icon.hasPrefix("~") {
            return .image(URL(filePath: (icon as NSString).expandingTildeInPath))
        }
        if icon.contains("/") || icon.hasSuffix(".png") || icon.hasSuffix(".jpg") || icon.hasSuffix(".icns") {
            return .image(command.folder.appending(path: icon))
        }
        return .symbol(icon, color)
    }

    private static func symbol(for kind: ExtensionList.Action.Kind) -> String {
        switch kind {
        case .open: "arrow.up.forward.app"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .run: "play"
        }
    }

    /// How an extension's script failed, for Hop's log: never its output, which may hold
    /// what was typed.
    static func logExtensionFailure(_ command: ExtensionCommand, _ result: ExtensionRunner.Result) {
        let how = result.timedOut ? "timed out" : result.overflowed ? "printed over 1 MB" : "exited with \(result.status)"
        HopLog.shared.error("Extension \(command.id) \(how)")
    }

    static func extensionColor(_ name: String?) -> NSColor? {
        switch name?.lowercased() {
        case "red": .systemRed
        case "orange": .systemOrange
        case "yellow": .systemYellow
        case "green": .systemGreen
        case "mint": .systemMint
        case "teal": .systemTeal
        case "cyan": .systemCyan
        case "blue": .systemBlue
        case "indigo": .systemIndigo
        case "purple": .systemPurple
        case "pink": .systemPink
        case "brown": .systemBrown
        case "gray", "grey": .systemGray
        default: nil
        }
    }
}

/// A window showing what an extension printed, for `"output": "window"`.
@MainActor
enum ExtensionOutputWindow {
    private static var panel: NSPanel?

    static func show(title: String, text: String) {
        let window = panel ?? {
            let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                               styleMask: [.titled, .closable, .resizable, .utilityWindow],
                               backing: .buffered, defer: false)
            made.isFloatingPanel = true
            made.hidesOnDeactivate = false
            made.isReleasedWhenClosed = false
            made.center()
            panel = made
            return made
        }()
        window.title = title
        window.contentView = NSHostingView(rootView: ScrollView {
            Text(text)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        })
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
