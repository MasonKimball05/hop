import HopCore
import SwiftUI

/// Each version in more depth: its features down the side, and what's new, changed and
/// fixed in the one you choose.
struct WhatsNewDetails: View {
    let entries: [WhatsNew.Entry]
    /// Set when it was just updated.
    let updatedFrom: String?
    let openSettings: (SettingsPage) -> Void
    let close: () -> Void
    @State private var version: String
    /// Nil for the short list.
    @State private var section: String?
    /// Those looked at, as "version section"; the rest have a dot.
    @State private var seen: Set<String> = []
    @AppStorage(Theme.key) private var theme = Theme.standard

    init(entries: [WhatsNew.Entry], updatedFrom: String?, openSettings: @escaping (SettingsPage) -> Void, close: @escaping () -> Void) {
        (self.entries, self.updatedFrom, self.openSettings, self.close) = (entries, updatedFrom, openSettings, close)
        _version = State(initialValue: entries.first?.version ?? "")
        _section = State(initialValue: entries.first?.sections.first?.name)
    }

    private var entry: WhatsNew.Entry? { entries.first { $0.version == version } }
    private var chosen: WhatsNew.Section? { entry?.sections.first { $0.name == section } }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 220)
            Divider()
            VStack(spacing: 0) {
                page
                Divider()
                HStack {
                    Link("All Releases", destination: URL(string: "https://github.com/MasonKimball05/hop/releases")!).font(.system(size: 12))
                    Spacer()
                    Button("Done", action: close).buttonStyle(ThemedProminentButtonStyle()).keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .frame(minWidth: 680, idealWidth: 760, maxWidth: .infinity, minHeight: 440, idealHeight: 560, maxHeight: .infinity)
        .background(.regularMaterial)
        .ignoresSafeArea()
        .themed(theme)
        .onAppear(perform: look)
        .onChange(of: section) { look() }
        .onChange(of: version) {
            section = entry?.sections.first?.name
            look()
        }
    }

    private func look() { if let section { seen.insert("\(version) \(section)") } }

    // MARK: The side

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Picker("Version", selection: $version) {
                        ForEach(entries, id: \.version) { Text("Hop \($0.version)").tag($0.version) }
                    }
                    .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                    if let updatedFrom, version == entries.first?.version {
                        Text("Updated from \(updatedFrom)").font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 6)
                    }
                }
            }
            .padding(.horizontal, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(nil, "At a Glance", symbol: "list.bullet")
                    if let sections = entry?.sections, !sections.isEmpty {
                        Text("By Feature").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 8).padding(.top, 10).padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(sections) { row($0.name, $0.name, symbol: Self.symbol($0.name)) }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 44) // under the window's buttons
        .background(.black.opacity(0.08))
    }

    private func row(_ name: String?, _ title: String, symbol: String) -> some View {
        let isChosen = section == name, isNew = name.map { !seen.contains("\(version) \($0)") } ?? false
        return Button { section = name } label: {
            HStack(spacing: 9) {
                IslandSymbol(name: symbol, size: 13).foregroundStyle(isChosen ? theme.onAccent : theme.accent).frame(width: 20)
                Text(title).font(.system(size: 13)).lineLimit(1).foregroundStyle(isChosen ? AnyShapeStyle(theme.onAccent) : AnyShapeStyle(.primary))
                Spacer(minLength: 4)
                if isNew { Circle().fill(theme.accent).frame(width: 6, height: 6) }
            }
            .padding(.horizontal, 8).frame(height: 30)
            .background(isChosen ? AnyShapeStyle(theme.accentFill) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isNew ? "\(title), not looked at yet" : title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: The page

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let chosen { about(chosen) } else if let entry { glance(entry) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24).padding(.top, 14)
        }
        .id("\(version) \(section ?? "")") // so each starts from its top
    }

    @ViewBuilder private func about(_ section: WhatsNew.Section) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IslandSymbol(name: Self.symbol(section.name), size: 22).foregroundStyle(theme.accent).frame(width: 34, height: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(section.name).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if let about = section.about {
                    Text(Self.styled(about)).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            if let settings = Self.settings(section.name) { Button("Open Settings") { openSettings(settings) } }
        }
        ForEach(section.groups, id: \.kind) { group in
            VStack(alignment: .leading, spacing: 8) {
                Text(group.kind.rawValue).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                card(group.notes, symbol: Self.symbol(group.kind))
            }
        }
    }

    @ViewBuilder private func glance(_ entry: WhatsNew.Entry) -> some View {
        Text("Hop \(entry.version) at a Glance").font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
        card(entry.items, symbol: "circle.fill")
    }

    private func card(_ notes: [String], symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(notes.enumerated()), id: \.offset) { index, note in
                if index > 0 { Divider().padding(.leading, 36) }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol).font(.system(size: symbol == "circle.fill" ? 5 : 12, weight: .semibold)).foregroundStyle(theme.accent)
                        .frame(width: 14).accessibilityHidden(true)
                    Text(Self.styled(note)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: What a name stands for

    /// **Bold** and `code`; as it is if it can't be read.
    static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    static func symbol(_ kind: WhatsNew.Kind) -> String {
        switch kind {
        case .new: "plus.circle.fill"
        case .changed: "arrow.triangle.2.circlepath"
        case .fixed: "wrench.and.screwdriver.fill"
        }
    }

    /// One of the island's tools or a tab in Settings, by its name.
    static func symbol(_ name: String) -> String {
        if let tool = IslandTool.allCases.first(where: { $0.title == name }) { return tool.symbol }
        if let page = SettingsPage.allCases.first(where: { $0.title == name }) { return page.symbol }
        return name == "Media Player" ? "play.rectangle.fill" : "sparkle"
    }

    static func settings(_ name: String) -> SettingsPage? {
        SettingsPage.allCases.first { $0.title == name } ?? (IslandTool.allCases.contains { $0.title == name } || name == "Media Player" ? .island : nil)
    }
}
