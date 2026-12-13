// Draws the app icon: a record dot inside an arrow that turns back
// counterclockwise, as time does when it is rewound, on a dark squircle.
// Writes Resources/AppIcon.icns and docs/images/icon.png.
//
//   swift scripts/make-icon.swift      # from the repository root
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let canvas: CGFloat = 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// The macOS icon shape: a superellipse in the 824 px body of the 1024 px grid.
func squircle(center: CGPoint, radius: CGFloat, exponent: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = center.x + radius * copysign(pow(abs(c), 2 / exponent), c)
        let y = center.y + radius * copysign(pow(abs(s), 2 / exponent), s)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

func draw(in ctx: CGContext) {
    let center = CGPoint(x: canvas / 2, y: canvas / 2)
    let body = squircle(center: center, radius: 412)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // Shadow under the body, as on other macOS icons.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(body); ctx.setFillColor(color(0x101226)); ctx.fillPath()
    ctx.restoreGState()

    // Background: deep indigo to near black.
    ctx.saveGState()
    ctx.addPath(body); ctx.clip()
    let bg = CGGradient(colorsSpace: space, colors: [color(0x2A2D5C), color(0x0C0D1C)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // A soft red glow behind the dot.
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFF4D5A, 0.35), color(0xFF4D5A, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: 360, options: [])
    // A faint top highlight.
    let sheen = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])
    ctx.restoreGState()

    let ringColor = color(0xFF6B6B)
    ctx.setLineCap(.round)

    // A ring that runs counterclockwise into an arrowhead, as time does
    // when it is rewound. The gap is at the top left, where the head points.
    let r: CGFloat = 268, width: CGFloat = 44
    let end = CGFloat(98) * .pi / 180              // the head, just left of the top
    let start = end - CGFloat(292) * .pi / 180
    ctx.setStrokeColor(ringColor); ctx.setLineWidth(width)
    ctx.addArc(center: center, radius: r, startAngle: start, endAngle: end - 0.05, clockwise: false)
    ctx.strokePath()
    let base = CGPoint(x: center.x + r * cos(end), y: center.y + r * sin(end))
    let dir = CGPoint(x: -sin(end), y: cos(end))     // counterclockwise tangent
    let normal = CGPoint(x: cos(end), y: sin(end))
    let len: CGFloat = 92, half: CGFloat = 64
    let head = CGMutablePath()
    head.move(to: CGPoint(x: base.x + dir.x * len, y: base.y + dir.y * len))
    head.addLine(to: CGPoint(x: base.x + normal.x * half, y: base.y + normal.y * half))
    head.addLine(to: CGPoint(x: base.x - normal.x * half, y: base.y - normal.y * half))
    head.closeSubpath()
    // Filled and stroked with round joins, so its corners are not sharp.
    ctx.addPath(head); ctx.setFillColor(ringColor); ctx.fillPath()
    ctx.addPath(head); ctx.setLineJoin(.round); ctx.setLineWidth(14); ctx.strokePath()

    // The record dot.
    let dotR: CGFloat = 150
    let dotC = center
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: dotC.x - dotR, y: dotC.y - dotR, width: 2 * dotR, height: 2 * dotR)); ctx.clip()
    let dot = CGGradient(colorsSpace: space, colors: [color(0xFF8A80), color(0xE8243C)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(dot, start: CGPoint(x: dotC.x, y: dotC.y + dotR), end: CGPoint(x: dotC.x, y: dotC.y - dotR), options: [])
    ctx.restoreGState()
}

func render(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    draw(in: ctx)
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    writePNG(render(size: points), to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(render(size: points * 2), to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run(); iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
try fm.removeItem(at: iconset)
writePNG(render(size: 256), to: URL(fileURLWithPath: "docs/images/icon.png"))
print("wrote Resources/AppIcon.icns and docs/images/icon.png")
