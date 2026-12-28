import Foundation

/// When to say that space is low. Said once, and not again until there was room in between or three days have passed.
public struct LowSpace: Codable, Equatable, Sendable {
    public var limit: Int64
    public var warned: Date?
    public static let limits: [Int64] = [5, 10, 20, 50].map { $0 * 1_000_000_000 }
    public init(limit: Int64 = 10_000_000_000, warned: Date? = nil) { self.limit = limit; self.warned = warned }

    /// Changes what is remembered, and says whether to warn now. `free` is nil when macOS didn't say, which is never a reason to warn.
    public mutating func check(free: Int64?, now: Date) -> Bool {
        guard let free, free >= 0, limit > 0 else { return false }
        // A little more than the limit, so that hovering around it doesn't warn again and again.
        if free >= limit + limit / 10 { warned = nil; return false }
        guard free < limit else { return false }
        if let warned, now >= warned, now.timeIntervalSince(warned) < 3 * 86_400 { return false }
        warned = now; return true
    }
}
