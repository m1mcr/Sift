import Foundation
import SiftCore

/// What changed between two saved days. It only uses days that were really scanned, and never fills in the ones between.
public struct Growth: Equatable, Sendable {
    public enum Family: String, CaseIterable, Sendable { case app = "app:", kind = "clean:" }
    public enum How: Equatable, Sendable { case new, grew, shrank, gone }
    public struct Row: Equatable, Sendable, Identifiable {
        public let id: String, name: String, family: Family, before: Int64, after: Int64, how: How
        public var by: Int64 { after - before }
    }

    public let from: Date, to: Date
    /// Free space then and now. It also moves for reasons no scan sees, so it isn't the sum of the rows.
    public let freeBefore: Int64, freeAfter: Int64
    /// Largest change first.
    public let rows: [Row]
    /// Changes too small to list, added up by family.
    public let smaller: [Family: Int64]
    /// Days between the two on which nothing was scanned.
    public let missed: Int

    public func rows(_ family: Family) -> [Row] { rows.filter { $0.family == family } }
    /// Apps and kinds share files, such as an app's cache, so each has its own total and they are never added together.
    public func total(_ family: Family) -> Int64 { rows(family).reduce(smaller[family] ?? 0) { $0 + $1.by } }

    /// The days that can be compared with `day`, newest first. A limited scan sees less, so only its own sort counts.
    public static func days(comparableWith day: PastScan, in past: [PastScan], calendar: Calendar = .current) -> [PastScan] {
        past.filter { $0.isLimited == day.isLimited && $0.date < day.date && !calendar.isDate($0.date, inSameDayAs: day.date) }.sorted { $0.date > $1.date }
    }

    /// Nil when the two can't be compared fairly.
    public static func between(_ old: PastScan, _ new: PastScan, days all: [PastScan] = [], least: Int64 = 20_000_000, calendar: Calendar = .current) -> Growth? {
        guard old.isLimited == new.isLimited, old.date < new.date, !calendar.isDate(old.date, inSameDayAs: new.date) else { return nil }
        let before = Dictionary(old.parts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), after = Dictionary(new.parts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var rows: [Row] = [], smaller: [Family: Int64] = [:]
        for family in Family.allCases {
            // A family one of the days doesn't have wasn't looked at then, which is not the same as empty.
            guard before.keys.contains(where: { $0.hasPrefix(family.rawValue) }), after.keys.contains(where: { $0.hasPrefix(family.rawValue) }) else { continue }
            for id in Set(before.keys).union(after.keys) where id.hasPrefix(family.rawValue) {
                let a = before[id], b = after[id], by = (b?.size ?? 0) - (a?.size ?? 0)
                guard by != 0 else { continue }
                guard abs(by) >= least else { smaller[family, default: 0] += by; continue }
                rows.append(Row(id: id, name: (b ?? a)!.name, family: family, before: a?.size ?? 0, after: b?.size ?? 0, how: a == nil ? .new : b == nil ? .gone : by > 0 ? .grew : .shrank))
            }
        }
        rows.sort { abs($0.by) != abs($1.by) ? abs($0.by) > abs($1.by) : $0.id < $1.id }
        let first = calendar.startOfDay(for: old.date), last = calendar.startOfDay(for: new.date)
        let span = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        let seen = Set(all.filter { $0.isLimited == new.isLimited }.map { calendar.startOfDay(for: $0.date) }.filter { $0 > first && $0 < last })
        return Growth(from: old.date, to: new.date, freeBefore: old.free, freeAfter: new.free, rows: rows, smaller: smaller, missed: max(0, span - 1 - seen.count))
    }
}
