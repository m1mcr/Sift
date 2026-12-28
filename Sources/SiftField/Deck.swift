import Foundation
import SiftCore

/// Going through things one at a time. It only records choices: nothing here can remove anything.
public struct Deck: Equatable, Sendable {
    public struct Card: Equatable, Identifiable, Sendable {
        public let id: String
        public let title: String, kind: String, note: String, place: String
        public let advice: Advice?
        public let size: Int64
        /// Why this one has to stay.
        public let lock: String?
        /// Copies of the same file share a set, and one of each set always stays.
        public let set: String?
        public init(id: String, title: String, kind: String, note: String, place: String, advice: Advice?, size: Int64, lock: String? = nil, set: String? = nil) {
            self.id = id; self.title = title; self.kind = kind; self.note = note; self.place = place
            self.advice = advice; self.size = size; self.lock = lock; self.set = set
        }
    }

    public let cards: [Card]
    /// What will go to the review, in any order.
    public private(set) var going: Set<String>
    public private(set) var position = 0
    private var past: [Set<String>] = []

    /// `chosen` is what the list has selected already. Anything locked is dropped from it, and so is the last copy of a set.
    public init(_ cards: [Card], chosen: Set<String>) {
        self.cards = cards
        going = []
        for card in cards where chosen.contains(card.id) && reasonToStay(card) == nil { going.insert(card.id) }
    }

    public var current: Card? { cards.indices.contains(position) ? cards[position] : nil }
    public var isDone: Bool { position >= cards.count }
    public var canUndo: Bool { !past.isEmpty }
    public var goingSize: Int64 { cards.filter { going.contains($0.id) }.reduce(0) { $0 + $1.size } }

    /// Why a card can't go: it's locked, or it's the only copy that would be left.
    public func reasonToStay(_ card: Card) -> String? {
        if let lock = card.lock { return lock }
        guard let set = card.set else { return nil }
        return cards.contains { $0.set == set && $0.id != card.id && !going.contains($0.id) } ? nil : "The other copies are going, so this one stays"
    }

    public mutating func keep() {
        guard let card = current else { return }
        past.append(going); going.remove(card.id); position += 1
    }

    /// Does nothing if the card has to stay.
    @discardableResult public mutating func letGo() -> Bool {
        guard let card = current, reasonToStay(card) == nil else { return false }
        past.append(going); going.insert(card.id); position += 1
        return true
    }

    public mutating func undo() {
        guard let last = past.popLast() else { return }
        going = last; position -= 1
    }

    public mutating func restart() { position = 0; past = [] }
}
