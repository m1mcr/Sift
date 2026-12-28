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
        // A pile of grains resting on the mesh, lit from the upper left, with a few on their way through.
        func grain(_ x: Double, _ y: Double, _ r: Double, _ hex: UInt32, _ light: Double) {
            let base = color(hex), shade = base.blended(withFraction: min(max(1 - light, 0), 0.75), of: color(0x0B3035))!
            let box = NSRect(x: edge + side * (x - r), y: edge + side * (1 - y - r), width: side * r * 2, height: side * r * 2)
            NSGradient(starting: shade.blended(withFraction: 0.35, of: .white)!, ending: shade)!.draw(in: NSBezierPath(ovalIn: box), relativeCenterPosition: NSPoint(x: -0.4, y: 0.45))
        }
        let count = 61
        for i in 0..<count {
            let out = ((Double(i) + 0.5) / Double(count)).squareRoot(), turn = Double(i) * 2.399963229728653
            grain(0.5 + cos(turn) * out * 0.27, 0.355 + sin(turn) * out * 0.27, 0.0285, 0xDCE8E6, 0.72 + 0.28 * (1 - out * out).squareRoot() - 0.2 * (cos(turn) + sin(turn)) * out)
        }
        for i in 0..<9 {
            let r = 0.017, x = 0.5 + (Double(i) - 4) * 0.083
            let ring = NSBezierPath(ovalIn: NSRect(x: edge + side * (x - r), y: edge + side * (1 - 0.695 - r), width: side * r * 2, height: side * r * 2))
            ring.lineWidth = side * 0.0085; color(0x8DBAB8).setStroke(); ring.stroke()
        }
        for (x, y) in [(0.459, 0.765), (0.542, 0.80), (0.47, 0.865), (0.60, 0.76), (0.55, 0.88)] { grain(x, y, 0.0285, 0xD2E34C, 1) }
    }
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
}
