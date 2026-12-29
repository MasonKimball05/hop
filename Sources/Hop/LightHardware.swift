import CoreGraphics
import Foundation
import HopCore
import IOKit

/// Something with a slider: how bright a display or the keyboard is, or a monitor's volume.
struct Light: Identifiable, Equatable, Sendable {
    enum ID: Hashable, Sendable { case display(UInt32), volume(UInt32), keyboard
        /// Not a slider of its own: in the menu of its monitor's.
        case contrast(UInt32)
    }
    enum Kind: Sendable { case builtIn, monitor, volume, keyboard }

    let id: ID
    let kind: Kind
    var name: String
    /// 0 to 1; nil when it can't be told, and so not changed either.
    var value: Double?
    /// Why it isn't doing what its slider says.
    var note: String?
    /// Of a monitor that lets it be changed.
    var contrast: Double?
    /// The same each time this one's connected, to save levels under.
    var key = ""

    var isDisplay: Bool { kind == .builtIn || kind == .monitor }

    /// The built-in display goes black at nothing, and then you couldn't see to undo it.
    var least: Double { kind == .builtIn ? 0.03 : 0 }
}

/// What's on or off about the displays.
enum LightSwitch: String, CaseIterable, Sendable { case nightShift, trueTone, darkMode }

/// Reads and changes lights. Stood in for in tests, which must never change a real one.
struct LightHardware: Sendable {
    struct Reading: Equatable, Sendable { var value: Double; var note: String? }

    var online: @Sendable () -> [UInt32]
    /// `names` by display; monitors take a moment to answer, so they can be left for later.
    var find: @Sendable (_ names: [UInt32: String], _ withMonitors: Bool) async -> [Light]
    var read: @Sendable (Light.ID) async -> Reading?
    var write: @Sendable (Light.ID, Double) async -> Bool
    /// Those there are here.
    var switches: @Sendable () async -> [LightSwitch: Bool] = { [:] }
    var turn: @Sendable (LightSwitch, Bool) async -> Bool = { _, _ in false }
    /// The sizes a display can be, and changing it.
    var modes: @Sendable (UInt32) async -> (now: DisplayMode, all: [DisplayMode])? = { _ in nil }
    var use: @Sendable (_ mode: DisplayMode, _ display: UInt32, _ isKept: Bool) async -> Bool = { _, _, _ in false }
    /// A monitor's inputs and the one it shows, which takes it a second or two to say.
    var inputs: @Sendable (UInt32) async -> (now: UInt8?, all: [UInt8]) = { _ in (nil, []) }
    var show: @Sendable (_ input: UInt8, _ display: UInt32) async -> Bool = { _, _ in false }

    /// Held back until it's been tried on a real monitor: a wrong switch leaves its screen blank.
    /// Off, a monitor isn't asked which inputs it has either, so nothing about them shows.
    static let switchesInputs = false

    static let real: LightHardware = {
        let lights = RealLights()
        return LightHardware(online: RealLights.online,
                             find: { names, withMonitors in await lights.run { $0.find(names, withMonitors: withMonitors) } },
                             read: { id in await lights.run { $0.read(id) } },
                             write: { id, value in await lights.run { $0.write(id, value) } },
                             switches: { await lights.run { $0.switches() } },
                             turn: { which, isOn in await lights.run { $0.turn(which, isOn) } },
                             modes: { DisplayModes.find($0) },
                             use: { DisplayModes.use($0, on: $1, isKept: $2) },
                             inputs: { id in
                                 guard switchesInputs else { return (nil, []) }
                                 // A piece at a time, so a slider being dragged gets its turn in between.
                                 var text: [UInt8] = [], tries = 0
                                 while text.count < 4096, tries < 4 {
                                     guard let piece = await lights.run({ [from = text.count] in $0.piece(id, from: from) }) else {
                                         tries += 1
                                         try? await Task.sleep(for: .milliseconds(60))
                                         continue
                                     }
                                     tries = 0
                                     let letters = piece.prefix { $0 != 0 }
                                     text += letters
                                     if letters.count < piece.count || piece.isEmpty { break }
                                 }
                                 let all = DDC.inputs(in: String(decoding: text, as: UTF8.self))
                                 return all.count > 1 ? (await lights.run { $0.input(id) }, all) : (nil, [])
                             },
                             show: { input, id in await lights.run { $0.show(input, on: id) } })
    }()
}

/// macOS has no public way to do any of this. Its own frameworks are opened while Hop runs,
/// and anything that's missing from them just leaves out a slider. Everything happens on one
/// queue: a monitor can only be asked one thing at a time.
private final class RealLights: @unchecked Sendable {
    private typealias GetBrightness = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (UInt32, Float) -> Int32
    private typealias CanChange = @convention(c) (UInt32) -> Bool
    private typealias CreateService = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias CopyEDID = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn
    private typealias KeyboardGet = @convention(c) (NSObject, Selector, UInt64) -> Float
    private typealias KeyboardIs = @convention(c) (NSObject, Selector, UInt64) -> Bool
    private typealias KeyboardSet = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool

    private let queue = DispatchQueue(label: "Hop lights", qos: .userInitiated)
    private var isLoaded = false
    private var getBrightness: GetBrightness?, setBrightness: SetBrightness?, canChange: CanChange?
    private var createService: CreateService?, readI2C: Transfer?, writeI2C: Transfer?, copyEDID: CopyEDID?
    private var keyboard: (client: NSObject, id: UInt64)?
    /// Each with the most its settings go to, for those it has.
    private var monitors: [UInt32: (service: CFTypeRef, most: [UInt8: Int])] = [:]
    private typealias Is = @convention(c) (NSObject, Selector) -> Bool
    private typealias Turn = @convention(c) (NSObject, Selector, Bool) -> Bool
    private typealias Fill = @convention(c) (NSObject, Selector, UnsafeMutableRawPointer) -> Bool
    private var nightShift: NSObject?, trueTone: NSObject?

    func run<T: Sendable>(_ work: @escaping @Sendable (RealLights) -> T) async -> T {
        await withCheckedContinuation { done in
            queue.async {
                self.load()
                done.resume(returning: work(self))
            }
        }
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        func function<T>(_ library: UnsafeMutableRawPointer?, _ name: String, as type: T.Type) -> T? {
            library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
        }
        let displays = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        getBrightness = function(displays, "DisplayServicesGetBrightness", as: GetBrightness.self)
        setBrightness = function(displays, "DisplayServicesSetBrightness", as: SetBrightness.self)
        canChange = function(displays, "DisplayServicesCanChangeBrightness", as: CanChange.self)
        let io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        createService = function(io, "IOAVServiceCreateWithService", as: CreateService.self)
        readI2C = function(io, "IOAVServiceReadI2C", as: Transfer.self)
        writeI2C = function(io, "IOAVServiceWriteI2C", as: Transfer.self)
        copyEDID = function(io, "IOAVServiceCopyEDID", as: CopyEDID.self)

        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil else { return }
        if let client = (NSClassFromString("CBBlueLightClient") as? NSObject.Type)?.init(), Self.has(client, "setEnabled:", "B20@0:8B16"),
           Self.has(client, "getBlueLightStatus:", "B24@0:8^{?=BBBi{?={?=ii}{?=ii}}QB}16") { nightShift = client }
        if let client = (NSClassFromString("CBTrueToneClient") as? NSObject.Type)?.init(), Self.has(client, "setEnabled:", "B20@0:8B16"),
           ["supported", "available", "enabled"].allSatisfy({ Self.has(client, $0, "B16@0:8") }) { trueTone = client }
        guard let kind = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return }
        let client = kind.init(), list = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard Self.has(client, "brightnessForKeyboard:", "f24@0:8Q16"), Self.has(client, "setBrightness:forKeyboard:", "B28@0:8f16Q20"),
              Self.has(client, "copyKeyboardBacklightIDs", "@16@0:8"), let ids = client.perform(list)?.takeRetainedValue() as? [NSNumber] else { return }
        let id = ids.first { keyboardIs("isKeyboardBuiltIn:", client, $0.uint64Value) } ?? ids.first
        keyboard = id.map { (client, $0.uint64Value) }
    }

    /// Whether it still takes and gives what Hop expects: calling it any other way would crash.
    private static func has(_ client: NSObject, _ name: String, _ types: String) -> Bool {
        guard let method = class_getInstanceMethod(type(of: client), NSSelectorFromString(name)), let found = method_getTypeEncoding(method) else { return false }
        return String(cString: found) == types
    }

    private func keyboardIs(_ name: String, _ client: NSObject, _ id: UInt64) -> Bool {
        guard Self.has(client, name, "B24@0:8Q16") else { return false }
        let selector = NSSelectorFromString(name)
        return unsafeBitCast(client.method(for: selector), to: KeyboardIs.self)(client, selector, id)
    }

    // MARK: Finding

    @Sendable static func online() -> [UInt32] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    func find(_ names: [UInt32: String], withMonitors: Bool) -> [Light] {
        let online = Self.online()
        var lights: [Light] = [], others: [UInt32] = []
        for id in online {
            // Apple's own monitors answer the same way the built-in display does.
            if canChange?(id) == true, let now = read(.display(id)) {
                let isBuiltIn = CGDisplayIsBuiltin(id) != 0
                lights.append(Light(id: .display(id), kind: isBuiltIn ? .builtIn : .monitor, name: isBuiltIn ? "Built-in Display" : names[id] ?? "Monitor", value: now.value, key: isBuiltIn ? "builtIn" : Self.key(id)))
            } else if CGDisplayIsBuiltin(id) == 0 { others.append(id) }
        }
        if withMonitors {
            findMonitors(others)
            for id in others {
                let now = read(.display(id)), name = names[id] ?? "Monitor", key = Self.key(id)
                lights.append(Light(id: .display(id), kind: .monitor, name: name, value: now?.value, note: now == nil ? "Can\u{2019}t be changed from here" : nil,
                                    contrast: read(.contrast(id))?.value, key: key))
                if let volume = read(.volume(id)) { lights.append(Light(id: .volume(id), kind: .volume, name: "\(name) Volume", value: volume.value, key: "volume " + key)) }
            }
        }
        if keyboard != nil, let now = read(.keyboard) { lights.append(Light(id: .keyboard, kind: .keyboard, name: "Keyboard Light", value: now.value, note: now.note, key: "keyboard")) }
        return lights
    }

    private static func key(_ id: UInt32) -> String { "monitor \(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))" }

    private func findMonitors(_ displays: [UInt32]) {
        monitors = [:]
        guard !displays.isEmpty, let createService else { return }
        var services: [CFTypeRef] = [], iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard IORegistryEntryCreateCFProperty(entry, "Location" as CFString, nil, 0)?.takeRetainedValue() as? String == "External" else { continue }
            if let service = createService(nil, entry)?.takeRetainedValue() { services.append(service) }
        }
        let identities = services.map { service -> DDC.Identity? in
            var data: Unmanaged<CFData>?
            guard copyEDID?(service, &data) == kIOReturnSuccess, let edid = data?.takeRetainedValue() else { return nil }
            return DDC.Identity(edid: edid as Data)
        }
        let wanted = displays.map { DDC.Identity(vendor: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0), serial: CGDisplaySerialNumber($0)) }
        for (place, service) in DDC.pair(identities, with: wanted) {
            guard let now = ask(services[service], DDC.brightness) else { continue }
            var most = [DDC.brightness: now.most]
            for code in [DDC.contrast, DDC.volume] { most[code] = ask(services[service], code)?.most }
            monitors[displays[place]] = (services[service], most)
        }
    }

    /// Monitors are slow to answer, and sometimes don't the first time.
    private func ask(_ service: CFTypeRef, _ code: UInt8) -> (now: Int, most: Int)? {
        guard let readI2C, let writeI2C else { return nil }
        for _ in 0..<3 {
            var question = DDC.question(code), answer = [UInt8](repeating: 0, count: DDC.answerLength)
            guard writeI2C(service, DDC.address, DDC.offset, &question, UInt32(question.count)) == kIOReturnSuccess else { usleep(50_000); continue }
            usleep(50_000)
            if readI2C(service, DDC.address, DDC.offset, &answer, UInt32(answer.count)) == kIOReturnSuccess {
                if let now = DDC.answer(answer, about: code) { return now }
                if DDC.refuses(answer, code) { return nil }
            }
            usleep(50_000)
        }
        return nil
    }

    // MARK: A monitor's inputs

    private func exchange(_ service: CFTypeRef, _ question: [UInt8], _ length: Int) -> [UInt8]? {
        guard let readI2C, let writeI2C else { return nil }
        var question = question, answer = [UInt8](repeating: 0, count: length)
        guard writeI2C(service, DDC.address, DDC.offset, &question, UInt32(question.count)) == kIOReturnSuccess else { return nil }
        usleep(60_000)
        return readI2C(service, DDC.address, DDC.offset, &answer, UInt32(answer.count)) == kIOReturnSuccess ? answer : nil
    }

    /// 32 letters of what it says it can do, from `offset` on.
    func piece(_ display: UInt32, from offset: Int) -> [UInt8]? {
        guard let service = monitors[display]?.service else { return nil }
        return exchange(service, DDC.capabilities(from: offset), DDC.pieceLength).flatMap { DDC.piece($0, from: offset) }
    }

    func input(_ display: UInt32) -> UInt8? {
        guard let service = monitors[display]?.service else { return nil }
        return exchange(service, DDC.question(DDC.input), DDC.answerLength).flatMap(DDC.input)
    }

    func show(_ input: UInt8, on display: UInt32) -> Bool {
        guard let writeI2C, let service = monitors[display]?.service else { return false }
        var change = DDC.change(DDC.input, to: Int(input))
        return writeI2C(service, DDC.address, DDC.offset, &change, UInt32(change.count)) == kIOReturnSuccess
    }

    // MARK: Reading and changing

    private func askMonitor(_ display: UInt32, _ code: UInt8) -> LightHardware.Reading? {
        guard let monitor = monitors[display], monitor.most[code] != nil else { return nil }
        return ask(monitor.service, code).map { .init(value: Double($0.now) / Double($0.most)) }
    }

    private func tellMonitor(_ display: UInt32, _ code: UInt8, _ value: Double) -> Bool {
        guard let writeI2C, let monitor = monitors[display], let most = monitor.most[code] else { return false }
        var change = DDC.change(code, to: Int((value * Double(most)).rounded()))
        let isDone = writeI2C(monitor.service, DDC.address, DDC.offset, &change, UInt32(change.count)) == kIOReturnSuccess
        usleep(50_000) // it needs a moment before the next
        return isDone
    }

    func switches() -> [LightSwitch: Bool] {
        var found: [LightSwitch: Bool] = [:]
        if let nightShift {
            // On by its schedule or by hand, the second of its bytes. More room than it fills.
            var status = [UInt8](repeating: 0, count: 256)
            let selector = NSSelectorFromString("getBlueLightStatus:")
            if unsafeBitCast(nightShift.method(for: selector), to: Fill.self)(nightShift, selector, &status) { found[.nightShift] = status[1] != 0 }
        }
        if let trueTone {
            func says(_ name: String) -> Bool { unsafeBitCast(trueTone.method(for: NSSelectorFromString(name)), to: Is.self)(trueTone, NSSelectorFromString(name)) }
            if says("supported"), says("available") { found[.trueTone] = says("enabled") }
        }
        return found
    }

    func turn(_ which: LightSwitch, _ isOn: Bool) -> Bool {
        guard let client = which == .nightShift ? nightShift : which == .trueTone ? trueTone : nil else { return false }
        let selector = NSSelectorFromString("setEnabled:")
        return unsafeBitCast(client.method(for: selector), to: Turn.self)(client, selector, isOn)
    }

    func read(_ id: Light.ID) -> LightHardware.Reading? {
        switch id {
        case .volume(let display): return askMonitor(display, DDC.volume)
        case .contrast(let display): return askMonitor(display, DDC.contrast)
        case .display(let display):
            if monitors[display] != nil { return askMonitor(display, DDC.brightness) }
            var value: Float = -1
            guard canChange?(display) == true, let getBrightness, getBrightness(display, &value) == 0, (0...1).contains(value) else { return nil }
            return .init(value: Double(value))
        case .keyboard:
            guard let keyboard else { return nil }
            let selector = NSSelectorFromString("brightnessForKeyboard:")
            let value = unsafeBitCast(keyboard.client.method(for: selector), to: KeyboardGet.self)(keyboard.client, selector, keyboard.id)
            guard (0...1).contains(value) else { return nil }
            return .init(value: Double(value), note: keyboardIs("isBacklightSuppressedOnKeyboard:", keyboard.client, keyboard.id) ? "Off in bright light" : nil)
        }
    }

    func write(_ id: Light.ID, _ value: Double) -> Bool {
        let value = min(max(value, 0), 1)
        switch id {
        case .volume(let display): return tellMonitor(display, DDC.volume, value)
        case .contrast(let display): return tellMonitor(display, DDC.contrast, value)
        case .display(let display):
            if monitors[display] != nil { return tellMonitor(display, DDC.brightness, value) }
            guard canChange?(display) == true, let setBrightness else { return false }
            return setBrightness(display, Float(value)) == 0
        case .keyboard:
            guard let keyboard else { return false }
            let selector = NSSelectorFromString("setBrightness:forKeyboard:")
            return unsafeBitCast(keyboard.client.method(for: selector), to: KeyboardSet.self)(keyboard.client, selector, Float(value), keyboard.id)
        }
    }
}
