import AppKit
import CoreText
import Metal
import SiftField

/// The names on the grains. Each line is drawn once into a page the graphics chip keeps, so moving it costs nothing.
/// Only used on the drawing thread.
final class Letters {
    struct Word { let id: String, name: String; let size: Int64; let isGo: Bool; let big: Double, room: Double; let x: Double, y: Double; var isShort = false }
    private struct Letter { var box: SIMD4<Float>, page: SIMD4<Float>, color: SIMD4<Float> }
    private struct Line { let page: SIMD4<Float>; let width: Double, height: Double }
    private struct Shown { var word: Word; var name: Line, size: Line; var strength: Double; var isWanted: Bool }

    private static let side = 2048
    private let page: MTLTexture?
    private var lines: [String: Line] = [:], x = 0, y = 0, tall = 0
    private var shown: [String: Shown] = [:]
    /// Where grains make room, for the vertex shader. Metal takes at most 4 KB this way.
    private(set) var clear: [SIMD4<Float>] = []
    private(set) var isFading = false

    init(_ device: MTLDevice) {
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: Self.side, height: Self.side, mipmapped: false)
        plan.usage = .shaderRead; plan.storageMode = .shared
        page = device.makeTexture(descriptor: plan)
    }

    func place(_ words: [Word], _ dt: Double, isStill: Bool, pixels: Double, in room: CGRect) {
        for id in shown.keys { shown[id]?.isWanted = false }
        // Drawing letters takes a little while, so a crowd of new names arrives over a few frames.
        var budget = isStill ? 200 : 6
        var isLate = false
        for word in words {
            if let old = shown[word.id], old.word.name == word.name, old.word.size == word.size, old.word.big == word.big, abs(old.word.room - word.room) < 6 || old.name.width < word.room && word.room > old.word.room {
                shown[word.id]?.word = word; shown[word.id]?.isWanted = true; continue
            }
            guard budget > 0 else { isLate = true; continue }
            // A slightly smaller name says more than one cut short.
            guard let name = fit(word, pixels, &budget) else { shown[word.id] = nil; continue }
            let size = line(bytes(word.size), max(word.big * 0.86, 10.5), .medium, pixels, &budget)
            guard let size, word.isShort || size.width < word.room else { continue }
            shown[word.id] = Shown(word: word, name: name, size: size, strength: shown[word.id]?.strength ?? 0, isWanted: true)
        }
        isFading = isLate; clear = []
        // The biggest things get their names first, and a name with no room of its own waits.
        let asked = words.filter { shown[$0.id]?.isWanted == true }.sorted { ($0.big, $0.size, $0.id) > ($1.big, $1.size, $1.id) }, boxes = asked.compactMap { shown[$0.id].map(Self.box) }
        let kept = Set(Spacing.fitting(boxes, left: room.minX, top: room.minY, right: room.maxX, bottom: room.maxY).map { asked[$0].id })
        for word in asked where !kept.contains(word.id) { shown[word.id]?.isWanted = false }
        for (id, one) in shown {
            let end = one.isWanted ? 1.0 : 0, step = end - one.strength
            let next = isStill || abs(step) < 0.02 ? end : one.strength + step * (1 - exp(-dt * (one.isWanted ? 13 : 22)))
            if next == 0, !one.isWanted { shown[id] = nil; continue }
            shown[id]?.strength = next
            if next != end { isFading = true }
            if next > 0.02, clear.count < 200 {
                let box = Self.box(one)
                clear.append(SIMD4(Float(box.x), Float(box.y), Float((box.halfWidth + 2) * next), Float(box.halfHeight * next)))
            }
        }
    }

    private static func box(_ one: Shown) -> Spacing.Box {
        let w = one.word.isShort ? one.name.width + one.size.width + 7 : max(one.name.width, one.size.width), h = one.word.isShort ? one.name.height : one.name.height + one.size.height
        return Spacing.Box(x: one.word.x, y: one.word.y, halfWidth: w / 2, halfHeight: h / 2)
    }
    /// For tests: where every readable name is now.
    var boxes: [Spacing.Box] { shown.values.filter { $0.strength > 0.3 }.map(Self.box) }

    func draw(_ encoder: MTLRenderCommandEncoder, _ pipe: MTLRenderPipelineState, _ eye: UnsafeRawPointer, _ length: Int) {
        guard let page, !shown.isEmpty else { return }
        var letters: [Letter] = []
        for one in shown.values where one.strength > 0.02 && letters.count < 80 {
            let word = one.word, a = Float(one.strength), white = SIMD4<Float>(1, 1, 1, a), tint = word.isGo ? SIMD4<Float>(0.824, 0.890, 0.298, a) : SIMD4<Float>(0.769, 0.855, 0.847, a)
            func put(_ line: Line, _ x: Double, _ y: Double, _ color: SIMD4<Float>) { letters.append(Letter(box: SIMD4(Float(x), Float(y), Float(line.width), Float(line.height)), page: line.page, color: color)) }
            if word.isShort { let w = one.name.width + one.size.width + 7; put(one.name, word.x - w / 2, word.y - one.name.height / 2, white); put(one.size, word.x - w / 2 + one.name.width + 7, word.y - one.size.height / 2, tint) }
            else { let h = one.name.height + one.size.height; put(one.name, word.x - one.name.width / 2, word.y - h / 2, white); put(one.size, word.x - one.size.width / 2, word.y - h / 2 + one.name.height, tint) }
        }
        // Metal takes at most 4 KB this way, so they go in groups.
        encoder.setRenderPipelineState(pipe); encoder.setVertexBytes(eye, length: length, index: 1); encoder.setFragmentTexture(page, index: 0)
        for start in stride(from: 0, to: letters.count, by: 80) {
            let part = Array(letters[start..<min(start + 80, letters.count)])
            encoder.setVertexBytes(part, length: MemoryLayout<Letter>.stride * part.count, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: part.count)
        }
    }

    /// The whole name if it fits, or as much of it as says something. A stub says less than nothing, so then there is none.
    private func fit(_ word: Word, _ pixels: Double, _ budget: inout Int) -> Line? {
        let font = Self.font(word.big, .semibold)
        func wide(_ text: String) -> Double { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), nil, nil, nil) }
        let clean = String(word.name.prefix(120)).replacingOccurrences(of: "\n", with: " ")
        if wide(clean) <= word.room { return line(clean, word.big, .semibold, pixels, &budget) }
        for smaller in [word.big - 1.5, word.big - 3, 10, 9.5] where smaller < word.big && smaller >= 9.5 && wide(clean) * smaller / word.big <= word.room { return line(clean, smaller, .semibold, pixels, &budget) }
        let letters = Array(clean)
        var low = 0, high = letters.count
        while low < high { let mid = (low + high + 1) / 2; if wide(String(letters[0..<mid]) + "…") <= word.room { low = mid } else { high = mid - 1 } }
        guard low >= 10 else { return nil }
        return line(String(letters[0..<low]).trimmingCharacters(in: .whitespaces) + "…", word.big, .semibold, pixels, &budget)
    }

    private static func font(_ size: Double, _ weight: NSFont.Weight) -> NSFont { weight == .medium ? .monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight) }

    private func line(_ text: String, _ size: Double, _ weight: NSFont.Weight, _ pixels: Double, _ budget: inout Int) -> Line? {
        let key = "\(size)/\(weight.rawValue)/\(pixels)/\(text)"
        if let known = lines[key] { return known }
        budget -= 1
        let made = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: Self.font(size, weight), .foregroundColor: NSColor.white]))
        var up: CGFloat = 0, down: CGFloat = 0
        let wide = CTLineGetTypographicBounds(made, &up, &down, nil), w = min(Int((wide * pixels).rounded(.up)) + 4, Self.side), h = Int(((Double(up + down)) * pixels).rounded(.up)) + 4
        guard w > 4, h > 4, h < Self.side, let page else { return nil }
        if x + w > Self.side { x = 0; y += tall; tall = 0 }
        if y + h > Self.side {
            // The page is full. Everything on screen is drawn again on a clean one.
            lines = [:]; shown = [:]; x = 0; y = 0; tall = 0
        }
        guard let space = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        space.scaleBy(x: pixels, y: pixels); space.textPosition = CGPoint(x: 2 / pixels, y: Double(down) + 2 / pixels)
        CTLineDraw(made, space)
        guard let data = space.data else { return nil }
        page.replace(region: MTLRegionMake2D(x, y, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w)
        let side = Float(Self.side), done = Line(page: SIMD4(Float(x) / side, Float(y) / side, Float(w) / side, Float(h) / side), width: Double(w) / pixels, height: Double(h) / pixels)
        x += w + 1; tall = max(tall, h + 1); lines[key] = done
        return done
    }
}

/// Text as grains: points spread evenly inside the letters.
enum Glyphs {
    nonisolated(unsafe) private static var known: [String: (points: [SIMD2<Float>], width: Double, height: Double, step: Double)] = [:]
    private static let lock = NSLock()

    /// Fills a box of `width` by `height` around a point with the text, as large as fits, from its bottom left corner.
    static func outline(_ text: String, x: Double, y: Double, _ width: Double, _ height: Double, grains: Int) -> Arrangement.Outline {
        lock.lock(); defer { lock.unlock() }
        let key = "\(grains)/\(text)", made = known[key] ?? make(text, grains)
        if known.count > 24 { known = [:] }
        known[key] = made
        guard made.width > 0, !made.points.isEmpty else { return Arrangement.Outline(points: [], radius: 0) }
        let k = min(width / made.width, height / made.height), left = x - width / 2, top = y + height / 2 - made.height * k
        return Arrangement.Outline(points: made.points.map { SIMD2(Float(left + Double($0.x) * k), Float(top + Double($0.y) * k)) }, radius: Float(made.step * k * 0.47))
    }

    private static func make(_ text: String, _ grains: Int) -> (points: [SIMD2<Float>], width: Double, height: Double, step: Double) {
        let size = 260.0, font = NSFont.systemFont(ofSize: size, weight: .heavy, width: .expanded)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .kern: -2]))
        let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds), w = Int(box.width.rounded(.up)) + 2, h = Int(box.height.rounded(.up)) + 2
        guard w > 2, h > 2, w < 8000, let space = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return ([], 0, 0, 1) }
        space.textPosition = CGPoint(x: 1 - box.minX, y: 1 - box.minY); CTLineDraw(line, space)
        guard let data = space.data?.bindMemory(to: UInt8.self, capacity: w * h) else { return ([], 0, 0, 1) }
        var ink = 0
        for i in stride(from: 0, to: w * h, by: 3) where data[i] > 110 { ink += 1 }
        var used = 1.0, step = (Double(ink * 3) / Double(max(grains, 1)) / 0.866).squareRoot(), points: [SIMD2<Float>] = []
        // Rows of grains, each half a step along from the last, so the letters fill evenly. The second try corrects the count.
        for _ in 0..<2 {
            points = []; used = step
            var y = step * 0.5, row = 0
            while y < Double(h) {
                var x = row % 2 == 0 ? step * 0.25 : step * 0.75
                while x < Double(w) { if data[Int(y) * w + Int(x)] > 110 { points.append(SIMD2(Float(x), Float(y))) }; x += step }
                y += step * 0.866; row += 1
            }
            step *= (Double(points.count) / Double(max(grains, 1))).squareRoot()
        }
        return (points, Double(w), Double(h), used)
    }
}
