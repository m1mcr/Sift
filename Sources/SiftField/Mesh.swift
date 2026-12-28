import Foundation
import SiftCore

/// A sieve you can set. It only sorts things into "held" and "would pass". Nothing here can remove anything.
public struct Mesh: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case junk = "Clean Up", leftovers = "Leftovers", apps = "Apps" }

    public struct Item: Identifiable, Equatable, Sendable {
        public let id: String, name: String, kind: Kind, detail: String
        public let advice: Advice
        public let parts: [RemovalItem]
        public var size: Int64 { parts.reduce(0) { $0 + $1.size } }
        /// When anything in it last changed, or an app was last opened. Nil when Sift doesn't know.
        public var touched: Date?
        /// Why Sift won't remove it at all.
        public let lock: String?
        public init(id: String, name: String, kind: Kind, detail: String, advice: Advice, parts: [RemovalItem], touched: Date? = nil, lock: String? = nil) {
            self.id = id; self.name = name; self.kind = kind; self.detail = detail; self.advice = advice; self.parts = parts; self.touched = touched; self.lock = lock
        }
    }

    public enum Answer: Equatable, Sendable { case passes, held(String), locked(String) }

    /// Smaller things stay.
    public var smallest: Int64 = 0
    /// Things changed or opened more recently than this many days stay. Zero lets any age through.
    public var idleDays = 0
    /// Only what can be made again, until someone says otherwise.
    public var labels: Set<Advice> = [.rebuildable]
    public var kinds: Set<Kind> = [.junk]
    /// Set by hand, whatever the mesh says.
    public private(set) var kept: Set<String> = []
    public private(set) var added: Set<String> = []
    /// An amount to reach, instead of settings to pass. The safest things go first, and what was set by hand still counts.
    public struct Aim: Equatable, Sendable {
        public var target: Int64, allows: Set<Goal.Step>
        public init(target: Int64, allows: Set<Goal.Step> = [.rebuilt]) { self.target = target; self.allows = allows }
    }
    public var aim: Aim?
    public init() {}

    /// What the amount asks for beyond the things added by hand, and what those come to. Nil without an amount.
    public func plan(_ shelf: Shelf) -> (plan: Goal.Plan, byHand: Int64)? {
        guard let aim else { return nil }
        let byHand = added.isEmpty ? 0 : shelf.files(going: shelf.items.map { added.contains($0.id) && $0.lock == nil }).reduce(Int64(0)) { Goal.add($0, $1.size) }
        return (shelf.plan(max(aim.target - byHand, 0), allows: aim.allows, keeping: kept.union(added)), byHand)
    }
    public func plan(_ items: [Item]) -> (plan: Goal.Plan, byHand: Int64)? { plan(Shelf(items)) }

    /// The labels the mesh can be opened to. macOS isn't one of them.
    public static let choices: [Advice] = [.rebuildable, .appData, .personal]

    /// Locked and macOS items never pass, whatever is set or dragged.
    /// With an amount set, `reached` is what the plan chose.
    public func answer(_ item: Item, reached: Set<String> = [], now: Date = Date()) -> Answer {
        if let lock = item.lock { return .locked(lock) }
        if item.advice == .system { return .locked("It belongs to macOS") }
        if kept.contains(item.id) { return .held("You kept this") }
        if added.contains(item.id) { return .passes }
        if let aim {
            if reached.contains(item.id) { return .passes }
            switch Goal.step(for: item) {
            case let step?: return .held(aim.allows.contains(step) ? "Not needed for this amount" : step == .spent ? "Old installers only go if you allow it" : "App data only goes if you allow it")
            case nil: return .held(item.kind == .apps ? "Sift never picks an app for you" : "This could be your own, so Sift never picks it")
            }
        }
        if !kinds.contains(item.kind) { return .held("\(item.kind.rawValue) can't pass this mesh") }
        // Removing an app is a choice of its own, and takes its data along.
        if item.kind != .apps, !labels.contains(item.advice) { return .held("“\(item.advice.rawValue)” can't pass this mesh") }
        if item.size < smallest { return .held("Smaller than the mesh lets through") }
        if idleDays > 0 {
            guard let touched = item.touched else { return .held("Sift doesn't know when it was last used") }
            if now.timeIntervalSince(touched) < Double(idleDays) * 86_400 { return .held(item.kind == .apps ? "Opened too recently" : "Changed too recently") }
        }
        return .passes
    }

    /// Returns false when it isn't allowed.
    @discardableResult public mutating func add(_ item: Item) -> Bool {
        if case .locked = answer(item) { return false }
        kept.remove(item.id); added.insert(item.id); return true
    }
    public mutating func keep(_ item: Item) { added.remove(item.id); kept.insert(item.id) }
    public mutating func forgetHands() { kept = []; added = [] }

    public func passing(_ items: [Item], now: Date = Date()) -> [Item] { sorted(Shelf(items), now: now).passing }

    /// What would go to the review. Something kept by hand or locked also stays when it is part of something else that passes,
    /// such as a cache that an app would have taken along.
    public func files(from items: [Item], now: Date = Date()) -> [RemovalItem] { sorted(Shelf(items), now: now).files }

    /// Everything the sieve says, in one go.
    public struct Sorted: Sendable {
        public let answers: [Answer], passing: [Item], files: [RemovalItem]
        public let plan: Goal.Plan?, byHand: Int64
    }
    public func sorted(_ shelf: Shelf, now: Date = Date()) -> Sorted {
        let made = plan(shelf), reached = Set(made?.plan.chosen.map(\.id) ?? []), answers = shelf.items.map { answer($0, reached: reached, now: now) }
        let going = answers.map { $0 == .passes }
        let staying = zip(shelf.items, answers).map { item, answer in if case .locked = answer { true } else { kept.contains(item.id) } }
        return Sorted(answers: answers, passing: zip(shelf.items, going).filter(\.1).map(\.0), files: shelf.files(going: going, staying: staying), plan: made?.plan, byHand: made?.byHand ?? 0)
    }

    /// Each path once, and nothing that is inside another path already there.
    public static func files(_ items: [Item]) -> [RemovalItem] { Shelf(items).files(going: [Bool](repeating: true, count: items.count)) }
}
