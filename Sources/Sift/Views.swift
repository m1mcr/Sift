import SiftCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: Model

    var body: some View {
        let page = model.page ?? .overview
        NavigationSplitView(columnVisibility: $model.columns) {
            Sidebar(model: model)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 186, ideal: 205)
        } detail: {
            detail(page)
                .background(Theme.surface.ignoresSafeArea())
                .navigationTitle(page.place.rawValue)
                .hidesWindowTitle()
                .toolbarBackground(.hidden, for: .windowToolbar)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button { model.columns = model.columns == .detailOnly ? .all : .detailOnly } label: { Label("Sidebar", systemImage: "sidebar.left") }
                            .help(model.columns == .detailOnly ? "Show the sidebar" : "Hide the sidebar")
                    }
                    // The hidden title used to push these to the trailing edge.
                    ToolbarItem { Spacer() }
                    ToolbarItemGroup {
                        if page.showsLabels { LabelHelp(model: model) }
                        if page == .cleanup {
                            Menu { SweepButtons(model: model) } label: { Label("Sweep", systemImage: "sparkles").labelStyle(.titleAndIcon) }
                                .help("Clean the usual things in one go. You review the list first.")
                        }
                        if page.usesScan || model.isScanning {
                            Button { model.isScanning ? model.cancel() : model.scan() } label: {
                                Label(model.isScanning ? "Stop" : "Scan", systemImage: model.isScanning ? "stop.fill" : "arrow.clockwise")
                                    .labelStyle(.titleAndIcon)
                            }
                            .help(model.isScanning ? "Stop and keep the previous results" : "Look again. Scanning changes nothing.")
                        }
                    }
                }
        }
        .tint(Theme.control)
        .sheet(item: $model.request) { RemovalSheet(model: model, request: $0) }
        .alert(item: $model.notice) { Alert(title: Text($0.title), message: Text($0.message)) }
        .frame(minWidth: 820, minHeight: 540)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshDisk()
        }
    }

    /// The filter box appears only on pages it works on.
    @ViewBuilder private func detail(_ page: Page) -> some View {
        if page.canFilter { frame(page).searchable(text: $model.search, prompt: "Filter by name") } else { frame(page) }
    }

    private func frame(_ page: Page) -> some View {
        VStack(spacing: 0) {
            if !model.hasFullAccess { AccessBanner() }
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(page.place.rawValue).font(Theme.display(22)).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
                if page.place.pages.count > 1 {
                    TabStrip(items: page.place.pages, current: page, title: tabTitle) { model.page = $0 }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 10)
            Theme.line.frame(height: 1)
            content(page).scrollContentBackground(.hidden)
            if model.isScanning || model.isCheckingLanguages { ScanBar(model: model) }
        }
    }

    private func tabTitle(_ page: Page) -> String {
        let count: String? = switch page {
        case .leftovers: model.bloat.map { "\($0.leftovers.count)" }
        case .background: model.bloat.map { "\($0.background.count)" }
        case .languages: model.languages.map { bytes($0.filter { model.canClean($0) }.reduce(0) { $0 + $1.size }) }
        case .hidden: model.hidden.map { bytes($0.total) }
        default: nil
        }
        return page.tab + (count.map { " (\($0))" } ?? "")
    }

    @ViewBuilder private func content(_ page: Page) -> some View {
        switch page {
        case .overview: OverviewPage(model: model)
        case .languages: LanguagesPage(model: model)
        case .explorer: ExplorerPage(model: model)
        case .duplicates: DuplicatesPage(model: model)
        case .maintenance: MaintenancePage(model: model)
        case .settings: SettingsPage(model: model, tools: model.tools)
        case .brew: BrewPage(model: model, brew: model.brew)
        case .monitor: MonitorPage(model: model, monitor: model.monitor)
        case .find: FindPage(model: model, tools: model.tools)
        case .tools: FileToolsPage(tools: model.tools)
        case .info: InfoPage(tools: model.tools)
        case .history: HistoryPage(model: model)
        case .cleanup, .apps, .leftovers, .background, .hidden:
            if let bloat = model.bloat, let hidden = model.hidden {
                switch page {
                case .cleanup: CleanupPage(model: model, items: model.clean ?? [])
                case .apps: AppsPage(model: model, apps: bloat.apps)
                case .leftovers: LeftoversPage(model: model, items: bloat.leftovers)
                case .background: BackgroundPage(model: model, items: bloat.background)
                default: HiddenPage(model: model, report: hidden)
                }
            } else {
                EmptyPage(model.isScanning ? "Scanning your Mac" : "Scan to see this",
                          description: Text(model.isScanning ? "This can take a minute." : "Scanning changes nothing.")) {
                    if !model.isScanning { Button("Scan this Mac") { model.scan() }.buttonStyle(.main) }
                }
            }
        }
    }
}

extension View {
    /// The page draws its own title, so the window's copy is hidden where macOS allows it. Its name stays for menus and VoiceOver.
    @ViewBuilder func hidesWindowTitle() -> some View {
        if #available(macOS 15, *) { toolbar(removing: .title) } else { self }
    }
}

/// Petrol in both appearances. Arrow keys move through it once it has focus, and the Go menu has shortcuts.
struct Sidebar: View {
    @ObservedObject var model: Model
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 9) {
                    SieveMark(size: 26)
                    Text("Sift").font(Theme.display(19)).foregroundStyle(.white)
                }
                .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 12).accessibilityHidden(true)
                ForEach(Place.groups, id: \.0) { title, places in
                    if !title.isEmpty {
                        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.soft).padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 3)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(places) { row($0) }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 12)
            .focusable().focused($isFocused).focusEffectDisabled()
            .onMoveCommand { move($0) }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain).accessibilityLabel("Sidebar")
    }

    private func row(_ place: Place) -> some View {
        let isOn = model.place == place, note = badge(place)
        return Button { model.place = place; isFocused = true } label: {
            HStack(spacing: 9) {
                Image(systemName: place.symbol).foregroundStyle(isOn ? .white : Theme.soft).frame(width: 20)
                Text(place.rawValue).fontWeight(isOn ? .semibold : .regular).foregroundStyle(isOn ? .white : Theme.grain)
                Spacer(minLength: 4)
                if let note { Text(note).font(.callout).monospacedDigit().foregroundStyle(isOn ? Theme.grain : Theme.soft) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(.white.opacity(isOn ? 0.17 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(place.rawValue + (note.map { ", \($0)" } ?? "")).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func move(_ way: MoveCommandDirection) {
        let all = Place.groups.flatMap(\.1)
        guard way == .up || way == .down, let now = model.place, let index = all.firstIndex(of: now) else { return }
        let next = index + (way == .down ? 1 : -1)
        if all.indices.contains(next) { model.place = all[next] }
    }

    private func badge(_ place: Place) -> String? {
        switch place {
        case .cleanup: model.clean.map { bytes($0.reduce(0) { $0 + $1.size }) }
        case .duplicates: model.duplicates.map { "\($0.count)" }
        case .apps: model.bloat.map { "\($0.apps.filter { $0.verdict != .fine }.count)" }
        default: nil
        }
    }
}

struct AccessBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            Text("**Limited scan.** Protected folders are skipped, so totals are too low. Turn on Full Disk Access for Sift, then reopen it.")
                .font(.callout).lineLimit(3)
                .help("Until then, macOS may also ask about some folders.")
            Spacer()
            Button("Open Settings") { Model.openPrivacySettings() }
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(.orange.opacity(0.14))
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }
}

struct ScanBar: View {
    @ObservedObject var model: Model
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(model.isScanning ? "Scanning your Mac…" : "Testing apps for unused languages…").font(.callout).foregroundStyle(.secondary)
            Spacer()
        }
        .strip().help(model.status)
    }
}

// MARK: Overview

struct OverviewPage: View {
    @ObservedObject var model: Model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                DiskPanel(model: model)
                Block(title: "Clean in one go") {
                    SweepRow(model: model, full: false).padding(.vertical, 9)
                    Theme.line.frame(height: 1)
                    SweepRow(model: model, full: true).padding(.vertical, 9)
                }
                if let bloat = model.bloat, let hidden = model.hidden { results(bloat, hidden) }
            }
            .padding(20).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func results(_ bloat: BloatReport, _ hidden: HiddenReport) -> some View {
        let flagged = bloat.apps.filter { $0.verdict == .likely }, broken = bloat.background.filter(\.isBroken).count
        Block(title: "What you can remove") {
            link(.cleanup, "Caches, logs and old build files", bytes((model.clean ?? []).reduce(0) { $0 + $1.size }))
            link(.apps, flagged.count == 1 ? "1 app looks like bloat" : "\(flagged.count) apps look like bloat", bytes(flagged.reduce(0) { $0 + $1.totalSize }))
            link(.leftovers, "Possible leftovers from removed apps: \(bloat.leftovers.count)", bytes(bloat.leftovers.reduce(0) { $0 + $1.size }))
            link(.background, "Background items: \(bloat.background.count)", broken == 0 ? "" : "\(broken) broken")
        }
        Block(title: "Where hidden space goes") {
            link(.hidden, "All hidden files", bytes(hidden.total))
            ForEach(hidden.groups) { group in
                LabeledContent(group.area.rawValue) { Text(bytes(group.size)).monospacedDigit() }.padding(.vertical, 8).padding(.leading, 30).padding(.trailing, 17)
                Theme.line.frame(height: 1)
            }
            ScanNotes(report: hidden).padding(.top, 12)
        }
    }

    private func link(_ page: Page, _ title: String, _ value: String) -> some View {
        Button { model.page = page } label: {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: page.symbol).foregroundStyle(Theme.accent).frame(width: 20)
                    Text(title)
                    Spacer()
                    Text(value).fontWeight(.medium).monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 9)
                Theme.line.frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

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

// MARK: Lists

/// The same buttons, in the same order and columns, at the end of every row.
struct RowActions: View {
    let name: String
    let path: String
    /// Why Sift won't remove it. Shows a lock in place of the bin.
    var refusal: String?
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Button { Model.reveal(path) } label: { Image(systemName: "folder").frame(width: 18) }
                .help("Show in Finder").accessibilityLabel("Show \(name) in Finder")
            if let refusal {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 18).help("Sift won't remove this. \(refusal).")
                    .accessibilityLabel("\(name) can't be removed. \(refusal)")
            } else if let remove {
                Button(action: remove) { Image(systemName: "trash").frame(width: 18) }
                    .help("Remove…").accessibilityLabel("Remove \(name)")
            }
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary)
    }
}

struct SizeText: View {
    let size: Int64
    var body: some View { Text(bytes(size)).monospacedDigit().frame(minWidth: 72, alignment: .trailing) }
}

struct Row<Icon: View, Detail: View, Extra: View>: View {
    let title: String
    var size: Int64?
    let path: String
    var refusal: String?
    var remove: (() -> Void)?
    @ViewBuilder let icon: Icon
    @ViewBuilder let detail: Detail
    @ViewBuilder let extra: Extra

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                detail.font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if let size { SizeText(size: size) }
            extra
            RowActions(name: title, path: path, refusal: refusal, remove: remove)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Show in Finder") { Model.reveal(path) }
            Button("Copy Path") { Model.copy(path) }
        }
    }
}

struct AppsPage: View {
    @ObservedObject var model: Model
    let apps: [AppFinding]

    var body: some View {
        List {
            ForEach(Verdict.allCases.reversed(), id: \.self) { verdict in
                let group = apps.filter { $0.verdict == verdict && model.matches($0.name) }
                if !group.isEmpty {
                    Section("\(verdict.title) (\(group.count))") {
                        ForEach(group) { app in
                            let isProtected = model.isProtected(path: app.path, id: app.bundleID)
                            Row(title: app.name, size: app.totalSize, path: app.path, refusal: isProtected ? "You protected \(app.name)" : nil,
                                remove: isProtected ? nil : { uninstall(app) }) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
                            } detail: {
                                ForEach(app.reasons, id: \.self) { Text($0).foregroundStyle(.primary) }
                                Text(summary(app))
                            } extra: {
                                ProtectButton(model: model, name: app.name, path: app.path, bundleID: app.bundleID)
                            }
                        }
                    }
                }
            }
        }
        .quietHeaders()
    }

    private func uninstall(_ app: AppFinding) {
        var note = "Its data can include documents or settings you made in the app. Untick anything you want to keep."
        if app.sharesData { note += " Another copy of this app uses some of the same data, so that data is left alone." }
        model.ask("Remove \(app.name)?", note: note, items: [RemovalItem(path: app.path, size: app.appSize)] + app.support)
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
                ListNote("From apps Sift can't find on this Mac. Check each one, since command-line tools use these names too.").noteStrip()
                List {
                    ForEach(items.filter { model.matches($0.bundleID) }) { item in
                        Row(title: item.bundleID, size: item.size, path: item.paths[0], remove: {
                            model.ask("Remove leftovers from \(item.bundleID)?", note: "Only do this if you no longer use the app.", items: item.items)
                        }) {
                            Image(systemName: "shippingbox").font(.title2).foregroundStyle(.secondary)
                        } detail: {
                            ForEach(item.paths, id: \.self) { path in
                                HStack {
                                    Button(tidy(path)) { model.browse(path) }.buttonStyle(.plain).foregroundStyle(Theme.accent).help("Look inside").accessibilityAddTraits(.isLink)
                                    SafetyBadge(advice: Explanations.describe(path).advice)
                                }
                            }
                        } extra: {}
                    }
                }
            }
        }
    }
}

struct BackgroundPage: View {
    @ObservedObject var model: Model
    let items: [BackgroundItem]
    var body: some View {
        VStack(spacing: 0) {
            ListNote("Programs that macOS can start without you opening them.").noteStrip()
            List {
                ForEach(items.filter { model.matches($0.label) }) { item in
                    Row(title: item.label, path: item.path, refusal: item.isSystemWide ? "It runs for everyone on this Mac" : nil, remove: item.isSystemWide ? nil : {
                        model.ask("Remove \(item.label)?", note: "It stops starting automatically after you next log in. Its app may add it again.", items: [RemovalItem(path: item.path, size: 4096)])
                    }) {
                        Image(systemName: item.isBroken ? "exclamationmark.triangle.fill" : "gearshape")
                            .font(.title2).foregroundStyle(item.isBroken ? .orange : .secondary)
                    } detail: {
                        if item.isBroken { Text("Broken: its program no longer exists").foregroundStyle(.primary) }
                        Text(item.program.map(tidy) ?? "No program listed").lineLimit(1).truncationMode(.middle).help(item.program ?? "")
                        Text(item.isSystemWide ? "Runs for everyone on this Mac" : "Runs for your account")
                    } extra: {}
                }
            }
        }
    }
}

/// Says how sensitive something is, wherever Sift lists it.
struct SafetyBadge: View {
    let advice: Advice
    var body: some View {
        Label(advice.rawValue, systemImage: symbol).font(.caption).foregroundStyle(color).labelStyle(.titleAndIcon).fixedSize()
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
                .padding(16)
            }
    }
}

/// One plain line above a list.
struct ListNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).fontWeight(.regular).foregroundStyle(.secondary).textCase(nil) }
    /// Above a list, where it wraps rather than being cut short.
    func noteStrip() -> some View { frame(maxWidth: .infinity, alignment: .leading).strip(top: true) }
}

struct HiddenPage: View {
    @ObservedObject var model: Model
    let report: HiddenReport

    var body: some View {
        List {
            ForEach(report.groups) { group in
                Section("\(group.area.rawValue): \(bytes(group.size))") {
                    ForEach(group.items.filter { model.matches($0.path) }) { node in
                        FileRow(model: model, path: node.path, name: node.name, isFolder: node.isDirectory, size: node.size)
                    }
                    if group.smallItemsCount > 0, model.search.isEmpty {
                        LabeledContent("\(group.smallItemsCount.formatted()) other small files", value: bytes(group.smallItemsSize))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ScanNotes(report: report)
        }
        .quietHeaders()
    }
}

/// One file or folder, the same in Folder Sizes, Find and Hidden Files.
struct FileRow: View {
    let model: Model
    let path: String
    let name: String
    let isFolder: Bool
    var size: Int64?
    /// Share of the biggest item, drawn as a bar.
    var share: Double?
    /// Replaces the description, for search results.
    var place: String?
    var refusal: String?
    var remove: (() -> Void)?

    var body: some View {
        let note = Explanations.describe(path)
        HStack(spacing: 10) {
            Button { model.browse(isFolder ? path : (path as NSString).deletingLastPathComponent) } label: {
                HStack(spacing: 10) {
                    Image(systemName: isFolder ? "folder.fill" : "doc").foregroundStyle(isFolder ? Theme.accent : .secondary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).lineLimit(1).truncationMode(.middle)
                        Text(place ?? note.text).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(place == nil ? .tail : .middle)
                    }
                    Spacer(minLength: 12)
                    SafetyBadge(advice: note.advice).frame(width: 112, alignment: .leading)
                    if let share { GrainBar(share: share) }
                    if let size { SizeText(size: size) }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).opacity(isFolder ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!isFolder && place == nil).accessibilityLabel("Open \(name)")
            RowActions(name: name, path: path, refusal: refusal, remove: remove)
        }
        .padding(.vertical, 2)
        .help(tidy(path))
        .contextMenu {
            Button("Show in Finder") { Model.reveal(path) }
            Button("Copy Path") { Model.copy(path) }
        }
    }
}
