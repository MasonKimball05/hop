import AppKit
import HopCore
import SwiftUI

struct LauncherView: View {
    @Bindable var model: LauncherModel
    @FocusState private var fieldFocused: Bool
    @AppStorage(Theme.key) private var themeName = Theme.standard.rawValue
    private var theme: Theme { Theme(rawValue: themeName) ?? .standard }
    @AppStorage(Glassiness.key) private var solidity = 0.0
    /// Watched so the custom theme's colours show as soon as they change.
    @AppStorage(Theme.customKey) private var customTheme = ""
    /// "single" (the default) opens a result with one click; "double" selects it with
    /// one and opens it with two.
    @AppStorage(LauncherModel.clickKey) private var clickToOpen = "single"
    @State private var hoveredAction: Int?
    /// Hover shows only once the mouse has really moved since the panel opened or the
    /// keyboard was last used. The panel opens wherever the pointer happens to rest, and
    /// rows slide under a pointer that's standing still as you type or arrow down; a
    /// row lit up then would look picked when it isn't.
    @State private var pointerMoved = false
    @State private var pointerStart: CGPoint?
    /// Where a right-click opened the ⌘K list; nil when the keyboard did.
    @State private var clickedAt: CGPoint?

    private func resetPointer() {
        pointerMoved = false
        pointerStart = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            separator
            results
                .overlay {
                    if model.actionsShown {
                        GeometryReader { space in
                            let corner = space.frame(in: .global).origin
                            ActionPlacement(point: clickedAt.map { CGPoint(x: $0.x - corner.x, y: $0.y - corner.y) }) {
                                actionList.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.actionsFrame = $0 }
                            }
                        }
                    }
                }
            separator
            footer
        }
        .frame(width: LauncherPanel.size.width, height: LauncherPanel.size.height)
        // The theme's colour, laid softly over the glass.
        .background(theme.backdrop(solidity: solidity))
        .clipShape(Self.shape)
        // The panel itself is a pane of Liquid Glass, like Spotlight's.
        .glassEffect(.regular, in: Self.shape)
        // In screen coordinates, which change only when the mouse moves (not when rows
        // scroll or change under it).
        .onContinuousHover(coordinateSpace: .global) { phase in
            guard case .active(let point) = phase, !pointerMoved else { return }
            if let start = pointerStart {
                pointerMoved = hypot(point.x - start.x, point.y - start.y) > 3
            } else {
                pointerStart = point
            }
        }
        .themed(theme)
        .onAppear { fieldFocused = true }
        .onChange(of: model.openCount) {
            fieldFocused = true
            resetPointer()
        }
        // The command's name narrows the field while you're typing in it, and the field kept
        // its text where it was, cut off along the bottom. Stepping out of the field and back
        // in, once the name is in place, sets it out afresh.
        .onChange(of: model.mode.title) {
            fieldFocused = false
            Task { @MainActor in fieldFocused = true }
        }
        .onChange(of: model.query) { resetPointer() }
        .onChange(of: model.selection) { resetPointer() }
        .onChange(of: model.actionSelection) { resetPointer() }
        .onChange(of: model.actionsShown) {
            hoveredAction = nil
            if !model.actionsShown { clickedAt = nil }
        }
    }

    private static let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    /// A hairline inset from the panel's edges, softer than a full-width divider.
    private var separator: some View {
        Rectangle()
            .fill(.primary.opacity(0.08))
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    // MARK: Search bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            if let title = model.mode.title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(theme.accent.opacity(0.15), in: .capsule)
            } else {
                // The field's icon says what Return will do with what's typed.
                let asking = model.question(in: model.query.trimmingCharacters(in: .whitespaces)) != nil
                Image(systemName: asking ? "sparkles" : "magnifyingglass")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(asking ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24)
            }
            TextField(model.placeholder, text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 22))
                .focused($fieldFocused)
                .accessibilityLabel(model.mode.title.map { "Search \($0)" } ?? "Search Hop")
                .accessibilityHint("Up and Down Arrow choose a result, Return opens it, Command-K shows more actions, Escape goes back")
                // With ⌘K open, the arrows, Return and Escape work its list.
                .onKeyPress(.upArrow) { model.actionsShown ? model.moveActionSelection(-1) : model.moveSelection(-1); return .handled }
                .onKeyPress(.downArrow) { model.actionsShown ? model.moveActionSelection(1) : model.moveSelection(1); return .handled }
                .onKeyPress(.return) { model.actionsShown ? model.performAction() : model.performSelected(); return .handled }
                .onKeyPress(.escape) { model.escape(); return .handled }
                .onKeyPress(keys: ["k"], phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    model.toggleActions()
                    return .handled
                }
                .onKeyPress(keys: [.delete], phases: .down) { press in
                    // ⌘⌫ removes the selected clipboard entry or snippet.
                    guard press.modifiers.contains(.command), model.selectedRow?.delete != nil else { return .ignored }
                    model.deleteSelected()
                    return .handled
                }
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    // MARK: Results

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // A plain stack, not a lazy one: rows with and without a subtitle differ in
                // height, and a lazy stack's guess at its length was corrected with a
                // jump at the ends. The lists are short enough to lay out in full.
                VStack(spacing: 2) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                        VStack(alignment: .leading, spacing: 2) {
                            if let section = row.section { heading(section, first: index == 0) }
                            RowView(row: row, selected: index == model.selection, hoverShown: pointerMoved, icon: icon(for: row),
                                    number: model.commandHeld && index < 9 && row.action != nil ? index + 1 : nil)
                                .fileDrag(row.fileURL)
                                .rowClicks(double: clickToOpen == "double") { opens in
                                    model.selection = index
                                    if opens { model.performSelected() }
                                }
                                .onRightClick { point in
                                    model.showActions(at: index)
                                    clickedAt = model.actionsShown ? point : nil
                                }
                                .accessibilityAction {
                                    model.selection = index
                                    model.performSelected()
                                }
                                .accessibilityAction(named: "Actions") { model.showActions(at: index) }
                        }
                        // With its heading, so scrolling back to the first shows that too.
                        .id(row.id)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .onChange(of: model.selection) {
                if let row = model.selectedRow { proxy.scrollTo(row.id) }
            }
            // Focus stays in the search field, so say which result is selected (and the
            // top one as results change) for VoiceOver.
            .onChange(of: model.selectedRow?.id) {
                guard let row = model.selectedRow else { return }
                let position = model.rows.count > 1 ? ", \(model.selection + 1) of \(model.rows.count)" : ""
                VoiceOver.announce(RowView.spoken(row) + position)
            }
        }
    }

    private func heading(_ title: String, first: Bool) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.top, first ? 4 : 10)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func icon(for row: LauncherModel.Row) -> NSImage? {
        switch row.icon {
        case .app(let url): model.icon(for: url)
        case .image(let url): model.icon(for: url, picture: true)
        case .symbol: nil
        }
    }

    // MARK: ⌘K

    private var actionList: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title = model.selectedRow?.title {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            ForEach(Array(model.selectedActions.enumerated()), id: \.offset) { index, action in
                HStack(spacing: 8) {
                    Image(systemName: action.symbol)
                        .frame(width: 18)
                        .foregroundStyle(action.isClaude ? Color.orange : .secondary)
                    Text(action.title)
                    Spacer()
                    if action.isClaude {
                        Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(.orange)
                    }
                }
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .rowHighlight(selected: index == model.actionSelection, hovered: pointerMoved && hoveredAction == index, cornerRadius: 6)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { hoveredAction = index } else if hoveredAction == index { hoveredAction = nil }
                }
                .onTapGesture { model.performAction(at: index) }
            }
        }
        .padding(6)
        .frame(width: 290)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            Image(systemName: "hare.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange.gradient)
            Text(model.message ?? hint)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.secondary)
            Spacer()
            if let action = model.selectedRow?.actionName, !action.isEmpty {
                Key(text: action, key: "\u{21A9}")
            }
            if let second = model.secondaryAction {
                Key(text: second.title, key: "\u{2318}\u{21A9}")
            }
            if model.selectedRow?.delete != nil {
                Key(text: "Delete", key: "\u{2318}\u{232B}")
            }
            if model.selectedActions.count > 1 {
                Key(text: "Actions", key: "\u{2318}K")
            }
            Key(text: model.mode == .search ? "Close" : "Back", key: "esc")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    /// The server a setting points at, for the footer.
    private static func host(_ key: String) -> String {
        UserDefaults.standard.string(forKey: key).flatMap(URL.init(string:))?.host ?? "its server"
    }

    private var hint: String {
        switch model.mode {
        case .search: "Try \u{201C}f syllabus\u{201D} or \u{201C}5 km in mi\u{201D} \u{00B7} \u{2318}/ for every key"
        case .keys: "Hop\u{2019}s own shortcuts change in Settings \u{25B8} Shortcuts"
        case .setAlias: "Aliases, quick keys and shortcuts are listed in Settings \u{25B8} Launcher"
        case .setQuickKey: "Delete removes it \u{00B7} Escape cancels"
        case .setShortcut: "Delete removes it \u{00B7} Escape cancels"
        case .clipboard: "Kept in memory only, never saved to disk"
        case .snippets: "{date}, {time} and {clipboard} fill in when pasted"
        case .homebase, .homebaseApp: "Talking to homebase at \(Self.host("homebaseURL"))"
        case .checkup: "Checked by the public site checkup"
        case .repos, .repo: "Git projects in \(Repos.folderName)"
        case .ports, .port: "TCP ports with a process listening"
        case .library: "Plays in Media Player, resuming where any Mac left off"
        case .jobs: "From Job Tracker at \(Self.host("jobTrackerURL"))"
        case .daybook: "From Daybook; Return on a task checks it off"
        case .focusTime: "Kept on this Mac for a year \u{00B7} \u{2318}\u{232B} removes one"
        case .command: "Escape goes back to the search"
        case .convert: "The original is never changed"
        case .color: "Return copies it"
        case .umbra: "From Umbra\u{2019}s own list"
        case .sweep: "Sweep does the cleaning, after you\u{2019}ve looked it over"
        case .extensionList(let command, _): "From the \(command.extensionName) extension"
        }
    }
}

private struct RowView: View {
    let row: LauncherModel.Row
    let selected: Bool
    /// Whether hover shows at all (only once the pointer has really moved).
    let hoverShown: Bool
    let icon: NSImage?
    /// While ⌘ is held, the first nine rows show the number that runs them.
    var number: Int?
    @Environment(\.theme) private var theme
    /// Each row tracks its own hover, so the pointer crossing rows (as they scroll
    /// under it) redraws those two rows, not the whole list.
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            iconView
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 14, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                if let subtitle = row.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let accessory = number.map({ "\u{2318}\($0)" }) ?? row.accessory {
                Text(accessory)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.primary.opacity(0.06), in: .capsule)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .rowHighlight(selected: selected, hovered: hoverShown && hovered)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        // One element for VoiceOver: its title, subtitle and kind, and what Return does.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(row))
        .accessibilityHint(row.actionName)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// What VoiceOver says for a row.
    static func spoken(_ row: LauncherModel.Row) -> String {
        [row.title, row.subtitle, row.accessory].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @ViewBuilder private var iconView: some View {
        switch row.icon {
        case .app, .image:
            if let icon { Image(nsImage: icon).resizable().interpolation(.high) }
        case .symbol(let name, let color):
            // A tile like an app icon's, so commands sit as clearly as apps beside them.
            IconTile(symbol: name, color: color.map { Color(nsColor: $0) } ?? theme.tile, size: 28)
        }
    }
}

extension View {
    /// One click opens; or, with `double`, one click selects (straight away, not after
    /// waiting to see if a second follows) and two open.
    @ViewBuilder func rowClicks(double: Bool, _ clicked: @escaping (_ opens: Bool) -> Void) -> some View {
        if double {
            onTapGesture(count: 2) { clicked(true) }
                .simultaneousGesture(TapGesture().onEnded { clicked(false) })
        } else {
            onTapGesture { clicked(true) }
        }
    }

    /// Lets a file or app row be dragged out, into Finder, Mail or a chat.
    @ViewBuilder func fileDrag(_ url: URL?) -> some View {
        if let url {
            onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL) }
        } else {
            self
        }
    }
}

/// "Open Application ↩" style hints in the footer.
private struct Key: View {
    let text: String
    let key: String

    var body: some View {
        HStack(spacing: 5) {
            Text(text).foregroundStyle(.secondary)
            Text(key)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        }
    }
}

