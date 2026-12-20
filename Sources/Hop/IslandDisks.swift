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
        .modifier(DiskBox(height: 76))
        .accessibilityElement(children: .combine)
    }

    private var activity: some View {
        let samples = stats.samples
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                rate("Read", "arrow.down", stats.samples.last?.read, theme.gradient.first ?? theme.accent)
                rate("Write", "arrow.up", stats.samples.last?.written, theme.gradient.count > 1 ? theme.gradient.last! : .white.opacity(0.6))
            }
            .frame(width: 118, alignment: .leading)
            Canvas { context, size in
                let most = max(samples.map { max($0.read, $0.written) }.max() ?? 0, 1_000_000)
                func line(_ value: (DiskStats.Sample) -> Double) -> Path {
                    var path = Path()
                    // The newest is always at the right edge.
                    for (index, sample) in samples.enumerated() {
                        let x = size.width * (1 - Double(samples.count - 1 - index) / Double(DiskStats.mostSamples - 1))
                        let point = CGPoint(x: x, y: (size.height - 3) * (1 - value(sample) / most) + 1.5)
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    return path
                }
                let style = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                context.stroke(line { $0.written }, with: .color(theme.gradient.count > 1 ? theme.gradient.last! : .white.opacity(0.6)), style: style)
                context.stroke(line { $0.read }, with: .color(theme.gradient.first ?? theme.accent), style: style)
            }
            .frame(height: 44)
            .accessibilityHidden(true)
        }
        .modifier(DiskBox(height: 68))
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

    @ViewBuilder private func condition(_ health: DiskHealth?) -> some View {
        Group {
            if let health, health.hasDetails {
                HStack(spacing: 4) {
                    detail("Health", health.life.map { "\($0)%" })
                    detail("Temp", health.temperature.map { Measurement(value: Double($0), unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0)))) })
                    detail("Written", health.written.map(Self.size))
                    detail("Read", health.read.map(Self.size))
                    detail("Power-ons", health.powerCycles.map { $0.formatted() })
                    detail("Hours on", health.hoursOn.map { $0.formatted() })
                }
                .help("SMART status: \(health.status ?? "not given")")
            } else {
                Label(health?.status.map { "SMART status: \($0)" } ?? (health == nil ? "Reading its health\u{2026}" : "This disk doesn\u{2019}t report its health"),
                      systemImage: "waveform.path.ecg")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .modifier(DiskBox(height: 50))
    }

    private func detail(_ name: String, _ value: String?) -> some View {
        VStack(spacing: 2) {
            Text(value ?? "\u{2013}").font(.system(size: 12.5, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            Text(name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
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

    private struct DiskBox: ViewModifier {
        let height: CGFloat
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: height)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
