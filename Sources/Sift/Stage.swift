import AppKit
import Metal
import QuartzCore
import SiftField

/// What a screen wants the grains to be.
struct Tableau: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case figure, bars, rows, disk, sieve, one, list, layers, rest }
    var kind = Kind.rest
    /// Changes whenever anything in the shape does. The shape itself is worked out to one side.
    var key = ""
    var spots: [Spot] = []
    /// The place that fills the view, as an index into the spots.
    var focus = 0
    /// Where the sieve hangs, from -1 at the top to 1 at the bottom.
    var line: Double?
    /// What one grain stands for, or 0 to work it out.
    var scale: Int64 = 0
    /// Drawn as text made of grains, by spot.
    var words: [Int: Words] = [:]
    struct Words: Equatable, Sendable { let text: String; let grains: Int }
    static func == (a: Tableau, b: Tableau) -> Bool { a.kind == b.kind && a.key == b.key && a.focus == b.focus && a.line == b.line && a.words == b.words }
}

/// How hard the grains may work.
enum Pace: Equatable, Sendable { case full, light }

/// Draws the grains on a thread of its own, so nothing the rest of the app does can hold them up.
/// Every grain is on a spring worked out by the graphics chip: a new shape only moves the ends of the springs, so any movement
/// can be interrupted, reversed or caught by hand. Once everything is still, nothing runs at all.
final class Stage: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    // MARK: The graphics chip

    struct Kit: @unchecked Sendable { let device: MTLDevice, queue: MTLCommandQueue, move: MTLComputePipelineState, carry: MTLComputePipelineState, grains: MTLRenderPipelineState, discs: MTLRenderPipelineState, names: MTLRenderPipelineState }
    /// Compiling the shaders takes a moment, so it starts before the window opens. Nil where the Mac can't do this, and then Sift shows its plain view.
    static let kit: Kit? = make()
    private static func make() -> Kit? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        func draw(_ name: String) -> MTLRenderPipelineState? {
            let plan = MTLRenderPipelineDescriptor()
            plan.vertexFunction = library.makeFunction(name: name + "_v"); plan.fragmentFunction = library.makeFunction(name: name + "_f")
            guard let color = plan.colorAttachments[0] else { return nil }
            color.pixelFormat = .bgra8Unorm; color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one; color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha; color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: plan)
        }
        func work(_ name: String) -> MTLComputePipelineState? { library.makeFunction(name: name).flatMap { try? device.makeComputePipelineState(function: $0) } }
        guard let move = work("move"), let carry = work("carry"), let grains = draw("grain"), let discs = draw("disc"), let names = draw("name") else { return nil }
        return Kit(device: device, queue: queue, move: move, carry: carry, grains: grains, discs: discs, names: names)
    }

    private struct Goal { var x: Float, y: Float, r: Float, color: UInt32, pile: UInt32, wait: Float }
    private struct Leaf { var shift = SIMD2<Float>(0, 0), light: Float = 1, ring: Float = 0 }
    private struct Eye {
        var scale: Float = 1, pixels: Float = 2, offset = SIMD2<Float>(0, 0), size = SIMD2<Float>(1, 1)
        var step: Float = 0, time: Float = 0, clock: Float = 0, sway: Float = 0, fall: Float = 0, snap: Float = 0, rects: UInt32 = 0, count: UInt32 = 0
        var carryScale: Float = 1, carryRadius: Float = 1, carryShift = SIMD2<Float>(0, 0), fresh: Float = 0, pad: Float = 0
    }
    private static let stateStride = 48

    let layer = CAMetalLayer()
    private let kit: Kit
    /// Called on the main thread when the graphics chip keeps failing.
    var failed: (@Sendable () -> Void)?
    /// Called, on the drawing thread, with the place a hand has zoomed into.
    var steered: (@Sendable (String) -> Void)?

    init?(kit: Kit? = Stage.kit) {
        guard let kit else { return nil }
        self.kit = kit
        super.init()
        layer.device = kit.device; layer.pixelFormat = .bgra8Unorm; layer.isOpaque = false; layer.framebufferOnly = true; layer.maximumDrawableCount = 3
        letters = Letters(kit.device)
        let started = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            self?.loop = CFRunLoopGetCurrent()
            RunLoop.current.add(Port(), forMode: .common)
            started.signal()
            while autoreleasepool(invoking: { self?.isOver == false }) { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
        }
        thread.name = "Grains"; thread.qualityOfService = .userInteractive; thread.stackSize = 1 << 20
        thread.start(); started.wait()
        post { [weak self] in
            guard let self else { return }
            let link = CAMetalDisplayLink(metalLayer: self.layer)
            link.delegate = self; link.preferredFrameLatency = 1; link.isPaused = true
            link.add(to: .current, forMode: .common)
            self.link = link
        }
    }
    private var loop: CFRunLoop!, isOver = false
    private var link: CAMetalDisplayLink?

    /// Runs something on the drawing thread, before its next frame.
    private func post(_ work: @escaping () -> Void) {
        closing.lock(); defer { closing.unlock() }
        // Work left on a loop that has ended would never run, and would keep this and everything it draws into.
        guard !isClosed else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, work); CFRunLoopWakeUp(loop)
    }
    private let closing = NSLock()
    private var isClosed = false
    func close() {
        post { [self] in link?.invalidate(); link = nil; pending = []; isOver = true; CFRunLoopStop(CFRunLoopGetCurrent()) }
        closing.lock(); isClosed = true; closing.unlock()
    }

    // MARK: Shapes, made to one side

    /// Works out shapes in order. The drawing thread only ever sees finished ones.
    private let maker = DispatchQueue(label: "sift.shapes", qos: .userInteractive)
    private var shape = Arrangement(), slots: [UInt32] = [], shapeKind = Tableau.Kind.rest   // Only touched on `maker`.
    private var asked = 0

    private struct Swap { let goals: MTLBuffer, source: MTLBuffer, count: Int, whole: Int, shape: Arrangement, picture: Tableau, carry: (scale: Float, shift: SIMD2<Float>), isFirst: Bool, isQuiet: Bool, falls: Bool }

    /// Takes on a new shape. `make` runs to one side, and `done` hears how big each grain is once it's ready.
    func show(in area: CGRect, still: Bool, isNear: Bool, make: @escaping @Sendable () -> Tableau, done: @escaping @Sendable (Tableau, Int64) -> Void) {
        maker.async { [self] in
            let picture = make(), old = shape, oldKind = shapeKind
            let outlines = picture.words.reduce(into: [Int: Arrangement.Outline]()) { found, word in
                if picture.spots.indices.contains(word.key), let box = picture.spots[word.key].box { found[word.key] = Glyphs.outline(word.value.text, x: picture.spots[word.key].x, y: picture.spots[word.key].y, box.width, box.height, grains: word.value.grains) }
            }
            let new = Arrangement(picture.spots, focus: picture.kind == .disk ? picture.focus : 0, outlines: outlines)
            let deal = Deal(from: old, slots, to: new)
            guard let swap = pack(deal, new, picture, from: old, isQuiet: false, falls: picture.kind == .sieve && oldKind == .sieve || picture.kind == .one && oldKind == .one) else { return }
            shape = new; slots = deal.dot; shapeKind = picture.kind; asked += 1
            post { self.take(swap, area: area, still: still, isNear: isNear) }
            let grains = Int64(max(new.dots.count, 1)), leaves = picture.spots.filter { $0.grains > 0 }
            done(picture, picture.scale > 0 ? picture.scale : max(leaves.reduce(Int64(0)) { Saturating.add($0, $1.place.size) } / grains, 1))
            // Doubled grains are only there for the journey.
            if deal.dot.count > new.dots.count {
                let turn = asked
                maker.asyncAfter(deadline: .now() + 2.2) { [self] in
                    guard turn == asked else { return }
                    let rest = Deal(settling: slots, in: shape)
                    guard let swap = pack(rest, shape, picture, from: shape, isQuiet: true, falls: false) else { return }
                    slots = rest.dot
                    post { self.take(swap, area: nil, still: false, isNear: true) }
                }
            }
        }
    }

    private static func color(_ tone: Place.Tone) -> UInt32 {
        switch tone { case .go, .gone: 0xD2E34C; case .pale: 0xDCE8E6; case .mid: 0x8DBAB8; case .dim: 0x4F878C; case .hole: 0x6BA0A3 }
    }
    private static func paint(_ hex: UInt32, _ light: Float) -> UInt32 {
        func part(_ shift: UInt32) -> UInt32 { UInt32(min(max(Float(hex >> shift & 255) * light, 0), 255)) }
        return part(16) | part(8) << 8 | part(0) << 16 | 255 << 24
    }

    private func pack(_ deal: Deal, _ new: Arrangement, _ picture: Tableau, from old: Arrangement, isQuiet: Bool, falls: Bool) -> Swap? {
        let count = deal.dot.count
        guard count > 0, let goals = kit.device.makeBuffer(length: MemoryLayout<Goal>.stride * count, options: .storageModeShared), let source = kit.device.makeBuffer(bytes: deal.source, length: 4 * count, options: .storageModeShared) else { return nil }
        let out = goals.contents().bindMemory(to: Goal.self, capacity: count), inks = new.piles.map { Self.color($0.tone) }, fading = UInt32(new.piles.count)
        new.dots.withUnsafeBufferPointer { dots in
            for i in 0..<count {
                let at = deal.dot[i]
                if at == Deal.none { out[i] = Goal(x: 0, y: 0, r: -1, color: 0, pile: fading, wait: 0); continue }
                let dot = dots[Int(at)]
                // Grains leave one after another, like something poured, but never late enough to wait for.
                out[i] = Goal(x: dot.x, y: dot.y, r: dot.r, color: Self.paint(inks[Int(dot.pile)], dot.shade), pile: dot.pile, wait: isQuiet ? 0 : (Arrangement.wait(Int(at))))
            }
        }
        let k = old.base.unit / new.base.unit
        return Swap(goals: goals, source: source, count: count, whole: new.dots.count, shape: new, picture: picture,
                    carry: (Float(k), SIMD2(Float((old.base.x - new.base.x) / new.base.unit), Float((old.base.y - new.base.y) / new.base.unit))), isFirst: old.dots.isEmpty, isQuiet: isQuiet, falls: falls)
    }

    // MARK: On the drawing thread

    private var goals: MTLBuffer?, state: MTLBuffer?, count = 0, whole = 0, pending: [Swap] = []
    private var spots: [Spot] = [], picture = Tableau(), base = (x: 0.0, y: 0.0, unit: 1.0), leafOf: [Int: Int] = [:]
    private var leaves: [Leaf] = [], leafRing: [MTLBuffer] = [], leafTurn = 0
    private var lit: Set<String> = [], held: (spot: Int, shift: SIMD2<Float>)?
    private var bounds = CGSize(width: 1, height: 1), pixels = 2.0
    /// The middle of the view in the world, points per unit, and where that middle is on screen.
    struct View: Sendable { var x = 0.0, y = 0.0, zoom = 1.0, midX = 0.0, midY = 0.0 }
    private var eye = View(), aim: View?, aimed = 0.0, area = CGRect.zero
    private var since = 0.0, until = 0.0, last = 0.0, falls = false, isStill = false, isSifting = false, isHidden = false, needsFrame = false
    private var letters: Letters!, failures = 0, pace = Pace.full, rate = 60
    private var waiting = 0

    private func wake(_ seconds: Double = 0) {
        until = isHidden ? 0 : max(until, CACurrentMediaTime() + seconds); needsFrame = true
        guard !isHidden || meter != nil, link?.isPaused == true else { return }
        last = 0; link?.isPaused = false
    }

    private func take(_ swap: Swap, area rect: CGRect?, still: Bool, isNear: Bool) {
        // Nothing is drawn while hidden, so only the latest shape is kept, and it starts out settled.
        if isHidden && meter == nil || pending.count > 6 { pending = [swap]; state = nil } else { pending.append(swap) }
        base = swap.shape.base; count = swap.count; whole = swap.whole
        isStill = still
        guard !swap.isQuiet else { wake(); return }
        let old = picture, isNew = area == .zero
        picture = swap.picture; spots = swap.shape.spots; falls = swap.falls; held = nil
        leafOf = Dictionary(swap.shape.piles.enumerated().map { ($1.spot, $0) }, uniquingKeysWith: { a, _ in a })
        leaves = swap.shape.piles.map { Leaf(ring: $0.tone == .hole || $0.tone == .gone ? 1 : 0) } + [Leaf(light: 0)]
        relight()
        since = CACurrentMediaTime()
        if let rect { area = rect }
        let hasMoved = isNew || old.kind != picture.kind || !isNear
        if hasMoved { fly(to: picture.focus, at: isNew || still) }
        publish()
        wake(still ? 0 : 1.7)
    }

    func resize(_ size: CGSize, scale: Double, area rect: CGRect) {
        post { [self] in
            bounds = size; pixels = scale
            if rect != area, area != .zero { let was = area; area = rect; if was.size != rect.size || was.origin != rect.origin { fly(to: picture.focus, at: true) }; publish() }
            wake()
        }
    }
    /// Out of sight, nothing moves: whatever was on its way has arrived by the time someone looks again.
    func setHidden(_ hidden: Bool) {
        post { [self] in
            isHidden = hidden
            if hidden { if let end = aim { eye = end; aim = nil; publish() }; until = 0; if meter == nil { link?.isPaused = true } } else { wake() }
        }
    }
    func setPace(_ new: Pace, rate top: Int) {
        post { [self] in
            pace = new; rate = max(top, 30)
            let most = Float(new == .light && meter == nil ? 30 : rate)
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(most, 30), maximum: most, preferred: most)
        }
    }
    func light(_ ids: Set<String>) { post { [self] in guard ids != lit else { return }; lit = ids; relight(); wake(0.45) } }
    func sift(_ on: Bool) { post { [self] in guard on != isSifting else { return }; isSifting = on; wake(1.2) } }

    private func relight() {
        for (spot, leaf) in leafOf { leaves[leaf].light = light(of: spot) }
    }
    private func light(of spot: Int) -> Float {
        if picture.kind == .disk, picture.focus > 0, lit.isEmpty {
            // Deep in one place, its neighbours fade back.
            var step: Int? = spot
            while let at = step { if at == picture.focus { return 1 }; step = spots[at].parent }
            return 0.24
        }
        guard !lit.isEmpty else { return 1 }
        var step: Int? = spot
        while let at = step { if lit.contains(spots[at].place.id) { return 1.14 }; step = spots[at].parent }
        return 0.45
    }

    // MARK: The camera

    private func home(for index: Int) -> View {
        let fit = Double(area.height) / 2, mid = (x: Double(area.midX), y: Double(area.midY))
        guard picture.kind == .disk || picture.kind == .list, index > 0, index < spots.count else { return View(x: 0, y: 0, zoom: max(fit, 1), midX: mid.x, midY: mid.y) }
        let spot = spots[index], limit = Double(min(area.width, area.height)) / 2 / max(spot.radius, 1e-12)
        // What a place holds rarely fills its circle, so the view closes in on the things themselves.
        let kids = spots.filter { $0.parent == index }
        if spot.box == nil, let left = kids.map({ $0.x - $0.radius }).min(), let right = kids.map({ $0.x + $0.radius }).max(), let top = kids.map({ $0.y - $0.radius }).min(), let low = kids.map({ $0.y + $0.radius }).max(), right > left, low > top {
            let close = min(Double(area.width) * 0.94 / (right - left), Double(area.height) * 0.97 / (low - top), limit * 2.4)
            return View(x: (left + right) / 2, y: (top + low) / 2, zoom: max(close, limit * 0.97), midX: mid.x, midY: mid.y)
        }
        return spot.grains > 0 ? View(x: spot.x, y: spot.y, zoom: limit * 0.97, midX: mid.x, midY: mid.y)
            : View(x: spot.x, y: spot.y - spot.radius * WorldLayout.inner.lift, zoom: limit / WorldLayout.inner.reach * 0.98, midX: mid.x, midY: mid.y)
    }
    private var steersAfter = false, inside = ""
    /// Works out which place the view is in now, and says so when that changes.
    private func steer() {
        guard picture.kind == .disk, !spots.isEmpty else { return }
        var focus = 0
        let limit = Double(min(area.width, area.height))
        for (index, spot) in spots.enumerated() where spot.depth > 0 && spot.parent == focus && (spot.place.opens || !spot.place.children.isEmpty) {
            if spot.radius * eye.zoom * 2 > limit * 0.9, spot.contains(eye.x, eye.y) { focus = index }
        }
        let id = spots[focus].place.id
        if id != inside { inside = id; steered?(id) }
    }
    private func fly(to index: Int, at once: Bool = false) {
        steersAfter = false; if spots.indices.contains(index) { inside = spots[index].place.id }
        let end = home(for: index)
        if once || isStill || isHidden || eye.zoom <= 1 { eye = end; aim = nil } else { if aim == nil { aimed = CACurrentMediaTime() }; aim = end }
        publish()
    }
    /// Goes back to where this picture belongs.
    func recentre() { post { [self] in fly(to: picture.focus); wake(1) } }

    private func glide(_ dt: Double, _ now: Double) {
        guard let end = aim else { return }
        // It starts gently and closes in evenly, so a long dive and a short one feel the same.
        let k = 1 - exp(-dt * 9.5 * min((now - aimed) / 0.12 + 0.35, 1))
        let z = eye.zoom * pow(end.zoom / eye.zoom, k), left = (1 / z - 1 / end.zoom) / (1 / eye.zoom - 1 / end.zoom)
        let part = left.isFinite && abs(end.zoom / eye.zoom - 1) > 0.01 ? 1 - left : k
        eye = View(x: eye.x + (end.x - eye.x) * part, y: eye.y + (end.y - eye.y) * part, zoom: z, midX: eye.midX + (end.midX - eye.midX) * k, midY: eye.midY + (end.midY - eye.midY) * k)
        if abs(end.zoom / eye.zoom - 1) < 0.0006, hypot(end.x - eye.x, end.y - eye.y) * eye.zoom < 0.25, hypot(end.midX - eye.midX, end.midY - eye.midY) < 0.25 { eye = end; aim = nil; if steersAfter { steersAfter = false; steer() } }
        publish()
    }

    // MARK: Hands. The view calls these with what the hand did, and the next frame shows it.

    /// What the pointer needs to know about what is on screen, for the main thread.
    struct Sight: Sendable { var spots: [Spot] = [], tableau = Tableau(), view = View(), area = CGRect.zero }
    private let lock = NSLock()
    private var seen = Sight()
    var sight: Sight { lock.lock(); defer { lock.unlock() }; return seen }
    private func publish() { lock.lock(); seen = Sight(spots: spots, tableau: picture, view: eye, area: area); lock.unlock() }

    func pan(_ dx: Double, _ dy: Double) { post { [self] in eye.x -= dx / eye.zoom; eye.y -= dy / eye.zoom; aim = nil; keepClose(); steer(); wake(0.05) } }
    func zoom(by factor: Double, around point: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        post { [self] in
            guard picture.kind == .disk else { return }
            let from = eye, fit = Double(area.height) / 2, most = fit / max(spots.map(\.radius).min() ?? 1, 1e-12)
            aim = nil
            let x = from.x + (Double(point.x) - from.midX) / from.zoom, y = from.y + (Double(point.y) - from.midY) / from.zoom
            eye.zoom = min(max(from.zoom * factor, fit * 0.9), most)
            eye.x = x - (Double(point.x) - eye.midX) / eye.zoom; eye.y = y - (Double(point.y) - eye.midY) / eye.zoom
            keepClose(); steer(); wake(0.05)
        }
    }
    /// One smooth step in or out. Going out, the middle of the disk comes back into view.
    func step(_ factor: Double) {
        post { [self] in
            guard picture.kind == .disk else { return }
            let from = aim ?? eye, fit = Double(area.height) / 2, most = fit / max(spots.map(\.radius).min() ?? 1, 1e-12), zoom = min(max(from.zoom * factor, fit), most)
            let part = factor < 1 ? min(max((zoom - fit) / max(from.zoom - fit, 0.001), 0), 1) : 1
            if aim == nil { aimed = CACurrentMediaTime() }
            aim = View(x: from.x * part, y: from.y * part, zoom: zoom, midX: from.midX, midY: from.midY)
            steersAfter = true
            if isStill || isHidden, let end = aim { eye = end; aim = nil; publish(); steersAfter = false; steer() }
            wake(1)
        }
    }
    func scroll(_ by: Double) {
        post { [self] in
            guard picture.kind == .layers else { return }
            let bottom = spots.map { $0.y + ($0.box?.height ?? 0) / 2 }.max() ?? 1
            eye.y = min(max(eye.y - by / eye.zoom, 0), max(bottom - 0.9, 0)); aim = nil; publish(); wake(0.05)
        }
    }
    private func keepClose() {
        if picture.kind == .disk, let root = spots.first?.box { eye.x = min(max(eye.x, -root.width / 2), root.width / 2); eye.y = min(max(eye.y, -1), 1) }
        publish()
    }
    /// A pile in the hand. Its grains follow on their springs, so it stretches and catches up.
    func hold(_ spot: Int, by shift: CGPoint) {
        post { [self] in
            guard let leaf = leafOf[spot] else { return }
            leaves[leaf].shift = SIMD2(Float(shift.x), Float(shift.y)); held = (spot, leaves[leaf].shift); falls = false; wake(0.8)
        }
    }
    /// Lets go. The springs take it back unless a new shape says otherwise.
    func release() { post { [self] in held = nil; for i in leaves.indices { leaves[i].shift = .zero }; wake(1.2) } }

    // MARK: A frame

    /// For the speed script: when each frame reached the screen, and the time it took here and on the graphics chip.
    struct Reading: Sendable { let shown: Double, asked: Double, work: Double, chip: Double; let starts: Bool }
    private var meter: (@Sendable (Reading) -> Void)?
    func measure(_ meter: (@Sendable (Reading) -> Void)?) { post { [self] in self.meter = meter } }
    /// Frames drawn since the start.
    private(set) var frames = 0

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let now = CACurrentMediaTime(), starts = last == 0, dt = last > 0 ? min(max(now - last, 1 / 240), 1 / 20) : 1 / Double(rate)
        last = now
        glide(dt, now)
        let moves = aim != nil || now < until || isSifting && !isStill || letters.isFading
        guard moves || needsFrame else { link.isPaused = true; return }
        needsFrame = false
        guard waiting < 3, let commands = kit.queue.makeCommandBuffer() else { needsFrame = true; return }
        let drawable = update.drawable
        // The last frame puts every grain exactly where it belongs.
        draw(commands, into: drawable.texture, dt, now, isLast: now + dt >= until && aim == nil && held == nil)
        waiting += 1; frames += 1
        let meter = meter, work = CACurrentMediaTime() - now
        if let meter {
            let chip = Chip()
            commands.addCompletedHandler { chip.time = $0.gpuEndTime - $0.gpuStartTime }
            drawable.addPresentedHandler { shown in let at = shown.presentedTime; DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { meter(Reading(shown: at, asked: now, work: work, chip: chip.time, starts: starts)) } }
        }
        commands.addCompletedHandler { [weak self] done in let isBad = done.status == .error; self?.post { self?.finished(isBad) } }
        commands.present(drawable); commands.commit()
    }
    private final class Chip: @unchecked Sendable { var time = 0.0 }

    /// One bad frame can happen. If they keep failing, the plain view takes over.
    private func finished(_ isBad: Bool) {
        waiting = max(waiting - 1, 0); failures = isBad ? failures + 1 : 0
        if failures >= 5 { failures = 0; link?.isPaused = true; if let failed { DispatchQueue.main.async(execute: failed) } } else if isBad { wake() }
    }

    private func screen(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: eye.midX + (x - eye.x) * eye.zoom, y: eye.midY + (y - eye.y) * eye.zoom) }

    private func draw(_ commands: MTLCommandBuffer, into texture: MTLTexture, _ dt: Double, _ now: Double, isLast: Bool) {
        var view = Eye()
        view.scale = Float(base.unit * eye.zoom); view.pixels = Float(Double(texture.width) / max(Double(bounds.width), 1))
        view.offset = SIMD2(Float(eye.midX + (base.x - eye.x) * eye.zoom), Float(eye.midY + (base.y - eye.y) * eye.zoom))
        view.size = SIMD2(Float(bounds.width), Float(bounds.height))
        view.step = Float(dt); view.time = Float(now - since); view.clock = Float(now.truncatingRemainder(dividingBy: 1000))
        view.sway = isSifting && !isStill ? 1 : 0; view.fall = falls ? 1 : 0; view.snap = isStill || isLast && !isSifting ? 1 : 0

        // Grains change hands first, then move.
        for swap in pending {
            guard let next = kit.device.makeBuffer(length: Self.stateStride * swap.count, options: .storageModePrivate), let encoder = commands.makeComputeCommandEncoder() else { continue }
            var carry = view
            carry.carryScale = swap.carry.scale; carry.carryShift = swap.carry.shift; carry.fresh = swap.isFirst || state == nil ? 1 : 0; carry.count = UInt32(swap.count)
            encoder.setComputePipelineState(kit.carry)
            encoder.setBuffer(state ?? next, offset: 0, index: 0); encoder.setBuffer(next, offset: 0, index: 1); encoder.setBuffer(swap.source, offset: 0, index: 2); encoder.setBuffer(swap.goals, offset: 0, index: 3)
            encoder.setBytes(&carry, length: MemoryLayout<Eye>.stride, index: 4)
            encoder.dispatchThreads(MTLSize(width: swap.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: kit.carry.threadExecutionWidth, height: 1, depth: 1))
            encoder.endEncoding()
            state = next; goals = swap.goals
        }
        pending.removeAll(keepingCapacity: true)
        let states = leafBuffer()
        if let state, let goals, let states, count > 0, let encoder = commands.makeComputeCommandEncoder() {
            encoder.setComputePipelineState(kit.move)
            encoder.setBuffer(state, offset: 0, index: 0); encoder.setBuffer(goals, offset: 0, index: 1); encoder.setBuffer(states, offset: 0, index: 2); encoder.setBytes(&view, length: MemoryLayout<Eye>.stride, index: 3)
            encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: kit.move.threadExecutionWidth, height: 1, depth: 1))
            encoder.endEncoding()
        }

        let isSettling = now - since < 0.30 && !isStill && !isHidden
        letters.place(words(isSettling), dt, isStill: isStill || isHidden, pixels: Double(view.pixels), in: area.insetBy(dx: -8, dy: -4))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store; pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        ground(encoder, &view)
        if picture.kind == .layers || picture.kind == .list {
            // Layers and lists stay inside their own space.
            let k = Double(view.pixels), left = min(max(Int((eye.midX - Double(area.width) / 2 - 6) * k), 0), texture.width - 1), top = min(max(Int((eye.midY - Double(area.height) / 2 - 6) * k), 0), texture.height - 1)
            if now > until - 1 || picture.kind == .layers { encoder.setScissorRect(MTLScissorRect(x: left, y: top, width: max(min(Int((Double(area.width) + 12) * k), texture.width - left), 1), height: max(min(Int((Double(area.height) + 12) * k), texture.height - top), 1))) }
        }
        if let state, let states, count > 0 {
            let clear = letters.clear
            view.rects = UInt32(clear.count)
            encoder.setRenderPipelineState(kit.grains)
            encoder.setVertexBuffer(state, offset: 0, index: 0); encoder.setVertexBytes(&view, length: MemoryLayout<Eye>.stride, index: 1); encoder.setVertexBuffer(states, offset: 0, index: 2)
            let boxes = clear.isEmpty ? [SIMD4<Float>(0, 0, 0, 0)] : clear
            encoder.setVertexBytes(boxes, length: 16 * boxes.count, index: 3)
            encoder.setFragmentBytes(&view, length: MemoryLayout<Eye>.stride, index: 0)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        }
        letters.draw(encoder, kit.names, &view, MemoryLayout<Eye>.stride)
        encoder.endEncoding()
    }

    private func leafBuffer() -> MTLBuffer? {
        guard !leaves.isEmpty else { return nil }
        let length = MemoryLayout<Leaf>.stride * leaves.count
        leafTurn = (leafTurn + 1) % 4
        while leafRing.count < 4 { guard let one = kit.device.makeBuffer(length: max(length, 8192), options: .storageModeShared) else { return nil }; leafRing.append(one) }
        if leafRing[leafTurn].length < length { guard let one = kit.device.makeBuffer(length: length * 2, options: .storageModeShared) else { return nil }; leafRing[leafTurn] = one }
        leaves.withUnsafeBytes { leafRing[leafTurn].contents().copyMemory(from: $0.baseAddress!, byteCount: length) }
        return leafRing[leafTurn]
    }

    /// Soft ground under each pile, so that it sits on something.
    private func ground(_ encoder: MTLRenderCommandEncoder, _ view: inout Eye) {
        guard picture.kind != .layers, picture.kind != .rows, picture.kind != .rest else { return }
        var discs: [SIMD4<Float>] = []
        for (index, spot) in spots.enumerated() where spot.box == nil {
            let at = screen(spot.x, spot.y), r = spot.radius * eye.zoom
            guard r > 7, r < 6000, Double(at.x) + r > 0, Double(at.x) - r < Double(bounds.width), Double(at.y) + r > 0, Double(at.y) - r < Double(bounds.height), discs.count < 200 else { continue }
            let shift = leafOf[index].map { leaves[$0].shift } ?? .zero, arrived = isStill || isHidden ? 1 : min(max((CACurrentMediaTime() - since - 0.18) / 0.4, 0), 1)
            discs.append(SIMD4(Float(at.x) + shift.x, Float(at.y) + shift.y, Float(r), Float((spot.grains > 0 ? 0.34 : 0.13) * arrived)))
        }
        guard !discs.isEmpty else { return }
        encoder.setRenderPipelineState(kit.discs)
        encoder.setVertexBytes(discs, length: 16 * discs.count, index: 0); encoder.setVertexBytes(&view, length: MemoryLayout<Eye>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: discs.count)
    }

    // MARK: Names

    /// Names appear once there is room to read them, and the grains part around them.
    private func words(_ isSettling: Bool) -> [Letters.Word] {
        // Beside a list, the list has the names. On a card, the card does.
        guard picture.kind == .disk || picture.kind == .sieve else { return [] }
        var found: [Letters.Word] = []
        let limit = Double(min(area.width, area.height))
        func isOpen(_ i: Int) -> Bool { let spot = spots[i]; return spot.grains == 0 && (spot.depth == 0 || spot.radius * eye.zoom * 2 > limit * 0.82) }
        for (index, spot) in spots.enumerated() where found.count < 60 && !isSettling {
            if picture.kind == .disk {
                guard spot.depth > 0, !isOpen(index) else { continue }
                if let parent = spot.parent, !isOpen(parent) { continue }
            }
            let at = screen(spot.x, spot.y), r = spot.radius * eye.zoom, shift = leafOf[index].map { leaves[$0].shift } ?? .zero
            let wide = spot.box.map { $0.width * eye.zoom / 2 } ?? r * 0.9, tall = spot.box.map { $0.height * eye.zoom / 2 } ?? r
            guard wide > 27, tall > (spot.box == nil ? 27 : 13), Double(at.x) + wide > 0, Double(at.x) - wide < Double(bounds.width), at.y > -20, at.y < bounds.height + 20 else { continue }
            if picture.kind == .disk, picture.focus > 0, let leaf = leafOf[index], leaves[leaf].light < 0.3 { continue }
            let isGroup = spot.grains == 0
            // A name wider than its group would lie across the ones beside it.
            if isGroup, picture.kind == .disk, r < (area.width < 420 ? 48 : 34) { continue }
            let big = isGroup ? 15.0 : picture.kind == .disk && spot.depth == 1 ? min(max((r * 0.17).rounded(), 12), 26) : min(max((r * 0.14).rounded(), 11), 18)
            found.append(Letters.Word(id: spot.place.id, name: spot.place.name, size: spot.place.size, isGo: spot.place.tone == .go || spot.place.tone == .gone, big: big, room: isGroup ? max(r * 1.5, 84) : wide * 2 - 10,
                                      x: Double(at.x) + Double(shift.x), y: Double(at.y) + Double(shift.y) + (isGroup ? r * 0.79 : 0), isShort: spot.box != nil && tall < 24))
        }
        return found
    }

    /// For tests: what the chip really holds. At rest there is one shape, and every grain is part of it.
    struct Audit: Sendable { var kind = Tableau.Kind.rest, wanted = 0, drawn = 0, away = 0, faint = 0, waiting = 0, names: [Spacing.Box] = [] }
    func audit() -> Audit {
        var found = Audit(); let done = DispatchSemaphore(value: 0)
        post { [self] in
            defer { done.signal() }
            found.kind = picture.kind; found.waiting = pending.count; found.names = letters.boxes; found.wanted = whole
            guard let state, let goals, count > 0, let copy = kit.device.makeBuffer(length: Self.stateStride * count, options: .storageModeShared), let commands = kit.queue.makeCommandBuffer(), let encoder = commands.makeBlitCommandEncoder() else { return }
            encoder.copy(from: state, sourceOffset: 0, to: copy, destinationOffset: 0, size: copy.length); encoder.endEncoding(); commands.commit(); commands.waitUntilCompleted()
            let goal = goals.contents().bindMemory(to: Goal.self, capacity: count)
            for i in 0..<count {
                let s = (copy.contents() + i * Self.stateStride).bindMemory(to: Float.self, capacity: 12), alpha = s[7]
                if goal[i].r < 0 { if alpha > 0.01 { found.faint += 1 }; continue }
                found.drawn += 1
                if abs(s[0] - goal[i].x) + abs(s[1] - goal[i].y) > 0.002 { found.away += 1 }
            }
        }
        done.wait(); return found
    }

    /// For tests: draws what is on screen now into a picture, without the window.
    func snapshot(_ size: CGSize, scale: Double = 2) -> CGImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale), plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: max(width, 1), height: max(height, 1), mipmapped: false)
        plan.usage = [.renderTarget]; plan.storageMode = .shared
        guard let texture = kit.device.makeTexture(descriptor: plan) else { return nil }
        let drawn = DispatchSemaphore(value: 0)
        post { [self] in
            if let commands = kit.queue.makeCommandBuffer() { draw(commands, into: texture, 1 / 240, CACurrentMediaTime(), isLast: until < CACurrentMediaTime()); commands.commit(); commands.waitUntilCompleted() }
            drawn.signal()
        }
        drawn.wait()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Shaders

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Goal { packed_float2 at; float r; uint color; uint pile; float wait; };
    struct Leaf { float2 shift; float light; float ring; };
    struct State { float2 at, speed; float4 color; float r, ring, light, pad; };
    struct Eye { float scale, pixels; float2 offset, size; float step, time, clock, sway, fall, snap; uint rects, count; float carryScale, carryRadius; float2 carryShift; float fresh, pad; };
    static float chance(uint i) { i = (i ^ 61u) ^ (i >> 16); i *= 9u; i ^= i >> 4; i *= 0x27d4eb2du; i ^= i >> 15; return float(i & 0xffffu) / 65535.0f; }

    kernel void carry(const device State *old [[buffer(0)]], device State *next [[buffer(1)]], const device uint *source [[buffer(2)]], const device Goal *goals [[buffer(3)]], constant Eye &eye [[buffer(4)]], uint i [[thread_position_in_grid]]) {
      State s; uint from = source[i]; Goal g = goals[i];
      if (eye.fresh > 0 || from == 0xffffffffu) {
        // The first look: the grains pour in from above, close enough that it is over in half a second.
        float c = chance(i);
        s.at = float2(g.at) + float2((c - 0.5f) * 0.5f, -1.1f - chance(i * 7u + 3u) * 1.3f) ; s.speed = float2(0, 2.0f); s.r = g.r; s.color = float4(unpack_unorm4x8_to_float(g.color).rgb, 0); s.ring = 0; s.light = 1; s.pad = 0;
      } else { s = old[from]; s.at = s.at * eye.carryScale + eye.carryShift; s.speed *= eye.carryScale; s.r *= eye.carryScale; }
      next[i] = s;
    }

    kernel void move(device State *states [[buffer(0)]], const device Goal *goals [[buffer(1)]], const device Leaf *leaves [[buffer(2)]], constant Eye &eye [[buffer(3)]], uint i [[thread_position_in_grid]]) {
      State s = states[i]; Goal g = goals[i]; Leaf leaf = leaves[g.pile]; float dt = eye.step;
      if (g.r < 0) { float k = eye.snap > 0 ? 0 : exp(-dt * 9); s.color.a *= k; s.at += s.speed * dt; s.speed *= exp(-dt * 6); s.r *= mix(1.0f, k, 0.3f); states[i] = s; return; }
      float2 goal = float2(g.at) + leaf.shift / eye.scale; float4 ink = float4(unpack_unorm4x8_to_float(g.color).rgb, 1);
      if (eye.snap > 0) { s.at = goal; s.speed = 0; s.r = g.r; s.color = ink; s.ring = leaf.ring; s.light = leaf.light; states[i] = s; return; }
      float own = chance(i), soft = exp(-dt * 11);
      if (eye.time > g.wait) {
        float w = 11.5f + own * 5.5f;
        float2 d = s.at - goal, t = (s.speed + w * d) * dt; float e = exp(-w * dt);
        float2 at = goal + (d + t) * e, speed = (s.speed - w * t) * e;
        // Through the sieve, grains drop and land instead of gliding.
        if (eye.fall > 0 && s.at.y < goal.y - 0.004f) {
          speed.y = s.speed.y + dt * (7.5f + own * 2.0f); at.y = s.at.y + speed.y * dt;
          if (at.y > goal.y) { at.y = goal.y; speed.y *= -0.16f; }
        }
        s.at = at; s.speed = speed;
        s.r = g.r + (s.r - g.r) * soft; s.color = ink + (s.color - ink) * soft; s.ring = leaf.ring + (s.ring - leaf.ring) * soft;
      } else { s.at += s.speed * dt * 0.5f; s.speed *= exp(-dt * 8); s.color.a = max(s.color.a, 1 - soft); }
      s.light = leaf.light + (s.light - leaf.light) * exp(-dt * 14);
      states[i] = s;
    }

    struct Out { float4 at [[position]]; float size [[point_size]]; float4 color; float ring; float px; };
    static float4 place(float2 p, float2 size) { return float4(p.x / size.x * 2 - 1, 1 - p.y / size.y * 2, 0, 1); }
    vertex Out grain_v(uint i [[vertex_id]], const device State *states [[buffer(0)]], constant Eye &eye [[buffer(1)]], const device Leaf *leaves [[buffer(2)]], constant float4 *rects [[buffer(3)]]) {
      State s = states[i];
      float2 p = s.at * eye.scale + eye.offset; float r = max(s.r * eye.scale, 0.0f);
      if (eye.sway > 0) { float a = float(i % 613u) * 1.7f; p += float2(sin(eye.clock * 4.1f + a), cos(eye.clock * 3.3f + a * 1.3f)) * min(3.2f, r * 1.1f + 0.6f); }
      float show = 1;
      for (uint n = 0; n < eye.rects; n++) {
        float4 box = rects[n]; float round = min(box.z, box.w); float2 d = abs(p - box.xy) - box.zw + round; float away = length(max(d, 0.0f)) + min(max(d.x, d.y), 0.0f) - round;
        show = min(show, smoothstep(1.0f, 13.0f, away));
      }
      // Never thinner than a pixel. It gets fainter instead.
      float px = r * eye.pixels, thin = clamp(px / 0.7f, 0.0f, 1.0f); px = min(max(px, 0.7f), 250.0f);
      Out o; float r1 = px / eye.pixels;
      bool gone = p.x + r1 < 0 || p.x - r1 > eye.size.x || p.y + r1 < 0 || p.y - r1 > eye.size.y || show <= 0.01 || s.color.a <= 0.01;
      o.at = gone ? float4(2, 2, 2, 1) : place(p, eye.size); o.size = px * 2 + 1; o.px = px; o.ring = s.ring;
      o.color = float4(min(s.color.rgb * min(s.light, 1.14f), 1.0f), s.color.a * show * thin * (s.light < 0.99 ? 0.35 + 0.65 * s.light : 1)); return o;
    }
    fragment float4 grain_f(Out in [[stage_in]], float2 spot [[point_coord]]) {
      float2 uv = (spot * 2 - 1) * (in.px * 2 + 1) / (in.px * 2);
      float r = length(uv), soft = 1.2 / max(in.px, 1.0f), a = 1 - smoothstep(1 - soft, 1.0f, r);
      if (a <= 0) discard_fragment();
      float3 c = in.color.rgb;
      if (in.px > 2.2) {
        if (in.ring > 0.01) { float w = max(0.26f, 1.3f / in.px); a *= mix(1.0f, mix(0.07f, 1.0f, smoothstep(1 - w - soft, 1 - w, r)), in.ring); }
        // Close up, each grain is a pebble: light from the upper left and a darker lower edge.
        float z = sqrt(max(0.0f, 1 - r * r)), near = smoothstep(2.2f, 9.0f, in.px) * (1 - in.ring), lit = dot(float3(uv, z), normalize(float3(-0.45, -0.62, 0.65)));
        c *= mix(1.0f, 0.60f + 0.48f * max(lit, 0.0f), near); c += near * 0.16f * pow(max(lit, 0.0f), 14.0f);
      } else a *= mix(1.0f, 0.55f, in.ring);
      a *= in.color.a; return float4(c * a, a);
    }

    struct Shade { float4 at [[position]]; float2 uv; float dark; };
    vertex Shade disc_v(uint v [[vertex_id]], uint i [[instance_id]], constant float4 *discs [[buffer(0)]], constant Eye &eye [[buffer(1)]]) {
      float2 uv = float2(v & 1, v >> 1) * 2 - 1; float4 d = discs[i]; Shade o; o.uv = uv * 1.16; o.dark = d.w;
      o.at = place(d.xy + float2(0.02, 0.045) * d.z + uv * d.z * 1.16, eye.size); return o;
    }
    fragment float4 disc_f(Shade in [[stage_in]]) { float a = in.dark * (1 - smoothstep(0.80f, 1.16f, length(in.uv))); return float4(float3(0.008, 0.05, 0.06) * a, a); }

    struct Letter { float4 box, page, color; };
    struct Ink { float4 at [[position]]; float2 uv; float4 color; };
    vertex Ink name_v(uint v [[vertex_id]], uint i [[instance_id]], constant Letter *letters [[buffer(0)]], constant Eye &eye [[buffer(1)]]) {
      float2 uv = float2(v & 1, v >> 1); Letter l = letters[i]; Ink o; o.at = place(l.box.xy + uv * l.box.zw, eye.size); o.uv = l.page.xy + uv * l.page.zw; o.color = l.color; return o;
    }
    fragment float4 name_f(Ink in [[stage_in]], texture2d<float> page [[texture(0)]]) { constexpr sampler s(filter::linear); float a = page.sample(s, in.uv).r * in.color.a; return float4(in.color.rgb * a, a); }
    """
}
extension Arrangement {
    /// How long a grain waits before it sets off, in seconds.
    static func wait(_ i: Int) -> Float { Float((i &* 7919) % 97) / 97 * 0.075 }
}
