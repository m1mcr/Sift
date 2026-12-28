import Foundation

/// The disk as a list whose bars are made of grains. The same things under the same names as on the map, so one pours into the other.
extension WorldLayout {
    /// Grains across the height of one bar.
    public static let deep = 5
    /// `trail` is where you are, from the whole disk down. It isn't drawn, but tells the grains where they came from.
    /// `most` is what fills a whole row, so that a later part of a long list is still to the same scale.
    /// `slots` is how many rows there is room for, and `tall` the part of a row its bar fills.
    public static func rows(_ places: [Place], trail: [Place], slots: Int, most: Int64? = nil, aspect: Double, tall: Double = 0.5) -> (spots: [Spot], scale: Int64) {
        var spots = trail.enumerated().map { Spot(place: $1, x: 0, y: 0, radius: 1, parent: $0 == 0 ? nil : $0 - 1, depth: 0) }
        if spots.count == 1 { spots.append(Spot(place: Place(id: "rows", name: "", size: 0, tone: .dim), x: 0, y: 0, radius: 1, parent: 0, depth: 0)) }
        let up = spots.count - 1, most = Double(max(most ?? places.map(\.size).max() ?? 1, 1)), step = 2 / Double(max(slots, 1)), high = step * tall, cell = high / Double(deep), wide = aspect * 2
        var scale: Int64 = 1
        for (i, place) in places.prefix(max(slots, 1)).enumerated() {
            // Whole columns, so that every grain in the list is the same size and stands for the same amount.
            let columns = min(max((Double(max(place.size, 0)) / most * wide / cell).rounded(), 1), max((wide / cell).rounded(.down), 1)), w = columns * cell, n = Int(columns) * deep
            spots.append(Spot(place: place, x: -aspect + w / 2, y: -1 + step * (Double(i) + 0.5), radius: w / 2, box: (w, high), parent: up, depth: 1, grains: n))
            scale = max(scale, place.size / Int64(n))
        }
        return (spots, scale)
    }
}
