import AppKit
// Draws the app icon at each size macOS expects. Usage: swift icon.swift <out.iconset>
let out = CommandLine.arguments[1]
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = points * scale, s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let body = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSColor(srgbRed: 0.09, green: 0.33, blue: 0.36, alpha: 1).setFill()
    NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18).fill()
    // Bars of falling length: a size listing with one item picked out.
    for (i, width) in [0.52, 0.38, 0.24, 0.12].enumerated() {
        (i == 1 ? NSColor(srgbRed: 1, green: 0.72, blue: 0.3, alpha: 1) : NSColor.white.withAlphaComponent(0.92)).setFill()
        NSBezierPath(roundedRect: NSRect(x: s * 0.24, y: s * (0.665 - CGFloat(i) * 0.135), width: s * width, height: s * 0.075),
                     xRadius: s * 0.0375, yRadius: s * 0.0375).fill()
    }
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
}
