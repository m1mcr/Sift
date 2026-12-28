import Foundation
import SiftCore

public enum ShareKind: String, CaseIterable, Sendable {
    case clean = "Clean Up", apps = "Apps", hidden = "Other hidden", other = "Everything else"
    case trash = "In the Trash", unsorted = "Used", free = "Free"

    public var meaning: String {
        switch self {
        case .clean: "What Clean Up found"
        case .apps: "Apps and their data, without what Clean Up counts"
        case .hidden: "Hidden files that Clean Up and Apps don't count"
        case .other: "Your own files, macOS, and anything the scan couldn't place"
        case .trash: "Moved here by Sift. The space is freed when you empty the Trash"
        case .unsorted: "Scan to see what this is"
        case .free: "Free space"
        }
    }
}

public struct Share: Equatable, Identifiable, Sendable {
    public let kind: ShareKind
    public let size: Int64
    public var id: ShareKind { kind }
}

/// The disk split into groups that never count the same bytes twice, and always add up to the whole disk.
public enum DiskShares {
    /// Something Sift moved to the Trash that is still there.
    public struct Trashed: Sendable {
        let original: String, size: Int64, wasScanned: Bool
        /// `wasScanned`: it was already in the Trash when the disk was scanned, so the hidden files include it there.
        public init(original: String, size: Int64, wasScanned: Bool) { self.original = original; self.size = size; self.wasScanned = wasScanned }
    }

    public static func beforeScan(total: Int64, free: Int64) -> [Share] {
        let free = min(max(free, 0), max(total, 0))
        return [Share(kind: .unsorted, size: max(total, 0) - free), Share(kind: .free, size: free)].filter { $0.size > 0 }
    }

    public static func sorted(total: Int64, free: Int64, clean: [RemovalItem], apps: [RemovalItem], hidden: HiddenReport, trashed: [Trashed], home: String = NSHomeDirectory()) -> [Share] {
        detailed(total: total, free: free, clean: clean, apps: apps, hidden: hidden, trashed: trashed, home: home).shares
    }

    /// What each path adds to its group, after everything counted elsewhere is taken off.
    public struct Detail: Sendable { public var shares: [Share]; public var clean: [String: Int64] = [:], apps: [String: Int64] = [:], hidden: [String: Int64] = [:]; public init(shares: [Share] = [], clean: [String: Int64] = [:], apps: [String: Int64] = [:], hidden: [String: Int64] = [:]) { self.shares = shares; self.clean = clean; self.apps = apps; self.hidden = hidden } }

    public static func detailed(total: Int64, free: Int64, clean: [RemovalItem], apps: [RemovalItem], hidden: HiddenReport, trashed: [Trashed], home: String = NSHomeDirectory()) -> Detail {
        let total = max(total, 0), free = min(max(free, 0), total), used = total - free
        let roots = Set(hidden.groups.flatMap(\.items).map { Explorer.normal($0.path) })
        let library = home + "/Library"
        func isHidden(_ path: String) -> Bool {
            if path == library || path.hasPrefix(library + "/") || nearest(path, in: roots) != nil { return true }
            return path.hasPrefix(home + "/") && path.dropFirst(home.count).contains("/.")
        }

        let cleaned = outermost(clean), cleanPaths = Set(cleaned.keys)
        var owned = outermost(apps).filter { nearest($0.key, in: cleanPaths) == nil }
        let ownedPaths = Set(owned.keys)
        // A cache inside an app's own folder is counted as Clean Up, so it comes off the app.
        for (path, size) in cleaned { if let app = nearest(path, in: ownedPaths) { owned[app] = max(0, owned[app]! - size) } }

        var parts: [ShareKind: Int64] = [.clean: sum(cleaned), .apps: sum(owned), .trash: trashed.reduce(0) { $0 + $1.size }]
        var left = Dictionary(hidden.groups.flatMap(\.items).map { (Explorer.normal($0.path), $0.size) }, uniquingKeysWith: max)
        for (path, size) in Array(cleaned) + Array(owned) { if let root = nearest(path, in: roots) { left[root] = max(0, left[root]! - size) } }
        for item in trashed { if let root = nearest(Explorer.normal(item.wasScanned ? home + "/.Trash" : item.original), in: roots) { left[root] = max(0, left[root]! - item.size) } }
        var elsewhere = sum(cleaned.filter { isHidden($0.key) }) + sum(owned.filter { isHidden($0.key) })
        for item in trashed where item.wasScanned || isHidden(Explorer.normal(item.original)) { elsewhere += item.size }
        parts[.hidden] = max(0, hidden.total - elsewhere)

        // Files that share storage can add up to more than the disk holds. The least certain group gives way first.
        var over = parts.values.reduce(0, +) - used
        for kind in [ShareKind.hidden, .apps, .clean, .trash] where over > 0 {
            let cut = min(over, parts[kind]!)
            parts[kind]! -= cut; over -= cut
        }
        parts[.other] = used - parts.values.reduce(0, +)
        parts[.free] = free
        let shares = [ShareKind.clean, .apps, .hidden, .other, .trash, .free].compactMap { kind in parts[kind]! > 0 ? Share(kind: kind, size: parts[kind]!) : nil }
        return Detail(shares: shares, clean: cleaned, apps: owned, hidden: left)
    }

    /// Gives each size its grains. They add up exactly, and nothing that exists disappears.
    public static func grains(for sizes: [Int64], of count: Int) -> [Int] {
        let total = sizes.reduce(0) { $0 + max($1, 0) }
        guard total > 0, count >= sizes.count else { return sizes.map { _ in 0 } }
        let exact = sizes.map { Double(max($0, 0)) / Double(total) * Double(count) }
        var result = zip(sizes, exact).map { $0 > 0 ? max(1, Int($1)) : 0 }
        while result.reduce(0, +) < count {
            let next = result.indices.filter { sizes[$0] > 0 }.max { exact[$0] - Double(result[$0]) < exact[$1] - Double(result[$1]) }!
            result[next] += 1
        }
        while result.reduce(0, +) > count {
            let next = result.indices.filter { result[$0] > 1 }.max { Double(result[$0]) - exact[$0] < Double(result[$1]) - exact[$1] }!
            result[next] -= 1
        }
        return result
    }

    private static func sum(_ items: [String: Int64]) -> Int64 { items.values.reduce(0, +) }

    /// Each path once, leaving out anything inside another path in the list.
    private static func outermost(_ items: [RemovalItem]) -> [String: Int64] {
        let all = Dictionary(items.map { (Explorer.normal($0.path), $0.size) }, uniquingKeysWith: max), paths = Set(all.keys)
        return all.filter { nearest(($0.key as NSString).deletingLastPathComponent, in: paths) == nil }
    }

    /// The path itself or the closest folder above it that is in the set.
    private static func nearest(_ path: String, in set: Set<String>) -> String? {
        var step = path
        while step.count > 1 { if set.contains(step) { return step }; step = (step as NSString).deletingLastPathComponent }
        return nil
    }
}
