import Foundation
import SiftCore

/// "I need this much space." Picks the safest things that add up to it. It only proposes: the usual review comes after.
public enum Goal {
    /// In the order they are used. Nothing outside these is ever picked.
    public enum Step: Int, CaseIterable, Sendable {
        case rebuilt, spent, appData
        public var title: String {
            switch self {
            case .rebuilt: "Made again when needed"
            case .spent: "Old installers and stopped downloads"
            case .appData: "App data"
            }
        }
    }

    public struct Plan: Equatable, Sendable {
        public let target: Int64, chosen: [Mesh.Item], total: Int64
        /// What each step gave.
        public let steps: [Step: Int64]
        /// What app data could still add, when it isn't allowed yet.
        public let appDataCouldAdd: Int64
        public var isMet: Bool { total >= target }
        public var short: Int64 { max(0, target - total) }
    }

    /// Nil for anything Sift must not pick by itself: apps, your own files, macOS, and whatever is locked.
    public static func step(for item: Mesh.Item) -> Step? {
        guard item.lock == nil, item.advice != .system, item.kind != .apps else { return nil }
        if item.kind == .junk, [CleanCategory.installers.rawValue, CleanCategory.partial.rawValue].contains(item.detail) { return .spent }
        switch item.advice {
        case .rebuildable: return .rebuilt
        case .appData: return .appData
        default: return nil
        }
    }

    /// The most this could ever reach.
    public static func most(_ items: [Mesh.Item], allowsAppData: Bool, keeping kept: Set<String> = []) -> Int64 { plan(.max, from: items, allowsAppData: allowsAppData, keeping: kept).total }

    /// Each step is used up before the next begins. Within a step the largest go first, so few things have to go,
    /// and the last one is the smallest that is enough, so no more goes than needed.
    public static func plan(_ target: Int64, from items: [Mesh.Item], allowsAppData: Bool, keeping kept: Set<String> = []) -> Plan {
        // Something kept also stays when it is part of something else.
        let stays = items.filter { kept.contains($0.id) || $0.lock != nil || $0.advice == .system }.flatMap(\.parts).map(\.path)
        var taken = Paths(), chosen: [Mesh.Item] = [], total: Int64 = 0, steps: [Step: Int64] = [:]
        let blocked = Paths(stays)
        func fill(_ step: Step, into chosen: inout [Mesh.Item], _ total: inout Int64, _ taken: inout Paths, until target: Int64) -> Int64 {
            var left = items.filter { Self.step(for: $0) == step && !kept.contains($0.id) && $0.size > 0 && !$0.parts.contains { blocked.touches($0.path) } }
                .sorted { $0.size != $1.size ? $0.size > $1.size : $0.id < $1.id }
            let before = total
            while total < target, !left.isEmpty {
                let need = target - total
                // Sorted by size, so the last one that is large enough is the smallest that is.
                let next = left.remove(at: left.lastIndex { $0.size >= need } ?? 0)
                let gain = next.parts.reduce(Int64(0)) { taken.touches($1.path) ? $0 : add($0, $1.size) }
                // Counted already as part of something else, so it would add less than it says.
                guard gain == next.size else { continue }
                next.parts.forEach { taken.insert($0.path) }
                chosen.append(next); total = add(total, gain)
            }
            return total - before
        }
        if target > 0 {
            for step in Step.allCases where step != .appData || allowsAppData { let gave = fill(step, into: &chosen, &total, &taken, until: target); if gave > 0 { steps[step] = gave } }
        }
        var extra = chosen, sum = total, seen = taken
        let could = allowsAppData || total >= target ? 0 : fill(.appData, into: &extra, &sum, &seen, until: .max)
        return Plan(target: target, chosen: chosen, total: total, steps: steps, appDataCouldAdd: could)
    }

    static func add(_ a: Int64, _ b: Int64) -> Int64 { let (sum, isOver) = a.addingReportingOverflow(b); return isOver ? .max : sum }

    /// An amount as someone would type it: "20", "20 GB", "1.5tb", "500 mb". A bare number means GB. Nil when it isn't one.
    public static func amount(_ text: String, decimal: String = Locale.current.decimalSeparator ?? ".") -> Int64? {
        let clean = text.lowercased().filter { !$0.isWhitespace }
        let units: [(String, Double)] = [("tb", 1e12), ("gb", 1e9), ("mb", 1e6), ("t", 1e12), ("g", 1e9), ("m", 1e6)]
        let unit = units.first { clean.hasSuffix($0.0) }
        let digits = String(clean.dropLast(unit?.0.count ?? 0)).replacingOccurrences(of: decimal, with: ".")
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let number = Double(digits), number > 0 else { return nil }
        let size = number * (unit?.1 ?? 1e9)
        return size >= 1e6 && size < 1e15 ? Int64(size) : nil
    }

    /// Paths, and quick answers to whether another is one of them, inside one, or around one.
    private struct Paths {
        private var exact = Set<String>(), above = Set<String>()
        init(_ all: [String] = []) { all.forEach { insert($0) } }
        mutating func insert(_ path: String) { exact.insert(path); for up in Self.parents(path) { above.insert(up) } }
        func touches(_ path: String) -> Bool { exact.contains(path) || above.contains(path) || Self.parents(path).contains { exact.contains($0) } }
        static func parents(_ path: String) -> [String] {
            var all: [String] = [], up = (path as NSString).deletingLastPathComponent
            while up.count > 1 { all.append(up); up = (up as NSString).deletingLastPathComponent }
            return all
        }
    }
}
