import AppKit
import IOKit.ps
import SiftField
import SwiftUI

/// What the grains should become. Making one costs next to nothing: the shape itself is worked out to one side, and only when `key` changes.
struct Recipe: Equatable, Sendable {
    var kind = Tableau.Kind.rest
    var key = ""
    /// Places that stand out. When there are any, the rest step back.
    var lit: Set<String> = []
    var isSifting = false
    var make: @Sendable () -> Tableau = { Tableau() }
    static func == (a: Recipe, b: Recipe) -> Bool { a.kind == b.kind && a.key == b.key && a.lit == b.lit && a.isSifting == b.isSifting }
}

struct StageSurface: NSViewRepresentable {
    let world: World
    let recipe: Recipe
    let area: CGRect
    func makeNSView(context: Context) -> StageView { let view = StageView(); view.world = world; world.view = view; return view }
    func updateNSView(_ view: StageView, context: Context) { view.show(recipe, in: area) }
    static func dismantleNSView(_ view: StageView, coordinator: ()) { view.close() }
}

/// Hands on the grains. It never waits for a drawing: what the hand does goes to the drawing thread, and what is on screen comes back from there.
final class StageView: NSView, CALayerDelegate {
    weak var world: World?
    private(set) var stage: Stage?
    private var recipe = Recipe(), area = CGRect.zero, hasShown = false
    private let loop = CAShapeLayer()
    private var pressed: CGPoint?, hasPanned = false, dragged: (spot: Int, start: CGPoint, now: CGPoint)?, lasso: [CGPoint] = []
    private var watching: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layerContentsRedrawPolicy = .never
        loop.fillColor = NSColor(white: 1, alpha: 0.08).cgColor; loop.strokeColor = NSColor(white: 1, alpha: 0.7).cgColor; loop.lineWidth = 1.5; loop.lineDashPattern = [5, 4]; loop.delegate = self
        guard let stage = Stage() else { return }
        self.stage = stage
        stage.layer.delegate = self
        layer?.addSublayer(stage.layer); layer?.addSublayer(loop)
        stage.failed = { [weak self] in MainActor.assumeIsolated { self?.world?.giveUp() } }
        stage.steered = { [weak self] id in DispatchQueue.main.async { self?.world?.steered(to: id) } }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    nonisolated func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }
    func close() { watching.forEach(NotificationCenter.default.removeObserver); watching = []; stage?.layer.removeFromSuperlayer(); stage?.close(); stage = nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watching.forEach(NotificationCenter.default.removeObserver); watching = []
        guard let window else { stage?.setHidden(true); return }
        func watch(_ name: Notification.Name, _ object: Any?, _ act: @escaping @MainActor (StageView) -> Void) {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { act(self) } } })
        }
        watch(NSWindow.didChangeOcclusionStateNotification, window) { $0.matchSight() }
        watch(NSWindow.didChangeScreenNotification, window) { $0.matchPace(); $0.needsLayout = true }
        watch(NSWindow.didChangeBackingPropertiesNotification, window) { $0.needsLayout = true }
        watch(.NSProcessInfoPowerStateDidChange, nil) { $0.matchPace() }
        watch(ProcessInfo.thermalStateDidChangeNotification, nil) { $0.matchPace() }
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        matchPace(); matchSight()
    }
    private func matchSight() { stage?.setHidden(window?.occlusionState.contains(.visible) != true) }
    func matchPace() { stage?.setPace(Power.isLight ? .light : .full, rate: window?.screen?.maximumFramesPerSecond ?? 60) }

    override func layout() {
        super.layout()
        guard let stage else { return }
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        stage.layer.frame = bounds; stage.layer.contentsScale = scale; loop.frame = bounds
        let size = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
        if stage.layer.drawableSize != size { stage.layer.drawableSize = size }
        CATransaction.commit()
        stage.resize(bounds.size, scale: Double(scale), area: area)
    }

    // MARK: Showing a shape

    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func show(_ new: Recipe, in rect: CGRect) {
        guard let stage, rect.width > 40, rect.height > 40, new != recipe || rect != area || !hasShown else { return }
        let old = recipe, isFirst = !hasShown
        recipe = new
        if rect != area { area = rect; if !isFirst { stage.resize(bounds.size, scale: Double(window?.backingScaleFactor ?? 2), area: rect) } }
        hasShown = true
        if isFirst || new.key != old.key || new.kind != old.kind {
            let world = world
            stage.show(in: rect, still: isStill || window?.inLiveResize == true, isNear: world?.isSteering == true, make: new.make) { tableau, scale in
                DispatchQueue.main.async { world?.weigh(scale, tableau.kind) }
            }
        }
        if new.lit != old.lit || isFirst { stage.light(new.lit) }
        if new.isSifting != old.isSifting || isFirst { stage.sift(new.isSifting) }
    }
    /// For tests: the shape last asked for.
    var kindShown: Tableau.Kind { recipe.kind }
    func recentre() { stage?.recentre() }
    func step(_ factor: Double) { stage?.step(factor) }
    /// Lets a pile fall back to where it belongs.
    func settle() { stage?.release() }

    // MARK: Hands

    /// The smallest thing under the pointer that has been opened up far enough to see.
    func place(at point: CGPoint) -> (spot: Int, place: Place)? {
        guard let sight = stage?.sight, area.insetBy(dx: -4, dy: -4).contains(point), let index = Self.spot(at: point, sight) else { return nil }
        return (index, sight.spots[index].place)
    }
    static func spot(at point: CGPoint, _ sight: Stage.Sight) -> Int? {
        let eye = sight.view, spots = sight.spots, kind = sight.tableau.kind
        guard kind != .rest, eye.zoom > 0 else { return nil }
        let x = eye.x + (Double(point.x) - eye.midX) / eye.zoom, y = eye.y + (Double(point.y) - eye.midY) / eye.zoom
        var found: Int?
        for (index, spot) in spots.enumerated() where spot.depth > 0 || kind != .disk && kind != .list {
            if let parent = spot.parent, spots[parent].depth > 0, found != parent { continue }
            if spot.contains(x, y), spot.radius * eye.zoom > 1.5 { found = index }
        }
        // Stop at the level whose name is showing.
        guard kind == .disk || kind == .list else { return found }
        let limit = Double(min(sight.area.width, sight.area.height)) * 0.82
        while let index = found, let parent = spots[index].parent, spots[parent].depth > 0, spots[parent].radius * eye.zoom * 2 <= limit { found = parent }
        return found
    }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private func line(_ sight: Stage.Sight) -> Double { sight.view.midY + ((sight.tableau.line ?? 0) - sight.view.y) * sight.view.zoom }

    override func mouseMoved(with event: NSEvent) { world?.point(at: place(at: point(event))?.place) }
    override func mouseExited(with event: NSEvent) { world?.point(at: nil) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let at = point(event)
        pressed = at; hasPanned = false; lasso = []
        if recipe.kind == .sieve || recipe.kind == .one, let found = place(at: at) { dragged = (found.spot, at, at) }
        else if event.modifierFlags.contains(.shift), recipe.kind == .disk { lasso = [at] }
    }
    override func mouseDragged(with event: NSEvent) {
        let at = point(event)
        guard let stage, let start = pressed, hasPanned || hypot(at.x - start.x, at.y - start.y) > 3 else { return }
        hasPanned = true
        if let held = dragged {
            let line = line(stage.sight), was = Double(held.now.y) > line
            dragged?.now = at
            stage.hold(held.spot, by: CGPoint(x: at.x - held.start.x, y: at.y - held.start.y))
            // A tap under the finger as it goes through the mesh.
            if recipe.kind == .sieve, (Double(at.y) > line) != was { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        } else if !lasso.isEmpty {
            lasso.append(at)
            let path = CGMutablePath(); path.addLines(between: lasso); path.closeSubpath(); loop.path = path
        } else if recipe.kind == .layers { stage.scroll(Double(event.deltaY)) } else if recipe.kind == .disk || recipe.kind == .list { stage.pan(Double(event.deltaX), Double(event.deltaY)) }
    }
    override func mouseUp(with event: NSEvent) {
        let at = point(event)
        defer { pressed = nil; dragged = nil; lasso = []; loop.path = nil }
        guard let sight = stage?.sight else { return }
        if let held = dragged, hasPanned {
            guard sight.spots.indices.contains(held.spot) else { settle(); return }
            let place = sight.spots[held.spot].place
            if recipe.kind == .one { world?.thrown(place, by: Double(at.x - held.start.x)); return }
            let line = line(sight), started = Double(held.start.y) > line, ended = Double(at.y) > line
            if started != ended { world?.dropped(place, passes: ended) } else { settle() }
            return
        }
        if lasso.count > 2 {
            let path = CGMutablePath(); path.addLines(between: lasso); path.closeSubpath()
            world?.gather(sight.spots.indices.filter { index in
                let spot = sight.spots[index], middle = CGPoint(x: sight.view.midX + (spot.x - sight.view.x) * sight.view.zoom, y: sight.view.midY + (spot.y - sight.view.y) * sight.view.zoom)
                return spot.depth > 0 && path.contains(middle) && Self.spot(at: middle, sight) == index
            }.map { sight.spots[$0].place })
            return
        }
        guard !hasPanned else { return }
        world?.clicked(place(at: at)?.place, adds: event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command), twice: event.clickCount > 1)
    }
    override func scrollWheel(with event: NSEvent) {
        guard area.contains(point(event)) else { return }
        if recipe.kind == .layers { stage?.scroll(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 12)); return }
        stage?.zoom(by: exp(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.006 : 0.09)), around: point(event))
    }
    override func magnify(with event: NSEvent) { stage?.zoom(by: 1 + Double(event.magnification), around: point(event)) }
    /// The same menu as in the lists.
    override func menu(for event: NSEvent) -> NSMenu? { place(at: point(event)).flatMap { world?.menu(for: $0.place) } }
}

/// When the Mac has little to spare, Sift moves less.
enum Power {
    static var isLight: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical || isLow
    }
    /// Why long work should wait, or nil.
    static var pause: String? {
        let heat = ProcessInfo.processInfo.thermalState
        return heat == .serious || heat == .critical ? "Waiting for your Mac to cool down" : isLow ? "Waiting, because the battery is low" : nil
    }
    /// A fifth of the battery or less, and not plugged in. Looked up at most once a minute.
    private static var isLow: Bool {
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        if now.timeIntervalSince(looked) > 60 || now < looked {
            looked = now
            low = false
            if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue, let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
                low = list.contains { one in
                    guard let about = IOPSGetPowerSourceDescription(info, one)?.takeUnretainedValue() as? [String: Any], let left = about[kIOPSCurrentCapacityKey] as? Int, let most = about[kIOPSMaxCapacityKey] as? Int, most > 0 else { return false }
                    return left * 5 <= most
                }
            }
        }
        return low
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var looked = Date.distantPast, low = false
}
