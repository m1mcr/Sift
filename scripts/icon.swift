import AppKit
// Draws the app icon at each size macOS expects: a sieve with a few grains dropping through.
// Usage: swift icon.swift <out.iconset>
let out = CommandLine.arguments[1]
func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = points * scale, s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let side = s * 0.8, edge = s * 0.1
    NSGradient(starting: color(0x0A2E33), ending: color(0x15525A))!
        .draw(in: NSBezierPath(roundedRect: NSRect(x: edge, y: edge, width: side, height: side), xRadius: side * 0.225, yRadius: side * 0.225), angle: 90)
    // Positions run from the tile's top left, as shares of its side.
    func dot(_ x: Double, _ y: Double, _ r: Double, _ hex: UInt32) {
        color(hex).setFill()
        NSBezierPath(ovalIn: NSRect(x: edge + side * (x - r), y: edge + side * (1 - y - r), width: side * r * 2, height: side * r * 2)).fill()
    }
    if px <= 64 {
        // Fewer, larger dots, or they blur together.
        for row in 0..<2 { for column in 0..<3 { dot(0.26 + 0.24 * Double(column), 0.25 + 0.22 * Double(row), 0.082, 0xDCE8E6) } }
        dot(0.38, 0.69, 0.082, 0xD2E34C)
        dot(0.62, 0.80, 0.082, 0xD2E34C)
    } else {
        for row in 0..<3 { for column in 0..<5 { dot(0.20 + 0.15 * Double(column), 0.20 + 0.15 * Double(row), 0.05, 0xDCE8E6) } }
        dot(0.35, 0.67, 0.05, 0xD2E34C)
        dot(0.65, 0.70, 0.05, 0xD2E34C)
        dot(0.50, 0.82, 0.05, 0xD2E34C)
    }
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
}
