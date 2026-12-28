import SwiftUI

/// A round tick. Citron where ticking means "this can go", petrol everywhere else.
struct GrainTick: ToggleStyle {
    var goes = false
    var showsLabel = true
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, goes: goes, showsLabel: showsLabel) }
    private struct Face: View {
        let configuration: Configuration, goes: Bool, showsLabel: Bool
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(configuration.isOn ? (goes ? Theme.citron : Theme.control) : .clear)
                        Circle().strokeBorder(configuration.isOn ? (goes ? Theme.goEdge : .clear) : Theme.edge, lineWidth: 1.5)
                        if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(goes ? Theme.ink : .white) }
                    }
                    .frame(width: 18, height: 18)
                    if showsLabel { configuration.label }
                }
                .opacity(isEnabled ? 1 : 0.45).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox) }
        }
    }
}

/// A switch with a grain for its knob. Its label is only for VoiceOver, since the row beside it already says it.
struct GrainSwitch: ToggleStyle {
    var goes = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, goes: goes) }
    private struct Face: View {
        let configuration: Configuration, goes: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var isStill
        var body: some View {
            let isOn = configuration.isOn
            Button { configuration.isOn.toggle() } label: {
                Capsule().fill(isOn ? (goes ? Theme.citron : Theme.control) : .clear)
                    .overlay(Capsule().strokeBorder(isOn ? (goes ? Theme.goEdge : .clear) : Theme.edge, lineWidth: 1.5))
                    .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(isOn ? (goes ? Theme.ink : .white) : Theme.edge).frame(width: 12, height: 12).padding(4) }
                    .frame(width: 36, height: 20).opacity(isEnabled ? 1 : 0.4).contentShape(Rectangle())
                    .animation(isStill ? nil : .snappy(duration: 0.18), value: isOn)
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
        }
    }
}

/// Ten grains showing how something compares with the largest beside it.
struct ShareDots: View {
    let share: Double
    var body: some View {
        Canvas { space, size in
            let step = size.width / 10, filled = share > 0 ? max(1, Int((share * 10).rounded())) : 0
            for i in 0..<10 {
                let dot = Path(ellipseIn: CGRect(x: (CGFloat(i) + 0.5) * step - 2.2, y: size.height / 2 - 2.2, width: 4.4, height: 4.4))
                space.fill(dot, with: .color(i < filled ? Theme.accent : Theme.line))
            }
        }
        .frame(width: 66, height: 8).accessibilityHidden(true)
    }
}

/// The last minute as columns of grains, newest on the right.
struct GrainChart: View {
    let values: [Double]
    let top: Double
    let color: Color
    var body: some View {
        Canvas { space, size in
            let rows = 6, columns = 30, step = min(size.width / CGFloat(columns), size.height / CGFloat(rows)), r = step * 0.36
            let recent = Array(values.suffix(columns))
            for c in 0..<columns {
                let at = c - (columns - recent.count), level = at < 0 ? 0 : min(max(recent[at] / max(top, 0.0001), 0), 1)
                let filled = level > 0.001 ? max(1, Int((level * Double(rows)).rounded())) : 0
                for row in 0..<rows {
                    let dot = Path(ellipseIn: CGRect(x: (CGFloat(c) + 0.5) * step - r, y: size.height - (CGFloat(row) + 0.5) * step - r, width: r * 2, height: r * 2))
                    space.fill(dot, with: .color(row < filled ? color : Theme.line.opacity(0.6)))
                }
            }
        }
        .frame(height: 46).accessibilityHidden(true)
    }
}
