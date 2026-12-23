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
}
