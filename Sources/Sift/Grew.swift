import SiftCore
import SiftField
import SwiftUI

/// What changed between any two days Sift has saved. The rows, the figures and the grains all come from the same comparison.
extension Model {
    /// The days that can be put side by side, oldest first. A limited scan sees less, so the two sorts never mix.
    var grewDays: [PastScan] {
        guard let newest = pastScans.max(by: { $0.date < $1.date }) else { return [] }
        return Growth.days(comparableWith: newest, in: pastScans).reversed() + [newest]
    }
    /// The two days being compared: the ones picked, or else the last two.
    var grewEnds: (from: PastScan, to: PastScan)? {
        let days = grewDays
        guard days.count > 1 else { return nil }
        let to = days.dropFirst().last { $0.date == grewTo } ?? days[days.count - 1]
        let earlier = days.filter { $0.date < to.date }
        return (earlier.last { $0.date == grewFrom } ?? earlier[earlier.count - 1], to)
    }
    var growth: Growth? {
        guard let ends = grewEnds else { return nil }
        let key = "\(ends.from.date.timeIntervalSince1970)/\(ends.to.date.timeIntervalSince1970)/\(pastScans.count)"
        if let known = grewKnown, known.key == key { return known.growth }
        let made = Growth.between(ends.from, ends.to, days: pastScans)
        grewKnown = (key, made)
        return made
    }
    var grewRows: [Growth.Row] { (growth?.rows(grewFamily) ?? []).filter { matches($0.name) } }

    /// A day on the line was picked. It moves whichever end is nearer, and the two never cross or meet.
    func pickGrew(_ day: Date) {
        guard let ends = grewEnds, day != ends.from.date, day != ends.to.date else { return }
        let toFrom = abs(day.timeIntervalSince(ends.from.date)), toTo = abs(day.timeIntervalSince(ends.to.date))
        compareGrew(from: day < ends.from.date || day < ends.to.date && toFrom <= toTo ? day : ends.from.date, to: day > ends.to.date || day > ends.from.date && toTo < toFrom ? day : ends.to.date)
    }
    func compareGrew(from: Date, to: Date) { guard from < to else { return }; grewFrom = from; grewTo = to; selected = [] }
    /// One saved day earlier or later, for the start of the comparison.
    func stepGrew(_ by: Int) {
        guard let ends = grewEnds else { return }
        let days = grewDays.map(\.date).filter { $0 < ends.to.date }
        guard let now = days.firstIndex(of: ends.from.date), days.indices.contains(now + by) else { return }
        compareGrew(from: days[now + by], to: ends.to.date)
    }

    /// Where something that changed can be looked at now, if it is still there.
    func canOpenGrew(_ id: String) -> Bool {
        if id.hasPrefix("clean:") { return (clean ?? []).contains { "clean:" + $0.category.rawValue == id } }
        return grewApp(id) != nil
    }
    private func grewApp(_ id: String) -> AppFinding? { (bloat?.apps ?? []).first { "app:" + ($0.bundleID ?? $0.path) == id } }
    func openGrew(_ id: String) {
        if id.hasPrefix("clean:") {
            let kind = String(id.dropFirst(6))
            if let group = CleanCategory(rawValue: kind)?.group { openGroups.insert(group.rawValue) }
            open(.cleanup, spot: kind)
        } else { let app = grewApp(id); open(.apps, spot: app?.path); if let app { selected = [app.path] } }
    }
}

struct GrewPage: View {
    @ObservedObject var model: Model

    var body: some View {
        if let growth = model.growth { compared(growth) } else { waiting }
    }

    /// One saved day is something to start from, not something to compare.
    private var waiting: some View {
        let first = model.grewDays.last?.date
        return EmptyPage(first == nil ? "Nothing saved yet" : "One day saved so far",
                         description: Text(!model.keepsResults ? "Sift isn't keeping results. Turn that on under Saved Results in History, and it can compare days."
                                           : first.map { "The first comparison comes after a scan on another day. Sift saved \($0.formatted(date: .long, time: .omitted)), and keeps one scan a day for up to 40 days." }
                                           ?? "Scan once today and again on another day, and this shows what grew in between.")) {
            if first == nil, model.keepsResults { Button("Scan this Mac") { model.scan() }.buttonStyle(.main).disabled(model.isScanning) }
        }
    }

    private func compared(_ growth: Growth) -> some View {
        let rows = model.grewRows, most = rows.map { abs($0.by) }.max() ?? 1, picked = growth.rows.first { model.selected.contains($0.id) }
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                DayLine(model: model)
                HStack(spacing: 12) {
                    TabStrip(items: Growth.Family.allCases, current: model.grewFamily, title: { ($0 == .app ? "Apps " : "Kinds of file ") + Self.signed(growth.total($0)) }) { model.grewFamily = $0; model.selected = [] }
                    Spacer(minLength: 8)
                    Text(space(growth)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .help("Free space also changes for reasons no scan sees, such as swap and snapshots, so it isn't the sum of this list.")
                }
            }
            .strip(top: true)
            if rows.isEmpty {
                EmptyPage(model.search.isEmpty ? "Nothing changed by much" : "No match", description: Text(model.search.isEmpty ? "Changes under 20 MB are only counted in the total above." : "Nothing that changed has this name.")).frame(maxHeight: .infinity)
            } else {
                List(selection: $model.selected) {
                    ForEach([("Grew", rows.filter { $0.by > 0 }), ("Shrank", rows.filter { $0.by < 0 })].filter { !$0.1.isEmpty }, id: \.0) { name, part in
                        Section("\(name), \(bytes(part.reduce(0) { $0 + abs($1.by) }))") { ForEach(part) { row in line(row, most).tag(row.id) } }
                    }
                }
                .quietList()
                .contextMenu(forSelectionType: String.self) { ids in
                    if let id = ids.first { Button("Show It in Sift") { model.openGrew(id) }.disabled(!model.canOpenGrew(id)) }
                } primaryAction: { ids in if let id = ids.first, model.canOpenGrew(id) { model.openGrew(id) } }
            }
            ActionBar(title: picked.map { "\($0.name): \(Self.story($0))" } ?? "Select something to see it",
                      lines: [picked.map { model.canOpenGrew($0.id) ? "Looking at it removes nothing." : $0.how == .gone ? "It isn't on this Mac any more." : "It isn't in the latest scan." } ?? note(growth)]) {
                if let picked { Button(picked.family == .app ? "Show in Apps" : "Show in Clean Up") { model.openGrew(picked.id) }.disabled(!model.canOpenGrew(picked.id)) }
            }
        }
    }

    private func line(_ row: Growth.Row, _ most: Int64) -> some View {
        HStack(spacing: 12) {
            Text(row.name).lineLimit(1).truncationMode(.middle)
            if row.how == .new || row.how == .gone { Text(row.how == .new ? "New" : "Gone").font(.callout).foregroundStyle(.secondary).fixedSize() }
            Spacer(minLength: 12)
            Text(row.how == .new || row.how == .gone ? "" : "\(bytes(row.before)) to \(bytes(row.after))").foregroundStyle(.secondary).monospacedDigit().lineLimit(1).layoutPriority(-1)
            ShareDots(share: Double(abs(row.by)) / Double(max(most, 1)))
            Text(Self.signed(row.by)).fontWeight(row.by > 0 ? .semibold : .regular).monospacedDigit().frame(minWidth: 84, alignment: .trailing).fixedSize()
        }
        .plainRow(model.selected.contains(row.id))
        .accessibilityElement(children: .ignore).accessibilityLabel("\(row.name), \(Self.story(row))")
    }

    static func signed(_ size: Int64) -> String { size == 0 ? "no change" : (size > 0 ? "+" : "−") + bytes(abs(size)) }
    static func story(_ row: Growth.Row) -> String {
        switch row.how {
        case .new: "new, \(bytes(row.after))"
        case .gone: "gone, it was \(bytes(row.before))"
        case .grew: "grew by \(bytes(row.by)), to \(bytes(row.after))"
        case .shrank: "shrank by \(bytes(-row.by)), to \(bytes(row.after))"
        }
    }
    private func space(_ growth: Growth) -> String {
        let by = growth.freeAfter - growth.freeBefore
        return by == 0 ? "Free space didn't change" : "\(bytes(abs(by))) \(by > 0 ? "more" : "less") free space"
    }
    private func note(_ growth: Growth) -> String {
        let gap = growth.missed == 0 ? "" : growth.missed == 1 ? "1 day in between wasn't scanned. " : "\(growth.missed) days in between weren't scanned. "
        return gap + "An app's files can also be part of a kind, so the two totals aren't added together."
    }
}

/// The saved days in their real places, so a gap looks like a gap. Dots are days that were scanned; nothing is drawn for the others.
struct DayLine: View {
    @ObservedObject var model: Model

    var body: some View {
        let days = model.grewDays
        if let ends = model.grewEnds, let first = days.first?.date, let last = days.last?.date {
            VStack(spacing: 4) {
                GeometryReader { space in
                    let spots = Self.places(days.map(\.date), width: space.size.width)
                    let a = spots[days.firstIndex(of: ends.from) ?? 0], b = spots[days.firstIndex(of: ends.to) ?? days.count - 1], y = space.size.height / 2
                    ZStack(alignment: .topLeading) {
                        Capsule().fill(Theme.line).frame(height: 2).offset(y: y - 1)
                        Capsule().fill(Theme.accent).frame(width: max(b - a, 0), height: 4).offset(x: a, y: y - 2)
                        ForEach(Array(zip(days, spots)), id: \.0.date) { day, x in
                            let isEnd = day == ends.from || day == ends.to, isInside = x > a && x < b, r: CGFloat = isEnd ? 8 : 4.5
                            Button { model.pickGrew(day.date) } label: {
                                Circle().fill(isEnd || isInside ? Theme.accent : Theme.edge).frame(width: r * 2, height: r * 2).frame(width: Self.reach(spots), height: space.size.height).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).offset(x: x - Self.reach(spots) / 2)
                            .help(day.date.formatted(date: .complete, time: .shortened) + ", \(bytes(day.free)) free")
                            .accessibilityLabel("\(day.date.formatted(date: .long, time: .omitted)), \(bytes(day.free)) free").accessibilityAddTraits(isEnd ? .isSelected : [])
                        }
                    }
                }
                .frame(height: 22)
                HStack(spacing: 6) {
                    menu("From", ends.from, days.filter { $0.date < last }) { model.compareGrew(from: $0, to: $0 < ends.to.date ? ends.to.date : last) }
                    menu("to", ends.to, days.filter { $0.date > first }) { model.compareGrew(from: $0 > ends.from.date ? ends.from.date : first, to: $0) }
                    Spacer(minLength: 8)
                    Button { model.stepGrew(-1) } label: { Image(systemName: "chevron.left") }.disabled(ends.from.date == first).help("Start one saved day earlier (⌘[)").accessibilityLabel("Start one saved day earlier").keyboardShortcut("[")
                    Button { model.stepGrew(1) } label: { Image(systemName: "chevron.right") }.disabled(days.last { $0.date < ends.to.date }?.date == ends.from.date).help("Start one saved day later (⌘])").accessibilityLabel("Start one saved day later").keyboardShortcut("]")
                }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Saved days")
        }
    }

    private func menu(_ word: String, _ now: PastScan, _ days: [PastScan], _ choose: @escaping (Date) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(word).foregroundStyle(.secondary)
            Menu(now.date.formatted(.dateTime.day().month(.wide).year())) {
                ForEach(days.reversed(), id: \.date) { day in Button("\(day.date.formatted(date: .long, time: .omitted)), \(bytes(day.free)) free") { choose(day.date) } }
            }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("\(word) \(now.date.formatted(date: .long, time: .omitted))")
        }
    }

    /// By date, but never so close that two can't be told apart or clicked.
    static func places(_ days: [Date], width: CGFloat) -> [CGFloat] {
        guard let first = days.first, let last = days.last, days.count > 1, last > first else { return days.map { _ in width / 2 } }
        let edge: CGFloat = 10, room = max(width - edge * 2, 1), least = min(18, room / CGFloat(days.count - 1)), spare = room - least * CGFloat(days.count - 1), span = last.timeIntervalSince(first)
        return days.enumerated().map { i, day in edge + least * CGFloat(i) + spare * CGFloat(day.timeIntervalSince(first) / span) }
    }
    private static func reach(_ spots: [CGFloat]) -> CGFloat { min(zip(spots, spots.dropFirst()).map { $1 - $0 }.min() ?? 28, 28) }
}
