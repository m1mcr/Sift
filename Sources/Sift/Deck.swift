import SiftCore
import SiftField
import SwiftUI

extension Model {
    var canStartDeck: Bool {
        switch page {
        case .cleanup: !(clean ?? []).isEmpty
        case .leftovers: !(bloat?.leftovers ?? []).isEmpty
        case .duplicates: !(duplicates ?? []).isEmpty
        default: false
        }
    }

    /// Starts from what the list has selected. The largest come first.
    func startDeck() {
        guard canStartDeck, !isRemoving else { return }
        search = ""
        switch page {
        case .cleanup:
            deck = Deck((clean ?? []).sorted { $0.size > $1.size }.map { item in
                let lock = protector(of: item).map { "\($0) is protected" } ?? item.openApp.map { "Quit \($0), then scan again to clean this" }
                return Deck.Card(id: item.id, title: item.title, kind: item.category.rawValue, note: item.category.note, place: item.parts.first?.path ?? "", advice: item.category.advice, size: item.size, lock: lock)
            }, chosen: chosen)
        case .leftovers:
            deck = Deck((bloat?.leftovers ?? []).map(Pick.leftover).sorted { ($0.size ?? 0) > ($1.size ?? 0) }.map { pick in
                Deck.Card(id: pick.id, title: pick.name, kind: "Leftovers", note: pick.removalNote + (pick.advice.map { " " + $0.meaning } ?? ""), place: pick.id, advice: pick.advice, size: pick.size ?? 0, lock: pick.lock())
            }, chosen: selected)
        case .duplicates:
            deck = Deck((duplicates ?? []).flatMap { group in
                group.paths.map { path in
                    Deck.Card(id: path, title: (path as NSString).lastPathComponent, kind: "One of \(group.paths.count) identical copies" + (path == group.paths.first ? ", the oldest" : ""), note: "One identical copy always stays, whatever you choose here.",
                              place: path, advice: Explanations.describe(path).advice, size: group.size, lock: group.managed.contains(path) ? "It's in your Music or TV library" : nil, set: group.id)
                }
            }, chosen: duplicateChosen)
        default: return
        }
        syncDeck()
    }

    func decide(_ change: (inout Deck) -> Void) {
        guard var next = deck else { return }
        change(&next); deck = next
        syncDeck()
    }

    /// The list and the cards share one selection, so either can finish what the other started.
    private func syncDeck() {
        guard let deck else { return }
        switch page {
        case .cleanup: chosen = deck.going
        case .leftovers: selected = deck.going
        case .duplicates: duplicateChosen = deck.going
        default: break
        }
    }

    /// Every way of choosing ends here, at the same review.
    func reviewChoices() {
        let page = page
        if page != .duplicates, !isFresh, clean != nil { 
            let had = page == .cleanup ? chosen.count : selected.count
            deck = nil
            whenFresh { [weak self] in
                guard let self, self.page == page else { return }
                self.reviewChoices()
                if had > 0, self.request == nil, self.notice == nil { self.notice = Notice(title: "Nothing to remove", message: "Sift looked again, and what you chose has changed or is already gone.") }
            }
            return
        }
        switch page {
        case .cleanup:
            let picked = (clean ?? []).filter { chosen.contains($0.id) }
            guard !picked.isEmpty else { return }
            ask("Clean up \(picked.count) items?", note: "Close any app whose files are listed here first.", items: picked.flatMap(\.parts))
        case .leftovers: askToRemove((bloat?.leftovers ?? []).map(Pick.leftover).filter { selected.contains($0.id) })
        case .duplicates:
            let items = (duplicates ?? []).flatMap { group in group.paths.filter(duplicateChosen.contains).map { RemovalItem(path: $0, size: group.size) } }
            guard !items.isEmpty else { return }
            ask(items.count == 1 ? "Remove 1 duplicate?" : "Remove \(items.count) duplicates?", note: "Sift compares each file again first, and always leaves one identical copy.", items: items)
        default: break
        }
    }
}

/// One thing at a time, in large type. Choosing removes nothing: it all ends at the usual review.
struct DeckView: View {
    @ObservedObject var model: Model
    let deck: Deck
    @FocusState private var isFocused: Bool

    var body: some View {
        GeometryReader { space in
            let isSmall = space.size.height < 400, large = min(max(space.size.height * 0.098, 34), 92)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 0) { if let card = deck.current { face(card, isSmall, large) } else { end(large) } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // Throw it right to let it go, left to keep it.
                    if model.world.isOn { Color.clear.grainSlot(.world).frame(width: min(space.size.width * 0.4, 680)).padding(.bottom, 8) }
                }
                Spacer(minLength: 10)
                HStack(spacing: 16) {
                    progress
                    Spacer(minLength: 0)
                    Text(deck.going.isEmpty ? "Nothing to let go yet" : "\(deck.going.count) to let go, \(bytes(deck.goingSize))").monospacedDigit()
                    if !deck.isDone, !deck.going.isEmpty { Button("Review…") { model.reviewChoices() }.buttonStyle(.quiet).disabled(model.isRemoving).help("Go to the review now. Nothing is removed until you confirm it there.") }
                }
                .foregroundStyle(Theme.soft)
            }
            .padding(.horizontal, 32).padding(.top, isSmall ? 6 : 24).padding(.bottom, 22)
            .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .focusable().focused($isFocused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { model.decide { $0.keep() }; return .handled }
        .onKeyPress(.rightArrow) { model.decide { $0.letGo() }; return .handled }
        .onKeyPress(keys: [.delete, "\u{7F}"]) { _ in model.decide { $0.undo() }; return .handled }
        .onAppear { isFocused = true }
        .accessibilityElement(children: .contain).accessibilityLabel("One at a time")
    }

    @ViewBuilder private func face(_ card: Deck.Card, _ isSmall: Bool, _ large: CGFloat) -> some View {
        let stay = deck.reasonToStay(card), isGoing = deck.going.contains(card.id)
        HStack(spacing: 14) {
            Text(card.kind).foregroundStyle(Theme.soft)
            if let advice = card.advice { SafetyBadge(advice: advice) }
        }
        .font(.title3)
        Text(card.title).font(Theme.display(large)).lineLimit(isSmall ? 1 : 2).minimumScaleFactor(0.45).truncationMode(.middle).padding(.top, 4).accessibilityAddTraits(.isHeader)
        Text(bytes(card.size)).font(Theme.display(large * 0.66)).monospacedDigit().foregroundStyle(Theme.soft)
        VStack(alignment: .leading, spacing: 4) {
            Text(card.note).lineLimit(3)
            Text(tidy(card.place)).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle).help(card.place).textSelection(.enabled)
        }
        .frame(maxWidth: 620, alignment: .leading).padding(.top, isSmall ? 6 : 14)
        HStack(spacing: 12) {
            Button { model.decide { $0.keep() } } label: { choice("Keep", "←", leads: true) }.buttonStyle(ChoiceStyle(goes: false))
            Button { model.decide { $0.letGo() } } label: { choice("Let go", "→", leads: false) }.buttonStyle(ChoiceStyle(goes: true)).disabled(stay != nil)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true).padding(.top, isSmall ? 12 : 26)
        if let stay { Label(stay, systemImage: "lock.fill").padding(.top, 10) } else if isGoing { Text("Already selected to go").foregroundStyle(Theme.soft).padding(.top, 10) }
        HStack(spacing: 10) {
            AskButton { model.askAbout(card) }.buttonStyle(.quiet)
            Button { Model.reveal(card.place) } label: { Image(systemName: "folder") }.buttonStyle(.quiet).help("Show in Finder").accessibilityLabel("Show in Finder")
            Button("Undo") { model.decide { $0.undo() } }.buttonStyle(.quiet).disabled(!deck.canUndo).keyboardShortcut("z")
        }
        .padding(.top, isSmall ? 8 : 16)
    }

    private func choice(_ name: String, _ key: String, leads: Bool) -> some View {
        HStack(spacing: 10) { if leads { Text(key).accessibilityHidden(true) }; Text(name); if !leads { Text(key).accessibilityHidden(true) } }.lineLimit(1).fixedSize()
    }

    private func end(_ large: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(deck.going.isEmpty ? "Everything stays" : "\(bytes(deck.goingSize)) to let go").font(Theme.display(large)).lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
            Text(deck.going.isEmpty ? "You kept all \(deck.cards.count)." : "\(deck.going.count) of \(deck.cards.count). Nothing has been removed yet. You confirm the full list first.").font(.title3).foregroundStyle(Theme.soft)
            HStack(spacing: 12) {
                if !deck.going.isEmpty { Button("Review and Remove…") { model.reviewChoices() }.buttonStyle(ChoiceStyle(goes: true)).lineLimit(1).fixedSize().disabled(model.isRemoving) }
                Button("Undo") { model.decide { $0.undo() } }.buttonStyle(.quiet).disabled(!deck.canUndo).keyboardShortcut("z")
                Button("Start Again") { model.decide { $0.restart() } }.buttonStyle(.quiet)
                Button("Full List") { model.deck = nil }.buttonStyle(.quiet)
            }
            .padding(.top, 18)
        }
    }

    private var progress: some View {
        HStack(spacing: 12) {
            Canvas { space, size in
                let count = min(deck.cards.count, 40), step: CGFloat = 7.5, at = Double(deck.position) / Double(max(deck.cards.count, 1)) * Double(count)
                for i in 0..<count {
                    let dot = Path(ellipseIn: CGRect(x: CGFloat(i) * step, y: 1, width: 5, height: 5))
                    if Double(i) < at { space.fill(dot, with: .color(Theme.grain)) } else { space.stroke(dot, with: .color(Theme.hole), lineWidth: 1) }
                }
            }
            .frame(width: CGFloat(min(deck.cards.count, 40)) * 7.5, height: 7).accessibilityHidden(true)
            Text("\(min(deck.position + 1, deck.cards.count)) of \(deck.cards.count)").monospacedDigit().fixedSize()
        }
    }
}

/// The two large answers.
private struct ChoiceStyle: ButtonStyle {
    let goes: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, goes: goes) }
    private struct Face: View {
        let configuration: Configuration, goes: Bool
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label.font(.title3.weight(.semibold)).foregroundStyle(goes && isEnabled ? Theme.ink : isEnabled ? .white : Theme.soft)
                .padding(.horizontal, 22).padding(.vertical, 11)
                .background(goes && isEnabled ? Theme.citron : .white.opacity(isEnabled ? 0.14 : 0.05), in: Capsule())
                .opacity(configuration.isPressed ? 0.75 : 1).contentShape(Capsule())
        }
    }
}
