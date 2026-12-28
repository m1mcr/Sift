import Foundation

/// Something with a size: the disk, a group, an app, a folder or one file.
public struct Place: Identifiable, Equatable, Sendable {
    public enum Tone: Int, Sendable { case go, pale, mid, dim, gone, hole }
    public let id: String
    public let name: String
    public let size: Int64
    public let tone: Tone
    public var children: [Place]
    /// Where it is on the disk, if it's one thing there.
    public let path: String?
    /// Can be looked into, though what's inside may not be measured yet.
    public let opens: Bool
    /// Where it was before Sift moved it to the Trash.
    public let origin: String?
    public init(id: String, name: String, size: Int64, tone: Tone, children: [Place] = [], path: String? = nil, opens: Bool = false, origin: String? = nil) {
        self.origin = origin
        self.id = id; self.name = name; self.size = size; self.tone = tone; self.children = children; self.path = path; self.opens = opens
    }

    /// The largest things by themselves, and the rest as one, so that nothing goes missing from the total.
    public static func gather(_ all: [Place], in id: String, total: Int64? = nil, limit: Int = 36, tone: Tone, rest name: String? = nil) -> [Place] {
        let sorted = all.filter { $0.size > 0 }.sorted { $0.size != $1.size ? $0.size > $1.size : $0.id < $1.id }
        let shown = Array(sorted.prefix(limit)), sum = shown.reduce(0) { $0 + $1.size }
        let small = sorted.count - shown.count, left = max(total ?? sorted.reduce(0) { $0 + $1.size }, sum) - sum
        guard left > 0 else { return shown }
        return shown + [Place(id: id + "/…rest", name: name ?? (small > 0 ? "\(small) smaller" : "Not listed"), size: left, tone: tone)]
    }

    /// Puts what was found inside a place into the tree, wherever that place is.
    public func filled(_ inside: [String: [Place]]) -> Place {
        var copy = self
        if copy.children.isEmpty, opens, let found = inside[id] { copy.children = found }
        copy.children = copy.children.map { $0.filled(inside) }
        return copy
    }

    /// From this place down to the one with that name, or nothing.
    public func trail(to id: String) -> [Place]? {
        if self.id == id { return [self] }
        for child in children { if let rest = child.trail(to: id) { return [self] + rest } }
        return nil
    }
}

/// Where a place is drawn. The world is measured in units of the first view: one is half its height.
public struct Spot: Equatable, Sendable {
    public let place: Place
    public let x: Double, y: Double
    public let radius: Double
    /// Set for a layer, which is a box rather than a circle.
    public var box: (width: Double, height: Double)?
    /// The place around it, as an index into the same list.
    public let parent: Int?
    public let depth: Int
    public var grains = 0
    public init(place: Place, x: Double, y: Double, radius: Double, box: (width: Double, height: Double)? = nil, parent: Int?, depth: Int, grains: Int = 0) {
        self.place = place; self.x = x; self.y = y; self.radius = radius; self.box = box; self.parent = parent; self.depth = depth; self.grains = grains
    }
    public static func == (a: Spot, b: Spot) -> Bool { a.place.id == b.place.id && a.place.size == b.place.size && a.x == b.x && a.y == b.y && a.radius == b.radius && a.grains == b.grains && a.box?.width == b.box?.width && a.box?.height == b.box?.height && a.place.tone == b.place.tone }
    public func contains(_ px: Double, _ py: Double) -> Bool {
        if let box { return abs(px - x) <= box.width / 2 && abs(py - y) <= box.height / 2 }
        return (px - x) * (px - x) + (py - y) * (py - y) <= radius * radius
    }
}

public enum WorldLayout {
    /// Circles whose areas follow the sizes, packed around the middle without overlapping. `aspect` is width over height.
    /// Returns them so that everything lies within `aspect` by 1 of the middle, or within a circle of 1.
    public static func pack(_ sizes: [Int64], aspect: Double? = nil) -> [(x: Double, y: Double, r: Double)] {
        guard let most = sizes.max(), most > 0 else { return sizes.map { _ in (0, 0, 0) } }
        // Tiny things keep a dot you can still point at.
        let radii = sizes.map { max((Double(max($0, 0)) / Double(most)).squareRoot(), 0.035) }
        let order = radii.indices.sorted { radii[$0] != radii[$1] ? radii[$0] > radii[$1] : $0 < $1 }, gap = 0.035, wide = aspect ?? 1
        var done: [(x: Double, y: Double, r: Double)] = [], result = [(x: Double, y: Double, r: Double)](repeating: (0, 0, 0), count: sizes.count)
        func reach(_ x: Double, _ y: Double, _ r: Double) -> Double { aspect == nil ? (x * x + y * y).squareRoot() + r : max((abs(x) + r) / wide, abs(y) + r) }
        for (turn, index) in order.enumerated() {
            let r = radii[index]
            var best: (x: Double, y: Double)?, least = Double.infinity
            func consider(_ x: Double, _ y: Double) {
                let cost = reach(x, y, r) + (aspect == nil ? 0 : (abs(x) / wide + abs(y)) * 0.02)
                guard cost < least - 1e-9 else { return }
                for one in done { let dx = one.x - x, dy = one.y - y, apart = one.r + r + gap * 0.999; if dx * dx + dy * dy < apart * apart - 1e-9 { return } }
                least = cost; best = (x, y)
            }
            if turn == 0 { best = (0, 0) }
            else {
                // Beside one circle, or resting against two.
                for one in done { for step in 0..<12 { let a = Double(step) / 12 * 2 * .pi; consider(one.x + cos(a) * (one.r + r + gap), one.y + sin(a) * (one.r + r + gap)) } }
                for i in done.indices { for j in done.indices where j > i {
                    let a = done[i], b = done[j], ra = a.r + r + gap, rb = b.r + r + gap, dx = b.x - a.x, dy = b.y - a.y, d = (dx * dx + dy * dy).squareRoot()
                    guard d > 1e-9, d < ra + rb, d > abs(ra - rb) else { continue }
                    let along = (ra * ra - rb * rb + d * d) / (2 * d), off = max(ra * ra - along * along, 0).squareRoot(), mx = a.x + dx / d * along, my = a.y + dy / d * along
                    consider(mx - dy / d * off, my + dx / d * off); consider(mx + dy / d * off, my - dx / d * off)
                } }
            }
            let at = best ?? (0, 0)
            done.append((at.x, at.y, r)); result[index] = (at.x, at.y, r)
        }
        // Centre what came out, then make it fit exactly.
        let left = done.map { $0.x - $0.r }.min()!, right = done.map { $0.x + $0.r }.max()!, low = done.map { $0.y - $0.r }.min()!, high = done.map { $0.y + $0.r }.max()!
        let cx = (left + right) / 2, cy = (low + high) / 2
        let scale = 1 / result.map { reach($0.x - cx, $0.y - cy, $0.r) }.max()!
        return result.map { (($0.x - cx) * scale, ($0.y - cy) * scale, $0.r * scale) }
    }

    /// How much of a place its contents take up, and how far they are raised.
    public static let inner = (reach: 0.80, lift: 0.13)

    /// The whole tree as circles inside circles. Nothing moves when something deeper is filled in, so zooming never jumps.
    /// With `open`, only those places show what they hold. The rest are single piles until you go in.
    public static func tree(_ root: Place, aspect: Double, open: Set<String>? = nil) -> [Spot] {
        var spots = [Spot(place: root, x: 0, y: 0, radius: max(aspect, 1) * 1.5, box: (aspect * 2, 2), parent: nil, depth: 0)]
        func add(_ children: [Place], around x: Double, _ y: Double, _ radius: Double, parent: Int, depth: Int, aspect: Double?) {
            for (child, at) in zip(children, pack(children.map(\.size), aspect: aspect)) where at.r > 0 {
                let index = spots.count
                spots.append(Spot(place: child, x: x + at.x * radius, y: y + at.y * radius, radius: at.r * radius, parent: parent, depth: depth))
                // What's inside sits a little high, which leaves room for the place's own name below it.
                let r = spots[index].radius
                if open?.contains(child.id) == false { continue }
                add(child.children, around: spots[index].x, spots[index].y - r * inner.lift, r * inner.reach, parent: index, depth: depth + 1, aspect: nil)
            }
        }
        add(root.children, around: 0, 0, 1, parent: 0, depth: 1, aspect: aspect)
        return spots
    }

    /// Gives every open place on the way to `focus` its own finer grains. Returns the spots, and what one grain is in the place in focus.
    /// Inside each place the grains add up exactly to its share, so they mean the same thing wherever you look.
    public static func grained(_ spots: [Spot], focus: Int, count: Int) -> (spots: [Spot], scale: Int64) {
        var result = spots, path: Set<Int> = [focus], step = spots[focus].parent
        while let up = step { path.insert(up); step = spots[up].parent }
        var inside: [Int: [Int]] = [:]
        for (i, spot) in spots.enumerated() { if let parent = spot.parent { inside[parent, default: []].append(i) } }
        func give(_ index: Int, _ grains: Int) {
            let kids = inside[index] ?? []
            guard !kids.isEmpty, grains >= kids.count * 2 else { result[index].grains = grains; return }
            result[index].grains = 0
            for (kid, share) in zip(kids, DiskShares.grains(for: kids.map { spots[$0].place.size }, of: grains)) { give(kid, path.contains(kid) ? count : share) }
        }
        give(0, count)
        return (result, max(spots[focus].place.size / Int64(max(count, 1)), 1))
    }

    /// Dated layers, newest on top. Each thing removed is a stretch of its layer.
    public static func layers(_ days: [Place], aspect: Double) -> [Spot] {
        let most = Double(days.map(\.size).max() ?? 1), wide = aspect * 2 * 0.98
        var y = -1.05, spots: [Spot] = []
        for day in days {
            // Thicker for more, but never too thin to read or so thick that it hides the rest.
            let tall = 0.13 + 0.42 * (Double(day.size) / max(most, 1)).squareRoot(), at = spots.count
            y += 0.07
            spots.append(Spot(place: day, x: 0, y: y + tall / 2, radius: wide / 2, box: (wide, tall), parent: nil, depth: 0))
            let sum = Double(max(day.children.reduce(0) { $0 + $1.size }, 1)), least = min(0.02, 0.5 / Double(max(day.children.count, 1)))
            let shares = day.children.map { max(Double($0.size) / sum, least) }, whole = shares.reduce(0, +)
            var x = -wide / 2
            for (child, share) in zip(day.children, shares) {
                let w = wide * share / max(whole, 0.0001)
                spots.append(Spot(place: child, x: x + w / 2, y: y + tall / 2, radius: w / 2, box: (w * 0.97, tall), parent: at, depth: 1)); x += w
            }
            y += tall
        }
        return spots
    }

    /// What the mesh holds above the line, and what passes below it.
    public static func sieve(held: [Place], passing: [Place], aspect: Double, line: Double) -> [Spot] {
        let all = held + passing, total = Double(all.reduce(0) { $0 + $1.size })
        guard total > 0 else { return [] }
        // One scale for both sides, so a thing keeps its size as it falls.
        let top = (y: (line - 1) / 2 - 0.02, half: (line + 1) / 2 - 0.05), low = (y: (line + 1) / 2 + 0.03, half: (1 - line) / 2 - 0.06)
        func fit(_ places: [Place], _ half: Double) -> (at: [(x: Double, y: Double, r: Double)], unit: Double) {
            guard let most = places.map(\.size).max(), most > 0 else { return ([], .infinity) }
            let at = pack(places.map(\.size), aspect: aspect / half * 0.97)
            return (at, (at.map(\.r).max() ?? 1) * half / Double(most).squareRoot())
        }
        let a = fit(held, top.half), b = fit(passing, low.half), unit = min(a.unit, b.unit)
        func put(_ places: [Place], _ made: (at: [(x: Double, y: Double, r: Double)], unit: Double), _ middle: Double, _ half: Double) -> [Spot] {
            let shrink = made.unit.isFinite ? unit / made.unit : 1
            return zip(places, made.at).map { Spot(place: $0, x: $1.x * half * shrink, y: middle + $1.y * half * shrink, radius: $1.r * half * shrink, parent: nil, depth: 1) }
        }
        return put(held, a, top.y, top.half) + put(passing, b, low.y, low.half)
    }

    /// Shares grains between spots that hold no others, by size.
    public static func evenly(_ spots: [Spot], count: Int) -> (spots: [Spot], scale: Int64) {
        let parents = Set(spots.compactMap(\.parent)), leaves = spots.indices.filter { !parents.contains($0) }, total = leaves.reduce(Int64(0)) { $0 + spots[$1].place.size }
        var result = spots
        for (i, n) in zip(leaves, DiskShares.grains(for: leaves.map { max(spots[$0].place.size, 1) }, of: max(count, leaves.count))) { result[i].grains = n }
        return (result, max(total / Int64(max(count, 1)), 1))
    }
}
