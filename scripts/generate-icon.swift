// Run from the repository root with: swift scripts/generate-icon.swift
import AppKit

let files = FileManager.default
let work = files.temporaryDirectory.appendingPathComponent("VTT-\(UUID().uuidString).iconset")
try files.createDirectory(at: work, withIntermediateDirectories: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [
        CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
        CGFloat(hex & 255) / 255, alpha
    ])!
}

func tile(_ inset: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let r = 412 - inset
    let transform = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: r, y: r)
    path.move(to: CGPoint(x: 0, y: -1), transform: transform)
    for i in 0..<4 {
        let t = transform.rotated(by: CGFloat(i) * .pi / 2)
        path.addLine(to: CGPoint(x: 0.39, y: -1), transform: t)
        path.addCurve(to: CGPoint(x: 0.87, y: -0.87), control1: CGPoint(x: 0.639, y: -1),
                      control2: CGPoint(x: 0.765, y: -0.975), transform: t)
        path.addCurve(to: CGPoint(x: 1, y: -0.39), control1: CGPoint(x: 0.975, y: -0.765),
                      control2: CGPoint(x: 1, y: -0.639), transform: t)
        path.addLine(to: CGPoint(x: 1, y: 0), transform: t)
    }
    path.closeSubpath()
    return path
}

func draw(_ c: CGContext, small: Bool) {
    // A porcelain tile with a soft edge and a single graphite waveform.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x16181C, 0.21))
    c.addPath(tile(0))
    c.setFillColor(color(0xD6D7D9))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(tile(3))
    c.clip()
    let surface = CGGradient(colorsSpace: rgb, colors: [color(0xFFFFFF), color(0xEEF0F2)] as CFArray,
                             locations: nil)!
    c.drawLinearGradient(surface, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.restoreGState()

    // At small sizes, open the spaces between strokes and snap the centers to a 16 pt grid.
    let heights: [CGFloat] = small ? [152, 352, 520, 272, 152] : [134, 332, 476, 252, 134]
    let pitch: CGFloat = small ? 128 : 114
    c.setLineCap(.round)
    let width: CGFloat = small ? 80 : 74
    c.setLineWidth(width)
    c.setStrokeColor(color(0x25282D))
    for (index, height) in heights.enumerated() {
        let x = 512 + CGFloat(index - 2) * pitch
        let halfLength = (height - width) / 2
        c.move(to: CGPoint(x: x, y: 512 - halfLength))
        c.addLine(to: CGPoint(x: x, y: 512 + halfLength))
    }
    c.strokePath()
}

func bitmap(_ pixels: Int) -> CGContext {
    CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
              space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

for small in [false, true] {
    let master = bitmap(2048)
    master.scaleBy(x: 2, y: 2)
    draw(master, small: small)
    let artwork = master.makeImage()!
    for points in [16, 32, 128, 256, 512] where (points <= 32) == small {
        for scale in [1, 2] {
            let pixels = points * scale
            let context = bitmap(pixels)
            context.interpolationQuality = .high
            context.draw(artwork, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
            try png.write(to: work.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
        }
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", work.path, "-o", "Sources/VTTApp/Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { exit(iconutil.terminationStatus) }
print("Generated AppIcon.icns from \(work.path)")
