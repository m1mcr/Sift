import SiftCore
import SiftField
import SwiftUI

/// The grains behind everything. The same ones spell the answer, make the map and lie beside a list.
struct StageLayer: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    @ObservedObject var hover: Hover
    @ObservedObject var monitor: MonitorModel
    let area: CGRect?
    var body: some View {
        ZStack(alignment: .top) {
            StageSurface(world: world, recipe: area.map { world.recipe(in: $0.size) } ?? Recipe(), area: area ?? .zero)
                .opacity(area == nil ? 0 : 1).allowsHitTesting(area != nil && !model.isFinding).accessibilityHidden(true)
            // Deep inside, neighbours pass behind the top bar without showing through it.
            if model.isHome, world.mesh == nil, world.focus != World.disk { Theme.deep.frame(height: RootView.bar).allowsHitTesting(false) }
        }
    }
}

/// Home, when the grains are on: first the answer, and one step in, the whole disk and a way into everything on it.
struct WorldHome: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    @FocusState private var isFocused: Bool

    var body: some View {
        Group { if world.mesh == nil, world.stop == .answer { AnswerView(model: model, world: world) } else { map } }
            .environment(\.colorScheme, .dark)
            .focusable().focused($isFocused).focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in guard world.mesh == nil else { return .ignored }; world.step(press.key == .rightArrow ? 1 : -1); return .handled }
            .onKeyPress(.upArrow) { guard world.mesh == nil, world.stop == .disk else { return .ignored }; if world.focus == World.disk { world.home() } else { world.up() }; return .handled }
            .onKeyPress(keys: [.return, .downArrow]) { _ in
                guard world.mesh == nil else { return .ignored }
                if let place = world.pointed { world.clicked(place, adds: false, twice: true) } else if world.stop == .answer { world.openDisk() } else { return .ignored }
                return .handled
            }
            .onKeyPress(.space) { guard world.mesh == nil, world.stop == .disk, let place = world.pointed else { return .ignored }; world.clicked(place, adds: true, twice: false); return .handled }
            .task { isFocused = true }
            .accessibilityElement(children: .contain).accessibilityLabel("Your disk")
    }

    private var map: some View {
        GeometryReader { space in
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if world.mesh != nil { meshTitle(space.size) } else if world.focus == World.disk { title(space.size) } else { place(space.size) }
                }
                .padding(.horizontal, 32).padding(.top, 8).padding(.bottom, world.focus == World.disk ? 0 : 10)
                .background { if world.focus != World.disk { LinearGradient(colors: [Theme.deep, Theme.deep.opacity(0.92), Theme.deep.opacity(0)], startPoint: .top, endPoint: .bottom).padding(.bottom, -26).allowsHitTesting(false) } }
                HStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        Color.clear.grainSlot(.world).padding(.horizontal, 32).padding(.vertical, 8)
                        if world.mesh == nil, model.found != nil { ZoomButtons(world: world).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, 28).padding(.bottom, 10) }
                        if world.mesh != nil { MeshLine().padding(.horizontal, 32).padding(.vertical, 8).allowsHitTesting(false) }
                    }
                    if world.mesh != nil { MeshPanel(world: world).frame(width: 268) }
                }
                WorldCard(model: model, world: world, hover: world.hover)
            }
        }
    }

    @ViewBuilder private func title(_ size: CGSize) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("Your disk").font(Theme.display(min(size.height * 0.085, 50))).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.4).accessibilityAddTraits(.isHeader)
            Text("\(bytes(model.diskFree)) free. One grain is about \(bytes(world.grain))").monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 12)
            if model.found != nil { Button("Choose What Goes") { world.openMesh() }.buttonStyle(.quiet) }
            Button("Home") { world.home() }.buttonStyle(.quiet).help("Back to what could go (↑ or Esc)")
        }
    }

    @ViewBuilder private func place(_ size: CGSize) -> some View {
        let trail = world.trail
        HStack(spacing: 7) {
            ForEach(Array(trail.dropLast().enumerated()), id: \.element.id) { _, step in
                Button { world.go(to: step) } label: { Text(step.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150, alignment: .leading).fixedSize(horizontal: true, vertical: false) }.buttonStyle(.plain)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Theme.hole).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Theme.soft).padding(.top, 6)
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(world.here.name).font(Theme.display(min(size.height * 0.085, 50))).foregroundStyle(.white).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
            Text(bytes(world.here.size)).font(Theme.display(22)).monospacedDigit().foregroundStyle(world.here.tone == .go ? Theme.citron : Theme.soft).fixedSize()
            Spacer(minLength: 8)
            if let page = ShareKind(rawValue: world.focus)?.page { Button("Open the \(page.rawValue) List") { model.open(page) }.buttonStyle(.quiet) }
            else if world.here.opens, let path = world.here.path { Button("Open in Folder Sizes") { model.browse(path) }.buttonStyle(.quiet) }
            Button("Zoom Out") { world.up() }.buttonStyle(.quiet).help("One level up (↑ or Esc)")
        }
        Text(world.measuring == world.focus ? "Measuring what's inside…" : world.here.children.isEmpty && world.here.opens ? (model.hasFullAccess ? "Nothing to show inside" : "Sift needs Full Disk Access to look inside") : "One grain is about \(bytes(world.grain))")
            .monospacedDigit().foregroundStyle(Theme.soft)
    }

    @ViewBuilder private func meshTitle(_ size: CGSize) -> some View {
        let passing = world.passing, total = world.passingFiles.reduce(0) { $0 + $1.size }
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(passing.isEmpty ? "Nothing would go" : "\(bytes(total)) would go").font(Theme.display(min(size.height * 0.1, 60))).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button("Done") { world.mesh = nil }.buttonStyle(.quiet).help("Back to your disk (Esc)")
        }
        Text("Out of \(bytes(world.items.reduce(0) { $0 + $1.size })) on the sieve, apps included. Drag anything across the line to decide it yourself. Nothing moves until you confirm the review.").monospacedDigit().foregroundStyle(Theme.soft).lineLimit(2)
    }
}

/// One statement: what could go, what grew, and what to do next.
private struct AnswerView: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World

    var body: some View {
        GeometryReader { space in
            let slot = CGRect(x: 32, y: 34, width: max(space.size.width - 64, 1), height: max(space.size.height - 96, 1))
            let y = { (at: Double) -> CGFloat in slot.minY + slot.height * CGFloat(at + 1) / 2 }
            ZStack(alignment: .topLeading) {
                Color.clear.grainSlot(.world).frame(width: slot.width, height: slot.height).offset(x: slot.minX, y: slot.minY)
                Text(HomeText.when(model)).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1).offset(x: slot.minX, y: 6)
                VStack(alignment: .leading, spacing: 10) {
                    Text(HomeText.statement(model)).font(Theme.display(min(max(space.size.height * 0.075, 26), 54))).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.4)
                        .accessibilityLabel(HomeText.headline(model)).accessibilityAddTraits(.isHeader)
                    if let split = HomeText.split(model) { Text(split).font(.title3).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1).minimumScaleFactor(0.7) }
                    grew(isSmall: space.size.height < 520)
                    actions
                }
                .frame(width: slot.width, height: y(World.band.top) - y(World.figure.top + World.figure.height) - 12, alignment: .leading).offset(x: slot.minX, y: y(World.figure.top + World.figure.height) + 4)
                StripNames(model: model, world: world, hover: world.hover, width: slot.width).offset(x: slot.minX, y: y(World.band.top))
                    .frame(height: y(World.band.top + World.band.height) - y(World.band.top) + 50, alignment: .topLeading)
            }
        }
    }

    /// Only ever from a real scan on an earlier day.
    @ViewBuilder private func grew(isSmall: Bool) -> some View {
        if let change = model.change, let first = change.grew.first {
            HStack(spacing: 6) {
                Text("Since \(change.since.formatted(.dateTime.day().month(.wide))):").foregroundStyle(Theme.soft).fixedSize()
                ForEach(change.grew.prefix(isSmall ? 2 : 3)) { one in
                    Button { open(one) } label: {
                        Text("\(one.name) ").foregroundStyle(.white) + Text(one.isNew ? "new, \(bytes(one.by))" : "+\(bytes(one.by))").foregroundStyle(Theme.soft)
                    }
                    .buttonStyle(.quiet).lineLimit(1).accessibilityLabel(one.isNew ? "\(one.name) is new, \(bytes(one.by))" : "\(one.name) grew by \(bytes(one.by))")
                }
                if change.grew.count > 3 { Text("and \(change.grew.count - 3) more").foregroundStyle(Theme.soft).fixedSize() }
            }
            .monospacedDigit().accessibilityElement(children: .contain).accessibilityLabel("What grew, starting with \(first.name)")
        } else if let change = model.change {
            Text("Nothing grew by much since \(change.since.formatted(.dateTime.day().month(.wide))).").foregroundStyle(Theme.soft)
        }
    }
    private func open(_ change: Change) {
        if change.id.hasPrefix("clean:") { let kind = String(change.id.dropFirst(6)); if let group = CleanCategory(rawValue: kind)?.group { model.openGroups.insert(group.rawValue) }; model.open(.cleanup, spot: kind) }
        else { let id = String(change.id.dropFirst(4)), app = model.bloat?.apps.first { ($0.bundleID ?? $0.path) == id }; model.open(.apps, spot: app?.path); if let app { model.selected = [app.path] } }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if model.waiting != nil { ProgressView().controlSize(.small); Text("Checking the real files before the review…").foregroundStyle(Theme.soft); Button("Stop") { model.stopWaiting() }.buttonStyle(.quiet) }
            else if model.isScanning, !model.isQuiet { Button("Stop") { model.cancel() }.buttonStyle(.quiet).help("Stop and keep the previous results") }
            else if model.found == nil { Button("Scan this Mac") { model.scan() }.buttonStyle(.main).lit(model.spot == "scan").disabled(model.isRestoring) }
            else {
                Button("Go Through It") { model.open(.cleanup); model.startDeck() }.buttonStyle(.main).disabled((model.clean ?? []).isEmpty).help("One thing at a time: keep it or let it go (⌘D). Nothing moves until you review it.")
                Button("Choose What Goes") { world.openMesh() }.buttonStyle(.quiet).lit(model.spot == "mesh").help("Set a sieve by size, age, label and kind (⌘E). Nothing moves until you review it.")
                Button("See Your Disk") { world.openDisk() }.buttonStyle(.quiet).help("Everything on it, as grains (↓)")
                Button { model.scan() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.quiet).lit(model.spot == "scan").disabled(model.isQuiet).help("Scan again (⌘R)").accessibilityLabel("Scan again")
            }
            Spacer(minLength: 12)
            SweepPair(model: model)
        }
        .controlSize(.large)
    }
}

/// Real names on the strip of grains, each one a way in.
private struct StripNames: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    @ObservedObject var hover: Hover
    let width: CGFloat
    var body: some View {
        GeometryReader { space in
            let groups = world.root.children, parts = WorldLayout.strip(groups.map(\.size)), named = Self.named(groups, parts, width)
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(groups, parts)), id: \.0.id) { place, part in
                    // A thin part's name ends where the part does, in the room its neighbour leaves.
                    let w = width * part.width, isOn = hover.place?.id == place.id || hover.place?.id == WorldLayout.part(of: place.id), isThin = w < 80 && place.id != groups.first?.id
                    let shift = named[place.id], showsName = shift != nil
                    Button { world.clicked(place, adds: false, twice: true) } label: {
                        VStack(alignment: isThin ? .trailing : .leading, spacing: 0) {
                            Spacer(minLength: 0)
                            if showsName || isOn {
                                Text(place.name).font(.callout.weight(isOn ? .semibold : .regular)).foregroundStyle(isOn ? .white : Theme.soft)
                                Text(bytes(place.size)).font(.callout).foregroundStyle(.white).monospacedDigit()
                            }
                        }
                        .lineLimit(1).fixedSize(horizontal: w < 80, vertical: false).offset(x: shift ?? 0).frame(width: max(w, 10), height: space.size.height, alignment: isThin ? .bottomTrailing : .bottomLeading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).offset(x: width * part.x).onHover { if $0 { world.point(at: place) } else if hover.place?.id == place.id { world.point(at: nil) } }
                    .help("\(place.name), \(bytes(place.size)). \(ShareKind(rawValue: place.id)?.meaning ?? "")")
                    .accessibilityLabel("\(place.name), \(bytes(place.size)). \(ShareKind(rawValue: place.id)?.meaning ?? "")").accessibilityHint("Shows it on the disk")
                }
            }
        }
        .frame(width: width)
    }

    /// The groups whose names have room of their own, and how far each moves over for the next. What can go comes first, and the rest wait for the pointer.
    private static func named(_ groups: [Place], _ parts: [(x: Double, width: Double)], _ width: CGFloat) -> [String: Double] {
        let font = NSFont.preferredFont(forTextStyle: .callout)
        var all = zip(groups, parts).enumerated().map { index, pair -> (id: String, left: Double, right: Double, first: Bool) in
            let (place, part) = pair, w = part.width * width, x = part.x * width
            let text = [place.name, bytes(place.size)].map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            let leads = w >= 80 || index == 0
            return (place.id, leads ? x : x + w - text, leads ? x + min(text, max(w, text)) : x + w, place.tone == .go || place.tone == .gone)
        }
        var kept: [(id: String, left: Double, right: Double, first: Bool)] = [], shifts: [String: Double] = [:]
        // At the end of the strip, a thin part's name gives way to the one after it.
        for i in all.indices.dropLast().reversed() where i > 0 && parts[i].width * width < 80 {
            let over = min(max(all[i].right + 10 - all[i + 1].left, 0), 24)
            all[i].left -= over; all[i].right -= over; shifts[all[i].id] = -over
        }
        for one in all.filter(\.first) + all.filter({ !$0.first }) where !kept.contains(where: { one.left < $0.right + 5 && $0.left < one.right + 5 }) { kept.append(one) }
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.id, shifts[$0.id] ?? 0) })
    }
}

@MainActor enum HomeText {
    /// What the big figure is about: what can go, or before that is known, what is used.
    static func subject(_ model: Model) -> ShareKind { (model.found ?? 0) > 0 ? .clean : model.found == nil ? .unsorted : .other }
    static func figure(_ model: Model) -> String { let found = model.found ?? 0; return bytes(found > 0 ? found : max(model.diskTotal - model.diskFree, 0)) }
    static func statement(_ model: Model) -> String {
        if model.isScanning, !model.isQuiet { return "Sifting…" }
        guard let found = model.found else { return "used. See what can go" }
        return found == 0 ? "used, and nothing to clear" : "could go"
    }
    static func headline(_ model: Model) -> String {
        if model.isScanning, !model.isQuiet { return "Sifting…" }
        guard let found = model.found else { return "See what can go" }
        return found == 0 ? "Nothing to clear" : "\(bytes(found)) could go"
    }
    /// What the headline is made of, so that a smaller figure later on is no surprise.
    static func split(_ model: Model) -> String? {
        guard let clean = model.clean, let found = model.found, found > 0, !model.isScanning || model.isQuiet else { return nil }
        func sum(_ items: [CleanItem]) -> Int64 { items.reduce(0) { $0 + $1.size } }
        let safe = sum(clean.filter { $0.category.advice == .rebuildable && model.canClean($0) }), locked = sum(clean.filter { !model.canClean($0) }), rest = max(found - safe - locked, 0)
        var parts = [safe > 0 ? "\(bytes(safe)) is safe to remove" : "None of it is labelled safe to remove"]
        if rest > 0 { parts.append("\(bytes(rest)) needs a look first") }
        if locked > 0 { parts.append("\(bytes(locked)) is locked for now") }
        return parts.joined(separator: ", ")
    }
    static func when(_ model: Model) -> String {
        if model.isRestoring { return "Opening your last results…" }
        if model.isScanning, !model.isQuiet { return "Nothing changes while Sift looks" }
        let now = model.waiting != nil ? "Checking the real files before the review…" : model.isQuiet ? "Looking again…" : ""
        if let age = model.age { return age + (now.isEmpty ? "" : ". " + now) }
        return now.isEmpty ? "\(bytes(model.diskFree)) free of \(bytes(model.diskTotal))" : now
    }
}

struct SweepPair: View {
    @ObservedObject var model: Model
    var body: some View {
        Group {
            Button(model.isPreparingSweep ? "Checking…" : "Quick Sweep…") { model.sweep(full: false) }.lit(model.spot == "quick")
                .help("Caches and logs. Good for every week or so. You review the list first.")
            Button("Full Sweep…") { model.sweep(full: true) }.lit(model.spot == "full")
                .help("Adds developer downloads, idle projects' build files and unused languages. You review the list first.")
        }
        .buttonStyle(.quiet).disabled(model.isPreparingSweep || model.isRemoving)
    }
}

private struct ZoomButtons: View {
    @ObservedObject var world: World
    var body: some View {
        VStack(spacing: 4) {
            Button { world.zoom(1.8) } label: { Image(systemName: "plus").frame(width: 14, height: 14) }.help("Zoom in (⌘+)").accessibilityLabel("Zoom in").keyboardShortcut("+")
            Button { world.zoom(1 / 1.8) } label: { Image(systemName: "minus").frame(width: 14, height: 14) }.help("Zoom out (⌘−)").accessibilityLabel("Zoom out").keyboardShortcut("-")
        }
        .buttonStyle(.quiet)
    }
}

/// The same choice as a list, for the plain view: every setting, reason and lock, with a tick in place of dragging.
struct MeshList: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    var body: some View {
        let mesh = world.mesh ?? Mesh(), passing = world.passing, ids = Set(passing.map(\.id)), items = world.items.sorted { $0.size > $1.size }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(passing.isEmpty ? "Nothing would go" : "\(bytes(world.passingFiles.reduce(0) { $0 + $1.size })) would go").font(Theme.display(44)).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button("Done") { world.mesh = nil }.buttonStyle(.quiet).help("Back (Esc)")
                }
                Text("Set the sieve, or tick things yourself. Nothing moves until you confirm the review.").foregroundStyle(Theme.soft)
            }
            .padding(.horizontal, 32).padding(.top, 8).padding(.bottom, 14).environment(\.colorScheme, .dark)
            HStack(spacing: 24) {
                List {
                    section("Would go", items.filter { ids.contains($0.id) }, mesh)
                    section("Stays", items.filter { !ids.contains($0.id) }, mesh)
                }
                .quietList().padding(.top, 10).background(Theme.surface)
                MeshPanel(world: world).frame(width: 268).padding(.bottom, 18).environment(\.colorScheme, .dark)
            }
        }
    }
    @ViewBuilder private func section(_ title: String, _ items: [Mesh.Item], _ mesh: Mesh) -> some View {
        if !items.isEmpty {
            Section("\(title) (\(items.count))") {
                ForEach(items) { item in
                    let answer = mesh.answer(item), goes = answer == .passes
                    let why = switch answer { case .passes: item.detail; case .held(let why): why; case .locked(let why): why }
                    Toggle(isOn: Binding { goes } set: { if $0 { world.mesh?.add(item) } else { world.mesh?.keep(item) } }) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) { Text(item.name).lineLimit(1).truncationMode(.middle); Text(why).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                            if case .locked = answer { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Locked") }
                            Spacer(minLength: 8)
                            SafetyBadge(advice: item.advice); SizeText(size: item.size)
                        }
                    }
                    .toggleStyle(GrainTick(goes: true)).disabled({ if case .locked = answer { true } else { false } }()).plainRow()
                }
            }
        }
    }
}

/// The mesh itself: a taut row of holes that everything has to get past.
private struct MeshLine: View {
    var body: some View {
        Canvas { space, size in
            let y = size.height * (1 + World.meshLine) / 2, step: CGFloat = 13
            for i in 0...Int(size.width / step) {
                let hole = CGRect(x: CGFloat(i) * step, y: y - 3, width: 6, height: 6)
                space.stroke(Path(ellipseIn: hole), with: .color(Theme.grain.opacity(0.9)), lineWidth: 1.4)
            }
            space.draw(Text("Stays").font(.callout.weight(.semibold)).foregroundStyle(Theme.soft), at: CGPoint(x: 0, y: y - 16), anchor: .leading)
            space.draw(Text("Would go").font(.callout.weight(.semibold)).foregroundStyle(Theme.citron), at: CGPoint(x: 0, y: y + 17), anchor: .leading)
        }
        .accessibilityHidden(true)
    }
}

/// The mesh's four settings, and what they add up to.
private struct MeshPanel: View {
    @ObservedObject var world: World
    static let sizes: [Int64] = [0, 1_000_000, 10_000_000, 50_000_000, 100_000_000, 250_000_000, 500_000_000, 1_000_000_000, 5_000_000_000]
    static let ages: [(days: Int, name: String)] = [(0, "Any age"), (7, "A week"), (30, "A month"), (90, "3 months"), (180, "6 months"), (365, "A year")]

    var body: some View {
        let mesh = world.mesh ?? Mesh(), passing = world.passing
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    part("Size", mesh.smallest == 0 ? "Any size" : "\(bytes(mesh.smallest)) or more") {
                        GrainSlider(count: Self.sizes.count, at: Self.sizes.firstIndex(of: mesh.smallest) ?? 0, name: "Smallest size", value: mesh.smallest == 0 ? "Any size" : bytes(mesh.smallest)) { world.mesh?.smallest = Self.sizes[$0] }
                    }
                    part("Left alone for", Self.ages.first { $0.days == mesh.idleDays }?.name ?? "") {
                        GrainSlider(count: Self.ages.count, at: Self.ages.firstIndex { $0.days == mesh.idleDays } ?? 0, name: "Left alone for", value: Self.ages.first { $0.days == mesh.idleDays }?.name ?? "") { world.mesh?.idleDays = Self.ages[$0].days; if $0 > 0 { world.readDates() } }
                        if world.isReadingDates { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Reading dates. Until then, these stay.") }.font(.callout).foregroundStyle(Theme.soft) }
                    }
                    part("Kinds", "") {
                        ForEach(Mesh.Kind.allCases, id: \.self) { kind in tick(kind.rawValue, mesh.kinds.contains(kind)) { if $0 { world.mesh?.kinds.insert(kind) } else { world.mesh?.kinds.remove(kind) } } }
                    }
                    part("Labels", "") {
                        ForEach(Mesh.choices, id: \.self) { advice in
                            Toggle(isOn: Binding { mesh.labels.contains(advice) } set: { if $0 { world.mesh?.labels.insert(advice) } else { world.mesh?.labels.remove(advice) } }) { SafetyBadge(advice: advice) }.toggleStyle(GrainTick())
                        }
                    }
                    if !mesh.kept.isEmpty || !mesh.added.isEmpty { Button("Forget what I dragged") { world.mesh?.forgetHands() }.buttonStyle(.quiet) }
                }
                .padding(.vertical, 6)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            Label("macOS and locked items never pass", systemImage: "lock.fill").font(.callout).foregroundStyle(Theme.soft).lineLimit(1).minimumScaleFactor(0.85).padding(.top, 8)
            Button { world.review() } label: { Text(passing.isEmpty ? "Nothing to review" : "Review \(passing.count) \(passing.count == 1 ? "thing" : "things")…").frame(maxWidth: .infinity).padding(.vertical, 3) }
                .buttonStyle(.main).disabled(passing.isEmpty || world.model.isRemoving).padding(.top, 10).keyboardShortcut(.defaultAction)
        }
        .foregroundStyle(.white).padding(.trailing, 32).padding(.bottom, 4)
    }

    private func part(_ name: String, _ value: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(name).fontWeight(.semibold); Spacer(); Text(value).foregroundStyle(Theme.soft).monospacedDigit() }
            content()
        }
    }
    private func tick(_ name: String, _ isOn: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding { isOn } set: { set($0) }) { Text(name) }.toggleStyle(GrainTick())
    }
}

/// A slider that clicks between a few steps, drawn as a string of grains.
struct GrainSlider: View {
    let count: Int, at: Int
    let name: String, value: String
    let set: (Int) -> Void
    @FocusState private var isFocused: Bool
    var body: some View {
        GeometryReader { space in
            let step = space.size.width / CGFloat(max(count - 1, 1)), inset: CGFloat = 8, wide = space.size.width - inset * 2
            ZStack(alignment: .leading) {
                ForEach(0..<count, id: \.self) { i in
                    Circle().fill(i <= at ? Theme.grain : Theme.hole.opacity(0.7)).frame(width: 5, height: 5).offset(x: inset + wide * CGFloat(i) / CGFloat(count - 1) - 2.5)
                }
                Circle().fill(.white).frame(width: 16, height: 16).shadow(color: .black.opacity(0.35), radius: 3, y: 1).offset(x: inset + wide * CGFloat(at) / CGFloat(count - 1) - 8)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let next = min(max(Int(((drag.location.x - inset) / wide * CGFloat(count - 1)).rounded()), 0), count - 1)
                if next != at { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now); set(next) }
            })
            .accessibilityHidden(step < 0)
        }
        .frame(height: 20)
        .overlay { if isFocused { Capsule().strokeBorder(Theme.soft, lineWidth: 1.5).padding(-3) } }
        .focusable().focused($isFocused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { if at > 0 { set(at - 1) }; return .handled }
        .onKeyPress(.rightArrow) { if at < count - 1 { set(at + 1) }; return .handled }
        .accessibilityRepresentation { Slider(value: Binding { Double(at) } set: { set(Int($0)) }, in: 0...Double(max(count - 1, 1)), step: 1) { Text(name) }.accessibilityValue(value) }
    }
}

/// What the pointer is on, or what is in your hand, with the same warnings and locks as the lists.
private struct WorldCard: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    @ObservedObject var hover: Hover
    var body: some View {
        HStack(spacing: 12) { content }
            .frame(height: 54).padding(.horizontal, 32).foregroundStyle(.white)
            .background { if world.picked.isEmpty { LinearGradient(colors: [Theme.depth.opacity(0), Theme.depth], startPoint: .top, endPoint: .center).padding(.top, -14).allowsHitTesting(false) } else { Theme.ink } }
            .accessibilityElement(children: .contain).accessibilityLabel("Selection")
    }

    @ViewBuilder private var content: some View {
        if world.mesh != nil { meshed }
        else if !world.picked.isEmpty { hand }
        else if let place = world.pointed {
            let pick = world.pick(place)
            Text(place.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            Text(bytes(place.size)).monospacedDigit().foregroundStyle(Theme.soft).fixedSize()
            if let advice = pick?.advice { SafetyBadge(advice: advice) }
            Text(ShareKind(rawValue: place.id)?.meaning ?? pick?.notes().first ?? "").foregroundStyle(Theme.soft).lineLimit(1)
            Spacer(minLength: 0)
        } else {
            Text(model.found == nil ? "Scan, and these grains sort themselves into what they are." : "Scroll or pinch to zoom, click to go in, and drag to move. Shift-drag around things to gather them.").foregroundStyle(Theme.soft).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var meshed: some View {
        if let place = world.pointed, let item = world.items.first(where: { $0.id == place.id }), let mesh = world.mesh {
            let answer = mesh.answer(item)
            Text(item.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            Text(bytes(item.size)).monospacedDigit().foregroundStyle(Theme.soft).fixedSize()
            SafetyBadge(advice: item.advice)
            switch answer {
            case .passes: Text("Would go. \(item.detail)").foregroundStyle(Theme.soft).lineLimit(1)
            case .held(let why): Text("Stays. \(why).").foregroundStyle(Theme.soft).lineLimit(1)
            case .locked(let why): Label("Always stays. \(why).", systemImage: "lock.fill").lineLimit(1)
            }
            Spacer(minLength: 0)
            AskButton { model.askAboutChoice() }.buttonStyle(.quiet)
            if case .locked = answer {} else { Button(answer == .passes ? "Keep This" : "Let This Go") { if answer == .passes { world.mesh?.keep(item) } else { world.mesh?.add(item) } }.buttonStyle(.quiet) }
        } else { Text("Point at anything to see what it is and why it stays or goes.").foregroundStyle(Theme.soft); Spacer(minLength: 0) }
    }

    @ViewBuilder private var hand: some View {
        let picks = world.picked.compactMap(world.pick), locks = picks.compactMap { $0.lock() }, one = world.picked.count == 1 ? picks.first : nil
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text(world.picked.count == 1 ? world.picked[0].name : "\(world.picked.count) things").fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(bytes(Model.distinct(picks.flatMap { $0.items ?? [] }).reduce(0) { $0 + $1.size })).monospacedDigit().foregroundStyle(Theme.soft).fixedSize()
                if let advice = one?.advice { SafetyBadge(advice: advice) }
            }
            if let lock = locks.first { Label(one != nil ? "Sift won't remove this. \(lock)." : "\(locks.count) of these stay. \(lock).", systemImage: "lock.fill").font(.callout).lineLimit(1) }
            else if let note = one?.notes().first { Text(note).font(.callout).foregroundStyle(Theme.soft).lineLimit(1).help(note) }
        }
        Spacer(minLength: 8)
        Group {
            if let place = world.picked.first, world.picked.count == 1, place.opens { Button("Look Inside") { world.picked = []; world.go(to: place) } }
            if !picks.isEmpty { AskButton { model.askAbout(picks) } }
            Button("Show in Finder") { Model.reveal(world.picked.compactMap(\.path)) }
            Button("Put Down") { world.picked = [] }.help("Esc")
        }
        .buttonStyle(.quiet).fixedSize()
        if !picks.isEmpty { Button("Remove…") { model.askToRemove(picks) }.buttonStyle(.main).fixedSize().disabled(locks.count == picks.count || model.isRemoving) }
    }
}
