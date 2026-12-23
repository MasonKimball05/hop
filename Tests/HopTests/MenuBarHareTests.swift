import AppKit
import Testing
@testable import Hop

@MainActor @Suite struct MenuBarHareTests {
    /// The average color of what's drawn.
    private func color(_ image: NSImage) throws -> (red: Double, green: Double, blue: Double) {
        let wide = 60, high = 60
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: wide, height: high))
        NSGraphicsContext.restoreGraphicsState()
        var sum = (red: 0.0, green: 0.0, blue: 0.0), count = 0.0
        for x in 0..<wide { for y in 0..<high {
            guard let pixel = bitmap.colorAt(x: x, y: y), pixel.alphaComponent > 0.9 else { continue }
            sum = (sum.red + pixel.redComponent, sum.green + pixel.greenComponent, sum.blue + pixel.blueComponent)
            count += 1
        } }
        try #require(count > 50)
        return (sum.red / count, sum.green / count, sum.blue / count)
    }

    @Test func itsColorIsInTheImage() throws {
        for mark in [nil, MenuBarHare.Mark.dot, .ring] {
            let blue = MenuBarHare.image(isFilled: true, mark: mark, color: .systemBlue), orange = MenuBarHare.image(isFilled: true, mark: mark, color: .systemOrange)
            #expect(!blue.isTemplate && !orange.isTemplate)
            let (b, o) = (try color(blue), try color(orange))
            #expect(b.blue > 0.8 && b.blue > b.red + 0.4)
            #expect(o.red > 0.8 && o.red > o.blue + 0.4)
            // The usual one is macOS's to color.
            #expect(MenuBarHare.image(mark: mark).isTemplate)
        }
    }
}
