import AppKit
import Metal
import SiftCore
import SiftField
import SwiftUI

/// Where you are in the world, what is in your hand, and how the mesh is set. It never removes anything: that is the model's job, after the review.
@MainActor final class World: ObservableObject {
    unowned let model: Model
    weak var view: WorldView?
    /// The disk is only drawn where the Mac can do it, and only if you want it.
    static private(set) var canDraw = MTLCreateSystemDefaultDevice() != nil
    @Published private(set) var isReady = false
    @Published var isPlain = UserDefaults.standard.object(forKey: "plainView") as? Bool ?? NSWorkspace.shared.isVoiceOverEnabled {
        didSet { UserDefaults.standard.set(isPlain, forKey: "plainView") }
    }
    var isOn: Bool { Self.canDraw && !isPlain }

    /// The name of the place that fills the view, at home.
    @Published private(set) var focus = World.disk
    @Published private(set) var pointed: Place?
    @Published var picked: [Place] = []
    @Published private(set) var measuring: String?
    @Published private(set) var root = Place(id: World.disk, name: "Your disk", size: 0, tone: .dim)
    /// While someone zooms by hand, the view leads and the rest follows.
    private(set) var isSteering = false

    @Published var mesh: Mesh? { didSet { if (oldValue == nil) != (mesh == nil) { model.objectWillChange.send() } } }
    @Published private(set) var items: [Mesh.Item] = []
    @Published private(set) var isReadingDates = false
    private var hasDates = false

    static let disk = "disk"
    private var detail = DiskShares.Detail()
    private var inside: [String: [Place]] = [:]
    private var measure: Task<Void, Never>?, ready: Task<Void, Never>?
    /// Grains in the place you're in. Fewer in Low Power Mode.
    static var grains: Int { ProcessInfo.processInfo.isLowPowerModeEnabled ? 8_000 : 12_000 }

    init(_ model: Model) {
        self.model = model
        guard Self.canDraw else { return }
        WorldView.prepare { [weak self] works in Self.canDraw = works; self?.isReady = works; if !works { self?.model.objectWillChange.send() } }
    }

    /// The graphics chip stopped answering, so everything carries on as lists.
    func giveUp() { Self.canDraw = false; isReady = false; model.objectWillChange.send() }

    // MARK: What there is

    /// Called whenever the disk or the scan changes. `clears` is for when files have moved, so measured folders are out of date.
    func rebuild(_ detail: DiskShares.Detail, clears: Bool = false) {
        self.detail = detail
        if clears { inside = [:]; picked = []; hasDates = false; measure?.cancel(); measuring = nil }
        let whole = Place(id: Self.disk, name: "Your disk", size: model.diskTotal, tone: .dim, children: detail.shares.map(group)).filled(inside)
        if whole != root { root = whole }
        if root.trail(to: focus) == nil { focus = Self.disk }
        if mesh != nil, clears { gatherItems() }
        if clears, focus != Self.disk { lookInside(here) }
    }

    private func group(_ share: Share) -> Place {
        let id = share.kind.rawValue, tone: Place.Tone = switch share.kind { case .clean: .go; case .apps, .unsorted: .pale; case .hidden: .mid; case .other: .dim; case .trash: .gone; case .free: .hole }
        var children: [Place] = []
        switch share.kind {
        case .clean:
            children = Place.gather((model.clean ?? []).map { item in
                Place(id: "clean:" + item.id, name: item.title, size: item.parts.reduce(0) { $0 + (detail.clean[Explorer.normal($1.path)] ?? 0) }, tone: model.canClean(item) ? .go : .dim, path: item.parts.first?.path)
            }, in: id, total: share.size, tone: tone)
        case .apps:
            children = Place.gather((model.bloat?.apps ?? []).map { app in
                let parts = ([RemovalItem(path: app.path, size: app.appSize)] + app.support).compactMap { part in detail.apps[Explorer.normal(part.path)].map { Place(id: part.path, name: part.path == app.path ? "The app" : (part.path as NSString).lastPathComponent, size: $0, tone: part.path == app.path ? .pale : .mid, path: part.path, opens: true) } }.filter { $0.size > 0 }
                return Place(id: "app:" + app.path, name: app.name, size: parts.reduce(0) { $0 + $1.size }, tone: .pale, children: parts.count > 1 ? parts : [], path: app.path, opens: true)
            }, in: id, total: share.size, tone: tone)
        case .hidden:
            children = Place.gather((model.hidden?.groups ?? []).flatMap(\.items).map { node in
                let path = Explorer.normal(node.path)
                return Place(id: path, name: node.name, size: detail.hidden[path] ?? 0, tone: tone, path: path, opens: node.isDirectory)
            }, in: id, total: share.size, tone: tone, rest: nil)
        case .trash:
            children = Place.gather(model.history.filter { !$0.trashed.isEmpty && FileManager.default.fileExists(atPath: $0.trashed) }.map { Place(id: "trash:" + $0.id.uuidString, name: ($0.original as NSString).lastPathComponent, size: $0.size, tone: tone, path: $0.trashed, origin: $0.original) }, in: id, total: share.size, tone: tone)
        case .other, .unsorted, .free: break
        }
        return Place(id: id, name: id, size: share.size, tone: tone, children: children, opens: share.kind == .other || !children.isEmpty)
    }

    /// Looks inside a folder the first time you get to it.
    private func lookInside(_ place: Place) {
        guard place.children.isEmpty, place.opens, inside[place.id] == nil, measuring != place.id else { return }
        let isRest = place.id == ShareKind.other.rawValue, home = NSHomeDirectory(), access = model.access
        // Without Full Disk Access, looking around would make macOS ask about folder after folder.
        guard let folder = isRest ? home : place.path, model.hasFullAccess else { return }
        measure?.cancel(); measuring = place.id
        measure = Task {
            var found: [Place] = []
            for await entry in Explorer.entries(of: folder, access: access) {
                let path = Explorer.normal(entry.path)
                if isRest, entry.name.hasPrefix(".") || entry.name == "Library" { continue }
                // Whatever Clean Up or Apps already counts isn't counted here again.
                let size = isRest ? entry.size - (Array(detail.clean) + Array(detail.apps)).filter { $0.key.hasPrefix(path + "/") || $0.key == path }.reduce(0) { $0 + $1.value } : entry.size
                found.append(Place(id: path, name: entry.name, size: max(size, 0), tone: isRest ? .mid : entry.isDirectory ? place.tone == .dim ? .mid : place.tone : .pale, path: path, opens: entry.isDirectory))
            }
            guard !Task.isCancelled else { return }
            inside[place.id] = Place.gather(found, in: place.id, total: isRest ? place.size : nil, tone: .dim, rest: isRest ? "macOS and the rest" : nil)
            measuring = nil
            root = root.filled(inside)
        }
    }

    // MARK: Moving around

    var trail: [Place] { root.trail(to: focus) ?? [root] }
    var here: Place { trail.last ?? root }

    func go(to place: Place) {
        isSteering = false
        guard root.trail(to: place.id) != nil else { return }
        if focus != place.id { focus = place.id; pointed = nil } else { view?.fly(to: index(of: place.id)) }
        lookInside(place)
    }
    func up() { let trail = trail; if trail.count > 1 { go(to: trail[trail.count - 2]) } else { go(to: root) } }
    func home() { mesh = nil; picked = []; go(to: root) }
    /// One step back, or false when there is nothing left to undo here.
    func back() -> Bool {
        if mesh != nil { mesh = nil; return true }
        if !picked.isEmpty { picked = []; return true }
        if focus != Self.disk { up(); return true }
        return false
    }
    func zoom(_ factor: Double) { view?.step(factor) }
    private func index(of id: String) -> Int { scene.spots.firstIndex { $0.place.id == id } ?? 0 }

    /// The view tells the world where a hand has zoomed to.
    func steered(to place: Place) {
        isSteering = true
        if focus != place.id { focus = place.id }
        lookInside(place)
    }

    /// From the view, the list and the keyboard alike.
    func point(at place: Place?) { if pointed?.id != place?.id { pointed = place } }

    func clicked(_ place: Place?, adds: Bool, twice: Bool) {
        if model.isHome {
            guard mesh == nil else { point(at: place); return }
            guard let place else { if !picked.isEmpty { picked = [] } else if focus != Self.disk { up() }; return }
            if adds { if let at = picked.firstIndex(where: { $0.id == place.id }) { picked.remove(at: at) } else if pick(place) != nil { picked.append(place) }; return }
            // A folder or group opens. A single thing is picked up, and a second click looks inside it.
            let isThing = place.id.hasPrefix("app:") || place.id.hasPrefix("clean:") || place.id.hasPrefix("trash:")
            if place.opens, twice || !isThing { picked = []; go(to: place) } else if pick(place) != nil || isThing { picked = [place] }
        } else { model.clickedInWorld(place) }
    }
    func gather(_ places: [Place]) {
        let new = places.filter { place in pick(place) != nil && !picked.contains { $0.id == place.id } }
        picked += new
        if !new.isEmpty { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
    }
    /// The arrow keys walk what is around you, from left to right.
    func step(_ by: Int) {
        let around = here.children, spots = scene.spots
        let order = around.sorted { a, b in (spots.first { $0.place.id == a.id }?.x ?? 0) < (spots.first { $0.place.id == b.id }?.x ?? 0) }
        guard !order.isEmpty else { return }
        let now = order.firstIndex { $0.id == pointed?.id }
        point(at: order[min(max((now ?? (by > 0 ? -1 : order.count)) + by, 0), order.count - 1)])
    }

    // MARK: From a place to something that can be removed

    /// The same rules, locks and warnings as in the lists. Nil for groups and free space.
    func pick(_ place: Place) -> Pick? {
        if place.id.hasPrefix("clean:") {
            guard let item = model.clean?.first(where: { "clean:" + $0.id == place.id }), let first = item.parts.first else { return nil }
            let lock = model.lock(on: item)
            return Pick(id: first.path, name: item.title, size: item.size, items: item.parts, advice: item.category.advice, lock: { lock }, notes: { [item.category.note] },
                        removalName: item.title, removalNote: item.category.note, groupNote: "Check the label beside each one before you continue.")
        }
        if place.id.hasPrefix("app:") { return model.bloat?.apps.first { "app:" + $0.path == place.id }.map(model.pick) }
        guard let path = place.path, place.id.hasPrefix("/") else { return nil }
        if let app = model.bloat?.apps.first(where: { $0.path == path }) { return model.pick(app) }
        return Pick.file(path, name: (path as NSString).lastPathComponent, size: place.size, items: [RemovalItem(path: path, size: place.size)], isFolder: { place.opens })
    }

    // MARK: The mesh

    func openMesh() {
        guard model.clean != nil else { return }
        picked = []; pointed = nil
        gatherItems()
    }

    private func gatherItems() {
        var all: [Mesh.Item] = (model.clean ?? []).map { item in Mesh.Item(id: "clean:" + item.id, name: item.title, kind: .junk, detail: item.category.rawValue, advice: item.category.advice, parts: item.parts, lock: model.lock(on: item)) }
        all += (model.bloat?.leftovers ?? []).map { left in Mesh.Item(id: "left:" + left.id, name: left.bundleID, kind: .leftovers, detail: "Leftovers", advice: Pick.leftover(left).advice ?? .appData, parts: left.items) }
        all += (model.bloat?.apps ?? []).map { app in Mesh.Item(id: "app:" + app.path, name: app.name, kind: .apps, detail: app.verdict.title, advice: .app, parts: [RemovalItem(path: app.path, size: app.appSize)] + app.support, touched: app.lastUsed, lock: app.isRunning ? "Quit \(app.name) first" : model.pick(app).lock()) }
        ready?.cancel(); hasDates = false; isReadingDates = false
        ready = Task {
            // The guard that has the last word on every removal also decides what may pass.
            let checked = await Task.detached { let guardian = SafetyGuard(); return all.map { Self.check($0, guardian) } }.value
            guard !Task.isCancelled else { return }
            items = checked
            if mesh == nil { mesh = Mesh() }
            if (mesh?.idleDays ?? 0) > 0 { readDates() }
        }
    }

    nonisolated private static func check(_ item: Mesh.Item, _ guardian: SafetyGuard) -> Mesh.Item {
        guard item.lock == nil else { return item }
        var parts: [RemovalItem] = [], reason: String?
        for part in item.parts { if let refusal = guardian.refusal(Explorer.normal(part.path)) { reason = reason ?? refusal } else { parts.append(part) } }
        // An app whose bundle has to stay keeps its data too.
        if item.kind == .apps, let app = item.parts.first, !parts.contains(app) { parts = [] }
        return Mesh.Item(id: item.id, name: item.name, kind: item.kind, detail: item.detail, advice: item.advice, parts: parts.isEmpty ? item.parts : parts, touched: item.touched, lock: parts.isEmpty ? reason ?? "There is nothing to remove" : nil)
    }

    /// Finds when anything inside each item last changed. Only runs once an age is set, since it reads every file's date.
    func readDates() {
        guard !hasDates, !isReadingDates else { return }
        isReadingDates = true
        let wanted = items.filter { $0.kind != .apps && $0.lock == nil }, isAllowed = model.hasFullAccess
        ready = Task {
            let dates = await withTaskGroup(of: (String, Date?).self) { group in
                var waiting = wanted.makeIterator(), found: [String: Date] = [:]
                func next() { if let item = waiting.next() { group.addTask(priority: .utility) { (item.id, Self.newest(item.parts.map(\.path), isAllowed: isAllowed)) } } }
                for _ in 0..<4 { next() }
                while let (id, date) = await group.next() { found[id] = date; next() }
                return found
            }
            guard !Task.isCancelled else { return }
            for i in items.indices { if let date = dates[items[i].id] { items[i].touched = date } }
            hasDates = true; isReadingDates = false
        }
    }

    nonisolated private static func newest(_ paths: [String], isAllowed: Bool) -> Date? {
        guard isAllowed else { return nil }
        var latest: Date?
        func note(_ url: URL) { if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate { latest = max(latest ?? date, date) } }
        for path in paths {
            let url = URL(fileURLWithPath: path)
            note(url)
            guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            while let next = walk.nextObject() as? URL { if Task.isCancelled { return nil }; autoreleasepool { note(next) } }
        }
        return latest
    }

    /// Something was really removed, so the disk comes back into view and shows where it went.
    func finish() { mesh = nil; picked = []; pointed = nil }

    var passing: [Mesh.Item] { mesh?.passing(items) ?? [] }
    /// Exactly what the review will list.
    var passingFiles: [RemovalItem] { mesh?.files(from: items) ?? [] }
    /// Dragged through the mesh, or back out of it.
    func dropped(_ place: Place, passes: Bool) {
        guard let item = items.first(where: { $0.id == place.id }) else { view?.settle(); return }
        if passes {
            if mesh?.add(item) == true { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) } else { pointed = place; view?.settle() }
        } else { mesh?.keep(item) }
    }
    func review() {
        let passing = passing, files = passingFiles
        guard !files.isEmpty, !model.isRemoving else { return }
        let hasApps = passing.contains { $0.kind == .apps }
        model.ask("Let \(passing.count == 1 ? passing[0].name : "\(passing.count) things") go?", note: "This is what your mesh lets through. Close any app whose files are listed here first." + (hasApps ? " An app's data can include documents or settings you made in it. Untick anything you want to keep." : ""), items: files)
    }

    // MARK: Drawing

    private var scene = Picture(), sceneKey = ""
    private var scaleOfGrain: Int64 = 1 { didSet { if scaleOfGrain != oldValue { let new = scaleOfGrain; DispatchQueue.main.async { [weak self] in if self?.grain != new { self?.grain = new } } } } }
    /// What one grain stands for in the place you're in.
    @Published private(set) var grain: Int64 = 1

    /// The scene for the screen that is showing. Made again only when something in it changed.
    func scene(in size: CGSize) -> Picture {
        let aspect = max((Double(size.width / max(size.height, 1)) * 10).rounded() / 10, 0.3)
        var next: Picture
        if model.isHome, let mesh {
            let passing = passing, ids = Set(passing.map(\.id))
            func place(_ item: Mesh.Item) -> Place { let isLocked = if case .locked = mesh.answer(item) { true } else { false }; return Place(id: item.id, name: item.name, size: item.size, tone: ids.contains(item.id) ? .go : isLocked ? .dim : .pale, path: item.parts.first?.path) }
            let up = Place.gather(items.filter { !ids.contains($0.id) }.map(place), in: "held", limit: 34, tone: .dim), down = Place.gather(passing.map(place), in: "passing", limit: 34, tone: .go)
            next = Picture(kind: .mesh, line: Self.meshLine)
            let laid = WorldLayout.evenly(WorldLayout.sieve(held: up, passing: down, aspect: aspect, line: Self.meshLine), count: Self.grains / 2)
            next.spots = laid.spots; scaleOfGrain = laid.scale
        } else if model.isHome || model.index != nil {
            next = Picture(kind: .disk)
            let key = "\(root.hashValueForDrawing)/\(focus)/\(aspect)/\(Self.grains)"
            if key == sceneKey { next.spots = scene.spots; next.focus = scene.focus } else {
                let spots = WorldLayout.tree(root, aspect: aspect, open: Set(trail.map(\.id)).union(trail.flatMap { $0.children.filter { ShareKind(rawValue: $0.id) != nil }.map(\.id) }))
                next.focus = spots.firstIndex { $0.place.id == focus } ?? 0
                let laid = WorldLayout.grained(spots, focus: next.focus, count: Self.grains)
                next.spots = laid.spots; scaleOfGrain = laid.scale
            }
            sceneKey = key
            if let index = model.index { next.lit = index.pages.indices.contains(model.cursor) ? Set([index.pages[model.cursor].share?.rawValue].compactMap { $0 }) : [] }
            else if !picked.isEmpty { next.lit = Set(picked.map(\.id)) } else if let pointed { next.lit = [pointed.id] }
            next.isSifting = model.isScanning
        } else {
            // Until a folder is measured, the last one stays on screen.
            if model.page == .explorer, model.isMeasuring, !scene.spots.isEmpty { return scene }
            next = model.pageScene(aspect: aspect); scaleOfGrain = next.kind == .layers ? 1 : max(next.spots.filter { $0.grains > 0 }.reduce(0) { $0 + $1.place.size } / Int64(max(next.spots.reduce(0) { $0 + $1.grains }, 1)), 1) }
        if next.kind != .disk { sceneKey = "" }
        scene = next
        return next
    }
    static let meshLine = 0.16
}

extension Place {
    /// Changes when anything drawn would change.
    var hashValueForDrawing: Int {
        var hasher = Hasher()
        func add(_ place: Place) { hasher.combine(place.id); hasher.combine(place.size); hasher.combine(place.tone.rawValue); place.children.forEach(add) }
        add(self); return hasher.finalize()
    }
}

// MARK: The world beside a page

extension Model {
    /// Goes home and hangs the mesh there.
    func setMesh() {
        guard clean != nil else { open(.overview); return }
        open(.overview); world.openMesh(); objectWillChange.send()
    }

    func lock(on item: CleanItem) -> String? { protector(of: item).map { "\($0) is protected" } ?? item.openApp.map { "Quit \($0), then scan again to clean this" } }

    /// Pages that are about things with a size share the window with a picture of them.
    var pageHasWorld: Bool {
        guard world.isOn, !isHome, index == nil, deck == nil else { return false }
        return switch page {
        case .cleanup: !(clean ?? []).isEmpty
        case .apps: !(bloat?.apps ?? []).isEmpty
        case .leftovers: !(bloat?.leftovers ?? []).isEmpty
        case .hidden: hidden != nil
        case .explorer: true
        case .duplicates: !(duplicates ?? []).isEmpty
        case .history: !history.isEmpty
        case .monitor: true
        case .brew: brew.report != nil
        default: false
        }
    }

    func pageScene(aspect: Double) -> Picture {
        var scene = Picture(kind: .list), top: [Place] = []
        let count = World.grains / 2
        switch page {
        case .cleanup:
            // Citron for what is ticked, so the picture and the list always say the same.
            top = CleanGroup.allCases.compactMap { group in
                let items = (clean ?? []).filter { $0.category.group == group && matches($0.title) }
                guard !items.isEmpty else { return nil }
                let inside = Place.gather(items.map { Place(id: "clean:" + $0.id, name: $0.title, size: $0.size, tone: chosen.contains($0.id) ? .go : canClean($0) ? .pale : .dim, path: $0.parts.first?.path) }, in: group.rawValue, limit: 24, tone: .mid)
                return Place(id: group.rawValue, name: group.rawValue, size: inside.reduce(0) { $0 + $1.size }, tone: .mid, children: inside)
            }
        case .apps: top = Place.gather((bloat?.apps ?? []).filter { matches($0.name) }.map { Place(id: "app:" + $0.path, name: $0.name, size: $0.totalSize, tone: $0.verdict == .likely ? .pale : .mid, path: $0.path) }, in: "apps", tone: .dim)
        case .leftovers: top = Place.gather((bloat?.leftovers ?? []).filter { matches($0.bundleID) }.map { Place(id: $0.paths[0], name: $0.bundleID, size: $0.size, tone: .pale, path: $0.paths[0]) }, in: "leftovers", tone: .dim)
        case .hidden:
            top = (hidden?.groups ?? []).compactMap { group in
                let inside = Place.gather(group.items.filter { matches($0.path) }.map { Place(id: $0.path, name: $0.name, size: $0.size, tone: .mid, path: $0.path) }, in: group.id, total: search.isEmpty ? group.size : nil, limit: 20, tone: .dim)
                return inside.isEmpty ? nil : Place(id: group.id, name: group.id, size: inside.reduce(0) { $0 + $1.size }, tone: .mid, children: inside)
            }
        case .explorer: top = Place.gather(entries.filter { matches($0.name) }.map { let path = Explorer.normal($0.path); return Place(id: path, name: $0.name, size: $0.size, tone: $0.isDirectory ? .mid : .pale, path: path, opens: $0.isDirectory) }, in: folder, tone: .dim)
        case .duplicates:
            top = Place.gather((duplicates ?? []).filter { $0.paths.contains(where: matches) }.map { group in
                Place(id: group.id, name: (group.paths[0] as NSString).lastPathComponent, size: group.whole, tone: .mid,
                      children: group.paths.map { Place(id: $0, name: ($0 as NSString).lastPathComponent, size: group.size, tone: duplicateChosen.contains($0) ? .go : .pale, path: $0) })
            }, in: "duplicates", limit: 24, tone: .dim)
        case .monitor:
            let now = monitor.now?.processes.sorted { $0.memory > $1.memory } ?? []
            top = Place.gather(now.prefix(60).map { Place(id: "process:\($0.pid)", name: $0.name, size: $0.memory, tone: $0.cpu > 25 ? .pale : .mid) }, in: "memory", limit: 24, tone: .dim)
        case .brew:
            func inside(_ items: [BrewPackage], _ name: String) -> Place? {
                let all = Place.gather(items.filter { matches($0.title) || matches($0.name) }.map { Place(id: "brew:" + $0.id, name: $0.title, size: $0.size, tone: $0.newVersion != nil ? .pale : .mid) }, in: name, limit: 24, tone: .dim)
                return all.isEmpty ? nil : Place(id: name, name: name, size: all.reduce(0) { $0 + $1.size }, tone: .mid, children: all)
            }
            let all = brew.report?.packages ?? []
            top = [inside(all.filter(\.isApp), "Apps"), inside(all.filter { !$0.isApp && $0.onRequest }, "Your tools"), inside(all.filter { !$0.isApp && !$0.onRequest }, "Needed by others")].compactMap { $0 }
        case .history:
            scene.kind = .layers
            let days = historyDays.prefix(60).map { day, records in
                Place(id: "day:" + day, name: day, size: records.reduce(0) { $0 + $1.size }, tone: .dim, children: records.sorted { $0.size > $1.size }.map { record in
                    Place(id: record.id.uuidString, name: (record.original as NSString).lastPathComponent, size: record.size, tone: FileManager.default.fileExists(atPath: record.trashed) ? .gone : .hole)
                })
            }
            scene.spots = WorldLayout.evenly(WorldLayout.layers(Array(days), aspect: aspect), count: min(count, 1200 * max(days.count, 1))).spots
            scene.lit = selected
            return scene
        default: return scene
        }
        guard !top.isEmpty else { return scene }
        let root = Place(id: page == .explorer ? folder : "page:" + page.rawValue, name: page.rawValue, size: top.reduce(0) { $0 + $1.size }, tone: .dim, children: top)
        scene.spots = WorldLayout.evenly(WorldLayout.tree(root, aspect: aspect), count: count).spots
        if page == .apps || page == .brew { scene.lit = Set(selected.map { (page == .apps ? "app:" : "brew:") + $0 }) } else if page != .cleanup, page != .duplicates { scene.lit = selected.intersection(scene.spots.map(\.place.id)) }
        if scene.lit.isEmpty, let pointed = world.pointed { scene.lit = [pointed.id] }
        return scene
    }

    /// Newest day first, as they are stored.
    var historyDays: [(String, [TrashRecord])] {
        history.filter { matches($0.original) }.reduce(into: []) { days, record in
            let day = record.date.formatted(date: .long, time: .omitted)
            if days.last?.0 == day { days[days.count - 1].1.append(record) } else if let old = days.firstIndex(where: { $0.0 == day }) { days[old].1.append(record) } else { days.append((day, [record])) }
        }
    }

    /// Clicking the picture does what clicking its row would.
    func clickedInWorld(_ place: Place?) {
        guard let place else { selected = []; return }
        switch page {
        case .cleanup:
            guard let item = clean?.first(where: { "clean:" + $0.id == place.id }) else { return }
            if canClean(item) { if chosen.contains(item.id) { chosen.remove(item.id) } else { chosen.insert(item.id) } }
            openGroups.insert(item.category.group.rawValue)
        case .apps: if let path = place.path { selected = [path]; spot = path }
        case .brew: if place.id.hasPrefix("brew:") { selected = [String(place.id.dropFirst(5))] }
        case .explorer: if place.opens { browse(place.id) } else if place.path != nil { selected = [place.id]; spot = place.id }
        case .history: if UUID(uuidString: place.id) != nil { selected = [place.id]; spot = place.id }
        case .leftovers, .hidden: if place.path != nil { selected = [place.id]; spot = place.id }
        case .duplicates:
            guard let group = duplicates?.first(where: { $0.paths.contains(place.id) }) else { return }
            if duplicateChosen.contains(place.id) { duplicateChosen.remove(place.id) }
            else if !group.managed.contains(place.id), group.paths.filter({ !duplicateChosen.contains($0) }).count > 1 { duplicateChosen.insert(place.id) }
        default: break
        }
    }

    func pick(_ app: AppFinding) -> Pick {
        let note = "Its data can include documents or settings you made in the app. Untick anything you want to keep."
        let shared = app.sharesData ? " Another copy of this app uses some of the same data, so that data is left alone." : ""
        let isProtected = isProtected(path: app.path, id: app.bundleID)
        var parts = [app.isRunning ? "Running now" : app.lastUsed.map { "Last opened " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "No open date recorded"]
        if app.supportSize > 0 { parts.append("\(bytes(app.appSize)) app + \(bytes(app.supportSize)) data") }
        if app.hasBackgroundItem { parts.append("Has a background item") }
        let summary = parts.joined(separator: " · ")
        return Pick(id: app.path, name: app.name, size: app.totalSize, items: [RemovalItem(path: app.path, size: app.appSize)] + app.support,
                    lock: { isProtected ? "You protected \(app.name)" : nil }, notes: { app.reasons + [summary] },
                    removalName: app.name, removalNote: note + shared, groupNote: "Their data can include documents or settings you made in the apps. Untick anything you want to keep. Data that another copy of an app uses is left alone.", app: app)
    }
}
