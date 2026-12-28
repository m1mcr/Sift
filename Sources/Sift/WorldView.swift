import AppKit
import Metal
import QuartzCore
import SiftField
import SwiftUI

/// Everything the world needs to draw one scene.
struct Picture: Equatable {
    enum Kind: Equatable { case disk, mesh, list, layers }
    var kind = Kind.disk
    var spots: [Spot] = []
    /// The place that fills the view, as an index into the spots.
    var focus = 0
    /// Where the mesh hangs, from -1 at the top to 1 at the bottom.
    var line: Double?
    /// Places that stand out. When there are any, the rest step back.
    var lit: Set<String> = []
    var isSifting = false
}

struct WorldSurface: NSViewRepresentable {
    let world: World
    /// The renderer is built to one side, and this redraws once it's there.
    let isReady: Bool
    let scene: Picture
    let area: CGRect
    func makeNSView(context: Context) -> WorldView { let view = WorldView(); view.world = world; world.view = view; return view }
    func updateNSView(_ view: WorldView, context: Context) { view.show(scene, in: area) }
}

/// Draws tens of thousands of grains on the graphics chip. It draws only while something moves, and then stops completely.
final class WorldView: NSView, CALayerDelegate {
    private struct Grain { var from: SIMD2<Float>, to: SIMD2<Float>, r0: Float, r1: Float, c0: UInt32, c1: UInt32, leaf: UInt32, delay: Float }
    private struct Leaf { var shift = SIMD2<Float>(0, 0), light: Float = 1, ring: Float = 0 }
    private struct Eye { var scale = SIMD2<Float>(0, 0), offset = SIMD2<Float>(0, 0), size = SIMD2<Float>(0, 0), time: Float = 0, span: Float = 1, fall: Float = 0, sway: Float = 0, clock: Float = 0, rects: UInt32 = 0, pixels: Float = 2, line: Float = -1 }

    /// Shared by every window, and nil where the Mac can't do this. Then Sift shows its plain view.
    struct Kit: @unchecked Sendable { let device: MTLDevice, queue: MTLCommandQueue, grains: MTLRenderPipelineState, discs: MTLRenderPipelineState }
    private(set) static var kit: Kit?
    /// Building it takes a moment the first time, so that happens to one side while the window opens.
    static func prepare(_ done: @escaping @MainActor (Bool) -> Void) {
        Task.detached(priority: .userInitiated) { let made = make(); await MainActor.run { kit = made; done(made != nil) } }
    }
    nonisolated private static func make() -> Kit? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        func pipe(_ name: String) -> MTLRenderPipelineState? {
            let plan = MTLRenderPipelineDescriptor()
            plan.vertexFunction = library.makeFunction(name: name + "_v"); plan.fragmentFunction = library.makeFunction(name: name + "_f")
            let color = plan.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm; color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one; color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha; color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: plan)
        }
        guard let grains = pipe("grain"), let discs = pipe("disc") else { return nil }
        return Kit(device: device, queue: queue, grains: grains, discs: discs)
    }

    weak var world: World?
    private let metal = CAMetalLayer(), names = CALayer()
    private var link: CADisplayLink?
    private var scene = Picture(), area = CGRect.zero
    private var grains: [Grain] = [], buffer: MTLBuffer?
    private var leaves: [Leaf] = [], goal: [Float] = [], leafOf: [Int: Int] = [:]
    /// Positions are stored relative to the place in focus, so that zooming far in stays exact.
    private var base = (x: 0.0, y: 0.0, unit: 1.0)
    private var began = 0.0, span = 0.0, isFalling = false
    /// The middle of the view in the world, and points per unit.
    private var eye = (x: 0.0, y: 0.0, zoom: 1.0), aim: (x: Double, y: Double, zoom: Double)?
    private var labels: [String: (layer: CATextLayer, width: CGFloat, height: CGFloat, key: String)] = [:]
    private var rects: [SIMD4<Float>] = []
    private var dragged: (spot: Int, start: CGPoint, now: CGPoint)?, pressed: CGPoint?, lasso: [CGPoint] = [], hasPanned = false
    private let loop = CAShapeLayer()
    private var needsFrame = true
    /// Set by tests to record how long frames take: the gap between them, the work here, and the work on the graphics chip.
    var record: (([Double]) -> Void)?
    private var lastFrame = 0.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layerContentsRedrawPolicy = .never
        metal.allowsNextDrawableTimeout = true; metal.pixelFormat = .bgra8Unorm; metal.isOpaque = false; metal.framebufferOnly = true
        metal.maximumDrawableCount = 2; metal.delegate = self
        layer?.addSublayer(metal); layer?.addSublayer(names)
        loop.fillColor = NSColor.white.withAlphaComponent(0.08).cgColor; loop.strokeColor = NSColor(hex: 0xDCE8E6).cgColor; loop.lineWidth = 1.5
        names.addSublayer(loop)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick)); link.add(to: .main, forMode: .common); link.isPaused = true
        self.link = link
        NotificationCenter.default.addObserver(self, selector: #selector(wake), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(paceChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
        paceChanged(); addTracking(); wake()
    }
    /// Low Power Mode asks apps to do less, so the world moves at 30 frames a second there.
    @objc private func paceChanged() {
        DispatchQueue.main.async { [weak self] in
            let slow = ProcessInfo.processInfo.isLowPowerModeEnabled && self?.record == nil
            self?.link?.preferredFrameRateRange = slow ? CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30) : CAFrameRateRange(minimum: 48, maximum: 60, preferred: 60)
        }
    }
    func matchPace() { paceChanged() }
    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        metal.frame = bounds; metal.contentsScale = scale; names.frame = bounds; loop.frame = bounds
        metal.drawableSize = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
        CATransaction.commit()
        wake()
    }
    @objc private func wake() { needsFrame = true; if window?.occlusionState.contains(.visible) == true || record != nil { link?.isPaused = false } }

    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: Showing a scene

    func show(_ new: Picture, in rect: CGRect) {
        guard let kit = Self.kit else { return }
        if metal.device == nil { metal.device = kit.device }
        guard rect.width > 40, rect.height > 40, new != scene || rect != area else { return }
        let old = scene, oldArea = area, isFirst = area == .zero
        scene = new; area = rect
        if old.spots != new.spots || old.kind != new.kind { deal(from: old, isFirst: isFirst) }
        for (spot, leaf) in leafOf { goal[leaf] = light(spot) }
        // Go along with a change of place or size, but never fight someone who is zooming by hand.
        let moved = old.kind != new.kind || isFirst || rect != oldArea || (old.focus < old.spots.count && new.focus < new.spots.count && old.spots[old.focus].place.id != new.spots[new.focus].place.id)
        if moved, world?.isSteering != true { fly(to: new.focus, at: isFirst || rect.size != oldArea.size && old.kind == new.kind && window?.inLiveResize == true) }
        wake()
    }

    private func light(_ spot: Int) -> Float {
        guard !scene.lit.isEmpty else {
            // Deep in one place, its neighbours fade back.
            guard scene.kind == .disk, scene.focus > 0 else { return 1 }
            var step: Int? = spot
            while let at = step { if at == scene.focus { return 1 }; step = scene.spots[at].parent }
            return 0.26
        }
        var step: Int? = spot
        while let at = step { if scene.lit.contains(scene.spots[at].place.id) { return 1.12 }; step = scene.spots[at].parent }
        return 0.5
    }

    private func home(for index: Int) -> (x: Double, y: Double, zoom: Double) {
        let fit = Double(area.height) / 2
        guard scene.kind == .disk || scene.kind == .list, index > 0, index < scene.spots.count else { return (0, 0, fit) }
        let spot = scene.spots[index]
        let limit = Double(min(area.width, area.height)) / 2 / spot.radius
        return spot.grains > 0 ? (spot.x, spot.y, limit * 0.97) : (spot.x, spot.y - spot.radius * WorldLayout.inner.lift, limit / WorldLayout.inner.reach * 0.98)
    }
    func fly(to index: Int, at once: Bool = false) {
        let end = home(for: index); steersAfter = false
        if once || isStill || eye.zoom <= 1 { eye = end; aim = nil } else { aim = end }
        wake()
    }

    private static func pack(_ hex: UInt32, _ light: Double) -> UInt32 {
        func part(_ shift: UInt32) -> UInt32 { UInt32(min(max(Double(hex >> shift & 255) * light, 0), 255)) }
        return part(16) | part(8) << 8 | part(0) << 16 | 255 << 24
    }
    private static func color(_ tone: Place.Tone) -> UInt32 {
        switch tone { case .go, .gone: 0xD2E34C; case .pale: 0xDCE8E6; case .mid: 0x8DBAB8; case .dim: 0x4F878C; case .hole: 0x6BA0A3 }
    }

    /// Gives every spot its grains. They come from the same thing in the last scene, or from whatever held it, so nothing pops into place.
    private func deal(from old: Picture, isFirst: Bool) {
        let now = CACurrentMediaTime(), was = base, oldGrains = grains, elapsed = Float(now - began)
        let focus = scene.focus < scene.spots.count && scene.kind == .disk ? scene.spots[scene.focus] : nil
        base = focus.map { ($0.depth == 0 ? 0 : $0.x, $0.depth == 0 ? 0 : $0.y, $0.depth == 0 ? 1 : $0.radius) } ?? (0, 0, 1)
        let oldLeaves = leafOf
        leafOf = [:]; leaves = []; goal = []
        func seen(_ grain: Grain) -> (SIMD2<Float>, Float) {
            let t = progress(elapsed, grain.delay), p = grain.from + (grain.to - grain.from) * t, k = Float(was.unit / base.unit)
            return (SIMD2(Float((Double(p.x) * was.unit + was.x - base.x) / base.unit), Float((Double(p.y) * was.unit + was.y - base.y) / base.unit)), (grain.r0 + (grain.r1 - grain.r0) * min(t, 1)) * k)
        }
        // Which old grains belonged to what, by name, including everything around them.
        var held: [String: [Int]] = [:], kept: [String: Spot] = [:]
        if !oldGrains.isEmpty {
            var byLeaf = [[Int]](repeating: [], count: oldLeaves.count)
            for (i, grain) in oldGrains.enumerated() { byLeaf[Int(grain.leaf)].append(i) }
            for (spot, leaf) in oldLeaves {
                kept[old.spots[spot].place.id] = old.spots[spot]
                if let path = old.spots[spot].place.origin ?? old.spots[spot].place.path { held["@" + path, default: []] += byLeaf[leaf] }
                var step: Int? = spot
                while let at = step { if at > 0 || old.kind != .disk { held[old.spots[at].place.id, default: []] += byLeaf[leaf] }; step = old.spots[at].parent }
            }
        }
        let sameWorld = old.kind == scene.kind && scene.kind == .disk
        var next: [Grain] = []; next.reserveCapacity(scene.spots.reduce(0) { $0 + $1.grains })
        var noise = SystemRandomNumberGenerator()
        let still = isStill
        var hasMoved = false
        for (index, spot) in scene.spots.enumerated() where spot.grains > 0 {
            let leaf = leaves.count, n = spot.grains, id = spot.place.id
            leafOf[index] = leaf
            leaves.append(Leaf(ring: spot.place.tone == .hole || spot.place.tone == .gone ? 1 : 0)); goal.append(1)
            // The nearest thing that was there before: itself, or whatever it was part of.
            var source = held[id], isSame = kept[id].map { sameWorld && abs($0.x - spot.x) < 1e-9 && abs($0.radius - spot.radius) < 1e-9 } ?? false, isInside = false
            // Something that moved keeps its own grains, so they really do travel to the Trash and back.
            if source == nil, let path = spot.place.origin ?? spot.place.path, let same = held["@" + path] { source = same; hasMoved = hasMoved || sameWorld && spot.place.origin != nil }
            if source == nil {
                var step = spot.parent
                while let at = step, source == nil { source = held[scene.spots[at].place.id]; if source != nil, sameWorld { isInside = true }; step = scene.spots[at].parent }
            }
            if source?.isEmpty == true { source = nil }
            if spot.box != nil { isSame = isSame && spot.depth > 0 }
            let ink = Self.color(spot.place.tone), cx = (spot.x - base.x) / base.unit, cy = (spot.y - base.y) / base.unit, reach = spot.radius / base.unit * 0.93
            var columns = 1, rows = 1, cell = 0.0
            if let box = spot.box { rows = max(1, Int((Double(n) * box.height / max(box.width, 1e-6)).squareRoot().rounded())); columns = (n + rows - 1) / rows; cell = min(box.width / Double(columns), box.height / Double(rows)) / base.unit }
            let size = spot.box == nil ? reach / Double(n).squareRoot() * 0.80 : cell * 0.47
            for i in 0..<n {
                let x: Double, y: Double, mound: Double
                if let box = spot.box {
                    let c = i / rows, r = i % rows
                    x = cx + (-0.5 + (Double(c) + 0.5) / Double(columns)) * box.width / base.unit; y = cy + (-0.5 + (Double(r) + 0.5 + (c % 2 == 0 ? 0.12 : -0.12)) / Double(rows)) * box.height / base.unit
                    mound = 0.55
                } else {
                    let out = ((Double(i) + 0.5) / Double(n)).squareRoot(), turn = Double(i) * 2.399963229728653
                    x = cx + cos(turn) * reach * out; y = cy + sin(turn) * reach * out
                    // A pile is highest in the middle, and lit from the upper left.
                    mound = (1 - out * out).squareRoot() * 0.55 + 0.40 * (-cos(turn) - sin(turn)) * out * 0.75
                }
                // No two grains are quite alike, or a pile would look woven rather than poured.
                let speck = Double.random(in: -1...1, using: &noise), nudge = Double.random(in: -1...1, using: &noise) * size * 0.34, nudge2 = Double.random(in: -1...1, using: &noise) * size * 0.34
                let paint = Self.pack(ink, 0.84 + 0.40 * mound + 0.10 * speck), to = SIMD2(Float(x + nudge), Float(y + nudge2)), r1 = Float(size * (0.90 + 0.13 * speck + 0.08 * mound))
                var grain = Grain(from: to, to: to, r0: r1, r1: r1, c0: paint, c1: paint, leaf: UInt32(leaf), delay: 0)
                if still { next.append(grain); continue }
                if isSame { grain.r0 = r1 * 0.6 }
                else if isInside {
                    // Opening a place: its grains draw together into what is inside it.
                    grain.from = SIMD2(Float(cx + (x - cx) * 1.35), Float(cy + (y - cy) * 1.35)); grain.r0 = r1 * 0.7; grain.delay = Float(i % 7) * 0.02
                } else if let source {
                    let one = oldGrains[source[Int(Double(i) / Double(n) * Double(source.count))]], at = seen(one)
                    grain.from = at.0; grain.r0 = at.1; grain.c0 = one.c1; grain.delay = Float(Double(i) / Double(n)) * 0.12
                } else if !oldGrains.isEmpty {
                    let one = oldGrains[(i &* 7919 &+ index &* 104_729) % oldGrains.count], at = seen(one)
                    grain.from = at.0; grain.r0 = at.1; grain.c0 = one.c1; grain.delay = Float(i % 11) * 0.012
                } else {
                    // The first look: the disk pours in.
                    grain.from = SIMD2(Float(x + speck * 0.18), Float(-2.2 - Double(i % 97) / 97 * 0.9)); grain.delay = Float((y + 1) / 2 * -0.35 + 0.4 + Double(index % 9) * 0.05 + abs(speck) * 0.25)
                }
                next.append(grain)
            }
        }
        grains = next
        isFalling = isFirst || scene.kind == .mesh && old.kind == .mesh
        began = now; span = still ? 0 : isFirst ? 0.85 : isFalling ? 0.55 : hasMoved ? 1.0 : 0.6
        buffer = grains.isEmpty ? nil : Self.kit?.device.makeBuffer(bytes: grains, length: MemoryLayout<Grain>.stride * grains.count, options: .storageModeShared)
        for i in leaves.indices { leaves[i].light = 1 }
    }

    /// The same curve as in the shader.
    private func progress(_ elapsed: Float, _ delay: Float) -> Float {
        guard span > 0 else { return 1 }
        let t = min(max((elapsed - delay) / Float(span), 0), 1)
        if isFalling { return t < 0.72 ? (t / 0.72) * (t / 0.72) : 1 - 0.045 * sin((t - 0.72) / 0.28 * .pi) }
        return 1 - pow(1 - t, 3)
    }
    private var isTravelling: Bool { CACurrentMediaTime() - began < span + 0.75 }

    // MARK: Drawing

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), gap = lastFrame > 0 ? min(now - lastFrame, 0.1) : 1 / 60
        guard window?.occlusionState.contains(.visible) == true || record != nil else { link.isPaused = true; return }
        var moves = isTravelling || scene.isSifting && !isStill || dragged != nil
        if let end = aim {
            // Zoom closes in evenly, so a long dive and a short one feel the same.
            let k = 1 - exp(-gap * 8.5), z = eye.zoom * pow(end.zoom / eye.zoom, k), left = (1 / z - 1 / end.zoom) / (1 / eye.zoom - 1 / end.zoom), part = left.isFinite && abs(end.zoom / eye.zoom - 1) > 0.01 ? 1 - left : k
            eye = (eye.x + (end.x - eye.x) * part, eye.y + (end.y - eye.y) * part, z)
            if abs(end.zoom / eye.zoom - 1) < 0.0008, hypot(end.x - eye.x, end.y - eye.y) * eye.zoom < 0.3 { eye = end; aim = nil; if steersAfter { steersAfter = false; steer() } }
            moves = true
        }
        for i in leaves.indices where leaves[i].light != goal[i] {
            let step = goal[i] - leaves[i].light
            leaves[i].light = abs(step) < 0.01 || isStill ? goal[i] : leaves[i].light + step * Float(1 - exp(-gap * 16)); moves = true
        }
        // Never queue up behind a busy graphics chip: waiting for it would freeze the window.
        guard waiting < 2 else { return }
        guard moves || needsFrame else { link.isPaused = true; lastFrame = 0; return }
        needsFrame = false
        let work = CACurrentMediaTime()
        placeLabels()
        guard let drawable = metal.nextDrawable(), let commands = draw(into: drawable.texture, now) else { return }
        if let record {
            let shown = lastFrame > 0 ? (now - lastFrame) * 1000 : 0, cpu = (CACurrentMediaTime() - work) * 1000
            commands.addCompletedHandler { done in let gpu = (done.gpuEndTime - done.gpuStartTime) * 1000; DispatchQueue.main.async { record([shown, cpu, gpu]) } }
        }
        waiting += 1
        commands.addCompletedHandler { [weak self] done in
            let failed = done.status == .error
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finished(failed) } }
        }
        commands.present(drawable); commands.commit()
        lastFrame = now
    }

    private var waiting = 0, failures = 0
    /// One bad frame can happen. If they keep failing, the plain view takes over.
    private func finished(_ failed: Bool) {
        waiting = max(waiting - 1, 0); failures = failed ? failures + 1 : 0
        if failures >= 5 { failures = 0; link?.isPaused = true; world?.giveUp() } else if failed { wake() }
    }

    /// Metal takes at most 4 KB this way.
    private static let mostRects = 250

    private func draw(into texture: MTLTexture, _ now: Double) -> MTLCommandBuffer? {
        guard let kit = Self.kit, let commands = kit.queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store; pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let w = Double(bounds.width), h = Double(bounds.height)
        var view = Eye()
        view.scale = SIMD2(Float(base.unit * eye.zoom), Float(base.unit * eye.zoom))
        view.offset = SIMD2(Float(Double(area.midX) + (base.x - eye.x) * eye.zoom), Float(Double(area.midY) + (base.y - eye.y) * eye.zoom))
        view.size = SIMD2(Float(w), Float(h)); view.time = Float(now - began); view.span = Float(span); view.fall = isFalling ? 1 : 0
        view.sway = scene.isSifting && !isStill ? 1 : 0; view.clock = Float(now.truncatingRemainder(dividingBy: 1000)); view.pixels = Float(texture.width) / Float(max(w, 1))
        view.rects = UInt32(min(rects.count, Self.mostRects))
        if let line = scene.line { view.line = Float(screen(0, line).y) }
        // Soft ground under each pile, so that it sits on something.
        var ground: [SIMD4<Float>] = []
        for (index, spot) in scene.spots.enumerated() where spot.box == nil {
            let at = screen(spot.x, spot.y), r = spot.radius * eye.zoom
            guard r > 7, at.x + r > 0, at.x - r < w, at.y + r > 0, at.y - r < h, ground.count < 256 else { continue }
            let shift = leafOf[index].map { leaves[$0].shift } ?? .zero
            ground.append(SIMD4(Float(at.x) + shift.x, Float(at.y) + shift.y, Float(r), spot.grains > 0 ? 0.34 : 0.15))
        }
        if !ground.isEmpty {
            encoder.setRenderPipelineState(kit.discs)
            encoder.setVertexBytes(ground, length: 16 * ground.count, index: 0); encoder.setVertexBytes(&view, length: MemoryLayout<Eye>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: ground.count)
        }
        // Layers scroll, so they stop at the edge of their own space.
        if scene.kind == .layers {
            let k = Double(view.pixels), left = min(max(Int(Double(area.minX - 4) * k), 0), texture.width - 1), top = min(max(Int(Double(area.minY) * k), 0), texture.height - 1)
            encoder.setScissorRect(MTLScissorRect(x: left, y: top, width: max(min(Int(Double(area.width + 8) * k), texture.width - left), 1), height: max(min(Int(Double(area.height) * k), texture.height - top), 1)))
        }
        if let buffer, !leaves.isEmpty, let states = kit.device.makeBuffer(bytes: leaves, length: MemoryLayout<Leaf>.stride * leaves.count, options: .storageModeShared) {
            encoder.setRenderPipelineState(kit.grains)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0); encoder.setVertexBytes(&view, length: MemoryLayout<Eye>.stride, index: 1); encoder.setVertexBuffer(states, offset: 0, index: 2)
            let clear = rects.isEmpty ? [SIMD4<Float>(0, 0, 0, 0)] : Array(rects.prefix(Self.mostRects))
            encoder.setVertexBytes(clear, length: 16 * clear.count, index: 3)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: grains.count)
        }
        encoder.endEncoding()
        return commands
    }

    /// Only used when something takes a picture of the window, since that can't see what the graphics chip draws.
    override func draw(_ dirty: NSRect) {
        guard let kit = Self.kit, NSGraphicsContext.current != nil else { return }
        placeLabels()
        let width = Int(bounds.width * 2), height = Int(bounds.height * 2), plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: max(width, 1), height: max(height, 1), mipmapped: false)
        plan.usage = [.renderTarget]; plan.storageMode = .shared
        guard let texture = kit.device.makeTexture(descriptor: plan), let commands = draw(into: texture, CACurrentMediaTime()) else { return }
        commands.commit(); commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        NSImage(cgImage: image, size: bounds.size).draw(in: bounds)
    }

    private func screen(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: Double(area.midX) + (x - eye.x) * eye.zoom, y: Double(area.midY) + (y - eye.y) * eye.zoom) }
    private func place(_ point: CGPoint) -> (x: Double, y: Double) { (eye.x + Double(point.x - area.midX) / eye.zoom, eye.y + Double(point.y - area.midY) / eye.zoom) }

    // MARK: Names

    /// Names appear once there is room to read them, and the grains part around them.
    private func placeLabels() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        rects = []
        var used = Set<String>()
        let limit = Double(min(area.width, area.height)), isMoving = CACurrentMediaTime() - began < span * 0.55 && !isStill
        func isOpenedUp(_ index: Int) -> Bool { let spot = scene.spots[index]; return spot.grains == 0 && (spot.depth == 0 || spot.radius * eye.zoom * 2 > limit * 0.82) }
        for (index, spot) in scene.spots.enumerated() where rects.count < 40 && !isMoving {
            if scene.kind != .layers {
                guard spot.depth > 0 || scene.kind != .disk && scene.kind != .list, !isOpenedUp(index) else { continue }
                if let parent = spot.parent, !isOpenedUp(parent) { continue }
            } else if spot.depth == 0 { layerTitle(spot, &used); continue }
            let at = screen(spot.x, spot.y), r = spot.radius * eye.zoom
            let shift = leafOf[index].map { leaves[$0].shift } ?? .zero
            let half = spot.box.map { (width: $0.width * eye.zoom / 2, height: $0.height * eye.zoom / 2) } ?? (width: r * 0.9, height: r)
            guard half.width > 27, half.height > (spot.box == nil ? 27 : 13), at.x + half.width > 0, at.x - half.width < bounds.width, at.y > -20, at.y < bounds.height + 20, scene.kind != .layers || at.y > area.minY + 8 && at.y < area.maxY - 8 else { continue }
            let big = spot.depth == 1 && scene.kind == .disk ? min(max(r * 0.17, 12), 26) : min(max(r * 0.14, 11), 18), room = CGFloat(half.width * 2 - 10)
            guard let label = label(spot, spot.grains == 0 ? min(big.rounded(), 15) : big.rounded(), spot.grains == 0 ? max(CGFloat(r * 1.5), 84) : room, isShort: spot.box != nil && half.height < 24) else { continue }
            if scene.kind == .disk, scene.focus > 0, let leaf = leafOf[index], goal[leaf] < 0.3 { continue }
            // Over a pile, or below what a place holds.
            let low = spot.grains == 0 ? r * 0.79 : 0
            let middle = CGPoint(x: at.x + CGFloat(shift.x), y: at.y + CGFloat(shift.y) + low)
            label.layer.frame = CGRect(x: middle.x - label.width / 2, y: middle.y - label.height / 2, width: label.width, height: label.height)
            label.layer.isHidden = false; used.insert(spot.place.id)
            if spot.grains > 0 { rects.append(SIMD4(Float(middle.x), Float(middle.y), Float(label.width / 2), Float(label.height / 2))) }
        }
        for (id, label) in labels where !used.contains(id) { label.layer.isHidden = true }
        if labels.count > 300 { for (id, label) in labels where !used.contains(id) { label.layer.removeFromSuperlayer(); labels[id] = nil } }
    }

    private func layerTitle(_ spot: Spot, _ used: inout Set<String>) {
        guard let box = spot.box, let label = label(spot, 13, area.width - 20, isShort: true) else { return }
        let at = screen(spot.x - box.width / 2, spot.y - box.height / 2)
        guard at.y > area.minY + 14, at.y < area.maxY else { return }
        label.layer.frame = CGRect(x: at.x + 2, y: at.y - label.height - 2, width: label.width, height: label.height)
        label.layer.isHidden = false; used.insert(spot.place.id)
    }

    private func label(_ spot: Spot, _ size: CGFloat, _ room: CGFloat, isShort: Bool) -> (layer: CATextLayer, width: CGFloat, height: CGFloat, key: String)? {
        let id = spot.place.id, key = "\(size)/\(Int(room / 6))/\(isShort)/\(spot.place.size)/\(spot.place.name)"
        if let known = labels[id], known.key == key { return known }
        let line = NSMutableParagraphStyle(); line.alignment = isShort && spot.depth == 0 ? .left : .center; line.lineBreakMode = .byTruncatingMiddle
        let isGo = spot.place.tone == .go || spot.place.tone == .gone
        let nameFont = NSFont.systemFont(ofSize: size, weight: .semibold)
        var name = spot.place.name
        if !(isShort && spot.depth == 0) {
            func wide(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: nameFont]).width }
            var keep = name.count
            while wide(name) > room, keep > 3 { keep -= 1; name = spot.place.name.prefix(keep).trimmingCharacters(in: .whitespaces) + "…" }
            // A stub says less than nothing. Pointing at it gives the whole name.
            if name != spot.place.name, keep < 6 { return nil }
        }
        let text = NSMutableAttributedString(string: name, attributes: [.font: nameFont, .foregroundColor: NSColor.white, .paragraphStyle: line])
        text.append(NSAttributedString(string: (isShort ? "  " : "\n") + bytes(spot.place.size), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: max(size * 0.86, 10.5), weight: .medium), .foregroundColor: isGo ? NSColor(hex: 0xD2E34C) : NSColor(hex: 0xC4DAD8), .paragraphStyle: line]))
        let want = text.boundingRect(with: NSSize(width: 4000, height: 400), options: .usesLineFragmentOrigin).size
        let sizeWidth = (text.string as NSString).components(separatedBy: "\n").last.map { NSAttributedString(string: $0, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: max(size * 0.86, 10.5), weight: .medium)]).size().width } ?? 0
        guard isShort || sizeWidth < room else { return nil }
        let width = ceil(want.width) + 3, layer = labels[id]?.layer ?? CATextLayer()
        layer.string = text; layer.contentsScale = window?.backingScaleFactor ?? 2; layer.isWrapped = false; layer.alignmentMode = isShort && spot.depth == 0 ? .left : .center
        if layer.superlayer == nil { names.addSublayer(layer) }
        let made = (layer: layer, width: width, height: ceil(want.height) + 1, key: key)
        labels[id] = made
        return made
    }

    // MARK: Hands

    private func addTracking() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    /// The smallest thing under the pointer that has been opened up far enough to see.
    func spot(at point: CGPoint) -> Int? {
        guard area.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        let at = place(point)
        var found: Int?
        for (index, spot) in scene.spots.enumerated() where spot.depth > 0 || scene.kind == .layers {
            if let parent = spot.parent, scene.spots[parent].depth > 0, found != parent { continue }
            if spot.contains(at.x, at.y), spot.radius * eye.zoom > 1.5 { found = index }
        }
        // Stop at the level whose name is showing.
        while let index = found, let parent = scene.spots[index].parent, scene.spots[parent].depth > 0, scene.spots[parent].radius * eye.zoom * 2 <= Double(min(area.width, area.height)) * 0.82, scene.kind == .disk || scene.kind == .list { found = parent }
        return found
    }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) { world?.point(at: spot(at: point(event)).map { scene.spots[$0].place }) }
    override func mouseExited(with event: NSEvent) { world?.point(at: nil) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let at = point(event)
        pressed = at; hasPanned = false; lasso = []
        if scene.kind == .mesh, let index = spot(at: at) { dragged = (index, at, at) }
        else if event.modifierFlags.contains(.shift), scene.kind == .disk { lasso = [at] }
    }
    override func mouseDragged(with event: NSEvent) {
        let at = point(event)
        guard let start = pressed, hasPanned || hypot(at.x - start.x, at.y - start.y) > 3 else { return }
        hasPanned = true
        if let held = dragged, let leaf = leafOf[held.spot] {
            let line = screen(0, scene.line ?? 0).y, was = held.now.y > line
            dragged?.now = at
            leaves[leaf].shift = SIMD2(Float(at.x - held.start.x), Float(at.y - held.start.y))
            // A tap under the finger as it goes through the mesh.
            if (at.y > line) != was { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        } else if !lasso.isEmpty {
            lasso.append(at)
            let path = CGMutablePath(); path.addLines(between: lasso); path.closeSubpath(); loop.path = path
        } else if scene.kind != .mesh {
            eye.x -= Double(event.deltaX) / eye.zoom; if scene.kind != .layers { eye.y -= Double(event.deltaY) / eye.zoom } else { scroll(Double(event.deltaY)) }
            aim = nil; steer()
        }
        wake()
    }
    override func mouseUp(with event: NSEvent) {
        let at = point(event)
        defer { pressed = nil; dragged = nil; lasso = []; loop.path = nil; wake() }
        if let held = dragged, hasPanned {
            if let leaf = leafOf[held.spot] { bake(leaf) }
            let line = screen(0, scene.line ?? 0).y, started = held.start.y > line, ended = at.y > line
            if started != ended { world?.dropped(scene.spots[held.spot].place, passes: ended) } else { settle() }
            return
        }
        if lasso.count > 2 {
            let path = CGMutablePath(); path.addLines(between: lasso); path.closeSubpath()
            world?.gather(scene.spots.indices.filter { index in
                let spot = scene.spots[index], middle = screen(spot.x, spot.y)
                return spot.depth > 0 && path.contains(middle) && self.spot(at: middle) == index
            }.map { scene.spots[$0].place })
            return
        }
        guard !hasPanned else { return }
        world?.clicked(spot(at: at).map { scene.spots[$0].place }, adds: event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command), twice: event.clickCount > 1)
    }
    /// Turns a drag into where the grains now are, so whatever happens next starts from there.
    private func bake(_ leaf: Int) {
        let shift = leaves[leaf].shift / Float(eye.zoom * base.unit)
        for i in grains.indices where grains[i].leaf == UInt32(leaf) { grains[i].from += shift; grains[i].to += shift }
        leaves[leaf].shift = .zero
        buffer = Self.kit?.device.makeBuffer(bytes: grains, length: MemoryLayout<Grain>.stride * grains.count, options: .storageModeShared)
    }
    /// Lets grains fall back to where they belong.
    func settle() { guard !scene.spots.isEmpty else { return }; deal(from: scene, isFirst: false); for (spot, leaf) in leafOf { goal[leaf] = light(spot) }; wake() }

    override func scrollWheel(with event: NSEvent) {
        guard area.contains(point(event)) else { return }
        if scene.kind == .layers { scroll(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 12)); return }
        zoom(by: exp(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.006 : 0.09)), around: point(event))
    }
    override func magnify(with event: NSEvent) { zoom(by: 1 + Double(event.magnification), around: point(event)) }

    /// The zoom buttons and keys: one smooth step.
    func step(_ factor: Double) {
        guard scene.kind == .disk else { return }
        let from = aim ?? eye, fit = Double(area.height) / 2, smallest = scene.spots.map(\.radius).min() ?? 1, zoom = min(max(from.zoom * factor, fit), fit / smallest)
        // Going out, the middle of the disk comes back into view.
        let part = factor < 1 ? min(max((zoom - fit) / max(from.zoom - fit, 0.001), 0), 1) : 1
        aim = (from.x * part, from.y * part, zoom); steersAfter = true
        if isStill { eye = aim!; aim = nil; steer() }
        wake()
    }
    private var steersAfter = false

    private func scroll(_ by: Double) {
        let bottom = scene.spots.map { $0.y + ($0.box?.height ?? 0) / 2 }.max() ?? 1
        eye.y = min(max(eye.y - by / eye.zoom, 0), max(bottom - 0.9, 0)); aim = nil; wake()
    }
    func zoom(by factor: Double, around point: CGPoint) {
        guard scene.kind == .disk, factor.isFinite, factor > 0 else { return }
        let fit = Double(area.height) / 2, before = place(point), from = aim ?? eye
        if aim != nil { eye = from; aim = nil }
        let smallest = scene.spots.map(\.radius).min() ?? 1
        eye.zoom = min(max(eye.zoom * factor, fit * 0.9), Double(area.height) / 2 / smallest)
        let after = place(point)
        eye.x += before.x - after.x; eye.y += before.y - after.y
        steer(); wake()
    }
    /// Works out which place the view is now in, and keeps the world from drifting out of sight.
    private func steer() {
        guard scene.kind == .disk, let root = scene.spots.first?.box else { return }
        eye.x = min(max(eye.x, -root.width / 2), root.width / 2); eye.y = min(max(eye.y, -1), 1)
        var focus = 0
        let limit = Double(min(area.width, area.height))
        for (index, spot) in scene.spots.enumerated() where spot.depth > 0 && (spot.place.opens || !spot.place.children.isEmpty) && spot.parent == focus {
            if spot.radius * eye.zoom * 2 > limit * 0.9, spot.contains(eye.x, eye.y) { focus = index }
        }
        world?.steered(to: scene.spots[focus].place)
    }

    nonisolated private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Grain { packed_float2 from; packed_float2 to; float r0, r1; uint c0, c1; uint leaf; float delay; };
    struct Leaf { float2 shift; float light; float ring; };
    struct Eye { float2 scale, offset, size; float time, span, fall, sway, clock; uint rects; float pixels, line; };
    struct Out { float4 at [[position]]; float2 uv; float4 color; float ring; float px; };
    static float4 place(float2 p, float2 size) { return float4(p.x / size.x * 2 - 1, 1 - p.y / size.y * 2, 0, 1); }

    vertex Out grain_v(uint v [[vertex_id]], uint i [[instance_id]], const device Grain *grains [[buffer(0)]], constant Eye &eye [[buffer(1)]], const device Leaf *leaves [[buffer(2)]], constant float4 *rects [[buffer(3)]]) {
      const device Grain &g = grains[i]; Leaf leaf = leaves[g.leaf];
      float t = eye.span > 0 ? clamp((eye.time - g.delay) / eye.span, 0.0, 1.0) : 1.0;
      float k = eye.fall > 0 ? (t < 0.72 ? (t / 0.72) * (t / 0.72) : 1 - 0.045 * sin((t - 0.72) / 0.28 * M_PI_F)) : 1 - pow(1 - t, 3);
      float2 p = mix(float2(g.from), float2(g.to), k) * eye.scale + eye.offset + leaf.shift;
      float r = mix(g.r0, g.r1, min(k, 1.0f)) * eye.scale.x;
      if (eye.sway > 0) { float a = float(i % 613) * 1.7; p += float2(sin(eye.clock * 5.1 + a), cos(eye.clock * 4.3 + a * 1.3)) * min(3.2f, r * 1.1f + 0.6f); }
      float show = 1;
      for (uint n = 0; n < eye.rects; n++) {
        float4 box = rects[n]; float round = min(box.z, box.w); float2 d = abs(p - box.xy) - box.zw + round; float away = length(max(d, 0.0f)) + min(max(d.x, d.y), 0.0f) - round;
        show = min(show, smoothstep(1.0f, 13.0f, away));
      }
      // Never thinner than a pixel. It gets fainter instead.
      float px = r * eye.pixels, thin = clamp(px / 0.7f, 0.0f, 1.0f); r = max(r, 0.7f / eye.pixels);
      Out o; float2 uv = float2(v & 1, v >> 1) * 2 - 1;
      bool gone = p.x + r < 0 || p.x - r > eye.size.x || p.y + r < 0 || p.y - r > eye.size.y || show <= 0.01;
      o.at = gone ? float4(2, 2, 2, 1) : place(p + uv * r, eye.size); o.uv = uv; o.px = r * eye.pixels; o.ring = leaf.ring;
      float4 c = mix(unpack_unorm4x8_to_float(g.c0), unpack_unorm4x8_to_float(g.c1), min(k, 1.0f));
      o.color = float4(min(c.rgb * min(leaf.light, 1.12f), 1.0f), show * thin * (leaf.light < 0.99 ? 0.35 + 0.65 * leaf.light : 1)); return o;
    }
    fragment float4 grain_f(Out in [[stage_in]]) {
      float r = length(in.uv), soft = 1.2 / max(in.px, 1.0f), a = 1 - smoothstep(1 - soft, 1.0f, r);
      if (a <= 0) discard_fragment();
      float3 c = in.color.rgb;
      if (in.px > 2.2) {
        if (in.ring > 0) { float w = max(0.26f, 1.3f / in.px); a *= mix(0.07f, 1.0f, smoothstep(1 - w - soft, 1 - w, r)); }
        else {
          // Close up, each grain is a pebble: light from the upper left and a darker lower edge.
          float z = sqrt(max(0.0f, 1 - r * r)), near = smoothstep(2.2f, 9.0f, in.px), lit = dot(float3(in.uv, z), normalize(float3(-0.45, -0.62, 0.65)));
          c *= mix(1.0f, 0.62f + 0.46f * max(lit, 0.0f), near); c += near * 0.16f * pow(max(lit, 0.0f), 14.0f);
        }
      } else if (in.ring > 0) a *= 0.55;
      a *= in.color.a; return float4(c * a, a);
    }
    struct Shade { float4 at [[position]]; float2 uv; float dark; };
    vertex Shade disc_v(uint v [[vertex_id]], uint i [[instance_id]], constant float4 *discs [[buffer(0)]], constant Eye &eye [[buffer(1)]]) {
      float2 uv = float2(v & 1, v >> 1) * 2 - 1; float4 d = discs[i]; Shade o; o.uv = uv * 1.16; o.dark = d.w;
      o.at = place(d.xy + float2(0.02, 0.045) * d.z + uv * d.z * 1.16, eye.size); return o;
    }
    fragment float4 disc_f(Shade in [[stage_in]]) { float a = in.dark * (1 - smoothstep(0.80f, 1.16f, length(in.uv))); return float4(float3(0.008, 0.05, 0.06) * a, a); }
    """
}
