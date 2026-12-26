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

    @Test func inputs() {
        #expect(DDC.capabilities(from: 0) == [0x83, 0xF3, 0, 0, 0x6E ^ 0x51 ^ 0x83 ^ 0xF3] && DDC.capabilities(from: 300)[2...3] == [1, 44])
        // A piece with "vcp", from the 32nd letter on.
        var piece: [UInt8] = [0x6E, 0x86, 0xE3, 0, 32, 0x76, 0x63, 0x70]
        piece.append(piece.reduce(0x50, ^))
        #expect(DDC.piece(piece + [0, 0], from: 32) == [0x76, 0x63, 0x70] && DDC.piece(piece, from: 0) == nil && DDC.piece(Array(piece.dropLast()), from: 32) == nil)
        piece[5] = 0x77
        #expect(DDC.piece(piece, from: 32) == nil && DDC.piece([], from: 0) == nil && DDC.piece([0x6E, 0x80, 0xE3, 0, 0, 0], from: 0) == nil)
        #expect(DDC.inputs(in: "(prot(monitor)cmds(01 60)vcp(02 04 10 14(05 08) 60(0F 11 12) 62 D6(01 04))mccs_ver(2.1))") == [0x0F, 0x11, 0x12])
        #expect(DDC.inputs(in: "(vcp(10 60(110F) 62))") == [0x11, 0x0F] && DDC.inputs(in: "(vcp(10 160(11 12)))").isEmpty && DDC.inputs(in: "").isEmpty)
        #expect(DDC.inputs(in: "(vcp(60( 11 99 1B)))") == [0x11, 0x1B])
        var now: [UInt8] = [0x6E, 0x88, 0x02, 0, 0x60, 0, 0, 3, 0, 0x11]
        now.append(now.reduce(0x50, ^))
        #expect(DDC.input(now) == 0x11 && DDC.input(Array(now.dropLast())) == nil)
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
