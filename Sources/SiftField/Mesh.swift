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
    public init() {}

    /// The labels the mesh can be opened to. macOS isn't one of them.
    public static let choices: [Advice] = [.rebuildable, .appData, .personal]

    /// Locked and macOS items never pass, whatever is set or dragged.
    public func answer(_ item: Item, now: Date = Date()) -> Answer {
        if let lock = item.lock { return .locked(lock) }
        if item.advice == .system { return .locked("It belongs to macOS") }
        if kept.contains(item.id) { return .held("You kept this") }
        if added.contains(item.id) { return .passes }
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

    public func passing(_ items: [Item], now: Date = Date()) -> [Item] { items.filter { answer($0, now: now) == .passes } }

    /// What would go to the review. Something kept by hand or locked also stays when it is part of something else that passes,
    /// such as a cache that an app would have taken along.
    public func files(from items: [Item], now: Date = Date()) -> [RemovalItem] {
        let stays = Set(items.filter { item in
            if case .locked = answer(item, now: now) { return true }
            return kept.contains(item.id)
        }.flatMap(\.parts).map(\.path))
        func holds(_ outer: String, _ inner: String) -> Bool { inner == outer || inner.hasPrefix(outer + "/") }
        return Self.files(passing(items, now: now)).filter { part in !stays.contains { holds(part.path, $0) || holds($0, part.path) } }
    }

    /// Each path once, and nothing that is inside another path already there.
    public static func files(_ items: [Item]) -> [RemovalItem] {
        var seen = Set<String>()
        let all = items.flatMap(\.parts), paths = Set(all.map(\.path))
        return all.filter { part in
            guard seen.insert(part.path).inserted else { return false }
            var up = (part.path as NSString).deletingLastPathComponent
            while up.count > 1 { if paths.contains(up) { return false }; up = (up as NSString).deletingLastPathComponent }
            return true
        }
    }
}
