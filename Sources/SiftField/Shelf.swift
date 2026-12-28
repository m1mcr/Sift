import Foundation
import SiftCore

/// Everything on the sieve, with which things share files worked out once. After that, sorting it again only compares numbers.
public struct Shelf: Sendable {
    public let items: [Mesh.Item]
    private struct Part: Sendable { let item: Int, file: RemovalItem }
    private let parts: [Part]
    /// For each part: the parts around it, inside it, and at the very same path. Almost always empty.
    private let around: [[Int]], inside: [[Int]], same: [[Int]]
    /// For each item: the others that share files with it.
    private let near: [[Int]]
    let sizes: [Int64]
    /// What each step can use, largest first.
    private let order: [Goal.Step: [Int]]

    public init(_ items: [Mesh.Item]) {
        self.items = items
        parts = items.enumerated().flatMap { i, item in item.parts.map { Part(item: i, file: $0) } }
        sizes = items.map { $0.parts.reduce(0) { Goal.add($0, $1.size) } }
        var at: [Substring: [Int]] = [:]
        for (p, part) in parts.enumerated() { at[part.file.path[...], default: []].append(p) }
        var around = [[Int]](repeating: [], count: parts.count), inside = around, same = around
        for (p, part) in parts.enumerated() {
            let path = part.file.path
            same[p] = at[path[...]]!.filter { $0 != p }
            var end = path.endIndex
            while let slash = path[..<end].lastIndex(of: "/"), slash > path.startIndex {
                if let up = at[path[..<slash]] { around[p] += up; for u in up { inside[u].append(p) } }
                end = slash
            }
        }
        var near = [Set<Int>](repeating: [], count: items.count)
        for p in parts.indices { for other in around[p] + inside[p] + same[p] where parts[other].item != parts[p].item { near[parts[p].item].insert(parts[other].item) } }
        self.around = around; self.inside = inside; self.same = same; self.near = near.map(Array.init)
        let sizes = sizes
        order = Dictionary(grouping: items.indices.filter { sizes[$0] > 0 && Goal.step(for: items[$0]) != nil }) { Goal.step(for: items[$0])! }
            .mapValues { $0.sorted { sizes[$0] != sizes[$1] ? sizes[$0] > sizes[$1] : items[$0].id < items[$1].id } }
    }

    /// Each step is used up before the next begins. Within a step the largest go first, so few things have to go,
    /// and the last one is the smallest that is enough, so no more goes than needed.
    func plan(_ target: Int64, allows: Set<Goal.Step>, keeping kept: Set<String>) -> Goal.Plan {
        // Something kept also stays when it is part of something else.
        var isOut = [Bool](repeating: false, count: items.count)
        for (i, item) in items.enumerated() where kept.contains(item.id) || item.lock != nil || item.advice == .system { isOut[i] = true; for other in near[i] { isOut[other] = true } }
        var chosen: [Int] = [], total: Int64 = 0, steps: [Goal.Step: Int64] = [:]
        func fill(_ step: Goal.Step, _ chosen: inout [Int], _ total: inout Int64, _ isOut: inout [Bool], until target: Int64) -> Int64 {
            let all = order[step] ?? [], before = total
            func take(_ i: Int) { chosen.append(i); total = Goal.add(total, sizes[i]); isOut[i] = true; for other in near[i] { isOut[other] = true } }
            var first = 0
            while total < target, first < all.count {
                if isOut[all[first]] { first += 1; continue }
                let need = target - total
                guard sizes[all[first]] >= need else { take(all[first]); first += 1; continue }
                // One more is enough. Find the smallest that is.
                var low = first, high = all.count - 1
                while low < high { let mid = (low + high + 1) / 2; if sizes[all[mid]] >= need { low = mid } else { high = mid - 1 } }
                while isOut[all[low]] { low -= 1 }
                take(all[low])
            }
            return total - before
        }
        if target > 0 { for step in Goal.Step.allCases where allows.contains(step) { let gave = fill(step, &chosen, &total, &isOut, until: target); if gave > 0 { steps[step] = gave } } }
        var could: [Goal.Step: Int64] = [:]
        if total < target { for step in Goal.Step.allCases where !allows.contains(step) { var extra = chosen, sum = total, out = isOut; could[step] = fill(step, &extra, &sum, &out, until: .max) } }
        return Goal.Plan(target: target, chosen: chosen.map { items[$0] }, total: total, steps: steps, couldAdd: could)
    }

    public func most(allows: Set<Goal.Step>, keeping kept: Set<String> = []) -> Int64 { plan(.max, allows: allows, keeping: kept).total }

    /// Each path once, nothing that is inside another one going, and nothing that touches something that stays.
    func files(going: [Bool], staying: [Bool]? = nil) -> [RemovalItem] {
        parts.indices.compactMap { p in
            guard going[parts[p].item], !around[p].contains(where: { going[parts[$0].item] }), !same[p].contains(where: { $0 < p && going[parts[$0].item] }) else { return nil }
            if let staying, staying[parts[p].item] || (around[p] + inside[p] + same[p]).contains(where: { staying[parts[$0].item] }) { return nil }
            return parts[p].file
        }
    }
}
