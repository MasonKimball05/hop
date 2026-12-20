import AppKit
import HopCore
import SwiftUI

/// How long the battery has, what's using it and how it's holding up.
struct IslandBattery: View {
    let model: IslandModel
    @State private var stats = BatteryStats()
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: Island.cardGap) {
            if let info = stats.info {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("\(info.percent)%").font(.system(size: 17, weight: .semibold)).monospacedDigit()
                        if info.isCharging { Image(systemName: "bolt.fill").font(.system(size: 12)).foregroundStyle(theme.accent) }
                        Spacer()
                        Text(info.words).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    IslandBar(progress: Double(info.percent) / 100)
                }
                .modifier(IslandBox(height: 62))
                .accessibilityElement(children: .combine)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        watts(info.system, "This Mac")
                        watts(info.power.map(abs), (info.power ?? 0) > 0 ? "Into the battery" : "From the battery")
                    }
                    .frame(width: 148, alignment: .leading)
                    IslandGraph(first: stats.samples, floor: 20).frame(height: 44)
                }
                .modifier(IslandBox(height: 68))
                .help("How much power your Mac is using")
                IslandAppList(title: "Using the most energy", none: "Nothing much", items: stats.apps, owner: \.owner) { app in
                    Text(app.impact >= 50 ? "Very high" : app.impact >= 20 ? "High" : app.impact >= 5 ? "Medium" : "Low")
                }
                HStack(spacing: 8) {
                    let isWell = info.health.map { $0 >= 80 }
                    Image(systemName: isWell == false ? "exclamationmark.triangle.fill" : "heart.fill").foregroundStyle(theme.accent)
                    Text(isWell == nil ? "Health unknown" : isWell! ? "Healthy" : "Wearing out").fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Text([info.health.map { "Holds \($0)% of what it did new" }, info.cycles.map { "\($0) cycles" }].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .font(.system(size: 12.5)).lineLimit(1)
                .modifier(IslandBox(height: 36))
                .accessibilityElement(children: .combine)
                HStack(spacing: 8) {
                    IslandButton(title: "Battery Settings") {
                        model.close()
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
                    }
                    IslandButton(title: "Activity Monitor") { model.close(); MediaController.open("com.apple.ActivityMonitor") }
                }
            } else {
                Text("This Mac has no battery").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Spacer(minLength: 0)
        }
        .frame(height: Island.batteryHeight, alignment: .top)
        .task { await stats.watch() }
    }

    private func watts(_ value: Double?, _ name: String) -> some View {
        HStack(spacing: 7) {
            Text(value.map { $0 < 10 ? String(format: "%.1f W", $0) : "\(Int($0.rounded())) W" } ?? "\u{2013}").font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .combine)
    }
}
