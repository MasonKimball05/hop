// Draws Hop's app icon: an original leaping hare (not an SF Symbol, which Apple's
// licence keeps out of app icons) in white on an orange-to-pink squircle, and writes
// Resources/Hop.icns and Resources/HopDev.icns (a purple one for Hop Dev).
//
//   swift scripts/make-icon.swift            # writes both .icns files
//   swift scripts/make-icon.swift preview    # writes icon-preview.png only
import AppKit
import CoreGraphics

struct Palette { let top: NSColor; let bottom: NSColor }
let hop = Palette(top: NSColor(srgbRed: 1.00, green: 0.62, blue: 0.20, alpha: 1), bottom: NSColor(srgbRed: 0.96, green: 0.26, blue: 0.47, alpha: 1))
let dev = Palette(top: NSColor(srgbRed: 0.69, green: 0.45, blue: 1.00, alpha: 1), bottom: NSColor(srgbRed: 0.36, green: 0.27, blue: 0.93, alpha: 1))

/// The hare mid-leap: arched back, deep chest, a strong thigh with the foot kicked
/// out behind, slender front legs reaching forward and ears laid back. Built from smooth
/// overlapping shapes that are filled together.
func hare() -> CGPath {
    let p = CGMutablePath()
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ angle: CGFloat = 0) {
        let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: angle * .pi / 180)
        p.addEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2), transform: t)
    }
    /// A limb that narrows from `a` (radius `ra`) to `b` (radius `rb`), with round ends.
    func taper(_ a: CGPoint, _ ra: CGFloat, _ b: CGPoint, _ rb: CGFloat) {
        let d = hypot(b.x - a.x, b.y - a.y), theta = atan2(b.y - a.y, b.x - a.x)
        let phi = asin((ra - rb) / d)
        let sub = CGMutablePath()
        sub.addArc(center: a, radius: ra, startAngle: theta + .pi / 2 + phi, endAngle: theta + 3 * .pi / 2 - phi, clockwise: false)
        sub.addArc(center: b, radius: rb, startAngle: theta - .pi / 2 - phi, endAngle: theta + .pi / 2 + phi, clockwise: false)
        sub.closeSubpath()
        p.addPath(sub)
    }
    /// An ear: a long leaf from `base` to `tip`.
    func ear(base: CGPoint, tip: CGPoint, width: CGFloat) {
        let dx = tip.x - base.x, dy = tip.y - base.y
        let len = hypot(dx, dy), nx = -dy / len * width, ny = dx / len * width
        let sub = CGMutablePath()
        sub.move(to: base)
        sub.addCurve(to: tip, control1: pt(base.x + dx * 0.35 + nx, base.y + dy * 0.35 + ny), control2: pt(tip.x - dx * 0.15 + nx * 0.5, tip.y - dy * 0.15 + ny * 0.5))
        sub.addCurve(to: base, control1: pt(tip.x - dx * 0.15 - nx * 0.4, tip.y - dy * 0.15 - ny * 0.4), control2: pt(base.x + dx * 0.35 - nx * 0.7, base.y + dy * 0.35 - ny * 0.7))
        sub.closeSubpath()
        p.addPath(sub)
    }
    // Body: a full, arched back over a deep chest and round belly.
    let body = CGMutablePath()
    body.move(to: pt(660, 470))
    body.addCurve(to: pt(470, 640), control1: pt(655, 580), control2: pt(580, 640))
    body.addCurve(to: pt(270, 555), control1: pt(370, 640), control2: pt(295, 610))
    body.addCurve(to: pt(340, 395), control1: pt(245, 495), control2: pt(275, 410))
    body.addCurve(to: pt(530, 400), control1: pt(400, 380), control2: pt(470, 405))
    body.addCurve(to: pt(660, 470), control1: pt(600, 395), control2: pt(655, 415))
    body.closeSubpath()
    p.addPath(body)
    // A strong, round thigh, then the hind leg and foot kicked out behind.
    ellipse(345, 480, 125, 112, 10)
    taper(pt(300, 420), 70, pt(180, 345), 38)
    taper(pt(185, 345), 38, pt(95, 332), 29)
    // Front legs reaching forward, the near one longer.
    taper(pt(615, 450), 44, pt(780, 380), 26)
    taper(pt(585, 435), 40, pt(740, 345), 24)
    // Neck, head and muzzle.
    taper(pt(585, 530), 82, pt(690, 595), 70)
    ellipse(725, 600, 92, 72, -8)
    ellipse(795, 578, 46, 40)
    // Ears laid back.
    ear(base: pt(688, 645), tip: pt(500, 795), width: 72)
    ear(base: pt(720, 655), tip: pt(585, 838), width: 62)
    // Tail.
    ellipse(245, 555, 50, 46)
    return p
}

/// Where the eye goes, in the hare's own coordinates.
let eyePoint = CGPoint(x: 752, y: 616)

func render(_ palette: Palette, size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    let g = ctx.cgContext
    let scale = CGFloat(size) / 1024
    g.scaleBy(x: scale, y: scale)
    g.interpolationQuality = .high

    // Apple's macOS grid: an 824-point body centred in 1024, with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    g.addPath(squircle)
    g.setFillColor(palette.bottom.cgColor)
    g.fillPath()
    g.restoreGState()

    g.saveGState()
    g.addPath(squircle)
    g.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [palette.top.cgColor, palette.bottom.cgColor] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(gradient, start: CGPoint(x: 200, y: 924), end: CGPoint(x: 824, y: 100), options: [])
    // A soft highlight across the top, like light on glass.
    let shine = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [NSColor.white.withAlphaComponent(0.22).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(shine, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])

    // The hare, centred in the body, with a gentle shadow under it.
    let shape = hare()
    let box = shape.boundingBoxOfPath
    // Fits within 640 points, centred in the tile.
    let fit = min(640 / box.width, 580 / box.height)
    var place = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: fit, y: fit).translatedBy(x: -box.midX, y: -box.midY)
    let placed = shape.copy(using: &place)!
    g.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: NSColor.black.withAlphaComponent(0.22).cgColor)
    // Each shape is filled on its own inside one transparency layer, so overlapping
    // shapes (drawn in either direction) never cancel each other out, and the shadow
    // falls from the silhouette as a whole.
    g.beginTransparencyLayer(auxiliaryInfo: nil)
    g.setFillColor(NSColor.white.cgColor)
    placed.forEachSubpath { sub in
        g.addPath(sub)
        g.fillPath()
    }
    g.endTransparencyLayer()
    g.setShadow(offset: .zero, blur: 0, color: nil)
    // The eye, in the background colour.
    g.setFillColor(palette.bottom.blended(withFraction: 0.35, of: palette.top)!.cgColor)
    let eye = eyePoint.applying(place)
    let r = 15 * fit
    g.fillEllipse(in: CGRect(x: eye.x - r, y: eye.y - r, width: r * 2, height: r * 2))
    g.restoreGState()
    ctx.flushGraphics()
    return rep
}

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
func png(_ rep: NSBitmapImageRep) -> Data { rep.representation(using: .png, properties: [:])! }

if CommandLine.arguments.dropFirst().first == "preview" {
    let out = CommandLine.arguments.dropFirst(2).first.map { URL(filePath: $0) } ?? root.appending(path: "icon-preview.png")
    try png(render(hop, size: 1024)).write(to: out)
    print(out.path)
    exit(0)
}

for (name, palette) in [("Hop", hop), ("HopDev", dev)] {
    let set = FileManager.default.temporaryDirectory.appending(path: "\(name).iconset")
    try? FileManager.default.removeItem(at: set)
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        try png(render(palette, size: points)).write(to: set.appending(path: "icon_\(points)x\(points).png"))
        try png(render(palette, size: points * 2)).write(to: set.appending(path: "icon_\(points)x\(points)@2x.png"))
    }
    let iconutil = Process()
    iconutil.executableURL = URL(filePath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", set.path, "-o", root.appending(path: "Resources/\(name).icns").path]
    try iconutil.run()
    iconutil.waitUntilExit()
    print("Resources/\(name).icns", iconutil.terminationStatus == 0 ? "written" : "failed")
}

extension CGPath {
    /// Calls `body` with each closed shape in the path.
    func forEachSubpath(_ body: (CGPath) -> Void) {
        var current = CGMutablePath()
        applyWithBlock { element in
            let e = element.pointee, pts = e.points
            switch e.type {
            case .moveToPoint:
                if !current.isEmpty { body(current) }
                current = CGMutablePath()
                current.move(to: pts[0])
            case .addLineToPoint: current.addLine(to: pts[0])
            case .addQuadCurveToPoint: current.addQuadCurve(to: pts[1], control: pts[0])
            case .addCurveToPoint: current.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
            case .closeSubpath: current.closeSubpath()
            @unknown default: break
            }
        }
        if !current.isEmpty { body(current) }
    }
}
