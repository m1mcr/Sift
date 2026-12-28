import SiftField
import SwiftUI

/// Ties a row to its grains: pointing at either lights both.
private struct Linked: ViewModifier {
    let world: World, place: Place
    @ObservedObject var hover: Hover
    func body(content: Content) -> some View {
        content.background { RoundedRectangle(cornerRadius: 6).fill(Theme.picked.opacity(hover.place?.id == place.id ? 0.6 : 0)).padding(.horizontal, -8).padding(.vertical, -3) }
            .onHover { if $0 { world.point(at: place) } else if hover.place?.id == place.id { world.point(at: nil) } }
    }
}
extension View {
    @ViewBuilder func linked(_ world: World, _ id: String, _ name: String, _ size: Int64?) -> some View {
        if world.isOn { modifier(Linked(world: world, place: Place(id: id, name: name, size: size ?? 0, tone: .mid), hover: world.hover)) } else { self }
    }
}
