import Foundation

/// Keeps names readable: none over another, none hanging out of the room they belong in.
public enum Spacing {
    public struct Box: Equatable, Sendable {
        public var x: Double, y: Double, halfWidth: Double, halfHeight: Double
        public init(x: Double, y: Double, halfWidth: Double, halfHeight: Double) { self.x = x; self.y = y; self.halfWidth = halfWidth; self.halfHeight = halfHeight }
        public func touches(_ other: Box, gap: Double = 0) -> Bool { abs(x - other.x) < halfWidth + other.halfWidth + gap && abs(y - other.y) < halfHeight + other.halfHeight + gap }
    }
    /// The boxes to show, earlier ones first. The rest wait until there is room.
    public static func fitting(_ boxes: [Box], left: Double, top: Double, right: Double, bottom: Double, gap: Double = 4) -> [Int] {
        var kept: [Int] = []
        for (i, box) in boxes.enumerated() {
            guard box.x - box.halfWidth >= left, box.x + box.halfWidth <= right, box.y - box.halfHeight >= top, box.y + box.halfHeight <= bottom else { continue }
            if !kept.contains(where: { boxes[$0].touches(box, gap: gap) }) { kept.append(i) }
        }
        return kept
    }
}
