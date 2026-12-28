import AppKit
import SiftCore
import SiftField
import SwiftUI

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
