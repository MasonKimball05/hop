import AppKit
import HopCore
import SwiftUI

/// Levels saved to go back to: the sliders', but for volume, and Night Shift and True Tone.
struct DisplayLevels: Codable, Equatable {
    enum Name: String, CaseIterable, Codable {
        case day, evening, night, focus
        var title: String { rawValue.capitalized }
    }

    /// By `Light.key`. One that isn't connected keeps its place for when it is.
    var lights: [String: Double] = [:]
    var switches: [String: Bool] = [:]
}

/// How bright the displays and the keyboard are, for the island. Only looks while its page
/// shows, which is also how it keeps up with the keys.
@MainActor @Observable
final class DisplayControl {
    private(set) var lights: [Light] = []
    private(set) var hasLooked = false
    /// The page needs another size.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private let hardware: LightHardware
    /// What each is still to be set to: only the latest, however fast it's dragged.
    @ObservationIgnored private var waiting: [Light.ID: Double] = [:]
    @ObservationIgnored private var working: Set<Light.ID> = []
    /// When each was last changed here, so an older reading doesn't pull its slider back.
    @ObservationIgnored private var touched: [Light.ID: Date] = [:]

    @ObservationIgnored private var isWatching = false

    private(set) var switches: [LightSwitch: Bool] = [:]
    @ObservationIgnored private var turned = Date.distantPast
    /// Dark Mode is the whole Mac's, so Hop's own command for it does it.
    @ObservationIgnored var toggleDark: () -> Void = {}
    @ObservationIgnored var isDark: () -> Bool = {
        CFPreferencesCopyValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == "Dark"
    }

    static let savedKey = "displays.levels", focusKey = "displays.inFocus"
    @ObservationIgnored private let defaults: UserDefaults
    private(set) var saved: [DisplayLevels.Name: DisplayLevels] = [:]
    /// The one focus sessions use, if any.
    var inFocus: DisplayLevels.Name? { didSet { defaults.set(inFocus?.rawValue, forKey: Self.focusKey) } }
    @ObservationIgnored private var isFocusing = false
    /// How it was before a focus session, and what that changed it to.
    @ObservationIgnored private var before: (was: DisplayLevels, then: DisplayLevels)?
    @ObservationIgnored private var using: Task<Void, Never>?

    init(_ hardware: LightHardware = .real, defaults: UserDefaults = .standard) {
        (self.hardware, self.defaults) = (hardware, defaults)
        let kept = defaults.data(forKey: Self.savedKey).flatMap { try? JSONDecoder().decode([String: DisplayLevels].self, from: $0) } ?? [:]
        saved = Dictionary(uniqueKeysWithValues: kept.compactMap { name, levels in DisplayLevels.Name(rawValue: name).map { ($0, levels) } })
        inFocus = defaults.string(forKey: Self.focusKey).flatMap(DisplayLevels.Name.init)
    }

    // MARK: Sizes and inputs

    struct Sizes: Equatable { var now: DisplayMode; let all: [DisplayMode] }
    struct Inputs: Equatable { var now: UInt8?; let all: [UInt8] }
    private(set) var sizes: [UInt32: Sizes] = [:]
    /// By `Light.key`: asking takes a while, and a monitor's don't change.
    private(set) var inputs: [String: Inputs] = [:]

    /// A new size, until you say it's fine: then it stays, or else it goes back.
    struct Trial: Equatable { let display: UInt32, new: DisplayMode, old: DisplayMode }
    private(set) var trial: Trial?
    @ObservationIgnored private var goingBack: Task<Void, Never>?
    @ObservationIgnored var trialLength = 15.0
    /// Shows what asks, or with nil puts it away.
    @ObservationIgnored var asks: (Trial?) -> Void = { _ in }

    @ObservationIgnored private var isAsking = false

    private func lookForMore() async {
        // One at a time: monitors are slow, and the sliders use the same cable.
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        var found: [UInt32: Sizes] = [:]
        for light in lights where light.isDisplay {
            guard case .display(let id) = light.id else { continue }
            if let modes = await hardware.modes(id) { found[id] = Sizes(now: modes.now, all: modes.all) }
        }
        if found != sizes { sizes = found }
        // Only for its page, not for the brightness keys.
        guard isWatching else { return }
        for light in lights where light.kind == .monitor && light.value != nil && inputs[light.key] == nil {
            guard case .display(let id) = light.id else { continue }
            let (now, all) = await hardware.inputs(id)
            // Unplugged meanwhile, it's asked again when it's back.
            if !Task.isCancelled, hardware.online().contains(id) { inputs[light.key] = Inputs(now: now, all: all) }
        }
    }

    func use(_ mode: DisplayMode, on display: UInt32) async {
        guard trial == nil, let old = sizes[display]?.now, old != mode else { return }
        let new = Trial(display: display, new: mode, old: old)
        trial = new
        guard await hardware.use(mode, display, false) else {
            trial = nil
            return Toast.show("That size didn\u{2019}t work", symbol: "exclamationmark.triangle")
        }
        sizes[display]?.now = mode
        // First, so nothing about showing it can get in the way of going back.
        goingBack = Task { [weak self, trialLength] in
            try? await Task.sleep(for: .seconds(trialLength))
            if !Task.isCancelled { await self?.goBack() }
        }
        asks(new)
    }

    func keep() async {
        guard let done = trial else { return }
        goingBack?.cancel()
        trial = nil
        asks(nil)
        if await !hardware.use(done.new, done.display, true) { Toast.show("macOS didn\u{2019}t keep that size", symbol: "exclamationmark.triangle") }
    }

    func goBack() async {
        guard let done = trial else { return }
        goingBack?.cancel()
        trial = nil
        asks(nil)
        if await hardware.use(done.old, done.display, true) { sizes[done.display]?.now = done.old }
    }

    func show(_ input: UInt8, on light: Light) async {
        guard case .display(let id) = light.id else { return }
        if await hardware.show(input, id) { inputs[light.key]?.now = input } else { Toast.show("\(light.name) didn\u{2019}t switch", symbol: "exclamationmark.triangle") }
    }

    // MARK: The brightness keys

    /// So the keys know which monitors there are, with the page closed too.
    func getReady(again: Bool = false) async { if again, !isWatching { await look(hardware.online()) } else { await lookIfClosed() } }

    /// Whether `display` is a monitor Hop can change; the built-in display's keys are macOS's.
    func step(_ display: UInt32, by step: Double) -> Light? {
        guard let light = lights.first(where: { $0.id == .display(display) }), light.kind == .monitor, let value = light.value else { return nil }
        // To the next step, as macOS's own keys go, wherever the slider was left.
        let count = 1 / abs(step), next = step > 0 ? (value * count + 0.01).rounded(.down) + 1 : (value * count - 0.01).rounded(.up) - 1
        set(light.id, to: next / count)
        return lights.first { $0.id == light.id }
    }

    /// How many sliders its page has.
    var rows: Int { lights.count + (together == nil ? 0 : 1) }

    func watch() async {
        isWatching = true
        defer { isWatching = false }
        var online = hardware.online()
        await look(online)
        var turn = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            turn += 1
            let now = hardware.online()
            if now != online {
                online = now
                await look(online)
            } else { await read(withMonitors: turn % 8 == 0) } // only the monitor's own buttons change those
        }
    }

    private func look(_ online: [UInt32]) async {
        let names = Dictionary(NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32).map { ($0, screen.localizedName) }
        }, uniquingKeysWith: { first, _ in first })
        await readSwitches()
        // What's quick to ask first, with the monitors as they were till they answer.
        let quick = await hardware.find(names, false)
        let known = lights.filter { light in
            switch light.id {
            case .display(let id), .volume(let id): return light.kind != .builtIn && online.contains(id) && !quick.contains { $0.id == light.id }
            default: return false
            }
        }
        guard !Task.isCancelled else { return }
        show(quick.filter { $0.kind != .keyboard } + known + quick.filter { $0.kind == .keyboard })
        let all = await hardware.find(names, true)
        guard !Task.isCancelled else { return }
        hasLooked = true
        show(all)
        // Its page is there already, and asking a monitor more is slow.
        Task { await lookForMore() }
    }

    private func show(_ new: [Light]) {
        let count = lights.count
        lights = new.map { light in
            var light = light
            if isBusy(light.id), let old = lights.first(where: { $0.id == light.id }) { light.value = old.value }
            return light
        }
        if lights.count != count || hasLooked { changed() }
    }

    private func isBusy(_ id: Light.ID) -> Bool { working.contains(id) || touched[id].map { Date.now.timeIntervalSince($0) < 1.5 } ?? false }

    private func readSwitches() async {
        guard Date.now.timeIntervalSince(turned) > 1.5 else { return }
        var now = await hardware.switches()
        now[.darkMode] = isDark()
        if now != switches, Date.now.timeIntervalSince(turned) > 1.5 { switches = now }
    }

    private func read(withMonitors: Bool) async {
        await readSwitches()
        for light in lights where light.value != nil && (withMonitors || ![.monitor, .volume].contains(light.kind)) && !isBusy(light.id) {
            guard let now = await hardware.read(light.id), !isBusy(light.id), let index = lights.firstIndex(where: { $0.id == light.id }) else { continue }
            if lights[index].value != now.value { lights[index].value = now.value }
            if lights[index].note != now.note { lights[index].note = now.note }
        }
    }

    /// Contrast is changed the same way, though it's on its monitor's row.
    func set(_ id: Light.ID, to value: Double) {
        var value = min(max(value, 0), 1)
        if case .contrast(let display) = id {
            guard let index = lights.firstIndex(where: { $0.id == .display(display) }), lights[index].contrast != nil else { return }
            lights[index].contrast = value
        } else {
            guard let index = lights.firstIndex(where: { $0.id == id }), lights[index].value != nil else { return }
            value = max(value, lights[index].least)
            lights[index].value = value
        }
        touched[id] = .now
        waiting[id] = value
        guard working.insert(id).inserted else { return }
        Task {
            var isDone = true
            while let next = waiting.removeValue(forKey: id) { isDone = await hardware.write(id, next) }
            working.remove(id)
            guard !isDone else { return }
            // Unplugged, say, or it stopped answering: what's really there now.
            HopLog.shared.error("A brightness slider didn't work")
            touched[id] = nil
            await look(hardware.online())
        }
    }

    // MARK: All of them together

    /// How bright each display is next to the brightest, kept so that taking them all to
    /// nothing and back leaves them as they were.
    @ObservationIgnored private var mix: (shares: [Light.ID: Double], at: Double)?

    private var dimmable: [Light] { lights.filter { $0.isDisplay && $0.value != nil } }

    /// The brightest one's level; nil with fewer than two to change.
    var together: Double? {
        let all = dimmable
        return all.count < 2 ? nil : all.compactMap(\.value).max()
    }

    func setTogether(_ value: Double) {
        let value = min(max(value, 0), 1), all = dimmable
        guard all.count > 1, let brightest = all.compactMap(\.value).max() else { return }
        // Still where this left them? Else one was changed by itself, and that's the new mix.
        let isSame = mix.map { mix in mix.shares.count == all.count && all.allSatisfy { light in
            mix.shares[light.id].map { abs(max($0 * mix.at, light.least) - (light.value ?? 0)) < 0.025 } ?? false
        } } ?? false
        let shares = isSame ? mix!.shares : Dictionary(uniqueKeysWithValues: all.map { ($0.id, brightest > 0 ? ($0.value ?? 0) / brightest : 1) })
        mix = (shares, value)
        for light in all { set(light.id, to: (shares[light.id] ?? 1) * value) }
    }

    // MARK: Switches

    func toggle(_ which: LightSwitch) { if let isOn = switches[which] { turn(which, !isOn) } }

    private func turn(_ which: LightSwitch, _ isOn: Bool) {
        guard let now = switches[which], now != isOn else { return }
        switches[which] = isOn
        turned = .now
        if which == .darkMode { return toggleDark() }
        Task {
            guard await !hardware.turn(which, isOn) else { return }
            turned = .distantPast
            await readSwitches()
        }
    }

    // MARK: Saved levels

    private var levels: DisplayLevels {
        DisplayLevels(lights: Dictionary(lights.filter { $0.kind != .volume }.compactMap { light in light.value.map { (light.key, $0) } }, uniquingKeysWith: { first, _ in first }),
                      switches: Dictionary(uniqueKeysWithValues: switches.filter { $0.key != .darkMode }.map { ($0.key.rawValue, $0.value) }))
    }

    func save(_ name: DisplayLevels.Name) {
        guard !lights.isEmpty else { return }
        // What it had for a monitor that isn't here now stays.
        var new = levels
        new.lights.merge(saved[name]?.lights ?? [:]) { now, _ in now }
        saved[name] = new
        keep()
    }

    func remove(_ name: DisplayLevels.Name) {
        saved[name] = nil
        if inFocus == name { inFocus = nil }
        keep()
    }

    private func keep() {
        let all = Dictionary(uniqueKeysWithValues: saved.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.savedKey) }
    }

    /// From its button, or its shortcut in any app.
    func use(_ name: DisplayLevels.Name, said: Bool = false) {
        guard let levels = saved[name] else { return Toast.show("Nothing\u{2019}s saved as \(name.title) yet: Controls \u{25B8} Displays in the island", symbol: "sun.max") }
        inOrder { [weak self] in
            await self?.lookIfClosed()
            self?.go(to: levels)
            if said { Toast.show("Displays: \(name.title)", symbol: "sun.max") }
        }
    }

    /// Told every second of a session. A break counts as out of it.
    func focusing(_ isOn: Bool) {
        guard isOn != isFocusing else { return }
        isFocusing = isOn
        if isOn {
            guard let inFocus, let levels = saved[inFocus] else { return }
            inOrder { [weak self] in
                await self?.lookIfClosed()
                guard let self else { return }
                before = (self.levels, levels)
                go(to: levels)
            }
        } else {
            inOrder { [weak self] in
                guard let self, let (was, then) = before else { return }
                before = nil
                await lookIfClosed()
                // What you've changed since is how you want it.
                let now = self.levels
                var back = DisplayLevels()
                back.lights = was.lights.filter { key, _ in if let now = now.lights[key], let then = then.lights[key] { abs(now - then) < 0.04 } else { false } }
                back.switches = was.switches.filter { key, _ in then.switches[key] != nil && now.switches[key] == then.switches[key] }
                go(to: back)
            }
        }
    }

    private func inOrder(_ step: @escaping @MainActor () async -> Void) {
        let last = using
        using = Task {
            await last?.value
            await step()
        }
    }

    private func lookIfClosed() async { if !isWatching || !hasLooked { await look(hardware.online()) } }

    private func go(to levels: DisplayLevels) {
        for light in lights { if let value = levels.lights[light.key], light.value != nil { set(light.id, to: value) } }
        for which in LightSwitch.allCases { if let isOn = levels.switches[which.rawValue] { turn(which, isOn) } }
    }
}

struct IslandDisplays: View {
    let displays: DisplayControl
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: Island.cardGap) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: Island.cardGap) {
                    if displays.lights.isEmpty {
                        Text(displays.hasLooked ? "Nothing here can be made brighter or dimmer from Hop" : "")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: Island.cardHeight)
                    }
                    if let all = displays.together {
                        IslandLight(name: "All Displays", symbol: "rectangle.on.rectangle", value: all) { displays.setTogether($0) }
                    }
                    ForEach(displays.lights) { row($0) }
                }
            }
            .frame(height: Island.displaysList(displays.rows))
            HStack(spacing: 8) {
                ForEach(LightSwitch.allCases.filter { displays.switches[$0] != nil }, id: \.self) { which in
                    chip(which.title, isOn: displays.switches[which] == true) { displays.toggle(which) }
                }
            }
            .frame(height: Island.githubButtons)
            HStack(spacing: 8) { levels }.frame(height: Island.githubButtons)
        }
        .padding(.bottom, Island.underPage)
        .task { await displays.watch() }
    }

    private func row(_ light: Light) -> some View {
        IslandLight(name: light.name, symbol: light.kind.symbol, value: light.value, note: light.note, more: hasMore(light) ? AnyView(more(light)) : nil) { displays.set(light.id, to: $0) }
            .contextMenu { more(light) }
    }

    private func hasMore(_ light: Light) -> Bool {
        guard light.isDisplay, case .display(let id) = light.id else { return false }
        return light.contrast != nil || displays.sizes[id].map { $0.all.count > 1 } ?? false || !(displays.inputs[light.key]?.all.isEmpty ?? true)
    }

    @ViewBuilder private func more(_ light: Light) -> some View {
        if light.isDisplay, case .display(let id) = light.id {
            if let sizes = displays.sizes[id] {
                Menu("Resolution: \(sizes.now.size)") {
                    ForEach(DisplayMode.sizes(sizes.all, near: sizes.now.rate), id: \.self) { mode in
                        Toggle(mode.size, isOn: Binding(get: { (mode.width, mode.height) == (sizes.now.width, sizes.now.height) }, set: { _ in Task { await displays.use(mode, on: id) } }))
                    }
                }
                let rates = DisplayMode.rates(sizes.all, for: sizes.now)
                if rates.count > 1 {
                    Menu("Refresh Rate: \(sizes.now.speed)") {
                        ForEach(rates, id: \.self) { mode in
                            Toggle(mode.speed, isOn: Binding(get: { mode == sizes.now }, set: { _ in Task { await displays.use(mode, on: id) } }))
                        }
                    }
                }
            }
            if let inputs = displays.inputs[light.key], !inputs.all.isEmpty {
                Menu("Switch Input") {
                    ForEach(inputs.all, id: \.self) { input in
                        Toggle(DDC.name(ofInput: input) ?? "", isOn: Binding(get: { input == inputs.now }, set: { _ in ask(input, light) }))
                    }
                }
            }
                if let contrast = light.contrast, case .display(let id) = light.id {
                    Menu("Contrast: \(Int((contrast * 100).rounded()))%") {
                        ForEach(Array(stride(from: 100, through: 0, by: -10)), id: \.self) { percent in
                            Button("\(percent)%") { displays.set(.contrast(id), to: Double(percent) / 100) }
                        }
                    }
                }
        }
    }

    /// It takes this Mac's picture off the monitor, and only the monitor can bring it back.
    private func ask(_ input: UInt8, _ light: Light) {
        guard input != displays.inputs[light.key]?.now, let name = DDC.name(ofInput: input) else { return }
        let alert = NSAlert()
        alert.messageText = "Switch \(light.name) to \(name)?"
        alert.informativeText = "It stops showing this Mac. To come back, use the monitor\u{2019}s own buttons."
        alert.addButton(withTitle: "Switch")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { Task { await displays.show(input, on: light) } }
    }

    private func chip(_ title: String, isOn: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).foregroundStyle(isOn ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(isOn ? AnyShapeStyle(theme.accent.opacity(0.25)) : AnyShapeStyle(.white.opacity(0.1)), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Those that are saved, to go back to, and a menu to save as another. The island never
    /// takes the keyboard, so their names are ready made.
    @ViewBuilder private var levels: some View {
        ForEach(DisplayLevels.Name.allCases.filter { displays.saved[$0] != nil }, id: \.self) { name in
            IslandButton(title: name.title) { displays.use(name) }
                .contextMenu {
                    Button("Save as It Is Now") { displays.save(name) }
                    Toggle("Use in Focus Sessions", isOn: Binding(get: { displays.inFocus == name }, set: { displays.inFocus = $0 ? name : nil }))
                    Button("Remove") { displays.remove(name) }
                }
                .help(displays.inFocus == name ? "Also used in focus sessions" : "Right-click to change it")
        }
        Menu {
            ForEach(DisplayLevels.Name.allCases, id: \.self) { name in
                Button(displays.saved[name] == nil ? name.title : "\(name.title) (Replace)") { displays.save(name) }
            }
        } label: {
            Text(displays.saved.isEmpty ? "Save These Levels As\u{2026}" : "Save As\u{2026}").font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 32).background(.white.opacity(0.1), in: .capsule).contentShape(.capsule)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .disabled(displays.lights.isEmpty)
    }
}

/// A name, how much, and a slider to change it.
private struct IslandLight: View {
    let name: String
    let symbol: String
    let value: Double?
    var note: String?
    /// What its menu has, for a display.
    var more: AnyView?
    let set: (Double) -> Void
    @Environment(\.theme) private var theme

    private var percent: String? { value.map { "\(Int(($0 * 100).rounded()))%" } }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(theme.accent).frame(width: 24)
            VStack(spacing: 4) {
                HStack {
                    Text(name).fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(note ?? percent ?? "").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
                }
                if let value { slider(value) }
            }
            if let more {
                Menu { more } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 22).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary).fixedSize()
                    .help("Resolution and More").accessibilityLabel("Resolution and More")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Island.cardHeight)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(percent ?? note ?? "")
        .accessibilityAdjustableAction { way in if let value { set(value + (way == .increment ? 0.1 : -0.1)) } }
    }

    private func slider(_ value: Double) -> some View {
        GeometryReader { space in
            IslandBar(progress: value)
                .overlay(alignment: .leading) {
                    Circle().fill(.white).frame(width: 13, height: 13).shadow(radius: 1).offset(x: (space.size.width - 13) * value)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { set(($0.location.x - 6.5) / max(space.size.width - 13, 1)) })
        }
        .frame(height: 18)
    }
}

private extension Light.Kind {
    var symbol: String {
        switch self {
        case .builtIn: "sun.max.fill"
        case .monitor: "display"
        case .volume: "speaker.wave.2.fill"
        case .keyboard: "keyboard"
        }
    }
}

private extension LightSwitch {
    var title: String {
        switch self {
        case .nightShift: "Night Shift"
        case .trueTone: "True Tone"
        case .darkMode: "Dark Mode"
        }
    }
}
