import AppKit
import HopCore
import SwiftUI

/// How your mini PC is doing, and what's running on it. It changes
/// something there only when you pick it, and asks before it stops anything.
struct IslandMiniPC: View {
    enum Tab: String, CaseIterable {
        case processes = "Processes", services = "Services", containers = "Containers", homebase = "homebase"
    }

    let model: IslandModel
    let watcher: MiniPCWatcher
    /// Something you've picked to change, until you've said yes, and then until it's done.
    private struct Picked: Equatable { let kind: MiniPC.Kind, name: String, title: String, change: MiniPC.Change }
    @State private var asking: Picked?
    @State private var going: Picked?
    @State private var tab = Tab.processes
    @Environment(\.theme) private var theme

    init(model: IslandModel, watcher: MiniPCWatcher, tab: Tab = .processes) {
        (self.model, self.watcher) = (model, watcher)
        _tab = State(initialValue: tab)
    }

    var body: some View {
        VStack(spacing: Island.cardGap) {
            if let pc = watcher.pc {
                heading(pc)
                numbers(pc)
                HStack(spacing: 8) { ForEach(Tab.allCases.filter { $0 != .homebase || !pc.homebase.isEmpty || tab == .homebase }, id: \.self) { pick($0, pc) } }
                ScrollView(showsIndicators: false) { list(pc) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
                nothing
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) { buttons }.frame(height: Island.githubButtons)
        }
        .frame(height: Island.miniPCHeight, alignment: .top)
        .padding(.bottom, Island.underPage)
        .task { await watcher.follow() }
    }

    // MARK: What it says

    private func heading(_ pc: MiniPC) -> some View {
        HStack(spacing: 8) {
            Circle().fill(watcher.trouble == nil ? .green : .orange).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(pc.name).font(.system(size: 14, weight: .semibold))
            Text(pc.system).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if watcher.trouble != nil { Text("Not answering now").foregroundStyle(.orange) }
            else if pc.needsRestart { Text("Restart to finish updating").foregroundStyle(.orange) }
            else if pc.securityUpdates > 0 { Text("\(pc.securityUpdates) security update\(pc.securityUpdates == 1 ? "" : "s") waiting").foregroundStyle(.orange) }
            else if pc.updates > 0 { Text("\(pc.updates) update\(pc.updates == 1 ? "" : "s") waiting").foregroundStyle(.secondary) }
            else if let uptime = pc.uptime { Text("Up \(MiniPC.length(uptime))").foregroundStyle(.secondary) }
        }
        .font(.system(size: 12)).lineLimit(1).padding(.horizontal, 4).frame(height: 18)
        .accessibilityElement(children: .combine)
    }

    private func numbers(_ pc: MiniPC) -> some View {
        HStack(spacing: 8) {
            part("Processor", pc.processor.map(Self.percent), pc.processor)
            part("Memory", pc.memory.map(Self.percent), pc.memory)
            part("Free Space", pc.diskFree.map { "\(Int(($0 / 1e9).rounded())) GB" }, pc.diskUsed)
            // A bar from room temperature to where most slow themselves down.
            if let warm = pc.temperature { part("Temperature", "\(Int(warm.rounded()))\u{00B0}C", (warm - 20) / 80) }
        }
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private func part(_ title: String, _ value: String?, _ share: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value ?? "\u{2013}").font(.system(size: 16, weight: .semibold)).monospacedDigit()
            IslandBar(progress: share ?? 0)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .modifier(IslandBox(height: 66))
        .accessibilityElement(children: .combine)
    }

    private func pick(_ choice: Tab, _ pc: MiniPC) -> some View {
        let failed = choice == .services && pc.services.contains(where: \.hasFailed) || choice == .homebase && pc.homebase.contains { ["crashed", "backoff"].contains($0.state) }
        return Button { (tab, asking) = (choice, nil) } label: {
            HStack(spacing: 5) {
                Text(choice.rawValue).font(.system(size: 12, weight: .semibold))
                if failed { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange).accessibilityLabel("Some failed") }
            }
            .foregroundStyle(tab == choice ? .primary : .secondary)
            .frame(maxWidth: .infinity).frame(height: 26)
            .background(.white.opacity(tab == choice ? 0.18 : 0.06), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == choice ? .isSelected : [])
    }

    @ViewBuilder private func list(_ pc: MiniPC) -> some View {
        LazyVStack(spacing: 4) {
            switch tab {
            case .processes:
                ForEach(pc.processes) { process in
                    row(process.name, process.user, color: nil) {
                        Text("\(Self.one(process.cpu))% CPU").frame(width: 76, alignment: .trailing)
                        Text("\(Self.one(process.memory))% memory").frame(width: 92, alignment: .trailing)
                    }
                }
                if pc.processes.isEmpty { none("It didn\u{2019}t say what\u{2019}s running") }
            case .services:
                ForEach(pc.services) { service in
                    row(service.name, service.about, color: service.hasFailed ? .orange : service.isRunning ? .green : .gray,
                        change: service.isYours ? (.service, service.name, service.canStop) : nil) { Text(service.hasFailed ? "Failed" : service.isRunning ? "Running" : service.canStop ? "Starting" : "Stopped") }
                }
                if pc.services.isEmpty { none("It didn\u{2019}t say which services it has") }
            case .homebase: homebase(pc)
            case .containers:
                ForEach(pc.containers) { container in
                    row(container.name, container.image, color: container.isRunning ? .green : .gray, change: (.container, container.name, container.canStop)) { Text(container.status) }
                }
                if pc.containers.isEmpty {
                    none(pc.docker == .there ? "No containers yet" : pc.docker == .missing ? "Docker isn\u{2019}t installed on it" : "Your account there can\u{2019}t use Docker, or it isn\u{2019}t running")
                }
            }
        }
    }

    @ViewBuilder private func homebase(_ pc: MiniPC) -> some View {
        ForEach(pc.homebase) { app in
            row(app.displayName, app.message ?? "", color: app.isRunning ? .green : ["crashed", "backoff"].contains(app.state) ? .orange : .gray,
                change: app.state == "external" ? nil : (.homebase, app.name, app.canStop)) { Text(app.state.capitalized) }
        }
        if pc.homebase.isEmpty { none("homebase isn\u{2019}t answering") }
    }

    private static func one(_ value: Double) -> String { value >= 10 ? "\(Int(value.rounded()))" : String(format: "%.1f", value) }

    private func none(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 34)
    }

    private func row(_ name: String, _ detail: String, color: Color?, change: (kind: MiniPC.Kind, name: String, canStop: Bool)? = nil, @ViewBuilder _ value: () -> some View) -> some View {
        let isAsking = change.map { asking?.kind == $0.kind && asking?.name == $0.name } ?? false
        return HStack(spacing: 8) {
            if let color { Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true) }
            if isAsking, let asking {
                Text("\(asking.change.rawValue.capitalized) \(name)?").fontWeight(.medium)
                Spacer(minLength: 8)
                small("Cancel") { self.asking = nil }
                small(asking.change.rawValue.capitalized, isMain: true) { self.asking = nil; go(asking) }
            } else {
                Text(name).fontWeight(.medium).layoutPriority(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 4) { value() }.font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                if let change {
                    if going?.kind == change.kind, going?.name == change.name { ProgressView().controlSize(.mini) }
                    else if change.canStop {
                        icon("arrow.clockwise", "Restart \(name)") { asking = Picked(kind: change.kind, name: change.name, title: name, change: .restart) }
                        icon("stop.fill", "Stop \(name)") { asking = Picked(kind: change.kind, name: change.name, title: name, change: .stop) }
                    } else {
                        icon("play.fill", "Start \(name)") { go(Picked(kind: change.kind, name: change.name, title: name, change: .start)) }
                    }
                }
            }
        }
        .font(.system(size: 12)).lineLimit(1)
        .padding(.horizontal, 10).frame(height: 26)
        .background(.white.opacity(isAsking ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: change == nil ? .combine : .contain)
    }

    private func icon(_ symbol: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22).contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(title).accessibilityLabel(title).disabled(going != nil)
    }

    private func small(_ title: String, isMain: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).frame(height: 20)
                .foregroundStyle(isMain ? AnyShapeStyle(theme.onAccent) : AnyShapeStyle(.primary))
                .background(isMain ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.white.opacity(0.14)), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private func go(_ picked: Picked) {
        guard going == nil, let address = watcher.address else { return }
        going = picked
        Task {
            let problem = await MiniPCWatcher.change(picked.change, picked.kind, picked.name, on: address)
            let done = switch picked.change { case .start: "Started"; case .stop: "Stopped"; case .restart: "Restarted" }
            Toast.show(problem.map { "Couldn\u{2019}t \(picked.change.rawValue) \(picked.title): \($0)" } ?? "\(done) \(picked.title)", symbol: problem == nil ? "checkmark.circle.fill" : "exclamationmark.triangle")
            await watcher.look()
            going = nil
        }
    }

    // MARK: When there's nothing to show

    private var nothing: some View {
        let (title, detail) = words
        return VStack(spacing: 6) {
            Image(systemName: IslandTool.miniPC.symbol).font(.system(size: 22)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 20)
    }

    private var words: (String, String) {
        switch watcher.trouble {
        case nil: ("Asking your mini PC\u{2026}", "This takes a few seconds the first time.")
        case .badAddress: ("No mini PC yet", "Add its address in Settings, under Island.")
        case .unknown: ("Connect to it once first", "Open an SSH session and check that it\u{2019}s yours when it asks. After that Hop can look too.")
        case .changed: ("It isn\u{2019}t the computer it was", "If you reinstalled it, that\u{2019}s why. If you didn\u{2019}t, find out before you connect. Open an SSH session to see more.")
        case .refused: ("It didn\u{2019}t take this Mac\u{2019}s key", "Hop signs in with your SSH key, never a password. Copy the command to put your key on it.")
        case .notFound: ("Nothing has that name", "Check the address in Settings, or use its IP address.")
        case .noSSH: ("It\u{2019}s there, but SSH is off", "Ubuntu Desktop comes without it. On the mini PC, run:\nsudo apt install openssh-server")
        case .unreachable: ("Can\u{2019}t reach it", "It may be off, asleep or on another network. If it\u{2019}s on, check that Hop is allowed in System Settings \u{25B8} Privacy & Security \u{25B8} Local Network.")
        case .odd: ("It didn\u{2019}t say how it\u{2019}s doing", "Open an SSH session to see what it says.")
        }
    }

    private func send(to address: String) {
        model.close()
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return Toast.show("There\u{2019}s no text copied", symbol: "doc.on.clipboard") }
        Task {
            let problem = await MiniPCWatcher.send(text, to: address)
            Toast.show(problem ?? "Sent to your mini PC", symbol: problem == nil ? "paperplane" : "exclamationmark.triangle")
        }
    }

    @ViewBuilder private var buttons: some View {
        if let address = watcher.address {
            IslandButton(title: "Open SSH Session") {
                model.close()
                if let url = MiniPC.link(to: address) { NSWorkspace.shared.open(url) }
            }
            if watcher.trouble == nil, watcher.pc != nil {
                IslandButton(title: "Send Clipboard") { send(to: address) }
            }
            if watcher.trouble == .refused {
                IslandButton(title: "Copy Key Command") {
                    model.close()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("ssh-copy-id \(address)", forType: .string)
                    Toast.show("Copied. Paste it in a terminal", symbol: "doc.on.doc")
                }
            }
            if watcher.trouble != nil { IslandButton(title: "Try Again") { Task { await watcher.look() } } }
        } else {
            IslandButton(title: "Open Settings") { model.close(); model.settings() }
        }
    }
}
