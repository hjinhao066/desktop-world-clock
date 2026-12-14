import AppKit
import Foundation

// Generates a crisp macOS .iconset PNG set matching the widget's indigo sky + solar curve aesthetic.
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/AppIcon.iconset"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func hexColor(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
            green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: a)
}

for (name, px) in specs {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let pad = s * 0.08
    let rect = NSRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    path.addClip()

    let bg = NSGradient(colors: [hexColor(0x121839), hexColor(0x1A2252), hexColor(0x28387D)])!
    bg.draw(in: rect, angle: 90)

    // Horizon line
    let horizonY = s * 0.44
    hexColor(0xFFFFFF, 0.22).setStroke()
    let horiz = NSBezierPath()
    horiz.move(to: NSPoint(x: rect.minX, y: horizonY))
    horiz.line(to: NSPoint(x: rect.maxX, y: horizonY))
    horiz.lineWidth = max(1, s * 0.01)
    horiz.setLineDash([s * 0.03, s * 0.03], count: 2, phase: 0)
    horiz.stroke()

    // Solar wave curve
    let curve = NSBezierPath()
    curve.move(to: NSPoint(x: rect.minX, y: horizonY - s * 0.08))
    curve.curve(
        to: NSPoint(x: rect.midX, y: horizonY + s * 0.16),
        controlPoint1: NSPoint(x: rect.minX + rect.width * 0.22, y: horizonY - s * 0.08),
        controlPoint2: NSPoint(x: rect.minX + rect.width * 0.32, y: horizonY + s * 0.16)
    )
    curve.curve(
        to: NSPoint(x: rect.maxX, y: horizonY - s * 0.08),
        controlPoint1: NSPoint(x: rect.minX + rect.width * 0.68, y: horizonY + s * 0.16),
        controlPoint2: NSPoint(x: rect.minX + rect.width * 0.78, y: horizonY - s * 0.08)
    )
    hexColor(0xFFD58A, 0.95).setStroke()
    curve.lineWidth = max(1.5, s * 0.028)
    curve.lineCapStyle = .round
    curve.stroke()

    // Sun glow + core
    let sunCenter = NSPoint(x: rect.midX, y: horizonY + s * 0.16)
    let sunR = s * 0.075
    if let glow = NSGradient(colors: [hexColor(0xFFE39C, 0.55), hexColor(0xFFE39C, 0.0)]) {
        glow.draw(fromCenter: sunCenter, radius: 0, toCenter: sunCenter, radius: sunR * 2.4, options: [])
    }
    hexColor(0xFFE29C).setFill()
    NSBezierPath(ovalIn: NSRect(x: sunCenter.x - sunR, y: sunCenter.y - sunR, width: sunR * 2, height: sunR * 2)).fill()

    // Subtle rim border
    NSGraphicsContext.restoreGraphicsState()
    let border = NSBezierPath(roundedRect: rect.insetBy(dx: s * 0.006, dy: s * 0.006), xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    hexColor(0xC8D2FF, 0.35).setStroke()
    border.lineWidth = max(1, s * 0.015)
    border.stroke()
    NSGraphicsContext.restoreGraphicsState()

    let png = rep.representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
print("Generated iconset in \(outDir)")
