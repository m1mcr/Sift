import SiftCore
import SwiftUI

struct ScanNotes: View {
    let report: HiddenReport
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !report.skipped.isEmpty {
                DisclosureGroup("\(report.skipped.count) protected folders skipped") { paths(report.skipped) }
            }
            if !report.unreadable.isEmpty {
                DisclosureGroup("\(report.unreadable.count) folders could not be read") { paths(report.unreadable) }
            }
            Text("Files cloned by macOS share storage, so deleting an item can free less space than its size here.")
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private func paths(_ list: [String]) -> some View {
        VStack(alignment: .leading) {
            ForEach(Array(list.prefix(60).enumerated()), id: \.offset) { Text(tidy($0.element)).font(.caption.monospaced()) }
            if list.count > 60 { Text("and \(list.count - 60) more") }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }
}

/// Says how sensitive something is, wherever Sift lists it.
struct SafetyBadge: View {
    let advice: Advice
    var body: some View {
        Label(advice.rawValue, systemImage: symbol).font(.callout).foregroundStyle(color).labelStyle(.titleAndIcon).fixedSize()
            .help(advice.meaning)
    }
    private var symbol: String {
        switch advice {
        case .rebuildable: "checkmark.circle.fill"
        case .app: "app.fill"
        case .appData: "exclamationmark.circle.fill"
        case .personal: "person.crop.circle.fill"
        case .system: "lock.shield.fill"
        }
    }
    private var color: Color {
        switch advice {
        case .rebuildable: .green
        case .app: .secondary
        case .appData: .orange
        case .personal: .blue
        case .system: .red
        }
    }
}

/// What each label means, one click away instead of under every list.
struct LabelHelp: View {
    @ObservedObject var model: Model
    var body: some View {
        Button { model.showsLabelHelp.toggle() } label: { Label("What the labels mean", systemImage: "questionmark.circle") }
            .help("What the labels mean")
            .popover(isPresented: $model.showsLabelHelp, arrowEdge: .bottom) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    ForEach(Advice.allCases, id: \.self) { advice in
                        GridRow { SafetyBadge(advice: advice); Text(advice.meaning).font(.callout) }
                    }
                }
                .padding(16).foregroundStyle(.white).environment(\.colorScheme, .dark).background(Theme.ink)
            }
    }
}

/// One plain line above a list, where it wraps rather than being cut short.
struct ListNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).strip(top: true) }
}

struct SizeText: View {
    let size: Int64
    var body: some View { Text(bytes(size)).monospacedDigit().frame(minWidth: 76, alignment: .trailing) }
}

/// The bar under every list. It says what is selected and why it matters, before offering to do anything.
struct ActionBar<Buttons: View>: View {
    let title: String
    var lines: [String] = []
    var warnings: [String] = []
    var isBusy = false
    @ViewBuilder let buttons: Buttons
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold).monospacedDigit().lineLimit(1).truncationMode(.middle)
                ForEach(lines, id: \.self) { Text($0).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle).help($0) }
                ForEach(warnings, id: \.self) { line in
                    Label { Text(line).foregroundStyle(.primary) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }.fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            if isBusy { ProgressView().controlSize(.small) }
            buttons
        }
        .strip().accessibilityElement(children: .contain).accessibilityLabel("Selection")
    }
}

struct PickSection: Identifiable {
    let title: String
    let picks: [Pick]
    var id: String { title }
}

/// Every list of things on the disk: name, size and safety label. Selecting rows brings up the bar.
struct PickList<Footer: View>: View {
    @ObservedObject var model: Model
    let sections: [PickSection]
    /// Hidden Files only shows what is there, so nothing is removed from it directly.
    var canRemove = true
    @ViewBuilder let footer: Footer

    var body: some View {
        let picked = sections.flatMap(\.picks).filter { model.selected.contains($0.id) }
        let largest = sections.flatMap(\.picks).compactMap(\.size).max() ?? 0
        VStack(spacing: 0) {
            List(selection: $model.selected) {
                ForEach(sections) { section in
                    if section.title.isEmpty { rows(section.picks, largest) } else { Section(section.title) { rows(section.picks, largest) } }
                }
                footer
            }
            .quietList()
            .contextMenu(forSelectionType: String.self) { ids in menu(sections.flatMap(\.picks).filter { ids.contains($0.id) }) } primaryAction: { ids in
                if let first = sections.flatMap(\.picks).first(where: { ids.contains($0.id) }), canOpen(first) { open(first) }
            }
            .onDeleteCommand { if canRemove { model.askToRemove(picked) } }
            if !picked.isEmpty { bar(picked) }
        }
    }

    private func rows(_ picks: [Pick], _ largest: Int64) -> some View {
        ForEach(picks) { pick in PickRow(isPicked: model.selected.contains(pick.id), pick: pick, showsLock: canRemove, largest: largest, open: canOpen(pick) ? { open(pick) } : nil).tag(pick.id) }
    }

    private func canOpen(_ pick: Pick) -> Bool { pick.app == nil && pick.advice != nil && (pick.isFolder() || pick.place != nil) }
    private func open(_ pick: Pick) { model.browse(pick.isFolder() ? pick.id : (pick.id as NSString).deletingLastPathComponent) }

    @ViewBuilder private func menu(_ picks: [Pick]) -> some View {
        if let first = picks.first {
            if picks.count == 1, canOpen(first) { Button(first.isFolder() ? "Look Inside" : "Open Its Folder") { open(first) } }
            Button("Show in Finder") { Model.reveal(picks.map(path)) }
            Button("Copy Path") { Model.copy(picks.map(path).joined(separator: "\n")) }
            if let app = first.app, picks.count == 1 { protect(app) }
            if canRemove {
                Divider()
                Button("Remove…") { model.askToRemove(picks) }.disabled(picks.allSatisfy { $0.lock() != nil })
            }
        }
    }

    private func path(_ pick: Pick) -> String { pick.items?.first?.path ?? pick.id }

    private func protect(_ app: AppFinding) -> some View {
        let on = model.isProtected(path: app.path, id: app.bundleID)
        return Button(on ? "Stop Protecting" : "Protect") { model.setProtected(!on, path: app.path, id: app.bundleID) }
            .help(on ? "Protected: Sift won't clean or remove \(app.name). Click to allow." : "Protect \(app.name) from all cleaning")
            .accessibilityLabel(on ? "Stop protecting \(app.name)" : "Protect \(app.name)")
    }

    private func bar(_ picked: [Pick]) -> some View {
        let locks = picked.compactMap { pick in pick.lock().map { (pick.name, $0) } }
        let size = picked.compactMap(\.size).reduce(0, +), one = picked.count == 1 ? picked[0] : nil
        var warnings = one?.isWarning == true ? ["Broken: its program no longer exists"] : []
        if canRemove, let lock = locks.first { warnings.append(one != nil ? "Sift won't remove this. \(lock.1)." : locks.count == 1 ? "\(lock.0) stays. \(lock.1)." : "\(locks.count) of these stay. \(lock.0): \(lock.1).") }
        return ActionBar(title: one.map { $0.size.map { size in "\(one!.name), \(bytes(size))" } ?? $0.name } ?? "\(picked.count) selected" + (size > 0 ? ", \(bytes(size))" : ""),
                         lines: one?.notes() ?? [], warnings: warnings, isBusy: model.isRemoving) {
            if let one, canOpen(one) { Button(one.isFolder() ? "Look Inside" : "Open Its Folder") { open(one) }.fixedSize() }
            Button("Show in Finder") { Model.reveal(picked.map(path)) }.fixedSize()
            if let app = one?.app { protect(app).fixedSize() }
            if canRemove { Button("Remove…") { model.askToRemove(picked) }.buttonStyle(.main).fixedSize().disabled(locks.count == picked.count || model.isRemoving) }
        }
    }
}

extension PickList where Footer == EmptyView {
    init(model: Model, sections: [PickSection]) { self.init(model: model, sections: sections) { EmptyView() } }
}

struct PickRow: View {
    let isPicked: Bool
    let pick: Pick
    let showsLock: Bool
    /// The largest size in this list, for comparing.
    var largest: Int64 = 0
    var open: (() -> Void)?
    var body: some View {
        let lock = showsLock ? pick.lock() : nil
        HStack(spacing: 12) {
            if let app = pick.app { Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true) }
            if pick.isWarning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Broken") }
            Text(pick.name).lineLimit(1).truncationMode(.middle)
            if let place = pick.place { Text(place).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            if let lock { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).help("Sift won't remove this. \(lock).").accessibilityLabel("Locked. \(lock)") }
            Spacer(minLength: 12)
            if let advice = pick.advice { SafetyBadge(advice: advice).frame(width: 124, alignment: .leading) }
            if let size = pick.size { ShareDots(share: largest > 0 ? Double(size) / Double(largest) : 0); SizeText(size: size) }
            if let open, pick.isFolder() {
                Button(action: open) { Image(systemName: "chevron.right").foregroundStyle(.secondary).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help("Look inside").accessibilityLabel("Look inside \(pick.name)")
            } else if pick.advice != nil { Color.clear.frame(width: 18, height: 1) }
        }
        .plainRow(isPicked).help(pick.place == nil && pick.app == nil ? tidy(pick.items?.first?.path ?? pick.id) : pick.id)
    }
}

/// A file or folder, the same in Folder Sizes, Find and Hidden Files.
extension Pick {
    static func file(_ path: String, name: String, size: Int64?, items: [RemovalItem]?, isFolder: @escaping () -> Bool, place: String? = nil) -> Pick {
        let note = Explanations.describe(path)
        return Pick(id: path, name: name, size: size, items: items, advice: note.advice, place: place, isFolder: isFolder,
                    lock: { SafetyGuard().refusal(Explorer.normal(path)) }, notes: { [note.text + " " + note.advice.meaning] },
                    removalName: name, removalNote: note.text + " " + note.advice.meaning, groupNote: "Check the label beside each one before you continue.")
    }
}

extension Pick {
    static func leftover(_ item: Leftover) -> Pick {
        // The label shows the most careful of its files. The review lists a label for each.
        let advice = item.paths.map { Explanations.describe($0).advice }.max { Advice.allCases.firstIndex(of: $0)! < Advice.allCases.firstIndex(of: $1)! }
        return Pick(id: item.paths[0], name: item.bundleID, size: item.size, items: item.items, advice: advice, isFolder: { DiskItem.isFolder(item.paths[0]) },
                    notes: { item.paths.map(tidy) }, removalName: "leftovers from \(item.bundleID)", removalNote: "Only do this if you no longer use the app.", groupNote: "Only do this if you no longer use these apps.")
    }
}

struct AppsPage: View {
    @ObservedObject var model: Model
    let apps: [AppFinding]
    var body: some View {
        PickList(model: model, sections: Verdict.allCases.reversed().compactMap { verdict in
            let group = apps.filter { $0.verdict == verdict && model.matches($0.name) }
            return group.isEmpty ? nil : PickSection(title: "\(verdict.title) (\(group.count))", picks: group.map(pick))
        })
    }

    private func pick(_ app: AppFinding) -> Pick {
        let note = "Its data can include documents or settings you made in the app. Untick anything you want to keep."
        let shared = app.sharesData ? " Another copy of this app uses some of the same data, so that data is left alone." : ""
        let isProtected = model.isProtected(path: app.path, id: app.bundleID)
        return Pick(id: app.path, name: app.name, size: app.totalSize, items: [RemovalItem(path: app.path, size: app.appSize)] + app.support,
                    lock: { isProtected ? "You protected \(app.name)" : nil }, notes: { app.reasons + [summary(app)] },
                    removalName: app.name, removalNote: note + shared, groupNote: "Their data can include documents or settings you made in the apps. Untick anything you want to keep. Data that another copy of an app uses is left alone.", app: app)
    }

    private func summary(_ app: AppFinding) -> String {
        var parts = [app.isRunning ? "Running now" : app.lastUsed.map { "Last opened " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "No open date recorded"]
        if app.supportSize > 0 { parts.append("\(bytes(app.appSize)) app + \(bytes(app.supportSize)) data") }
        if app.hasBackgroundItem { parts.append("Has a background item") }
        return parts.joined(separator: " · ")
    }
}

struct LeftoversPage: View {
    @ObservedObject var model: Model
    let items: [Leftover]
    var body: some View {
        if items.isEmpty {
            EmptyPage("No leftovers found")
        } else {
            VStack(spacing: 0) {
                ListNote("From apps Sift can't find on this Mac. Check each one, since command-line tools use these names too.")
                PickList(model: model, sections: [PickSection(title: "", picks: items.filter { model.matches($0.bundleID) }.map(Pick.leftover))])
            }
        }
    }
}

struct BackgroundPage: View {
    @ObservedObject var model: Model
    let items: [BackgroundItem]
    var body: some View {
        let shown = items.filter { model.matches($0.label) }
        VStack(spacing: 0) {
            ListNote("Programs that macOS can start without you opening them.")
            PickList(model: model, sections: [("Runs for your account", false), ("Runs for everyone on this Mac", true)].compactMap { title, wide in
                let group = shown.filter { $0.isSystemWide == wide }
                return group.isEmpty ? nil : PickSection(title: title, picks: group.map(pick))
            })
        }
    }

    private func pick(_ item: BackgroundItem) -> Pick {
        let note = "stops starting automatically after you next log in. Its app may add it again."
        return Pick(id: item.path, name: item.label, items: [RemovalItem(path: item.path, size: 4096)],
                    lock: { item.isSystemWide ? "It runs for everyone on this Mac" : nil }, notes: { [item.program.map(tidy) ?? "No program listed"] },
                    removalName: item.label, removalNote: "It " + note, groupNote: "Each one " + note, isWarning: item.isBroken)
    }
}

struct HiddenPage: View {
    @ObservedObject var model: Model
    let report: HiddenReport
    var body: some View {
        PickList(model: model, sections: report.groups.map { group in
            PickSection(title: "\(group.area.rawValue): \(bytes(group.size))", picks: group.items.filter { model.matches($0.path) }.map { node in
                Pick.file(node.path, name: node.name, size: node.size, items: [RemovalItem(path: node.path, size: node.size)], isFolder: { node.isDirectory })
            })
        }, canRemove: false) {
            if model.search.isEmpty {
                Section("Also counted") {
                    ForEach(report.groups.filter { $0.smallItemsCount > 0 }) { group in
                        HStack { Text("\(group.area.rawValue): \(group.smallItemsCount.formatted()) other small files"); Spacer(); SizeText(size: group.smallItemsSize).padding(.trailing, 30) }
                            .foregroundStyle(.secondary).plainRow().selectionDisabled()
                    }
                }
            }
            ScanNotes(report: report).plainRow().selectionDisabled()
        }
    }
}
