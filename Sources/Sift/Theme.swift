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

    static let surface = Color(light: 0xEEF2F1, dark: 0x071315)
    static let raised = Color(light: 0xF9FBFA, dark: 0x0F2327)
    /// The petrol behind the top bar, home and the lists of pages.
    static let deep = Color(light: 0x0E3B40, dark: 0x0B3035)
    static let depth = Color(light: 0x0A2D32, dark: 0x061A1D)
    /// Behind a selected row.
    static let picked = Color(light: 0xD3E3E3, dark: 0x1B4146)
    /// The edge of a tick or switch that is off, and of a citron one on a light page.
    static let edge = Color(light: 0x7E9593, dark: 0x5B8286)
    static let goEdge = Color(light: 0x8C9A20, dark: 0xD2E34C)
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

/// A quieter action beside the main one, on petrol.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label.foregroundStyle(isEnabled ? Theme.grain : Theme.soft.opacity(0.6)).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.white.opacity(configuration.isPressed ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }
    }
}
/// The same button where the background follows light and dark.
struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label.foregroundStyle(isEnabled ? .primary : .tertiary).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }
    }
}
extension ButtonStyle where Self == QuietButtonStyle { static var quiet: QuietButtonStyle { QuietButtonStyle() } }

/// How much further in a page's contents start, so they line up with its title.
private struct EdgeKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues { var edge: CGFloat { get { self[EdgeKey.self] } set { self[EdgeKey.self] = newValue } } }
private struct Inset: ViewModifier {
    let least: CGFloat
    @Environment(\.edge) private var edge
    func body(content: Content) -> some View { content.padding(.leading, least + edge).padding(.trailing, least) }
}

extension View {
    /// The controls above a list, or the bar under one.
    func strip(top: Bool = false) -> some View {
        buttonStyle(BarButtonStyle()).modifier(Inset(least: 24)).padding(.top, top ? 0 : 12).padding(.bottom, top ? 10 : 12)
            .background(top ? Color.clear : Theme.raised)
            .overlay(alignment: .top) { if !top { Theme.line.frame(height: 1) } }
    }
    /// A row of any list: roomy, without lines, and in Sift's colours when picked.
    func plainRow(_ isPicked: Bool = false) -> some View {
        padding(.vertical, 5).environment(\.backgroundProminence, .standard).listRowSeparator(.hidden)
            .listRowBackground(RoundedRectangle(cornerRadius: 7).fill(isPicked ? Theme.picked : .clear).padding(.horizontal, 6))
    }
}

extension View {
    /// Section titles scroll with their list, and rows draw their own highlight, so no system grey or blue shows.
    func quietList() -> some View { background(ListFixer()).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 34).modifier(Inset(least: 8)) }
}
private struct ListFixer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context: Context) {}
    private final class Finder: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); fix(tries: 8) }
        override func layout() { super.layout(); fix(tries: 1) }
        /// The list can arrive a moment after this view does, and SwiftUI sometimes sets these back.
        /// Every list in Sift looks like this, so it doesn't matter which one is found.
        private func fix(tries: Int) {
            DispatchQueue.main.async { [weak self] in
                guard let content = self?.window?.contentView else { return }
                for table in content.tables {
                    if table.floatsGroupRows { table.floatsGroupRows = false }
                    if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
                }
                if tries > 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.fix(tries: tries - 1) } }
            }
        }
    }
}
private extension NSView {
    var tables: [NSTableView] { (self as? NSTableView).map { [$0] } ?? subviews.flatMap(\.tables) }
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
