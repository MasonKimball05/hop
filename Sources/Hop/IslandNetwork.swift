import AppKit
import HopCore
import SwiftUI

/// A rounded box on one of the island's pages.
struct IslandBox: ViewModifier {
    let height: CGFloat
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// One or two lines over the last minute or so, the newest at the right edge.
struct IslandGraph: View {
    nonisolated static let most = 60
    let first: [Double]
    var second: [Double] = []
    /// The least the top stands for, so next to nothing doesn't look busy.
    let floor: Double
    @Environment(\.theme) private var theme

    static func color(second: Bool, _ theme: Theme) -> Color {
        second ? (theme.gradient.count > 1 ? theme.gradient.last! : .white.opacity(0.6)) : theme.gradient.first ?? theme.accent
    }

    var body: some View {
        Canvas { context, size in
            let top = max((first + second).max() ?? 0, floor)
            func line(_ values: [Double]) -> Path {
                var path = Path()
                for (index, value) in values.enumerated() {
                    let x = size.width * (1 - Double(values.count - 1 - index) / Double(Self.most - 1))
                    let point = CGPoint(x: x, y: (size.height - 3) * (1 - value / top) + 1.5)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                return path
            }
            let style = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            context.stroke(line(second), with: .color(Self.color(second: true, theme)), style: style)
            context.stroke(line(first), with: .color(Self.color(second: false, theme)), style: style)
        }
        .accessibilityHidden(true)
    }
}

/// The apps using the most of something, up to three.
struct IslandAppList<Item: Identifiable, Value: View>: View {
    let title: String
    let none: String
    /// Nil while it's still being measured.
    let items: [Item]?
    let owner: (Item) -> ProcessOwner
    @ViewBuilder let value: (Item) -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            if let items, !items.isEmpty {
                ForEach(items.prefix(3)) { item in
                    let owner = owner(item)
                    HStack(spacing: 8) {
                        Group {
                            if let path = owner.path { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable() } else {
                                Image(systemName: owner.name == "macOS" ? "apple.logo" : "terminal").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 16, height: 16)
                        Text(owner.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        value(item).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(height: 17)
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text(items == nil ? "Measuring\u{2026}" : none).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .modifier(IslandBox(height: 98))
    }
}

/// How busy the network is, what's using it, and how fast it is.
struct IslandNetwork: View {
    let model: IslandModel
    @State private var stats = NetworkStats()
    private let test = SpeedTest.shared
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: Island.cardGap) {
            VStack(spacing: 6) {
                HStack(spacing: 20) {
                    rate("Download", "arrow.down", stats.samples.last?.down, second: false)
                    rate("Upload", "arrow.up", stats.samples.last?.up, second: true)
                    Spacer(minLength: 0)
                    if let most = stats.samples.map({ max($0.down, $0.up) }).max() {
                        Text("Peak \(Island.rate(most))").font(.system(size: 10.5)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                IslandGraph(first: stats.samples.map(\.down), second: stats.samples.map(\.up), floor: 100_000).frame(height: 40)
            }
            .modifier(IslandBox(height: 88))
            IslandAppList(title: "Using it now", none: "Nothing much", items: stats.apps, owner: \.owner) { app in
                Text("\u{2193} \(Island.rate(app.down))   \u{2191} \(Island.rate(app.up))")
            }
            VStack(spacing: 8) {
                row(connectionName) {
                    if case .some(.some(let connection)) = stats.connection, let address = connection.address {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(address, forType: .string)
                            model.close()
                            Toast.show("Address copied", symbol: "doc.on.doc")
                        } label: {
                            HStack(spacing: 5) { Text(address); Image(systemName: "doc.on.doc").font(.system(size: 9.5)) }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("This Mac\u{2019}s address on your network. Click to copy it.")
                    }
                }
                row("Since Hop opened") { Text(stats.total.map { "\u{2193} \(Self.size($0.down))   \u{2191} \(Self.size($0.up))" } ?? "\u{2013}") }
                row("Speed") {
                    switch test.state {
                    case .notYet: Text("Not tested yet").foregroundStyle(.secondary)
                    case .running: HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Testing\u{2026}") }
                    case .failed: Text("The test couldn\u{2019}t finish").foregroundStyle(.secondary)
                    case .done(let result):
                        Text("\u{2193} \(SpeedTestResult.words(result.down))   \u{2191} \(SpeedTestResult.words(result.up))" + (result.delay.map { "   \(Int($0.rounded())) ms" } ?? ""))
                    }
                }
            }
            .modifier(IslandBox(height: 82))
            HStack(spacing: 8) {
                IslandButton(title: test.state == .running ? "Testing\u{2026}" : "Test Speed") { test.run() }
                    .disabled(test.state == .running)
                    .help("Takes about 15 seconds and uses Apple\u{2019}s servers. On a fast connection it can use a few hundred megabytes.")
                IslandButton(title: "Network Settings") {
                    model.close()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: Island.networkHeight, alignment: .top)
        .task { await stats.watch() }
    }

    private static func size(_ bytes: UInt64) -> String { Int64(clamping: bytes).formatted(.byteCount(style: .file)) }

    private var connectionName: String {
        switch stats.connection {
        case nil: "Connection"
        case .some(nil): "Not connected"
        case .some(let connection?): connection.name
        }
    }

    private func row(_ name: String, @ViewBuilder _ value: () -> some View) -> some View {
        HStack { Text(name).foregroundStyle(.secondary); Spacer(); value().monospacedDigit() }
            .font(.system(size: 12)).lineLimit(1).frame(height: 16)
            .accessibilityElement(children: .combine)
    }

    private func rate(_ name: String, _ symbol: String, _ value: Double?, second: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(IslandGraph.color(second: second, theme))
            Text(value.map(Island.rate) ?? "\u{2013}").font(.system(size: 14, weight: .semibold)).monospacedDigit()
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name).accessibilityValue(value.map(Island.rate) ?? "")
    }
}
