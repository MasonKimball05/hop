import Foundation
import Testing
@testable import Hop

/// With made-up lights: a test never touches how bright anything really is.
@MainActor @Suite struct DisplayControlTests {
    private actor Room {
        var values: [Light.ID: Double] = [.display(1): 0.5, .display(2): 0.14, .keyboard: 0.2, .contrast(2): 0.8]
        var switches: [LightSwitch: Bool] = [.nightShift: false, .trueTone: true]
        func turn(_ which: LightSwitch, _ isOn: Bool) -> Bool { switches[which] = isOn; return true }
        var written: [Double] = []
        var works = true
        func set(_ id: Light.ID, _ value: Double) { values[id] = value }
        func fail() { works = false }
        func write(_ id: Light.ID, _ value: Double) async -> Bool {
            try? await Task.sleep(for: .milliseconds(40))
            guard works else { return false }
            written.append(value)
            values[id] = value
            return true
        }
    }

    private func control(_ room: Room, _ defaults: UserDefaults = UserDefaults(suiteName: "DisplayControlTests.none")!) -> DisplayControl {
        DisplayControl(LightHardware(online: { [1, 2, 3] }, find: { _, withMonitors in
            var lights = [Light(id: .display(1), kind: .builtIn, name: "Built-in Display", value: await room.values[.display(1)], key: "builtIn")]
            if withMonitors { lights += [Light(id: .display(2), kind: .monitor, name: "Desk", value: await room.values[.display(2)], contrast: await room.values[.contrast(2)], key: "desk"), Light(id: .display(3), kind: .monitor, name: "TV", note: "Can't")] }
            return lights + [Light(id: .keyboard, kind: .keyboard, name: "Keyboard Light", value: await room.values[.keyboard], key: "keyboard")]
        }, read: { id in await room.values[id].map { .init(value: $0) } }, write: { await room.write($0, $1) }, switches: { await room.switches }, turn: { await room.turn($0, $1) }), defaults: defaults)
    }

    private func wait(_ until: () async -> Bool) async throws {
        for _ in 0..<400 { if await until() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("It took too long")
    }

    @Test func findsThemAndKeepsUp() async throws {
        let room = Room(), displays = control(room), model = IslandModel()
        model.displays = displays
        model.isOpen = true
        model.page = .displays
        let watching = Task { await displays.watch() }
        defer { watching.cancel() }
        try await wait { displays.hasLooked }
        #expect(displays.lights.map(\.name) == ["Built-in Display", "Desk", "TV", "Keyboard Light"] && model.wanted == .open(.displays, cards: 5)) // and one for them all
        // The brightness key.
        await room.set(.display(1), 0.75)
        try await wait { displays.lights[0].value == 0.75 }
    }

    @Test func draggingSendsOnlyTheLatest() async throws {
        let room = Room(), displays = control(room)
        let watching = Task { await displays.watch() }
        defer { watching.cancel() }
        try await wait { displays.hasLooked }
        for step in 1...50 { displays.set(.display(2), to: Double(step) / 50) }
        #expect(displays.lights[1].value == 1)
        try await wait { await room.values[.display(2)] == 1 }
        #expect(await room.written.count <= 2)
        // Never quite black, and nothing for one that can't be changed.
        displays.set(.display(1), to: -1)
        displays.set(.display(3), to: 0.5)
        try await wait { await room.values[.display(1)] == 0.03 }
        #expect(displays.lights[2].value == nil && IslandTool.displays.parent == .controls)
    }

    @Test func togetherKeepsTheirDifferences() async throws {
        let room = Room(), displays = control(room)
        let watching = Task { await displays.watch() }
        defer { watching.cancel() }
        try await wait { displays.hasLooked }
        #expect(displays.together == 0.5)
        displays.setTogether(1)
        #expect(displays.lights[0].value == 1 && abs(displays.lights[1].value! - 0.28) < 0.001 && displays.lights[3].value == 0.2)
        displays.setTogether(0)
        #expect(displays.lights[0].value == 0.03 && displays.lights[1].value == 0)
        displays.setTogether(0.5)
        #expect(displays.lights[0].value == 0.5 && abs(displays.lights[1].value! - 0.14) < 0.001)
        // Changed by itself, that's the difference to keep.
        displays.set(.display(2), to: 0.5)
        displays.setTogether(0.8)
        #expect(displays.lights[0].value == 0.8 && displays.lights[1].value == 0.8)
        displays.set(.contrast(2), to: 0.6)
        #expect(displays.lights[1].contrast == 0.6)
        try await wait { let values = await room.values; return values[.contrast(2)] == 0.6 && values[.display(1)] == 0.8 }
    }

    @Test func levelsAreSavedAndUsedInFocus() async throws {
        let suite = "DisplayControlTests.\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let room = Room(), first = control(room, defaults)
        let watching = Task { await first.watch() }
        try await wait { first.hasLooked }
        first.set(.display(2), to: 0.9)
        first.toggle(.nightShift)
        first.save(.focus)
        first.inFocus = .focus
        watching.cancel()
        try await wait { await room.switches[.nightShift] == true }
        try await wait { await room.values[.display(2)] == 0.9 }
        await room.set(.display(2), 0.3)
        _ = await room.turn(.nightShift, false)

        // The next time Hop opens, with its page closed.
        let next = control(room, defaults)
        #expect(next.saved[.focus]?.lights == ["builtIn": 0.5, "desk": 0.9, "keyboard": 0.2] && next.saved[.focus]?.switches == ["nightShift": true, "trueTone": true])
        next.focusing(true)
        next.focusing(true)
        try await wait { let (value, isOn) = (await room.values[.display(2)], await room.switches[.nightShift]); return value == 0.9 && isOn == true }
        // The keyboard was changed meanwhile, so it stays; the rest goes back.
        await room.set(.keyboard, 0.7)
        try await Task.sleep(for: .seconds(1.6))
        next.focusing(false)
        try await wait { let (value, isOn) = (await room.values[.display(2)], await room.switches[.nightShift]); return value == 0.3 && isOn == false }
        #expect(await room.values[.keyboard] == 0.7)
        next.remove(.focus)
        #expect(control(room, defaults).saved.isEmpty && next.inFocus == nil)
    }

    @Test func oneThatStopsWorkingGoesBack() async throws {
        let room = Room(), displays = control(room)
        let watching = Task { await displays.watch() }
        defer { watching.cancel() }
        try await wait { displays.hasLooked }
        await room.fail()
        displays.set(.keyboard, to: 0.9)
        try await wait { displays.lights[3].value == 0.2 }
    }

    // MARK: Sizes, inputs and keys

    private actor Desk {
        var used: [String] = []
        func use(_ mode: DisplayMode, _ isKept: Bool) -> Bool { used.append("\(mode.width)\(isKept ? " kept" : "")"); return mode.width != 1 }
        func show(_ input: UInt8) -> Bool { used.append("input \(input)"); return true }
    }
    private nonisolated static let small = DisplayMode(width: 1920, height: 1080, rate: 60, isSharp: true), big = DisplayMode(width: 2560, height: 1440, rate: 60, isSharp: true)

    private func control(_ desk: Desk) -> DisplayControl {
        var hardware = LightHardware(online: { [1, 2] }, find: { _, _ in
            [Light(id: .display(1), kind: .builtIn, name: "Built-in", value: 0.5, key: "builtIn"), Light(id: .display(2), kind: .monitor, name: "Desk", value: 0.5, key: "desk")]
        }, read: { _ in nil }, write: { _, _ in true })
        hardware.modes = { $0 == 2 ? (Self.small, [Self.small, Self.big]) : nil }
        hardware.use = { mode, _, isKept in await desk.use(mode, isKept) }
        hardware.inputs = { _ in (0x0F, [0x0F, 0x11]) }
        hardware.show = { input, _ in await desk.show(input) }
        return DisplayControl(hardware, defaults: UserDefaults(suiteName: "DisplayControlTests.none")!)
    }

    @Test func aNewSizeGoesBackByItself() async throws {
        let desk = Desk(), displays = control(desk)
        var asked: [DisplayControl.Trial?] = []
        displays.asks = { asked.append($0) }
        displays.trialLength = 0.1
        // For the keys alone it doesn't ask a monitor for its inputs, which is slow.
        await displays.getReady()
        try await wait { displays.sizes[2] != nil }
        #expect(displays.inputs.isEmpty)
        let watching = Task { await displays.watch() }
        defer { watching.cancel() }
        try await wait { displays.inputs["desk"] != nil }
        await displays.use(Self.big, on: 2)
        #expect(displays.sizes[2]?.now == Self.big && displays.trial != nil)
        try await wait { displays.trial == nil }
        try await wait { await desk.used == ["2560", "1920 kept"] }
        try await wait { displays.sizes[2]?.now == Self.small }
        #expect(asked.count == 2 && asked[1] == nil)
        // Kept, it stays.
        await displays.use(Self.big, on: 2)
        await displays.keep()
        try await Task.sleep(for: .milliseconds(250))
        #expect(await desk.used.suffix(2) == ["2560", "2560 kept"] && displays.sizes[2]?.now == Self.big)
        // One that doesn't work changes nothing.
        await displays.use(DisplayMode(width: 1, height: 1, rate: 0, isSharp: false), on: 2)
        #expect(displays.trial == nil && displays.sizes[2]?.now == Self.big)
        let monitor = try #require(displays.lights.last)
        await displays.show(0x11, on: monitor)
        #expect(await desk.used.last == "input 17" && displays.inputs["desk"]?.now == 0x11)
    }

    @Test func sizesToPickFrom() {
        let all = [Self.small, Self.big, DisplayMode(width: 1920, height: 1080, rate: 144, isSharp: true), DisplayMode(width: 1920, height: 1080, rate: 60, isSharp: false)]
        #expect(DisplayMode.sizes(all, near: 60) == [Self.big, Self.small] && DisplayMode.sizes(all, near: 144).last?.rate == 144)
        #expect(DisplayMode.rates(all, for: Self.small).map(\.speed) == ["144 Hz", "60 Hz"])
    }

    @Test func keysStepTheMonitorsBrightness() async throws {
        let displays = control(Desk())
        await displays.getReady()
        #expect(displays.step(1, by: 1.0 / 16) == nil && displays.step(9, by: 1.0 / 16) == nil)
        #expect(displays.step(2, by: 1.0 / 16)?.value == 9.0 / 16 && displays.step(2, by: -1.0 / 16)?.value == 0.5)
        displays.set(.display(2), to: 0.52)
        #expect(displays.step(2, by: 1.0 / 16)?.value == 9.0 / 16)
        displays.set(.display(2), to: 1)
        #expect(displays.step(2, by: 1.0 / 16)?.value == 1)
    }

    @Test func takesOnlyBrightnessKeysOverAMonitor() {
        #expect(BrightnessKeys.read(data: 2 << 16 | 0x0A << 8) == .init(isUp: true, isDown: true) && BrightnessKeys.read(data: 3 << 16 | 0x0B << 8) == .init(isUp: false, isDown: false))
        // Volume up, and play.
        #expect(BrightnessKeys.read(data: 0 << 16 | 0x0A << 8) == nil && BrightnessKeys.read(data: 16 << 16 | 0x0A << 8) == nil)
        let keys = BrightnessKeys()
        var on: UInt32? = 2, steps: [Double] = []
        keys.pointer = { on }
        keys.press = { display, step in if display == 2 { steps.append(step) }; return display == 2 }
        #expect(keys.take(.init(isUp: true, isDown: true), isFine: false) && keys.take(.init(isUp: true, isDown: false), isFine: false))
        #expect(!keys.take(.init(isUp: true, isDown: false), isFine: false))
        on = 1
        #expect(!keys.take(.init(isUp: false, isDown: true), isFine: true) && !keys.take(.init(isUp: false, isDown: false), isFine: true))
        #expect(steps == [1.0 / 16])
    }
}
