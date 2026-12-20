import AppKit
import HopCore
import SwiftUI

/// Each disk's space, what it's doing and how it's holding up.
struct IslandDisks: View {
    let model: IslandModel
    @State private var stats = DiskStats()
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: Island.cardGap) {
            HStack(spacing: 6) {
                ForEach(stats.disks.prefix(4)) { disk in
                    let isChosen = disk.id == stats.disk?.id
                    Button { stats.choose(disk) } label: {
                        Label(disk.name, systemImage: disk.isInternal ? "internaldrive" : "externaldrive")
                            .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(isChosen ? AnyShapeStyle(theme.accent.opacity(0.3)) : AnyShapeStyle(.white.opacity(0.08)), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .frame(height: 30)
            if let disk = stats.disk {
                space(disk)
                activity
                condition(stats.health[disk.id])
                buttons(disk)
            }
            Spacer(minLength: 0)
        }
        .frame(height: Island.disksHeight, alignment: .top)
        .task { await stats.watch() }
    }

    private static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
    /// "92 GB": no decimals on what's big anyway.
    private static func short(_ bytes: Int64) -> String { bytes >= 1_000_000_000 && bytes < 1_000_000_000_000 ? "\(Int((Double(bytes) / 1e9).rounded())) GB" : size(bytes) }

    private func space(_ disk: DiskStats.Disk) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("\(Int((disk.used * 100).rounded()))% used").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text([disk.format, disk.isInternal ? "Internal" : "External"].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            IslandBar(progress: disk.used)
            HStack {
                Text("\(Self.short(disk.total - disk.available)) of \(Self.short(disk.total))")
                Spacer()
                Text("\(Self.short(disk.available)) available" + (disk.purgeable >= 1_000_000_000 ? ", \(Self.short(disk.purgeable)) of it purgeable" : ""))
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .modifier(IslandBox(height: 76))
        .accessibilityElement(children: .combine)
    }

    private var activity: some View {
        let samples = stats.samples
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                rate("Read", "arrow.down", stats.samples.last?.read, IslandGraph.color(second: false, theme))
                rate("Write", "arrow.up", stats.samples.last?.written, IslandGraph.color(second: true, theme))
            }
            .frame(width: 118, alignment: .leading)
            IslandGraph(first: samples.map(\.read), second: samples.map(\.written), floor: 1_000_000).frame(height: 44)
        }
        .modifier(IslandBox(height: 68))
    }

    private func rate(_ name: String, _ symbol: String, _ value: Double?, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
            Text(value.map(Island.rate) ?? "\u{2013}").font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    /// In a line: whether it's healthy, how much life it has left and how warm it is.
    private func condition(_ health: DiskHealth?) -> some View {
        let isWell = health?.isWell
        return HStack(spacing: 8) {
            Image(systemName: isWell == false ? "exclamationmark.triangle.fill" : "waveform.path.ecg").foregroundStyle(isWell == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(theme.accent))
            switch isWell {
            case true?: Text("Healthy").fontWeight(.semibold)
            case false?: Text(health?.life == 0 ? "Past its rated life" : "Has a problem: back it up").fontWeight(.semibold)
            case nil: Text(health == nil ? "Reading its health\u{2026}" : "This disk doesn\u{2019}t report its health").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text([health?.life.flatMap { $0 > 0 ? "\($0)% of its life left" : nil },
                  health?.temperature.map { Measurement(value: Double($0), unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0)))) }]
                .compactMap { $0 }.joined(separator: " \u{00B7} "))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .font(.system(size: 12.5)).lineLimit(1)
        .modifier(IslandBox(height: 36))
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ disk: DiskStats.Disk) -> some View {
        HStack(spacing: 8) {
            if disk.canEject { IslandButton(title: "Eject") { model.close(); model.eject(disk.volume) } }
            IslandButton(title: "Show in Finder") { model.close(); NSWorkspace.shared.open(disk.volume) }
            IslandButton(title: "Storage Settings") {
                model.close()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
            }
            if disk.isInternal, Integrations.isOn(.sweep) { IslandButton(title: "Clean Up") { model.close(); model.cleanUp() } }
        }
    }
}
