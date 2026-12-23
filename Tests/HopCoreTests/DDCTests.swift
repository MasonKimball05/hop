import Foundation
import HopCore
import Testing

@Suite struct DDCTests {
    @Test func messages() {
        #expect(DDC.question(DDC.brightness) == [0x82, 0x01, 0x10, 0xAC])
        #expect(DDC.change(DDC.brightness, to: 20) == [0x84, 0x03, 0x10, 0, 20, 0xBC])
        #expect(DDC.change(DDC.brightness, to: 300)[3...4] == [1, 44] && DDC.change(DDC.brightness, to: -5)[3...4] == [0, 0])
        for message in [DDC.question(0x10), DDC.change(0x10, to: 77)] { #expect(message.reduce(0x6E ^ 0x51, ^) == 0) }
    }

    /// As a real monitor sent it.
    @Test func answers() throws {
        let good: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x0E, 0xCE]
        let now = try #require(DDC.answer(good, about: DDC.brightness))
        #expect(now.now == 14 && now.most == 100)
        #expect(DDC.answer(good, about: 0x12) == nil && DDC.answer(Array(good.dropLast()), about: 0x10) == nil && DDC.answer([UInt8](repeating: 0, count: 11), about: 0x10) == nil)
        // Garbled; doesn't have it; a most of nothing.
        func with(_ changes: [Int: UInt8]) -> [UInt8] {
            var bytes = good
            for (place, byte) in changes { bytes[place] = byte }
            bytes[10] = bytes.dropLast().reduce(0x50, ^)
            return bytes
        }
        var bad = good
        bad[9] = 15
        #expect(DDC.answer(bad, about: 0x10) == nil && DDC.answer(with([3: 1]), about: 0x10) == nil && DDC.answer(with([7: 0, 9: 0]), about: 0x10) == nil)
        #expect(DDC.answer(with([9: 15]), about: 0x10)?.now == 15)
        // A real one without volume.
        let none: [UInt8] = [0x6E, 0x88, 0x02, 0x01, 0x62, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0xD7]
        #expect(DDC.refuses(none, DDC.volume) && DDC.answer(none, about: DDC.volume) == nil && !DDC.refuses(good, DDC.brightness) && !DDC.refuses(bad, DDC.brightness))
    }

    @Test func whichMonitorIsWhich() {
        var edid = [UInt8](repeating: 0, count: 128)
        edid.replaceSubrange(0..<16, with: [0, 255, 255, 255, 255, 255, 255, 0, 0x4C, 0x2D, 0x99, 0x0F, 1, 2, 0, 0])
        let one = DDC.Identity(vendor: 0x4C2D, model: 0x0F99, serial: 513), twin = DDC.Identity(vendor: 0x4C2D, model: 0x0F99, serial: 9), other = DDC.Identity(vendor: 1, model: 2, serial: 0)
        #expect(DDC.Identity(edid: Data(edid)) == one && DDC.Identity(edid: Data(edid.dropFirst())) == nil)
        #expect(DDC.pair([other, one], with: [one, other]) == [0: 1, 1: 0])
        #expect(DDC.pair([twin, one], with: [one, twin]) == [0: 1, 1: 0])
        #expect(DDC.pair([one, one], with: [one, one]).isEmpty) // no telling
        #expect(DDC.pair([twin], with: [one]) == [0: 0]) // macOS had another serial number for it
        #expect(DDC.pair([nil], with: [one]) == [0: 0] && DDC.pair([nil, nil], with: [one]).isEmpty && DDC.pair([other], with: [one]).isEmpty)
    }
}
