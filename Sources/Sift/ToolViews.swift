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
            Text(request.title).font(.title2.weight(.semibold))
            Text(request.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                if !request.languages.isEmpty {
                    Section("Unused languages") {
                        ForEach(request.languages) { app in line("languages:" + app.path, app.name, app.size, .rebuildable) }
                    }
                }
                if !request.items.isEmpty {
                    Section(request.languages.isEmpty ? "" : "Files and folders") {
                        ForEach(request.items) { item in line(item.path, tidy(item.path), item.size, Explanations.describe(item.path).advice) }
                    }
                }
            }
            .frame(minHeight: 160)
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
                Button("Cancel") { model.request = nil }.keyboardShortcut(.cancelAction)
                Button("Move to Trash") { model.confirmRemoval() }.buttonStyle(.borderedProminent).disabled(count == 0)
            }
        }
        .padding(20).frame(width: 700, height: 480)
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
    }
}

/// The two one-click cleans.
struct SweepCards: View {
    @ObservedObject var model: Model
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            card("Quick Sweep", "Caches and logs. Good for every week or so.", "hare", full: false)
            card("Full Sweep", "Adds developer downloads, idle projects' build files and unused languages.", "sparkles", full: true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ title: String, _ detail: String, _ symbol: String, full: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(model.isPreparingSweep ? "Checking…" : "Review \(title)…") { model.sweep(full: full) }
                .disabled(model.isPreparingSweep || model.isRemoving)
        }
        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct ProtectButton: View {
    @ObservedObject var model: Model
    let name: String
    let path: String
    let bundleID: String?
    var body: some View {
        let on = model.isProtected(path: path, id: bundleID)
        Button { model.setProtected(!on, path: path, id: bundleID) } label: {
            Image(systemName: on ? "lock.fill" : "lock.open").foregroundStyle(on ? .orange : .secondary).frame(width: 16)
        }
        .buttonStyle(.borderless)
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
                        Toggle(Self.title(code), isOn: LanguageCleaner.systemLanguages.contains(code) ? .constant(true) : model.isOn(\.extraLanguages, code))
                    }
                }
                .fixedSize().disabled(model.isCheckingLanguages)
                Spacer()
                if model.isCheckingLanguages { ProgressView().controlSize(.small) }
                Button(model.isCheckingLanguages ? "Stop" : "Check Apps") { model.checkLanguages() }
            }
            .padding(10)
            Divider()
            if apps.isEmpty {
                ContentUnavailableView(model.isCheckingLanguages ? "Testing apps" : model.languages == nil ? "Remove languages you don't use" : "Nothing to remove", systemImage: "globe",
                                       description: Text("Sift tries each app on a temporary copy first. Apps that need their language files, such as OneDrive, are left alone. Click a lock to protect any other app."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    section("Safe to clean", apps.filter { $0.status == .ready })
                    section("Left alone", apps.filter { $0.status != .ready })
                }
                SelectionBar(count: picked.count, size: picked.reduce(0) { $0 + $1.size }, isBusy: model.isRemoving) { model.askLanguages(picked) }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ apps: [LanguageApp]) -> some View {
        if !apps.isEmpty {
            Section("\(title): \(bytes(apps.reduce(0) { $0 + $1.size }))") {
                ForEach(apps) { app in
                    HStack(spacing: 10) {
                        Toggle("Clean \(app.name)", isOn: model.isOn(\.languageChosen, app.path)).labelsHidden().disabled(!model.canClean(app))
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name)
                            Text(model.isProtected(path: app.path, id: app.bundleID) ? "Protected by you" : app.status.explanation).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(bytes(app.size)).monospacedDigit()
                        ProtectButton(model: model, name: app.name, path: app.path, bundleID: app.bundleID)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

/// The bar under a list with ticks.
struct SelectionBar: View {
    let count: Int
    let size: Int64
    let isBusy: Bool
    let action: () -> Void
    var body: some View {
        HStack {
            Text(count == 0 ? "Nothing selected" : "\(count) selected, \(bytes(size))").foregroundStyle(.secondary)
            Spacer()
            if isBusy { ProgressView().controlSize(.small) }
            Button("Review and Remove…", action: action).buttonStyle(.borderedProminent).disabled(count == 0 || isBusy)
        }
        .padding(12).background(.bar)
    }
}

struct CleanupPage: View {
    @ObservedObject var model: Model
    let items: [CleanItem]

    var body: some View {
        let picked = items.filter { model.chosen.contains($0.id) }
        VStack(spacing: 0) {
            List {
                SweepCards(model: model).padding(.vertical, 6)
                ForEach(CleanGroup.allCases, id: \.self) { group in
                    let kinds = group.categories.filter { kind in items.contains { $0.category == kind && model.matches($0.title) } }
                    if !kinds.isEmpty {
                        Section(group.rawValue) {
                            ForEach(kinds, id: \.self) { kind in
                                let all = items.filter { $0.category == kind }
                                DisclosureGroup { ForEach(all.filter { model.matches($0.title) }) { row($0) } } label: { header(kind, all) }
                            }
                        }
                    }
                }
            }
            SelectionBar(count: picked.count, size: picked.reduce(0) { $0 + $1.size }, isBusy: model.isRemoving) {
                model.ask("Clean up \(picked.count) items?", note: "Close any app whose files are listed here first.", items: picked.flatMap(\.parts))
            }
        }
    }

    private func openButton(_ item: CleanItem, _ path: String) -> some View {
        Button { model.browse(DiskItem.isFolder(path) ? path : (path as NSString).deletingLastPathComponent) } label: { Image(systemName: "chevron.right") }
            .buttonStyle(.borderless).help("Look inside").accessibilityLabel("Look inside \(item.title)")
    }

    private func header(_ kind: CleanCategory, _ items: [CleanItem]) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.rawValue).font(.body.weight(.medium))
                Text(kind.note).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            SafetyBadge(advice: kind.advice)
            Text(bytes(items.reduce(0) { $0 + $1.size })).monospacedDigit().frame(minWidth: 70, alignment: .trailing)
            Toggle("Clean \(kind.rawValue)", isOn: model.isOn(items)).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(!items.contains { model.canClean($0) })
        }
        .padding(.vertical, 4)
    }

    private func row(_ item: CleanItem) -> some View {
        Toggle(isOn: model.isOn(\.chosen, item.id)) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                    if let app = model.protector(of: item) { Text("\(app) is protected").font(.caption).foregroundStyle(.secondary) }
                    else if let app = item.openApp { Text("Quit \(app), then scan again to clean this").font(.caption).foregroundStyle(.orange) }
                }
                Spacer()
                Text(bytes(item.size)).monospacedDigit().padding(.trailing, 28)
            }
        }
        .disabled(!model.canClean(item))
        .overlay(alignment: .trailing) { if let path = item.parts.first?.path { openButton(item, path) } }
        .contextMenu { if let path = item.parts.first?.path { Button("Show in Finder") { Model.reveal(path) } } }
    }
}

/// Walks through folders like Finder, biggest first.
struct ExplorerPage: View {
    @ObservedObject var model: Model

    var body: some View {
        let largest = max(model.entries.first?.size ?? 1, 1)
        let steps = Explorer.trail(to: model.folder)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(model.trail.isEmpty).keyboardShortcut("[").accessibilityLabel("Back")
                    .help(model.trail.last.map { $0.page == .explorer ? "Back" : "Back to \($0.page.rawValue)" } ?? "Back")
                Button { if let up = Explorer.parent(of: model.folder) { model.browse(up) } } label: { Image(systemName: "chevron.up") }
                    .disabled(Explorer.parent(of: model.folder) == nil).keyboardShortcut(.upArrow).help("Enclosing folder").accessibilityLabel("Enclosing folder")
                if steps.count > 4 { Text("…").foregroundStyle(.secondary) }
                ForEach(steps.suffix(4), id: \.path) { step in
                    if step.path != steps.suffix(4).first?.path { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                    Button { model.browse(step.path) } label: { Text(step.name).lineLimit(1).truncationMode(.middle) }
                        .buttonStyle(.plain).fontWeight(step.path == model.folder ? .semibold : .regular).help(tidy(step.path))
                }
                Spacer(minLength: 8)
                if model.isMeasuring { ProgressView().controlSize(.small) }
                Text(bytes(model.entries.reduce(0) { $0 + $1.size })).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                Button("Home") { model.browse(NSHomeDirectory()) }.fixedSize()
                Button("Whole Disk") { model.browse(Explorer.disk) }.fixedSize()
            }
            .padding(10)
            Divider()
            if model.entries.isEmpty, !model.isMeasuring {
                ContentUnavailableView("Nothing to show", systemImage: "folder", description: Text("This folder is empty, or macOS doesn't let Sift read it."))
                    .frame(maxHeight: .infinity)
            } else {
                List(model.entries.filter { model.matches($0.name) }) { row($0, largest) }
            }
            SafetyKey()
        }
        .onAppear { if model.entries.isEmpty { model.load(model.folder) } }
    }

    private func row(_ entry: FolderEntry, _ largest: Int64) -> some View {
        let note = Explanations.describe(entry.path)
        let refusal = SafetyGuard().refusal(Explorer.normal(entry.path))
        return HStack(spacing: 10) {
            Button { model.browse(entry.path) } label: {
                HStack(spacing: 10) {
                    Image(systemName: entry.isDirectory ? "folder.fill" : "doc").foregroundStyle(entry.isDirectory ? .blue : .secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).lineLimit(1).truncationMode(.middle)
                        Text(note.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        ProgressView(value: Double(entry.size), total: Double(largest)).accessibilityHidden(true)
                    }
                    SafetyBadge(advice: note.advice).frame(width: 118, alignment: .leading)
                    Text(bytes(entry.size)).monospacedDigit().frame(width: 76, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).opacity(entry.isDirectory ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!entry.isDirectory).accessibilityLabel("Open \(entry.name)")
            Button { Model.reveal(entry.path) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show \(entry.name) in Finder")
            if let refusal {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 18).help("Sift won't remove this. \(refusal).")
                    .accessibilityLabel("\(entry.name) can't be removed. \(refusal)")
            } else {
                Button {
                    model.ask("Remove \(entry.name)?", note: note.text + " " + note.advice.meaning, items: [RemovalItem(path: Explorer.normal(entry.path), size: entry.size)])
                } label: { Image(systemName: "trash").frame(width: 18) }
                    .buttonStyle(.borderless).help("Remove…").accessibilityLabel("Remove \(entry.name)")
            }
        }
    }
}

struct DuplicatesPage: View {
    @ObservedObject var model: Model

    var body: some View {
        let groups = model.duplicates ?? []
        let sizes = groups.reduce(into: Int64(0)) { total, group in
            total += group.size * Int64(group.paths.filter(model.duplicateChosen.contains).count)
        }
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ForEach(DuplicateFinder.defaultFolders, id: \.self) { Toggle($0, isOn: model.isOn(\.duplicateFolders, $0)) }
                Spacer()
                if model.isComparing { ProgressView().controlSize(.small) }
                Button(model.isComparing ? "Stop" : "Find Duplicates") { model.findDuplicates() }.disabled(model.duplicateFolders.isEmpty || !model.hasFullAccess)
            }
            .padding(10)
            Divider()
            if !model.hasFullAccess {
                ContentUnavailableView("Full Disk Access needed", systemImage: "lock",
                                       description: Text("Without it, Sift can't read Documents, Downloads, Pictures and similar folders to compare files."))
                    .frame(maxHeight: .infinity)
            } else if groups.isEmpty {
                ContentUnavailableView(model.isComparing ? "Comparing files" : model.duplicates == nil ? "Find identical files" : "No duplicates found",
                                       systemImage: "doc.on.doc",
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
                                        Text("In your Music or TV library").font(.caption).foregroundStyle(.orange)
                                    } else if path == group.paths.first {
                                        Text("Oldest").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .disabled(group.managed.contains(path))
                            .contextMenu { Button("Show in Finder") { Model.reveal(path) } }
                        }
                    }
                }
                HStack {
                    Button("Select extra copies") { model.duplicateChosen = Set(groups.flatMap(\.extras)) }
                    Button("Clear") { model.duplicateChosen = [] }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.top, 8)
                SelectionBar(count: model.duplicateChosen.count, size: sizes, isBusy: model.isRemoving) {
                    let items = groups.flatMap { group in
                        group.paths.filter(model.duplicateChosen.contains).map { RemovalItem(path: $0, size: group.size) }
                    }
                    model.ask(items.count == 1 ? "Remove 1 duplicate?" : "Remove \(items.count) duplicates?", note: "Sift compares each file again first, and always leaves one identical copy.", items: items)
                }
            }
        }
    }
}

struct HistoryPage: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 0) {
            if model.history.isEmpty {
                ContentUnavailableView("Nothing removed yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Items you remove with Sift appear here, and you can put them back until you empty the Trash."))
                    .frame(maxHeight: .infinity)
            } else {
                List(model.history.filter { model.matches($0.original) }) { record in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text((record.original as NSString).lastPathComponent + (record.languageFolders == nil ? "" : " (languages)"))
                            Text("\(tidy(record.original)), \(record.date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(bytes(record.size)).monospacedDigit()
                        if FileManager.default.fileExists(atPath: record.trashed) {
                            Button("Put Back") { model.putBack(record) }
                        } else {
                            Text("No longer in Trash").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                Text("Space is freed when you empty the Trash in Finder.").foregroundStyle(.secondary)
                Spacer()
                Button("Open Trash") { Model.openTrash() }
            }
            .padding(12).background(.bar)
        }
    }
}

enum DiskItem {
    static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }
}
