import AppKit
import SwiftUI

/// Sift's look in one place. The idea is a sieve: pale grains stay, citron grains can fall through.
/// Citron means "this can go" or the main action, and nothing else.
enum Theme {
    static let petrol = Color(hex: 0x0E3B40)
    static let ink = Color(hex: 0x0A2A2E)
    static let citron = Color(hex: 0xD2E34C)
    static let grain = Color(hex: 0xDCE8E6)
    static let hole = Color(hex: 0x5B9094)
    /// Quieter text on petrol.
    static let soft = Color(hex: 0xA3BFBE)

    static let surface = Color(light: 0xEEF2F1, dark: 0x0A181A)
    static let raised = Color(light: 0xF9FBFA, dark: 0x11272B)
    static let sidebar = Color(light: 0x0E3B40, dark: 0x0A2A2E)
    static let line = Color(light: 0xCBD6D4, dark: 0x21403F)
    /// Icons, links and selected tabs.
    static let accent = Color(light: 0x14606A, dark: 0x7CC3C8)
    /// Behind white, as in switches and ticks.
    static let control = Color(light: 0x14606A, dark: 0x2F868D)

    /// Titles and large figures only. Everything else is plain San Francisco.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.expanded) }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// The main action: dark petrol on citron.
struct MainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label.fontWeight(.semibold).foregroundStyle(isEnabled ? Theme.ink : Color.secondary).lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(isEnabled ? Theme.citron : Theme.line.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                .opacity(configuration.isPressed ? 0.75 : 1).contentShape(Rectangle())
        }
    }
}
extension ButtonStyle where Self == MainButtonStyle { static var main: MainButtonStyle { MainButtonStyle() } }

extension View {
    /// The strip under a list, or above one.
    func strip(top: Bool = false) -> some View {
        padding(.horizontal, 16).padding(.vertical, 9).background(Theme.raised)
            .overlay(alignment: top ? .bottom : .top) { Theme.line.frame(height: 1) }
    }
}

extension View {
    /// Section titles scroll with their list. Floating ones sit on a system grey that belongs to no colour here.
    func quietHeaders() -> some View { background(HeaderFixer()) }
}
private struct HeaderFixer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context: Context) {}
    private final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                var place = self?.superview
                while let here = place {
                    if let table = here.firstTable { table.floatsGroupRows = false; return }
                    place = here.superview
                }
            }
        }
    }
}
private extension NSView {
    var firstTable: NSTableView? { self as? NSTableView ?? subviews.lazy.compactMap(\.firstTable).first }
}

/// Sift's mark: a sieve with a few grains dropping through. The app icon draws the same shape.
struct SieveMark: View {
    var size: CGFloat
    var body: some View {
        Canvas { space, box in
            let s = box.width
            func dot(_ x: Double, _ y: Double, _ r: Double, _ color: Color) {
                space.fill(Path(ellipseIn: CGRect(x: s * (x - r), y: s * (y - r), width: s * r * 2, height: s * r * 2)), with: .color(color))
            }
            space.fill(Path(roundedRect: CGRect(origin: .zero, size: box), cornerRadius: s * 0.23), with: .color(Theme.petrol))
            for row in 0..<2 { for column in 0..<3 { dot(0.26 + 0.24 * Double(column), 0.25 + 0.22 * Double(row), 0.082, Theme.grain) } }
            dot(0.38, 0.69, 0.082, Theme.citron)
            dot(0.62, 0.80, 0.082, Theme.citron)
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: size * 0.23).strokeBorder(.white.opacity(0.14)))
        .accessibilityHidden(true)
    }
}

/// What a page shows when it has nothing to list.
struct EmptyPage<Actions: View>: View {
    let title: String
    var description: Text?
    @ViewBuilder var actions: Actions

    init(_ title: String, description: Text? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title; self.description = description; self.actions = actions()
    }
    var body: some View {
        VStack(spacing: 10) {
            SieveMark(size: 52).padding(.bottom, 6)
            Text(title).font(Theme.display(17)).multilineTextAlignment(.center)
            if let description { description.foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400) }
            actions.padding(.top, 6)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension EmptyPage where Actions == EmptyView {
    init(_ title: String, description: Text? = nil) { self.init(title, description: description) { EmptyView() } }
}

/// Tabs as words with a line under the current one.
struct TabStrip<Item: Hashable>: View {
    let items: [Item]
    let current: Item
    let title: (Item) -> String
    let choose: (Item) -> Void
    var body: some View {
        HStack(spacing: 18) {
            ForEach(items, id: \.self) { item in
                let isOn = item == current
                Button { choose(item) } label: {
                    Text(title(item)).fontWeight(isOn ? .semibold : .regular).foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                        .monospacedDigit().lineLimit(1).fixedSize().padding(.vertical, 6)
                        .overlay(alignment: .bottom) { if isOn { Capsule().fill(Theme.accent).frame(height: 2.5) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Tabs")
    }
}

/// How big something is beside the biggest item in the list, in ten grains.
struct GrainBar: View {
    let share: Double
    var body: some View {
        Canvas { space, box in
            let step = box.width / 10, filled = max(1, Int((min(max(share, 0), 1) * 10).rounded()))
            for i in 0..<10 {
                let dot = CGRect(x: step * (Double(i) + 0.5) - 2.4, y: box.height / 2 - 2.4, width: 4.8, height: 4.8)
                space.fill(Path(ellipseIn: dot), with: .color(i < filled ? Theme.accent : Theme.line))
            }
        }
        .frame(width: 74, height: 8).accessibilityHidden(true)
    }
}

/// The disk as grains in a sieve. Every number comes from the disk and the last scan.
struct DiskPanel: View {
    @ObservedObject var model: Model
    @Environment(\.accessibilityReduceMotion) private var isStill
    static let columns = 50, rows = 8

    var body: some View {
        let used = max(model.diskTotal - model.diskFree, 0), count = Self.columns * Self.rows
        let found = model.clean.map { $0.reduce(Int64(0)) { $0 + $1.size } }
        let unit = max(Double(model.diskTotal) / Double(count), 1)
        let usedGrains = min(Int((Double(used) / unit).rounded()), count)
        // Never hide a small find, and never show more than is used.
        let foundGrains = min(found.map { $0 > 0 ? max(1, Int((Double($0) / unit).rounded())) : 0 } ?? 0, usedGrains)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(bytes(model.diskFree)) free").font(Theme.display(32)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    Text("\(bytes(used)) used of \(bytes(model.diskTotal))").monospacedDigit().foregroundStyle(Theme.soft)
                }
                Spacer(minLength: 16)
                if model.isScanning { Text("Scanning…").foregroundStyle(Theme.soft) }
                else if found == nil { Button("Scan this Mac") { model.scan() }.buttonStyle(.main) }
                else { Button("Open Clean Up") { model.page = .cleanup }.buttonStyle(.main) }
            }
            Grains(used: usedGrains, found: foundGrains, isSifting: model.isScanning && !isStill)
            .aspectRatio(CGFloat(Self.columns) / CGFloat(Self.rows), contentMode: .fit)
            .accessibilityElement()
            .accessibilityLabel("Disk: \(bytes(used)) used, \(bytes(model.diskFree)) free" + (found.map { ", \(bytes($0)) found by Clean Up" } ?? ""))
            HStack(spacing: 16) {
                key("Used", Theme.grain)
                if let found { key("Found by Clean Up: \(bytes(found))", Theme.citron) }
                key("Free", nil)
                Spacer(minLength: 0)
                Text("One grain is about \(bytes(Int64(unit)))")
            }
            .font(.callout).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1)
            if found == nil {
                Text("Scanning changes nothing, and what you clean from the results goes to the Trash first.").font(.callout).foregroundStyle(Theme.soft)
            }
        }
        .padding(20).background(Theme.petrol, in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .dark)
    }

    private func key(_ name: String, _ color: Color?) -> some View {
        HStack(spacing: 6) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) } else { Circle().strokeBorder(Theme.hole, lineWidth: 1.2).frame(width: 8, height: 8) }
            Text(name)
        }
    }
}

/// The grains themselves. Core Animation moves a few whole layers, so the app draws nothing while they sift.
private struct Grains: NSViewRepresentable {
    let used: Int, found: Int, isSifting: Bool
    func makeNSView(context: Context) -> GrainView { GrainView() }
    func updateNSView(_ view: GrainView, context: Context) { view.show(used: used, found: found, isSifting: isSifting) }
}

private final class GrainView: NSView {
    private static let groups = 6
    private let holes = CAShapeLayer()
    private let kept = (0..<groups).map { _ in CAShapeLayer() }, loose = (0..<groups).map { _ in CAShapeLayer() }
    private var used = 0, found = 0, isSifting = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        holes.fillColor = nil; holes.lineWidth = 1.1; holes.strokeColor = NSColor(Theme.hole).cgColor
        kept.forEach { $0.fillColor = NSColor(Theme.grain).cgColor }
        loose.forEach { $0.fillColor = NSColor(Theme.citron).cgColor }
        ([holes] + kept + loose).forEach { layer?.addSublayer($0) }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); draw() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); draw() }
    /// Core Animation drops its animations when a view leaves its window, as when the page changes mid-scan.
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil, isSifting { move() } }

    func show(used: Int, found: Int, isSifting: Bool) {
        if (used, found) != (self.used, self.found) { self.used = used; self.found = found; draw() }
        if isSifting != self.isSifting { self.isSifting = isSifting; move() }
    }

    private func draw() {
        let step = bounds.width / CGFloat(DiskPanel.columns), r = step * 0.33, count = DiskPanel.columns * DiskPanel.rows
        guard step > 0 else { return }
        let empty = CGMutablePath(), pale = kept.map { _ in CGMutablePath() }, citron = loose.map { _ in CGMutablePath() }
        for i in 0..<count {
            let column = i / DiskPanel.rows, row = i % DiskPanel.rows
            let dot = CGRect(x: step * (CGFloat(column) + 0.5) - r, y: step * (CGFloat(row) + 0.5) - r, width: r * 2, height: r * 2)
            // Neighbours land in different groups, so they move apart from each other.
            let group = (column * 2 + row * 5 + column / 3) % Self.groups
            if i >= used { empty.addEllipse(in: dot.insetBy(dx: 0.6, dy: 0.6)) } else { (i >= used - found ? citron : pale)[group].addEllipse(in: dot) }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (shape, path) in zip([holes] + kept + loose, [empty] + pale + citron) { shape.path = path; shape.contentsScale = window?.backingScaleFactor ?? 2 }
        CATransaction.commit()
    }

    private func move() {
        let reach = bounds.width / CGFloat(DiskPanel.columns) * 0.14
        for (index, shape) in zip(kept.indices, kept).map({ ($0, $1) }) + zip(loose.indices, loose).map({ ($0, $1) }) {
            for (axis, period) in [("x", 0.90), ("y", 1.05)] {
                let path = "transform.translation.\(axis)", now = shape.presentation()?.value(forKeyPath: path) as? CGFloat ?? 0
                if isSifting {
                    let phase = Double(index) * (axis == "x" ? 1.7 : 2.3), sway = CAKeyframeAnimation(keyPath: path)
                    sway.values = (0...12).map { sin(phase + Double($0) / 12 * 2 * .pi) * reach }
                    sway.duration = period; sway.repeatCount = .infinity
                    sway.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
                    shape.add(sway, forKey: axis)
                } else {
                    let rest = CABasicAnimation(keyPath: path)
                    rest.fromValue = now; rest.toValue = 0; rest.duration = 0.8; rest.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    shape.add(rest, forKey: axis)
                }
            }
        }
    }
}

/// A titled group of rows split by hairlines, without a card around them.
struct Block<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            Theme.line.frame(height: 1)
            content
        }
    }
}
