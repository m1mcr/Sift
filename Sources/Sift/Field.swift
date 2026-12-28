import AppKit
import SiftCore
import SiftField
import SwiftUI

/// What the grains should show. The same grains stay on screen everywhere and only move between shapes.
struct FieldSpec: Equatable {
    enum Tone { case go, pale, mid, dim, gone, hole }
    /// Clusters at home, one disc behind a place's pages, a strip in a page's heading, and a dotted line where the disk isn't the subject.
    enum Shape { case clusters, disc, strip, line, world }
    struct Group: Equatable, Identifiable { let id: String, name: String; let size: Int64; let count: Int; let tone: Tone }
    static let grains = 500
    var groups: [Group]
    var shape: Shape
    var rows = 5
    /// The group that stands out while the rest step back.
    var focus: String?
    var isSifting = false
    /// The folder being divided, in Folder Sizes.
    var folder: String?
}

extension ShareKind {
    var tone: FieldSpec.Tone {
        switch self { case .clean: .go; case .apps, .unsorted: .pale; case .hidden: .mid; case .other: .dim; case .trash: .gone; case .free: .hole }
    }
    /// Where clicking it leads.
    var page: Page? {
        switch self { case .clean: .cleanup; case .apps: .apps; case .hidden: .hidden; case .other: .explorer; case .trash: .history; case .unsorted, .free: nil }
    }
}
extension Page {
    var share: ShareKind? { ShareKind.allCases.first { $0.page == self && $0 != .other } }
}

extension Model {
    var fieldSpec: FieldSpec {
        var spec = FieldSpec(groups: diskGroups, shape: .clusters, focus: hovered)
        if let index {
            spec.shape = .disc
            spec.focus = index.pages.indices.contains(cursor) ? index.pages[cursor].share.map(\.rawValue) : nil
        } else if page == .explorer {
            spec.shape = .strip; spec.groups = folderGroups; spec.folder = folder
            if spec.focus == nil, selected.count == 1, let one = selected.first, folderGroups.contains(where: { $0.id == one }) { spec.focus = one }
        } else if let share = page.share {
            spec.shape = .strip; spec.focus = hovered ?? share.rawValue
        } else if !isHome { spec.shape = .line }
        if !spec.groups.contains(where: { $0.id == spec.focus }) { spec.focus = nil }
        spec.isSifting = isScanning && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        return spec
    }

    var diskGroups: [FieldSpec.Group] {
        let counts = DiskShares.grains(for: shares.map(\.size), of: FieldSpec.grains)
        return zip(shares, counts).map { FieldSpec.Group(id: $0.kind.rawValue, name: $0.kind.rawValue, size: $0.size, count: $1, tone: $0.kind.tone) }
    }

    /// The largest things in the open folder, and one group for the rest.
    var folderGroups: [FieldSpec.Group] {
        let shown = entries.filter { $0.size > 0 }, top = shown.prefix(10), rest = shown.dropFirst(10).reduce(0) { $0 + $1.size }
        guard !top.isEmpty else { return [FieldSpec.Group(id: "nothing", name: isMeasuring ? "Measuring" : "Empty", size: 0, count: FieldSpec.grains, tone: isMeasuring ? .dim : .hole)] }
        let counts = DiskShares.grains(for: top.map(\.size) + [rest], of: FieldSpec.grains), tones: [FieldSpec.Tone] = [.pale, .mid, .dim]
        return top.enumerated().map { FieldSpec.Group(id: Explorer.normal($1.path), name: $1.name, size: $1.size, count: counts[$0], tone: tones[$0 % 3]) }
            + (rest > 0 ? [FieldSpec.Group(id: "rest", name: "\(shown.count - 10) smaller", size: rest, count: counts[top.count], tone: .hole)] : [])
    }
}

/// Where a screen keeps room for the grains.
struct SlotKey: PreferenceKey {
    static let defaultValue: [FieldSpec.Shape: Anchor<CGRect>] = [:]
    static func reduce(value: inout [FieldSpec.Shape: Anchor<CGRect>], nextValue: () -> [FieldSpec.Shape: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}
extension View {
    func grainSlot(_ shape: FieldSpec.Shape) -> some View { anchorPreference(key: SlotKey.self, value: .bounds) { [shape: $0] } }
}

struct GrainField: NSViewRepresentable {
    let spec: FieldSpec
    let area: CGRect?
    func makeNSView(context: Context) -> FieldView { FieldView() }
    func updateNSView(_ view: FieldView, context: Context) { if let area { view.show(spec, in: area) } }
}

/// Core Animation moves the grains, so Sift itself does nothing between changes, and any change can interrupt the last one.
final class FieldView: NSView {
    private final class Grain { let layer = CALayer(); var group = "", place = CGPoint.zero, scale: CGFloat = 1, strength: CGFloat = 1, tone: FieldSpec.Tone? }
    private static let size: CGFloat = 20
    private let crowds = (0..<6).map { _ in CALayer() }
    private var grains: [Grain] = []
    private var spec: FieldSpec?, area = CGRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        crowds.forEach { layer?.addSublayer($0) }
        for i in 0..<FieldSpec.grains {
            let grain = Grain()
            grain.layer.bounds = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
            grain.layer.cornerRadius = Self.size / 2
            crowds[(i * 5 + i / 7) % 6].addSublayer(grain.layer)
            grains.append(grain)
        }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    /// Core Animation drops its animations when a view leaves its window.
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil, spec?.isSifting == true { sway(true) } }

    /// Looked up once for each change rather than once for each grain.
    private static func paint(_ tone: FieldSpec.Tone, _ strength: CGFloat) -> Paint {
        func color(_ hex: UInt32, _ alpha: CGFloat) -> CGColor { NSColor(hex: hex).withAlphaComponent(alpha * strength).cgColor }
        return switch tone {
        case .go: Paint(fill: color(0xD2E34C, 1))
        case .pale: Paint(fill: color(0xDCE8E6, 1))
        case .mid: Paint(fill: color(0x86B3B2, 1))
        case .dim: Paint(fill: color(0x4A7F84, 1))
        case .gone: Paint(fill: .clear, ring: color(0xD2E34C, 0.75), width: 5)
        case .hole: Paint(fill: .clear, ring: color(0x5B9094, 1), width: 2.4)
        }
    }
    private struct Paint { let fill: CGColor; var ring = CGColor.clear, width: CGFloat = 0 }

    func show(_ new: FieldSpec, in rect: CGRect) {
        guard rect.width > 1, rect.height > 1, new != spec || rect != area else { return }
        let old = spec, oldArea = area
        let moves = old?.groups != new.groups || old?.shape != new.shape || rect != area
        spec = new; area = rect
        if (old?.isSifting ?? false) != new.isSifting { sway(new.isSifting) }

        let (scale, places) = Self.arrange(new, in: rect)
        if moves { deal(new) }
        let start = moves ? zoom(from: old, oldArea, to: new, rect) : nil
        // Resizing the window should follow the mouse, not trail behind it.
        let resizing = old != nil && old?.shape == new.shape && old?.groups == new.groups && rect.size != oldArea.size
        let travels = old != nil && !resizing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var next: [String: Int] = [:]
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let looks = Dictionary(uniqueKeysWithValues: new.groups.map { group in
            // Stepping back is part of the colour. See-through layers cost far more to draw.
            let strength: CGFloat = new.focus == nil || new.focus == group.id ? 1 : new.shape == .disc ? 0.2 : 0.42
            return (group.id, (tone: group.tone, strength: strength, paint: Self.paint(group.tone, strength)))
        })
        for (i, grain) in grains.enumerated() {
            let k = next[grain.group, default: 0]; next[grain.group] = k + 1
            guard let spots = places[grain.group], k < spots.count, let look = looks[grain.group] else { continue }
            place(grain, at: spots[k], scale: scale, strength: look.strength, tone: look.tone, paint: look.paint, from: start?(grain.group, spots[k]), travels: travels, delay: Double(i % 9) * 0.008)
        }
        CATransaction.commit()
    }

    /// Hands grains to groups. A grain stays with its group if it can, so only what really changed moves over.
    private func deal(_ spec: FieldSpec) {
        var room = Dictionary(uniqueKeysWithValues: spec.groups.map { ($0.id, $0.count) }), spare: [Grain] = []
        for grain in grains { if let left = room[grain.group], left > 0 { room[grain.group] = left - 1 } else { spare.append(grain) } }
        var pool = spare[...]
        for group in spec.groups { for _ in 0..<(room[group.id] ?? 0) { pool.popFirst()?.group = group.id } }
    }

    private static func arrange(_ spec: FieldSpec, in rect: CGRect) -> (scale: CGFloat, places: [String: [CGPoint]]) {
        var places: [String: [CGPoint]] = [:], spacing: CGFloat = 1
        let counts = spec.groups.map(\.count)
        switch spec.shape {
        case .clusters:
            let layout = FieldLayout.clusters(counts, in: rect.size)
            spacing = layout.spacing
            for (group, cluster) in zip(spec.groups, layout.clusters) {
                places[group.id] = (0..<group.count).map { let p = FieldLayout.seed($0, spacing: spacing); return CGPoint(x: rect.minX + cluster.centre.x + p.x, y: rect.minY + cluster.centre.y + p.y) }
            }
        case .disc:
            // The chosen group gathers in the middle, with the rest of the disk around it.
            spacing = min(rect.width, rect.height) / 27
            var seed = 0
            for group in spec.groups.filter({ $0.id == spec.focus }) + spec.groups.filter({ $0.id != spec.focus }) {
                places[group.id] = (0..<group.count).map { let p = FieldLayout.seed(seed + $0, spacing: spacing); return CGPoint(x: rect.midX + p.x, y: rect.midY + p.y) }
                seed += group.count
            }
        case .strip:
            let layout = FieldLayout.strip(counts, in: rect.size, rows: spec.rows)
            spacing = layout.cell
            for (group, points) in zip(spec.groups, layout.points) { places[group.id] = points.map { CGPoint(x: rect.minX + $0.x, y: rect.minY + $0.y) } }
        case .line, .world:
            var seed = 0
            let step = rect.width / CGFloat(FieldSpec.grains)
            for group in spec.groups { places[group.id] = (0..<group.count).map { CGPoint(x: rect.minX + (CGFloat(seed + $0) + 0.5) * step, y: rect.midY) }; seed += group.count }
            return (1.2 / size, places)
        }
        return (spacing * 0.7 / size, places)
    }

    /// Entering a folder opens up its part of the strip. Leaving one folds it back.
    private func zoom(from old: FieldSpec?, _ oldArea: CGRect, to new: FieldSpec, _ rect: CGRect) -> ((String, CGPoint) -> CGPoint?)? {
        guard let old, old.shape == .strip, new.shape == .strip, let from = old.folder, let to = new.folder, from != to else { return nil }
        if let at = old.groups.firstIndex(where: { $0.id == to }) {
            let part = FieldLayout.strip(old.groups.map(\.count), in: oldArea.size, rows: old.rows).segments[at]
            return { _, end in CGPoint(x: oldArea.minX + part.x + (end.x - rect.minX) / rect.width * part.width, y: end.y) }
        }
        if let at = new.groups.firstIndex(where: { $0.id == from }) {
            let part = FieldLayout.strip(new.groups.map(\.count), in: rect.size, rows: new.rows).segments[at]
            return { _, end in CGPoint(x: rect.minX + (end.x - rect.minX - part.x) / max(part.width, 1) * rect.width, y: end.y) }
        }
        return nil
    }

    private func place(_ grain: Grain, at end: CGPoint, scale: CGFloat, strength: CGFloat, tone: FieldSpec.Tone, paint: Paint, from: CGPoint?, travels: Bool, delay: Double) {
        let layer = grain.layer, seen = layer.presentation() ?? layer
        var steps: [CAAnimation] = []
        func step(_ key: String, _ from: Any?, _ to: Any?) { let a = CABasicAnimation(keyPath: key); a.fromValue = from; a.toValue = to; steps.append(a) }
        if grain.place != end || from != nil { step("position", NSValue(point: from ?? seen.position), NSValue(point: end)) }
        if grain.scale != scale { step("transform.scale", seen.value(forKeyPath: "transform.scale"), scale) }
        if grain.tone != tone || grain.strength != strength {
            step("backgroundColor", seen.backgroundColor, paint.fill)
            layer.backgroundColor = paint.fill; layer.borderWidth = paint.width; layer.borderColor = paint.ring
        }
        guard !steps.isEmpty else { return }
        layer.position = end; layer.transform = CATransform3DMakeScale(scale, scale, 1)
        grain.place = end; grain.scale = scale; grain.strength = strength; grain.tone = tone
        guard travels else { layer.removeAllAnimations(); return }
        let move = CAAnimationGroup()
        move.animations = steps; move.duration = 0.5; move.beginTime = CACurrentMediaTime() + delay; move.fillMode = .backwards
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.85, 0.25, 1)
        layer.add(move, forKey: "move")
    }

    /// While a scan runs, six crowds of grains drift against each other.
    private func sway(_ on: Bool) {
        for (index, crowd) in crowds.enumerated() {
            for (axis, period) in [("x", 0.90), ("y", 1.05)] {
                let path = "transform.translation.\(axis)"
                if on {
                    let phase = Double(index) * (axis == "x" ? 1.7 : 2.3), move = CAKeyframeAnimation(keyPath: path)
                    move.values = (0...12).map { sin(phase + Double($0) / 12 * 2 * .pi) * 2.6 }
                    move.duration = period; move.repeatCount = .infinity
                    move.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
                    crowd.add(move, forKey: axis)
                } else {
                    let rest = CABasicAnimation(keyPath: path)
                    rest.fromValue = crowd.presentation()?.value(forKeyPath: path); rest.toValue = 0; rest.duration = 0.6
                    rest.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    crowd.add(rest, forKey: axis)
                }
            }
        }
    }
}

// MARK: Letting go

/// What really happened to a removal or a Put Back.
struct Landing: Identifiable {
    let id = UUID()
    let title: String, message: String
    let moved: Int, stayed: Int
    let isLifting: Bool
    var records: [TrashRecord] = []
}

/// Drops what was moved through the sieve, or lifts what was put back. It only appears once the files have moved.
struct LandingBar: View {
    @ObservedObject var model: Model
    let landing: Landing
    var body: some View {
        let trash = model.shares.first { $0.kind == .trash }?.size ?? 0
        HStack(alignment: .center, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                Text(landing.title).font(Theme.display(22)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                ScrollView { Text(landing.message).foregroundStyle(Theme.soft).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).frame(maxHeight: landing.stayed > 0 ? 92 : 52).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if !landing.isLifting, !landing.records.isEmpty { Button("Put Back") { model.putBack(landing.records) }.buttonStyle(.quiet) }
                    Button("Done") { model.landing = nil }.buttonStyle(.quiet)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Drop(landing: landing).frame(height: 92).accessibilityHidden(true)
                Text(trash > 0 ? "In the Trash, from Sift: \(bytes(trash))" : "Nothing from Sift is in the Trash").font(.callout).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1)
            }
            .frame(width: 300)
        }
        .padding(.horizontal, 24).padding(.vertical, 16).foregroundStyle(.white)
        .background(Theme.ink).environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain).accessibilityLabel(landing.isLifting ? "Put back" : "Moved to the Trash")
    }
}

private struct Drop: NSViewRepresentable {
    let landing: Landing
    func makeNSView(context: Context) -> DropView { DropView() }
    func updateNSView(_ view: DropView, context: Context) { view.show(landing) }
}

/// One grain for each thing, up to 90.
private final class DropView: NSView {
    private var landing: Landing?, shown: UUID?
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    func show(_ new: Landing) { landing = new; play() }
    override func layout() { super.layout(); play() }

    private func play() {
        guard let landing, bounds.width > 1, shown != landing.id else { return }
        shown = landing.id
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        let sieve: CGFloat = 34, dot: CGFloat = 9, step: CGFloat = 12, columns = Int(bounds.width / step)
        func circle(_ color: NSColor, at point: CGPoint) -> CALayer {
            let one = CALayer()
            one.bounds = CGRect(x: 0, y: 0, width: dot, height: dot); one.cornerRadius = dot / 2; one.backgroundColor = color.cgColor; one.position = point
            layer?.addSublayer(one); return one
        }
        let mesh = CAShapeLayer(), path = CGMutablePath()
        for i in 0...columns { path.addEllipse(in: CGRect(x: CGFloat(i) * step - 1.2, y: sieve - 1.2, width: 2.4, height: 2.4)) }
        mesh.path = path; mesh.fillColor = NSColor(Theme.hole).cgColor
        layer?.addSublayer(mesh)

        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, now = CACurrentMediaTime()
        let count = min(landing.moved, 90), wide = min(max(Int(Double(count).squareRoot() * 2.4), 1), columns)
        for i in 0..<count {
            let column = i % wide, row = i / wide, x = bounds.midX + (CGFloat(column) - CGFloat(wide - 1) / 2) * step
            let low = CGPoint(x: x, y: bounds.height - dot / 2 - CGFloat(row) * (step - 1)), high = CGPoint(x: x, y: -dot)
            let grain = circle(NSColor(Theme.citron), at: landing.isLifting ? high : low)
            if landing.isLifting { grain.opacity = 0 }
            guard !still else { continue }
            let travel = CABasicAnimation(keyPath: "position")
            travel.fromValue = NSValue(point: landing.isLifting ? low : high); travel.toValue = NSValue(point: landing.isLifting ? high : low)
            travel.duration = 0.5 + Double((i * 7) % 5) * 0.03
            travel.beginTime = now + 0.25 + Double(i) / Double(max(count, 12)) * 0.45; travel.fillMode = .backwards
            travel.timingFunction = CAMediaTimingFunction(controlPoints: 0.55, 0.05, 0.85, 0.6)
            grain.add(travel, forKey: "fall")
            if landing.isLifting {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1; fade.toValue = 1; fade.duration = travel.duration; fade.beginTime = travel.beginTime; fade.fillMode = .backwards
                grain.add(fade, forKey: "fade")
            }
        }
        // Whatever didn't move stays on the sieve.
        for i in 0..<min(landing.stayed, 12) { _ = circle(.systemOrange, at: CGPoint(x: bounds.width - dot - CGFloat(i) * step, y: sieve - dot / 2 - 2)) }
    }
}
