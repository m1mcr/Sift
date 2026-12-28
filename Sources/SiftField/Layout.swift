import Foundation

/// Where grains rest. All of it is plain arithmetic, so the drawing and the clickable areas always agree.
public enum FieldLayout {
    /// The room under each cluster for its name and size.
    public static let labelHeight: CGFloat = 46

    public struct Cluster: Equatable { public let centre: CGPoint, radius: CGFloat, slot: CGRect }

    /// The `index`th seed of a sunflower. Any number of them makes an even, round cluster.
    public static func seed(_ index: Int, spacing: CGFloat) -> CGPoint {
        let turn = Double(index) * 2.399963229728653, reach = spacing * 0.58 * CGFloat(Double(index) + 0.5).squareRoot()
        return CGPoint(x: cos(turn) * reach, y: sin(turn) * reach)
    }
    private static func radius(_ count: Int, _ spacing: CGFloat) -> CGFloat { spacing * (0.58 * CGFloat(count).squareRoot() + 0.4) }

    /// One round cluster for each group, in a row, as large as the space allows.
    public static func clusters(_ counts: [Int], in size: CGSize, minimumSlot: CGFloat = 90) -> (spacing: CGFloat, clusters: [Cluster]) {
        let gap: CGFloat = 12, tall = max(size.height - labelHeight, 1)
        func width(_ s: CGFloat) -> CGFloat { counts.reduce(0) { $0 + max(radius($1, s) * 2, minimumSlot) } + gap * CGFloat(max(counts.count - 1, 0)) }
        var low: CGFloat = 1, high: CGFloat = 40
        for _ in 0..<24 {
            let s = (low + high) / 2
            if width(s) <= size.width, counts.allSatisfy({ radius($0, s) * 2 <= tall }) { low = s } else { high = s }
        }
        let spare = min(max(size.width - width(low), 0) / CGFloat(max(counts.count - 1, 1)), 40)
        var x: CGFloat = 0
        return (low, counts.map { count in
            let r = radius(count, low), w = max(r * 2, minimumSlot)
            defer { x += w + gap + spare }
            // They rest on the bottom, as grains would.
            return Cluster(centre: CGPoint(x: x + w / 2, y: tall - r), radius: r, slot: CGRect(x: x, y: 0, width: w, height: size.height))
        })
    }

    public struct Segment: Equatable { public let x: CGFloat, width: CGFloat }

    /// Short columns from left to right, with a gap between groups.
    public static func strip(_ counts: [Int], in size: CGSize, rows: Int) -> (cell: CGFloat, points: [[CGPoint]], segments: [Segment]) {
        let gap: CGFloat = 1, columns = counts.reduce(0) { $0 + ($1 + rows - 1) / rows }
        let across = max(CGFloat(columns) + gap * CGFloat(max(counts.filter { $0 > 0 }.count - 1, 0)), 1)
        let cell = min(size.width / across, size.height / CGFloat(rows)), step = size.width / across
        var x: CGFloat = 0, points: [[CGPoint]] = [], segments: [Segment] = []
        for count in counts {
            let wide = CGFloat((count + rows - 1) / rows)
            points.append((0..<count).map { CGPoint(x: x + (CGFloat($0 / rows) + 0.5) * step, y: (CGFloat($0 % rows) + 0.5) * cell) })
            segments.append(Segment(x: x, width: wide * step))
            if count > 0 { x += (wide + gap) * step }
        }
        return (cell, points, segments)
    }
}
