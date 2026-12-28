import SiftCore
import SiftField
import SwiftUI

extension ShareKind {
    /// Where clicking it leads.
    var page: Page? {
        switch self { case .clean: .cleanup; case .apps: .apps; case .hidden: .hidden; case .other: .explorer; case .trash: .history; case .unsorted, .free: nil }
    }
}
extension Page {
    var share: ShareKind? { ShareKind.allCases.first { $0.page == self && $0 != .other } }
}

/// One part of the bar in a page's heading.
struct StripPart: Identifiable { let id: String, name: String, size: Int64, tone: Place.Tone }

extension Model {
    var diskParts: [StripPart] { world.root.children.map { StripPart(id: $0.id, name: $0.name, size: $0.size, tone: $0.tone) } }

    /// The largest things in the open folder, and one part for the rest.
    var folderParts: [StripPart] {
        let shown = entries.filter { $0.size > 0 }, top = shown.prefix(10), rest = shown.dropFirst(10).reduce(0) { $0 + $1.size }
        guard !top.isEmpty else { return [StripPart(id: "nothing", name: isMeasuring ? "Measuring" : "Empty", size: 0, tone: isMeasuring ? .dim : .hole)] }
        let tones: [Place.Tone] = [.pale, .mid, .dim]
        return top.enumerated().map { StripPart(id: Explorer.normal($1.path), name: $1.name, size: $1.size, tone: tones[$0 % 3]) } + (rest > 0 ? [StripPart(id: "rest", name: "\(shown.count - 10) smaller", size: rest, tone: .hole)] : [])
    }
}

/// Where a screen keeps room for the grains.
struct SlotKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}
extension View {
    func grainSlot() -> some View { anchorPreference(key: SlotKey.self, value: .bounds) { $0 } }
    /// Keeps no room for grains in here, so SwiftUI needn't look through all of it on every change.
    func noGrains() -> some View { preference(key: SlotKey.self, value: nil) }
}
