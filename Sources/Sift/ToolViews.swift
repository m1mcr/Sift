import SiftCore
import SwiftUI

/// Lists exactly what will move, with a tick for each item, before anything happens.
struct RemovalSheet: View {
    @ObservedObject var model: Model
    let request: RemovalRequest

    var body: some View {
        let selected = request.items.filter { model.requestChosen.contains($0.path) }
        let apps = request.languages.filter { model.requestChosen.contains("languages:" + $0.path) }
        let count = selected.count + apps.count
        let size = selected.reduce(0) { $0 + $1.size } + apps.reduce(0) { $0 + $1.size }
        VStack(alignment: .leading, spacing: 12) {
            Text(request.title).font(Theme.display(18)).fixedSize(horizontal: false, vertical: true)
            Text(request.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                if !request.languages.isEmpty {
                    Section("Unused languages") {
                        ForEach(request.languages) { app in line("languages:" + app.path, app.name, app.size, .rebuildable) }
                    }
                }
                if !request.items.isEmpty {
                    let rows = ForEach(request.items) { item in line(item.path, tidy(item.path), item.size, Explanations.describe(item.path).advice) }
                    if request.languages.isEmpty { rows } else { Section("Files and folders") { rows } }
                }
            }
            .quietList().background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 160)
            let kinds = selected.map { Explanations.describe($0.path).advice }.filter { $0 != .rebuildable }
            if !kinds.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Advice.allCases.filter(kinds.contains), id: \.self) { kind in
                        HStack { SafetyBadge(advice: kind); Text(kind.meaning).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            HStack {
                Text("\(count) selected, \(bytes(size))").foregroundStyle(.secondary)
                Spacer()
                AskButton { model.askAboutChoice() }
                Button("Cancel") { model.request = nil }.keyboardShortcut(.cancelAction)
                Button("Move to Trash") { model.confirmRemoval() }.buttonStyle(.main).disabled(count == 0)
            }
        }
        .padding(20).frame(width: 700, height: 480).background(Theme.surface).tint(Theme.control).asks(model, inReview: true)
    }

    private func line(_ id: String, _ title: String, _ size: Int64, _ advice: Advice) -> some View {
        Toggle(isOn: model.isOn(\.requestChosen, id)) {
            HStack {
                Text(title).lineLimit(1).truncationMode(.middle).help(title)
                Spacer()
                SafetyBadge(advice: advice)
                Text(bytes(size)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .toggleStyle(GrainTick(goes: true)).listRowSeparator(.hidden)
        .contextMenu { if !id.hasPrefix("languages:") { Button("Is This Safe to Delete?…") { model.askAbout(paths: [(id, size)]) }; Button("Show in Finder") { Model.reveal(id) } } }
    }
}

/// The two one-click cleans, for menus.
struct SweepButtons: View {
    @ObservedObject var model: Model
    var body: some View {
        Group {
            Button("Review Quick Sweep…") { model.sweep(full: false) }
            Button("Review Full Sweep…") { model.sweep(full: true) }
        }
        .disabled(model.isPreparingSweep || model.isRemoving)
    }
}

struct ProtectButton: View {
    @ObservedObject var model: Model
    let name: String
    let path: String
    let bundleID: String?
    var body: some View {
        let on = model.isProtected(path: path, id: bundleID)
        Button(on ? "Stop Protecting" : "Protect") { model.setProtected(!on, path: path, id: bundleID) }
            .help(on ? "Protected: Sift won't clean or remove \(name). Click to allow." : "Protect \(name) from all cleaning")
            .accessibilityLabel(on ? "Stop protecting \(name)" : "Protect \(name)")
    }
}

struct LanguagesPage: View {
    @ObservedObject var model: Model

    static let offered = ["ar", "bn", "zh", "cs", "da", "nl", "fi", "fr", "de", "el", "he", "hi", "id", "it", "ja", "ko", "ms", "nb", "pl", "pt", "ro", "ru", "es", "sv", "th", "tr", "uk", "ur", "vi"]
    static func title(_ code: String) -> String { Locale.current.localizedString(forLanguageCode: code) ?? code }

    var body: some View {
        let apps = (model.languages ?? []).filter { model.matches($0.name) }
        let picked = apps.filter { model.languageChosen.contains($0.path) && model.canClean($0) }
        VStack(spacing: 0) {
            HStack {
                Text("Keeping \(model.keptLanguages.map(Self.title).sorted().joined(separator: ", "))").lineLimit(2)
                Menu("Keep More") {
                    ForEach(Self.offered.sorted { Self.title($0) < Self.title($1) }, id: \.self) { code in
                        Toggle(Self.title(code), isOn: LanguageCleaner.systemLanguages.contains(code) ? .constant(true) : model.isOn(\.extraLanguages, code)).toggleStyle(.automatic)
                    }
                }
                .fixedSize().disabled(model.isCheckingLanguages)
                Spacer()
                if model.isCheckingLanguages { ProgressView().controlSize(.small) }
                Button(model.isCheckingLanguages ? "Stop" : "Check Apps") { model.checkLanguages() }
            }
            .strip(top: true)
            if apps.isEmpty {
                EmptyPage(model.isCheckingLanguages ? "Testing apps" : model.languages == nil ? "Remove languages you don't use" : "Nothing to remove",
                                       description: Text("Sift tests each app on a temporary copy first, and leaves alone any that need their language files."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    section("Tested on a copy, and safe to clean", apps.filter { $0.status == .ready })
                    section("Left alone", apps.filter { $0.status != .ready })
                }
                .quietList()
                SelectionBar(count: picked.count, size: picked.reduce(0) { $0 + $1.size }, isBusy: model.isRemoving) { model.askLanguages(picked) }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ apps: [LanguageApp]) -> some View {
        if !apps.isEmpty {
            Section("\(title): \(bytes(apps.reduce(0) { $0 + $1.size }))") {
                ForEach(apps) { app in
                    let isProtected = model.isProtected(path: app.path, id: app.bundleID)
                    HStack(spacing: 12) {
                        Toggle("Clean \(app.name)", isOn: model.isOn(\.languageChosen, app.path)).toggleStyle(GrainTick(goes: true, showsLabel: false)).disabled(!model.canClean(app))
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                        Text(app.name).lineLimit(1)
                        if isProtected { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
                        // The heading already says it for those that are ready.
                        if isProtected || app.status != .ready { Text(isProtected ? "Protected by you" : app.status.explanation).foregroundStyle(.secondary).lineLimit(1).help(app.status.explanation) }
                        Spacer()
                        SizeText(size: app.size)
                    }
                    .plainRow().help(app.status.explanation)
                    .contextMenu { ProtectButton(model: model, name: app.name, path: app.path, bundleID: app.bundleID) }
                    .accessibilityAction(named: isProtected ? "Stop protecting" : "Protect") { model.setProtected(!isProtected, path: app.path, id: app.bundleID) }
                }
            }
        }
    }
}

/// The bar under a list with ticks.
struct SelectionBar<Extra: View>: View {
    let count: Int
    let size: Int64
    let isBusy: Bool
    let action: () -> Void
    @ViewBuilder var extra: Extra
    var body: some View {
        // In a narrow window the smaller buttons get a line of their own.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { chosen; extra; Spacer(); go }
            VStack(alignment: .leading, spacing: 8) { HStack(spacing: 10) { extra }; HStack(spacing: 10) { chosen; Spacer(); go } }
        }
        .strip()
    }
    private var chosen: some View {
        Text(count == 0 ? "Nothing selected" : "\(count) selected, \(bytes(size))").fontWeight(count == 0 ? .regular : .semibold).monospacedDigit().foregroundStyle(count == 0 ? .secondary : .primary).lineLimit(1).fixedSize()
    }
    @ViewBuilder private var go: some View {
        if isBusy { ProgressView().controlSize(.small) }
        Button("Review and Remove…", action: action).buttonStyle(.main).fixedSize().disabled(count == 0 || isBusy)
    }
}

extension SelectionBar where Extra == EmptyView {
    init(count: Int, size: Int64, isBusy: Bool, action: @escaping () -> Void) {
        self.init(count: count, size: size, isBusy: isBusy, action: action) { EmptyView() }
    }
}

struct CleanupPage: View {
    @ObservedObject var model: Model
    let items: [CleanItem]

    var body: some View {
        let picked = items.filter { model.chosen.contains($0.id) }
        VStack(spacing: 0) {
            List {
                ForEach(CleanGroup.allCases, id: \.self) { group in
                    let kinds = group.categories.filter { kind in items.contains { $0.category == kind && model.matches($0.title) } }
                    if !kinds.isEmpty {
                        // A filter opens every group, so nothing it finds stays hidden.
                        DisclosureGroup(isExpanded: Binding { !model.search.isEmpty || model.openGroups.contains(group.rawValue) } set: { if $0 { model.openGroups.insert(group.rawValue) } else { model.openGroups.remove(group.rawValue) } }) {
                            ForEach(kinds, id: \.self) { kind in
                                let all = items.filter { $0.category == kind }
                                DisclosureGroup { ForEach(all.filter { model.matches($0.title) }) { row($0) } } label: { header(kind, all) }
                                    .plainRow(model.spot == kind.rawValue).id(kind.rawValue)
                            }
                        } label: { title(group) }
                        .plainRow()
                    }
                }
            }
            .quietList()
            SelectionBar(count: picked.count, size: picked.reduce(0) { $0 + $1.size }, isBusy: model.isRemoving) {
                model.reviewChoices()
            } extra: {
                if !picked.isEmpty { AskButton { model.askAboutChoice() }.fixedSize() }
            }
        }
    }

    private func title(_ group: CleanGroup) -> some View {
        let all = items.filter { $0.category.group == group }, picked = all.filter { model.chosen.contains($0.id) }.reduce(0) { $0 + $1.size }
        let isOpen = !model.search.isEmpty || model.openGroups.contains(group.rawValue)
        return Button { if isOpen { model.openGroups.remove(group.rawValue) } else { model.openGroups.insert(group.rawValue) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(group.rawValue).font(Theme.display(20))
                if picked > 0 { Text("\(bytes(picked)) selected").monospacedDigit().foregroundStyle(.secondary) }
                Spacer(minLength: 12)
                Text(bytes(all.reduce(0) { $0 + $1.size })).font(.title3).monospacedDigit()
            }
            .padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain).linked(model.world, group.rawValue, group.rawValue, all.reduce(0) { $0 + $1.size }).accessibilityHint(isOpen ? "Closes this group" : "Opens this group")
    }

    private func openButton(_ item: CleanItem, _ path: String) -> some View {
        Button { model.browse(DiskItem.isFolder(path) ? path : (path as NSString).deletingLastPathComponent) } label: { Image(systemName: "chevron.right") }
            .buttonStyle(.borderless).help("Look inside").accessibilityLabel("Look inside \(item.title)")
    }

    private func header(_ kind: CleanCategory, _ items: [CleanItem]) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.rawValue)
                Text(kind.note).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            SafetyBadge(advice: kind.advice).frame(width: 124, alignment: .leading)
            SizeText(size: items.reduce(0) { $0 + $1.size })
            Toggle("Clean \(kind.rawValue)", isOn: model.isOn(items)).toggleStyle(GrainSwitch(goes: true))
                .disabled(!items.contains { model.canClean($0) })
        }
    }

    private func row(_ item: CleanItem) -> some View {
        Toggle(isOn: model.isOn(\.chosen, item.id)) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                    if let app = model.protector(of: item) { Text("\(app) is protected").font(.callout).foregroundStyle(.secondary) }
                    else if let app = item.openApp { Text("Quit \(app), then scan again to clean this").font(.callout).foregroundStyle(.orange) }
                }
                Spacer()
                Text(bytes(item.size)).monospacedDigit().padding(.trailing, 28)
            }
        }
        .toggleStyle(GrainTick(goes: true)).disabled(!model.canClean(item)).linked(model.world, "clean:" + item.id, item.title, item.size)
        .overlay(alignment: .trailing) { if let path = item.parts.first?.path { openButton(item, path) } }
        .contextMenu { if let path = item.parts.first?.path { Button("Is This Safe to Delete?…") { if let pick = model.pick(item) { model.askAbout([pick]) } }; Button("Show in Finder") { Model.reveal(path) } } }
        .plainRow()
    }
}

/// Walks through folders like Finder, biggest first.
struct ExplorerPage: View {
    @ObservedObject var model: Model

    var body: some View {
        let steps = Explorer.trail(to: model.folder)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { if let up = Explorer.parent(of: model.folder) { model.browse(up) } } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).disabled(Explorer.parent(of: model.folder) == nil).keyboardShortcut(.upArrow).help("Enclosing folder").accessibilityLabel("Enclosing folder")
                if steps.count > 4 { Text("…").foregroundStyle(.secondary) }
                ForEach(steps.suffix(4), id: \.path) { step in
                    if step.path != steps.suffix(4).first?.path { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                    Button { model.browse(step.path) } label: { Text(step.name).lineLimit(1).truncationMode(.middle) }
                        .buttonStyle(.plain).fontWeight(step.path == model.folder ? .semibold : .regular).help(tidy(step.path))
                }
                Spacer(minLength: 8)
                if model.isMeasuring { ProgressView().controlSize(.small) }
                Text(bytes(model.entries.reduce(0) { $0 + $1.size })).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                Button("Home Folder") { model.browse(NSHomeDirectory()) }.fixedSize()
                Button("Whole Disk") { model.browse(Explorer.disk) }.fixedSize()
            }
            .strip(top: true)
            if model.entries.isEmpty, !model.isMeasuring {
                EmptyPage("Nothing to show", description: Text("This folder is empty, or macOS doesn't let Sift read it."))
                    .frame(maxHeight: .infinity)
            } else {
                PickList(model: model, sections: [PickSection(title: "", picks: model.entries.filter { model.matches($0.name) }.map { entry in
                    let path = Explorer.normal(entry.path)
                    return Pick.file(path, name: entry.name, size: entry.size, items: [RemovalItem(path: path, size: entry.size)], isFolder: { entry.isDirectory })
                })])
            }
        }
        .onAppear { if model.entries.isEmpty { model.load(model.folder) } }
    }

}

struct DuplicatesPage: View {
    @ObservedObject var model: Model

    private func ticks(_ folders: [String]) -> some View {
        ForEach(folders, id: \.self) { Toggle($0, isOn: model.isOn(\.duplicateFolders, $0)).toggleStyle(GrainTick()).fixedSize() }
    }

    var body: some View {
        let groups = model.duplicates ?? []
        let sizes = groups.reduce(into: Int64(0)) { total, group in
            total += group.size * Int64(group.paths.filter(model.duplicateChosen.contains).count)
        }
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { ticks(DuplicateFinder.defaultFolders) }
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                        GridRow { ticks(Array(DuplicateFinder.defaultFolders.prefix(3))) }
                        GridRow { ticks(Array(DuplicateFinder.defaultFolders.dropFirst(3))) }
                    }
                }
                Spacer(minLength: 0)
                if model.isComparing { ProgressView().controlSize(.small) }
                Button(model.isComparing ? "Stop" : "Find Duplicates") { model.findDuplicates() }.fixedSize().disabled(model.duplicateFolders.isEmpty || !model.hasFullAccess)
            }
            .strip(top: true)
            if !model.hasFullAccess {
                EmptyPage("Full Disk Access needed",
                                       description: Text("Without it, Sift can't read Documents, Downloads, Pictures and similar folders to compare files."))
                    .frame(maxHeight: .infinity)
            } else if groups.isEmpty {
                EmptyPage(model.isComparing ? "Comparing files" : model.duplicates == nil ? "Find identical files" : "No duplicates found",
                                       description: Text("Compares the full contents of files over 1 MB in the folders you tick. Files stored only in the cloud are skipped."))
                    .frame(maxHeight: .infinity)
            } else {
                List(groups.filter { $0.paths.contains(where: model.matches) }) { group in
                    Section("\(group.paths.count) copies, \(bytes(group.size)) each") {
                        ForEach(group.paths, id: \.self) { path in
                            Toggle(isOn: model.isOn(\.duplicateChosen, path)) {
                                HStack {
                                    Text(tidy(path)).lineLimit(1).truncationMode(.middle).help(path)
                                    if group.managed.contains(path) {
                                        Text("In your Music or TV library").font(.callout).foregroundStyle(.orange)
                                    } else if path == group.paths.first {
                                        Text("Oldest").font(.callout).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .toggleStyle(GrainTick(goes: true)).disabled(group.managed.contains(path))
                            .contextMenu { Button("Is This Safe to Delete?…") { model.askAbout(paths: [(path, group.size)]) }; Button("Show in Finder") { Model.reveal(path) } }
                            .plainRow()
                        }
                    }
                }
                .quietList()
                SelectionBar(count: model.duplicateChosen.count, size: sizes, isBusy: model.isRemoving) {
                    model.reviewChoices()
                } extra: {
                    Button("Select Extras") { model.duplicateChosen = Set(groups.flatMap(\.extras)) }.fixedSize()
                    Button("Clear") { model.duplicateChosen = [] }.disabled(model.duplicateChosen.isEmpty)
                    if !model.duplicateChosen.isEmpty { AskButton { model.askAboutChoice() }.fixedSize() }
                }
            }
        }
    }
}

/// What Sift keeps between openings, and the way to stop it.
private struct SavedMenu: View {
    @ObservedObject var model: Model
    var body: some View {
        Menu("Saved Results") {
            Toggle("Keep Results Between Openings", isOn: Binding { model.keepsResults } set: { model.keepsResults = $0; if !$0 { model.forgetSaved() } })
            Button("Clear Saved Results") { model.forgetSaved() }
        }
        .fixedSize().lit(model.spot == "saved").help("The last scan's results and folder totals, kept only on this Mac so that Sift can open with an answer. A removal never uses them.")
    }
}

struct HistoryPage: View {
    @ObservedObject var model: Model
    var body: some View {
        let picked = model.history.filter { model.selected.contains($0.id.uuidString) }
        let ready = picked.filter { FileManager.default.fileExists(atPath: $0.trashed) }
        VStack(spacing: 0) {
            if model.history.isEmpty {
                EmptyPage("Nothing removed yet",
                          description: Text("Items you remove with Sift appear here, and you can put them back until you empty the Trash."))
                    .frame(maxHeight: .infinity)
            } else {
                List(selection: $model.selected) {
                    ForEach(model.historyDays, id: \.0) { day, records in
                        Section(day) { ForEach(records) { row($0).tag($0.id.uuidString) } }
                    }
                }
                .quietList()
                .contextMenu(forSelectionType: String.self) { ids in
                    let records = model.history.filter { ids.contains($0.id.uuidString) && FileManager.default.fileExists(atPath: $0.trashed) }
                    Button("Put Back") { model.putBack(records) }.disabled(records.isEmpty)
                }
            }
            if picked.isEmpty {
                ActionBar(title: model.history.isEmpty ? "The Trash" : "Select anything to put it back", lines: ["Space is freed when you empty the Trash in Finder."]) { SavedMenu(model: model); Button("Open Trash") { Model.openTrash() } }
            } else {
                ActionBar(title: picked.count == 1 ? (picked[0].original as NSString).lastPathComponent : "\(picked.count) selected, \(bytes(picked.reduce(0) { $0 + $1.size }))",
                          lines: picked.count == 1 ? [tidy(picked[0].original), "Removed " + picked[0].date.formatted(date: .abbreviated, time: .shortened)] : [],
                          warnings: ready.count == picked.count ? [] : [picked.count == 1 ? "It's no longer in the Trash, so it can't be put back." : "\(picked.count - ready.count) of these are no longer in the Trash."]) {
                    Button("Open Trash") { Model.openTrash() }
                    Button("Put Back") { model.putBack(ready) }.buttonStyle(.main).disabled(ready.isEmpty)
                }
            }
        }
    }

    private func row(_ record: TrashRecord) -> some View {
        HStack(spacing: 12) {
            Text((record.original as NSString).lastPathComponent + (record.languageFolders == nil ? "" : " (languages)")).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            if !FileManager.default.fileExists(atPath: record.trashed) { Text("No longer in Trash").foregroundStyle(.secondary) }
            SizeText(size: record.size)
        }
        .plainRow(model.selected.contains(record.id.uuidString)).help(tidy(record.original))
    }
}

enum DiskItem {
    static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }
}
