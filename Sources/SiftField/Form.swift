import Foundation

/// One grain at rest: where it belongs, how large it is and how it catches the light.
public struct Dot: Equatable, Sendable {
    public var x: Float, y: Float, r: Float, shade: Float
    public var pile: UInt32
}

/// The grains of one thing, as a stretch of the arrangement's dots.
public struct Pile: Equatable, Sendable {
    public let id: String, path: String?, origin: String?
    public let tone: Place.Tone
    /// The place it draws, as an index into the arrangement's spots.
    public let spot: Int
    public let start: Int, count: Int
}

/// A shape the grains can take. Every screen is one of these, so any of them can turn into any other.
public struct Arrangement: Sendable {
    public var spots: [Spot] = []
    public var piles: [Pile] = []
    public var dots: [Dot] = []
    /// Dots are stored around this point, in this unit, so that a place deep inside others stays exact.
    public var base = (x: 0.0, y: 0.0, unit: 1.0)
    public init() {}

    /// Text or another outline, already turned into points, for the spot with that index.
    public struct Outline: Sendable {
        public let points: [SIMD2<Float>], radius: Float
        public init(points: [SIMD2<Float>], radius: Float) { self.points = points; self.radius = radius }
    }

    public init(_ spots: [Spot], focus: Int = 0, outlines: [Int: Outline] = [:]) {
        self.spots = spots
        if focus > 0, spots.indices.contains(focus) { base = (spots[focus].x, spots[focus].y, max(spots[focus].radius, 1e-12)) }
        dots.reserveCapacity(spots.reduce(0) { $0 + $1.grains })
        for (index, spot) in spots.enumerated() {
            let start = dots.count, pile = UInt32(piles.count)
            if let outline = outlines[index] {
                for (i, point) in outline.points.enumerated() { dots.append(Dot(x: Float((Double(point.x) - base.x) / base.unit), y: Float((Double(point.y) - base.y) / base.unit), r: outline.radius / Float(base.unit), shade: 0.98 + 0.12 * Self.noise(i, 5), pile: pile)) }
            } else if spot.grains > 0 { fill(spot, pile) } else { continue }
            guard dots.count > start else { continue }
            // From left to right, so that one shape flows into the next without crossing itself.
            dots[start...].sort { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
            piles.append(Pile(id: spot.place.id, path: spot.place.path, origin: spot.place.origin, tone: spot.place.tone, spot: index, start: start, count: dots.count - start))
        }
    }

    /// Always the same for the same grain, so a pile that is made again looks the same. From -1 to 1.
    static func noise(_ i: Int, _ salt: UInt64) -> Float {
        var h = (UInt64(truncatingIfNeeded: i) &+ salt &* 0x9E37_79B9) &* 0xBF58_476D_1CE4_E5B9
        h ^= h >> 31; h = h &* 0x94D0_49BB_1331_11EB; h ^= h >> 29
        return Float(h & 0xFFFF) / 32767.5 - 1
    }

    private mutating func fill(_ spot: Spot, _ pile: UInt32) {
        let n = spot.grains, cx = (spot.x - base.x) / base.unit, cy = (spot.y - base.y) / base.unit
        if let box = spot.box {
            let w = box.width / base.unit, h = box.height / base.unit
            let rows = min(max(1, Int((Double(n) * h / max(w, 1e-9)).squareRoot().rounded())), n), columns = (n + rows - 1) / rows
            let cell = min(w / Double(columns), h / Double(rows)), size = cell * 0.46
            for i in 0..<n {
                let c = i / rows, r = i % rows, speck = Self.noise(i, 1)
                dots.append(Dot(x: Float(cx + (-0.5 + (Double(c) + 0.5) / Double(columns)) * w) + Self.noise(i, 2) * Float(size) * 0.22,
                                y: Float(cy + (-0.5 + (Double(r) + 0.5 + (c % 2 == 0 ? 0.12 : -0.12)) / Double(rows)) * h) + Self.noise(i, 3) * Float(size) * 0.22,
                                r: Float(size) * (0.94 + 0.08 * speck), shade: 1.02 + 0.09 * speck, pile: pile))
            }
            return
        }
        let reach = spot.radius / base.unit * 0.93, size = reach / Double(n).squareRoot() * 0.80
        for i in 0..<n {
            let out = ((Double(i) + 0.5) / Double(n)).squareRoot(), turn = Double(i) * 2.399963229728653, speck = Self.noise(i, 1)
            // A pile is highest in the middle, and lit from the upper left.
            let mound = Float((1 - out * out).squareRoot() * 0.55 + 0.30 * (-cos(turn) - sin(turn)) * out)
            dots.append(Dot(x: Float(cx + cos(turn) * reach * out) + Self.noise(i, 2) * Float(size) * 0.34, y: Float(cy + sin(turn) * reach * out) + Self.noise(i, 3) * Float(size) * 0.34,
                            r: Float(size) * (0.90 + 0.13 * speck + 0.08 * mound), shade: 0.84 + 0.40 * mound + 0.10 * speck, pile: pile))
        }
    }
}

/// How the grains on screen become the next shape. Nothing appears from nowhere and nothing vanishes in plain sight:
/// a pile that needs more grains splits its own, and one that needs fewer lays them on top of each other.
public struct Deal: Sendable {
    public static let none = UInt32.max
    /// For each grain to draw: the dot it goes to, or none if it fades out where it is.
    public private(set) var dot: [UInt32] = []
    /// And the grain on screen it starts as, or none if there was nothing before.
    public private(set) var source: [UInt32] = []
    /// Something was moved from one place to another, such as to the Trash.
    public private(set) var hasMoved = false

    /// `now` is the dot each grain on screen was heading for.
    public init(from old: Arrangement, _ now: [UInt32], to new: Arrangement) {
        guard !now.isEmpty, !old.piles.isEmpty else {
            dot = new.dots.indices.map(UInt32.init); source = [UInt32](repeating: Self.none, count: dot.count); return
        }
        var held = [[UInt32]](repeating: [], count: old.piles.count), loose: [UInt32] = []
        for (slot, at) in now.enumerated() { if at == Self.none { loose.append(UInt32(slot)) } else { held[Int(old.dots[Int(at)].pile)].append(UInt32(slot)) } }
        // What each old pile was, and everything around it.
        var named: [String: [Int]] = [:]
        for (i, pile) in old.piles.enumerated() {
            if let path = pile.origin ?? pile.path { named["@" + path, default: []].append(i) }
            var step: Int? = pile.spot
            while let at = step { if at > 0 || old.spots[at].parent != nil || old.spots[at].grains > 0 { named[old.spots[at].place.id, default: []].append(i) }; step = old.spots[at].parent }
        }
        var claimed = [Bool](repeating: false, count: old.piles.count)
        let everything = now.indices.map(UInt32.init)
        dot.reserveCapacity(new.dots.count * 2); source.reserveCapacity(new.dots.count * 2)
        for pile in new.piles {
            var from: [Int]? = named[pile.id], isOwn = true
            if from == nil, let path = pile.origin ?? pile.path, let same = named["@" + path] { from = same; hasMoved = hasMoved || pile.origin != nil }
            if from == nil {
                isOwn = false
                var step = new.spots[pile.spot].parent
                while let at = step, from == nil { from = named[new.spots[at].place.id]; step = new.spots[at].parent }
            }
            let slots: [UInt32]
            if let from { slots = from.count == 1 ? held[from[0]] : from.flatMap { held[$0] }; for i in from { claimed[i] = true } } else { slots = [] }
            let use = slots.isEmpty ? everything : slots, count = isOwn && !slots.isEmpty ? max(pile.count, use.count) : pile.count
            for i in 0..<count {
                dot.append(UInt32(pile.start + i * pile.count / count))
                source.append(use[i * use.count / count])
            }
        }
        // Whatever has no place in the new shape fades where it is.
        for (i, slots) in held.enumerated() where !claimed[i] { for slot in slots { dot.append(Self.none); source.append(slot) } }
    }

    /// Once everything has arrived, one grain for each dot is enough.
    public init(settling now: [UInt32], in shape: Arrangement) {
        var first = [UInt32](repeating: Self.none, count: shape.dots.count)
        for (slot, at) in now.enumerated() where at != Self.none { if first[Int(at)] == Self.none { first[Int(at)] = UInt32(slot) } }
        dot = shape.dots.indices.map(UInt32.init); source = first
    }
}

/// Adding sizes that together might be more than a number can hold.
public enum Saturating {
    public static func add(_ a: Int64, _ b: Int64) -> Int64 { let (sum, isOver) = a.addingReportingOverflow(b); return isOver ? .max : sum }
}
