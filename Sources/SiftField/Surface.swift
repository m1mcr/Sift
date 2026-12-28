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

    /// The headline as grains, with the whole disk as a strip along the bottom.
    /// The headline is the first spot, and takes its grains from its own place, so opening the disk pours it back where it came from.
    public static func answer(_ headline: Place, disk: [Place], aspect: Double, figure: (top: Double, height: Double), strip band: (top: Double, height: Double), count: Int) -> [Spot] {
        let wide = aspect * 2
        var spots = [Spot(place: headline, x: 0, y: figure.top + figure.height / 2, radius: aspect, box: (wide, figure.height), parent: nil, depth: 1, grains: count * 3 / 5)]
        let parts = strip(disk.map(\.size)), grains = DiskShares.grains(for: disk.map { max($0.size, 1) }, of: max(count * 2 / 5, disk.count))
        for ((one, segment), n) in zip(zip(disk, parts), grains) {
            // The headline already has this name, so its part of the strip goes by another.
            let place = one.id == headline.id ? Place(id: part(of: one.id), name: one.name, size: one.size, tone: one.tone) : one
            let w = segment.width * wide
            spots.append(Spot(place: place, x: -aspect + segment.x * wide + w / 2, y: band.top + band.height / 2, radius: w / 2, box: (w, band.height), parent: nil, depth: 1, grains: n))
        }
        return spots
    }

    public static func part(of id: String) -> String { "strip:" + id }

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
