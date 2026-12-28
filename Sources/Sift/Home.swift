import SiftCore
import SiftField
import SwiftUI

/// Home: three questions, and then the whole disk as rows. A row opens into its own rows, and all of them can become the map.
struct HomeView: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    var body: some View {
        GeometryReader { space in
            let isSmall = space.size.height < 560
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(HomeText.when(model)).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1)
                    if model.waiting != nil { ProgressView().controlSize(.small); Button("Stop") { model.stopWaiting() }.buttonStyle(.quiet) }
                }
                .frame(height: 24)
                Questions(model: model, world: world, isSmall: isSmall).padding(.top, isSmall ? 6 : 16).padding(.bottom, isSmall ? 14 : 30).noGrains()
                HStack(spacing: 8) {
                    Text("Your disk").font(Theme.display(isSmall ? 18 : 22)).foregroundStyle(.white).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if model.world.isOn { Button("Map") { world.openMap() }.buttonStyle(.quiet).help("The same grains as a map you can zoom into (or pinch)") }
                    SweepPair(model: model)
                    Button { model.isSettingWarning = true } label: { Image(systemName: "bell").frame(height: 16) }.buttonStyle(.quiet).lit(model.spot == "warn").help("Tell me when space is low").accessibilityLabel("Low space warning")
                    if model.found != nil { Button { model.scan() } label: { Image(systemName: "arrow.clockwise").frame(height: 16) }.buttonStyle(.quiet).lit(model.spot == "scan").disabled(model.isScanning).help("Scan again (⌘R)").accessibilityLabel("Scan again") }
                }
                .padding(.bottom, isSmall ? 6 : 12).noGrains()
                RowsView(model: model, world: world, hover: world.hover, places: world.root.children, slots: max(world.root.children.count, 1), most: world.root.children.map(\.size).max() ?? 0).frame(maxHeight: CGFloat(max(world.root.children.count, 1)) * 58)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 32).padding(.top, 6).padding(.bottom, 18)
        }
    }
}

/// What can go, what grew, and how much is needed. Each has one figure and one thing to do.
private struct Questions: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    let isSmall: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 28) { go; grew; need }.controlSize(.large)
    }

    private func part(_ question: String, _ figure: String, _ tint: Color, _ detail: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(question).foregroundStyle(Theme.soft).lineLimit(1)
            Text(figure).font(Theme.display(isSmall ? 30 : 38)).foregroundStyle(tint).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(detail).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(2, reservesSpace: true).help(detail)
            HStack(spacing: 8) { buttons() }.padding(.top, 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .contain).accessibilityLabel(question)
    }

    @ViewBuilder private var go: some View {
        let isLooking = model.isScanning && !model.isQuiet
        part("What can go?", isLooking ? "Sifting…" : model.found.map { $0 == 0 ? "Nothing" : bytes($0) } ?? "Not scanned", (model.found ?? 0) > 0 && !isLooking ? Theme.citron : .white,
             HomeText.split(model) ?? (isLooking ? "Nothing changes while Sift looks." : model.found == nil ? "A scan changes nothing on your Mac." : "There is nothing to clear right now.")) {
            if isLooking { Button("Stop") { model.cancel() }.buttonStyle(.quiet).help("Stop and keep the previous results") }
            else if model.found == nil { Button("Scan this Mac") { model.scan() }.buttonStyle(.main).lit(model.spot == "scan").disabled(model.isRestoring) }
            else {
                Button("Go Through It") { model.open(.cleanup); model.startDeck() }.buttonStyle(.main).disabled((model.clean ?? []).isEmpty).fixedSize().help("One thing at a time: keep it or let it go (⌘D). Nothing moves until you review it.")
                Button("Choose") { model.setMesh() }.buttonStyle(.quiet).fixedSize().lit(model.spot == "mesh").help("Choose what goes by size, age, label and kind (⌘E). Nothing moves until you review it.").accessibilityLabel("Choose What Goes")
            }
        }
    }

    /// Only ever from real scans on two different days.
    @ViewBuilder private var grew: some View {
        let change = model.change, first = change?.grew.first, day = change.map { $0.since.formatted(.dateTime.day().month(.wide)) } ?? ""
        part("What grew?", first.map { "+" + bytes($0.by) } ?? (change == nil ? "Too soon" : "Not much"), .white,
             first.map { "\($0.name)\($0.isNew ? " is new" : ""), since \(day)" + (change!.grew.count > 1 ? ". \(change!.grew.count - 1) more grew too." : ".") } ?? (change == nil ? "Sift compares days, so this needs a scan on another day." : "Nothing grew by more than 50 MB since \(day).")) {
            if let first { Button("Show It") { model.openGrew(first.id) }.buttonStyle(.quiet).fixedSize().help("Show \(first.name)") }
            Button("Compare Days") { model.open(.grew) }.buttonStyle(.quiet).fixedSize().help("See what changed between any two saved days")
        }
    }

    @ViewBuilder private var need: some View {
        part("Need more space?", bytes(model.diskFree), .white, "Free now. Sift finds the safest way to add to it.") {
            ForEach([5, 20, 50] as [Int64], id: \.self) { amount in
                Button("\(amount) GB") { model.needSpace(amount * 1_000_000_000) }.buttonStyle(.quiet).fixedSize().accessibilityLabel("Free up \(amount) GB")
            }
            Button { model.needSpace() } label: { Image(systemName: "ellipsis").frame(height: 16) }.buttonStyle(.quiet).lit(model.spot == "aim").help("Another amount (⌘U)").accessibilityLabel("Free up another amount")
        }
        .disabled(model.found == nil)
    }
}

/// Inside something: the same rows, one level down.
struct PlaceRows: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    var body: some View {
        GeometryReader { space in
            let slots = World.slots(in: space.size.height - World.foot), all = world.here.children
            VStack(alignment: .leading, spacing: 0) {
                RowsView(model: model, world: world, hover: world.hover, places: world.shown(slots), slots: slots, most: all.map(\.size).max() ?? 0)
                    .overlay { WheelCatch { world.turn($0, slots: slots) } }
                HStack(spacing: 10) {
                    if all.count > slots {
                        Text("\(world.first + 1) to \(min(world.first + slots, all.count)) of \(all.count)").monospacedDigit().foregroundStyle(Theme.soft)
                        Button { world.turn(-slots, slots: slots) } label: { Image(systemName: "chevron.up") }.disabled(world.first == 0).help("Larger ones").accessibilityLabel("Larger ones")
                        Button { world.turn(slots, slots: slots) } label: { Image(systemName: "chevron.down") }.disabled(world.first + slots >= all.count).help("Smaller ones").accessibilityLabel("Smaller ones")
                    }
                }
                .buttonStyle(.quiet).frame(height: World.foot, alignment: .center)
            }
        }
        .padding(.horizontal, 32)
    }
}

/// Names and figures as real text, with the grains between them. Without grains, a plain bar takes their place.
struct RowsView: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    @ObservedObject var hover: Hover
    let places: [Place], slots: Int, most: Int64
    var body: some View {
        GeometryReader { space in
            let tall = space.size.height / CGFloat(max(slots, 1)), name = min(max(space.size.width * 0.26, 170), 290), most = Double(max(most, 1))
            ZStack(alignment: .topLeading) {
                if world.isOn { Color.clear.grainSlot().padding(.leading, name + 14).padding(.trailing, 104) }
                VStack(spacing: 0) {
                    ForEach(places) { place in
                        let isOn = hover.place?.id == place.id, isPicked = world.picked.contains { $0.id == place.id }, pick = place.id.contains("/") || place.id.contains(":") ? world.pick(place) : nil
                        Button { world.clicked(place, adds: NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.command), twice: (NSApp.currentEvent?.clickCount ?? 1) > 1) } label: {
                            HStack(spacing: 14) {
                                HStack(spacing: 7) {
                                    if isPicked { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.citron) } else if pick?.lock() != nil { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Theme.soft) }
                                    Text(place.name).fontWeight(isOn || isPicked ? .semibold : .regular).lineLimit(tall > 40 ? 2 : 1).truncationMode(.middle)
                                    if !world.here.id.isEmpty, let advice = pick?.advice { Image(systemName: SafetyBadge(advice: advice).symbol).font(.caption).foregroundStyle(SafetyBadge(advice: advice).color).help(advice.rawValue).accessibilityHidden(true) }
                                }
                                .frame(width: name, alignment: .leading)
                                GeometryReader { bar in
                                    if !world.isOn { Capsule().fill(place.tone == .go ? Theme.citron : place.tone == .hole || place.tone == .gone ? Theme.hole.opacity(0.5) : Theme.grain.opacity(place.tone == .dim ? 0.45 : 0.8)).frame(width: max(bar.size.width * CGFloat(Double(max(place.size, 0)) / most), 4), height: 9).frame(maxHeight: .infinity) }
                                }
                                Text(bytes(place.size)).monospacedDigit().foregroundStyle(place.tone == .go ? Theme.citron : .white).lineLimit(1).fixedSize()
                                    .frame(width: 80, alignment: .trailing)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.hole).opacity(place.opens ? 1 : 0).frame(width: 10)
                            }
                            .foregroundStyle(.white).frame(height: tall).background { if isOn || isPicked { RoundedRectangle(cornerRadius: 8).fill(.white.opacity(isPicked ? 0.10 : 0.05)).padding(.horizontal, -10).padding(.vertical, 1) } }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).onHover { if $0 { world.point(at: place) } else if hover.place?.id == place.id { world.point(at: nil) } }
                        .contextMenu { menu(place) }
                        .accessibilityLabel("\(place.name), \(bytes(place.size))\(ShareKind(rawValue: place.id).map { ". " + $0.meaning } ?? "")\(pick?.advice.map { ". " + $0.rawValue } ?? "")\(pick?.lock().map { ". Locked: " + $0 } ?? "")")
                        .accessibilityHint(place.opens ? "Opens it" : pick == nil ? "" : "Selects it").accessibilityAddTraits(isPicked ? .isSelected : [])
                    }
                }
                .noGrains()
            }
            .contentShape(Rectangle())
            .simultaneousGesture(MagnifyGesture().onChanged { pinch in if world.isOn, !world.isMap, pinch.magnification > 1.12 { world.openMap() } })
        }
    }

    @ViewBuilder private func menu(_ place: Place) -> some View {
        if place.opens { Button("Look Inside") { world.go(to: place) } }
        if let page = ShareKind(rawValue: place.id)?.page { Button("Open the \(page.rawValue) List") { model.open(page) } }
        if let pick = world.pick(place) {
            Button("Is This Safe to Delete?…") { model.askAbout([pick]) }
            if let path = place.path { Button("Show in Finder") { Model.reveal(path) }; Button("Copy Path") { Model.copy(path) } }
            if let lock = pick.lock() { Divider(); Text("Sift won't remove this. \(lock).") } else { Divider(); Button("Remove…") { model.askToRemove([pick]) } }
        }
    }
}

/// Turns the rows with the wheel or two fingers. Everything else goes through to the rows below.
private struct WheelCatch: NSViewRepresentable {
    let turn: (Int) -> Void
    func makeNSView(context: Context) -> Catcher { let view = Catcher(); view.turn = turn; return view }
    func updateNSView(_ view: Catcher, context: Context) { view.turn = turn }
    final class Catcher: NSView {
        var turn: (Int) -> Void = { _ in }
        private var left = 0.0
        override func hitTest(_ point: NSPoint) -> NSView? { NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil }
        override func scrollWheel(with event: NSEvent) {
            if event.phase == .began { left = 0 }
            left -= Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 34)
            let rows = Int(left / 34)
            if rows != 0 { left -= Double(rows) * 34; turn(rows) }
        }
    }
}
