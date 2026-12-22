import AppKit
import Foundation

// Generates a simple, native macOS squircle trackpad icon for Brink.
let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
let fm = FileManager.default
try? fm.removeItem(at: outDir)
try fm.createDirectory(at: outDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS standard icon inset (~9.5% margin around squircle)
    let margin = s * 0.095
    let cardRect = NSRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let cornerRadius = cardRect.width * 0.225

    // Subtle shadow
    let squircle = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Deep graphite gradient background
    let bgGradient = NSGradient(
        starting: NSColor(calibratedRed: 0.17, green: 0.175, blue: 0.19, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.09, green: 0.095, blue: 0.105, alpha: 1.0)
    )!
    bgGradient.draw(in: squircle, angle: -90)

    // Subtle top-inner rim highlight
    NSColor.white.withAlphaComponent(0.14).setStroke()
    let border = NSBezierPath(roundedRect: cardRect.insetBy(dx: s * 0.008, dy: s * 0.008), xRadius: cornerRadius * 0.98, yRadius: cornerRadius * 0.98)
    border.lineWidth = max(1, s * 0.014)
    border.stroke()

    // Simple centered trackpad outline
    let padW = cardRect.width * 0.62
    let padH = cardRect.height * 0.48
    let padRect = NSRect(
        x: (s - padW) / 2,
        y: (s - padH) / 2,
        width: padW,
        height: padH
    )
    let padPath = NSBezierPath(roundedRect: padRect, xRadius: padH * 0.18, yRadius: padH * 0.18)
    NSColor.white.withAlphaComponent(0.06).setFill()
    padPath.fill()
    NSColor.white.withAlphaComponent(0.72).setStroke()
    padPath.lineWidth = max(1.2, s * 0.036)
    padPath.stroke()

    // Left & right active edge bars (representing Brink's trackpad edges)
    let barW = max(1.5, padW * 0.09)
    let barH = padH * 0.62
    let barY = padRect.minY + (padH - barH) / 2
    let insetX = padW * 0.11

    let leftBar = NSBezierPath(
        roundedRect: NSRect(x: padRect.minX + insetX, y: barY, width: barW, height: barH),
        xRadius: barW / 2,
        yRadius: barW / 2
    )
    let rightBar = NSBezierPath(
        roundedRect: NSRect(x: padRect.maxX - insetX - barW, y: barY, width: barW, height: barH),
        xRadius: barW / 2,
        yRadius: barW / 2
    )

    NSColor.white.withAlphaComponent(0.95).setFill()
    leftBar.fill()
    rightBar.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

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
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    if let png = renderIcon(size: px) {
        try png.write(to: outDir.appendingPathComponent(filename))
    }
}
print("Generated iconset at \(outDir.path)")
