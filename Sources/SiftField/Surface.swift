import Foundation

/// The shapes that say one thing at a time.
extension WorldLayout {
    /// Where the parts of a strip go, from 0 to 1: each as wide as its share, with a gap, and none too thin to point at.
    public static func strip(_ sizes: [Int64], gap: Double = 0.012, least: Double = 0.022) -> [(x: Double, width: Double)] {
        let total = sizes.reduce(0.0) { $0 + Double(max($1, 0)) }
        guard !sizes.isEmpty else { return [] }
        let room = max(1 - gap * Double(sizes.count - 1), 0.1), shares = sizes.map { max(Double(max($0, 0)) / max(total, 1), min(least, 1 / Double(sizes.count))) }, whole = shares.reduce(0, +)
        var x = 0.0
        return shares.map { share in let w = share / whole * room; defer { x += w + gap }; return (x, w) }
    }

    /// One thing in the middle, what comes next above it, and what was decided to either side: kept on the left, going on the right.
    public static func one(_ current: Place?, next: [Place], kept: [Place], going: [Place], aspect: Double, count: Int) -> [Spot] {
        var spots: [Spot] = []
        let most = Double(max(([current].compactMap { $0 } + next + kept + going).map(\.size).max() ?? 1, 1))
        if let current {
            // Its size next to the largest thing in the list, but always big enough to hold.
            let r = 0.30 + 0.22 * (Double(max(current.size, 0)) / most).squareRoot()
            spots.append(Spot(place: current, x: 0, y: -0.16, radius: r, parent: nil, depth: 1, grains: count / 2))
        }
        let step = min(0.2, aspect * 1.7 / Double(max(next.count, 1)))
        for (i, place) in next.enumerated() { spots.append(Spot(place: place, x: (Double(i) - Double(next.count - 1) / 2) * step, y: -0.90, radius: min(0.028 + 0.045 * (Double(max(place.size, 0)) / most).squareRoot(), step * 0.46), parent: nil, depth: 1, grains: 60)) }
        if current == nil {
            // Decided: the two piles are all there is to see, so they fill the room. What goes is on top.
            for (y, r, places) in [(-0.38, min(0.58, aspect * 0.92), going), (0.62, min(0.34, aspect * 0.6), kept)] where !places.isEmpty {
                let share = max(count / 2 / places.count, 4)
                for (place, at) in zip(places, pack(places.map { max($0.size, 1) })) { spots.append(Spot(place: place, x: at.x * r, y: y + at.y * r, radius: at.r * r, parent: nil, depth: 1, grains: share)) }
            }
            return spots
        }
        for (side, places) in [(-1.0, kept), (1.0, going)] where !places.isEmpty {
            let r = min(0.26, aspect * 0.4), x = side * (aspect - r - 0.02), share = max(count / 4 / places.count, 4)
            for (place, at) in zip(places, pack(places.map { max($0.size, 1) })) { spots.append(Spot(place: place, x: x + at.x * r, y: 0.70 + at.y * r, radius: at.r * r, parent: nil, depth: 1, grains: share)) }
        }
        return spots
    }
}
