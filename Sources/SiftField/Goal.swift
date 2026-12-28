import Foundation
import SiftCore

/// "I need this much space." Picks the safest things that add up to it. It only proposes: the usual review comes after.
public enum Goal {
    /// In the order they are used. Only the first is used without asking: a disk image can hold your own files,
    /// and app data can hold settings. Nothing outside these is ever picked.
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
        /// What each step that isn't allowed yet could still add.
        public let couldAdd: [Step: Int64]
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
    public static func most(_ items: [Mesh.Item], allows: Set<Step> = [.rebuilt], keeping kept: Set<String> = []) -> Int64 { plan(.max, from: items, allows: allows, keeping: kept).total }

    public static func plan(_ target: Int64, from items: [Mesh.Item], allows: Set<Step> = [.rebuilt], keeping kept: Set<String> = []) -> Plan { Shelf(items).plan(target, allows: allows, keeping: kept) }

    /// Round amounts to stop at on the way to the most that is possible, ending with exactly that.
    public static func stops(upTo most: Int64) -> [Int64] {
        guard most > 0 else { return [0] }
        var step: Int64 = 1_000_000
        while most / step > 24 { let first = Int64(String(step).prefix(1))!; step = first == 2 ? step / 2 * 5 : step * 2 }
        return [0] + stride(from: step, to: most, by: Int64.Stride(step)) + [most]
    }

    public static func add(_ a: Int64, _ b: Int64) -> Int64 { let (sum, isOver) = a.addingReportingOverflow(b); return isOver ? .max : sum }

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
}
