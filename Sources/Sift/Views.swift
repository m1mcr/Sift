import SiftCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: Model

    var body: some View {
        NavigationSplitView {
            List(selection: $model.page) {
                ForEach(Page.groups, id: \.0) { title, pages in
                    Section(title) {
                        ForEach(pages) { page in
                            Label(page.rawValue, systemImage: page.symbol).badge(badge(page)).tag(page)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 215)
        } detail: {
            VStack(spacing: 0) {
                if !model.hasFullAccess { AccessBanner(model: model) }
                content
                if model.isScanning || model.isCheckingLanguages { ScanBar(model: model) }
            }
            .navigationTitle((model.page ?? .overview).rawValue)
            .toolbar {
                Button { model.isScanning ? model.cancel() : model.scan() } label: {
                    Label(model.isScanning ? "Stop" : "Scan", systemImage: model.isScanning ? "stop.fill" : "arrow.clockwise")
                        .labelStyle(.titleAndIcon)
                }
                .keyboardShortcut("r")
            }
        }
        .sheet(item: $model.request) { RemovalSheet(model: model, request: $0) }
        .alert(item: $model.notice) { Alert(title: Text($0.title), message: Text($0.message)) }
        .searchable(text: $model.search, prompt: "Filter by name")
        .frame(minWidth: 820, minHeight: 540)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshDisk()
        }
    }

    private func badge(_ page: Page) -> Text? {
        switch page {
        case .overview, .explorer, .maintenance, .history, .settings, .find, .tools, .info, .brew, .monitor: nil
        case .languages: model.languages.map { Text(bytes($0.filter { model.canClean($0) }.reduce(0) { $0 + $1.size })) }
        case .cleanup: model.clean.map { Text(bytes($0.reduce(0) { $0 + $1.size })) }
        case .duplicates: model.duplicates.map { Text("\($0.count)") }
        case .apps: model.bloat.map { Text("\($0.apps.filter { $0.verdict != .fine }.count)") }
        case .leftovers: model.bloat.map { Text("\($0.leftovers.count)") }
        case .background: model.bloat.map { Text("\($0.background.count)") }
        case .hidden: model.hidden.map { Text(bytes($0.total)) }
        }
    }

    @ViewBuilder private var content: some View {
        if model.page == .languages {
            LanguagesPage(model: model)
        } else if model.page == .explorer {
            ExplorerPage(model: model)
        } else if model.page == .duplicates {
            DuplicatesPage(model: model)
        } else if model.page == .maintenance {
            MaintenancePage(model: model)
        } else if model.page == .settings {
            SettingsPage(model: model, tools: model.tools)
        } else if model.page == .brew {
            BrewPage(model: model, brew: model.brew)
        } else if model.page == .monitor {
            MonitorPage(model: model, monitor: model.monitor)
        } else if model.page == .find {
            FindPage(model: model, tools: model.tools)
        } else if model.page == .tools {
            FileToolsPage(tools: model.tools)
        } else if model.page == .info {
            InfoPage(tools: model.tools)
        } else if model.page == .history {
            HistoryPage(model: model)
        } else if let bloat = model.bloat, let hidden = model.hidden {
            switch model.page ?? .overview {
            case .cleanup: CleanupPage(model: model, items: model.clean ?? [])
            case .apps: AppsPage(model: model, apps: bloat.apps)
            case .leftovers: LeftoversPage(model: model, items: bloat.leftovers)
            case .background: BackgroundPage(model: model, items: bloat.background)
            case .hidden: HiddenPage(model: model, report: hidden)
            default: OverviewPage(model: model, bloat: bloat, hidden: hidden)
            }
        } else {
            ContentUnavailableView {
                Label(model.isScanning ? "Scanning your Mac" : "Ready to scan", systemImage: "magnifyingglass")
            } description: {
                Text("Sift finds what is using your space and helps you remove it. Scanning changes nothing, and what you clean from the results goes to the Trash first.")
            } actions: {
                if !model.isScanning {
                    VStack(spacing: 20) {
                        Button("Scan this Mac") { model.scan() }.buttonStyle(.borderedProminent).controlSize(.large)
                        SweepCards(model: model).frame(width: 520).multilineTextAlignment(.leading)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

struct AccessBanner: View {
    let model: Model
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Limited scan").font(.headline)
                Text("Protected folders are skipped, so totals are too low, and macOS may still ask about some folders. To fix both, turn on Full Disk Access for Sift, then reopen it.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") { Model.openPrivacySettings() }
        }
        .padding(12)
        .background(.orange.opacity(0.1))
    }
}

struct ScanBar: View {
    @ObservedObject var model: Model
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(model.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 8).background(.bar)
    }
}

// MARK: Overview

struct OverviewPage: View {
    @ObservedObject var model: Model
    let bloat: BloatReport
    let hidden: HiddenReport

    var body: some View {
        let flagged = bloat.apps.filter { $0.verdict == .likely }
        let used = model.diskTotal - model.diskFree
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(bytes(hidden.total)) in hidden files").font(.largeTitle.weight(.semibold))
                    ProgressView(value: Double(min(hidden.total, used)), total: Double(max(model.diskTotal, 1)))
                    Text("\(bytes(used)) used, \(bytes(model.diskFree)) free of \(bytes(model.diskTotal)). The bar shows the hidden share of the disk.")
                        .foregroundStyle(.secondary)
                }
                SweepCards(model: model)
                VStack(spacing: 0) {
                    link(.cleanup, "Caches, logs and old build files", bytes((model.clean ?? []).reduce(0) { $0 + $1.size }))
                    Divider()
                    link(.apps, "\(flagged.count) apps look like bloat", bytes(flagged.reduce(0) { $0 + $1.totalSize }))
                    Divider()
                    link(.leftovers, "Possible leftovers from removed apps: \(bloat.leftovers.count)", bytes(bloat.leftovers.reduce(0) { $0 + $1.size }))
                    Divider()
                    link(.background, "\(bloat.background.count) background items, \(bloat.background.filter(\.isBroken).count) broken", "")
                }
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 10) {
                    Text("Where hidden space goes").font(.title3.weight(.semibold))
                    ForEach(hidden.groups) { group in
                        LabeledContent(group.area.rawValue) { Text(bytes(group.size)).monospacedDigit() }
                    }
                }
                ScanNotes(report: hidden)
            }
            .padding(24).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    private func link(_ page: Page, _ title: String, _ size: String) -> some View {
        Button { model.page = page } label: {
            HStack {
                Label(title, systemImage: page.symbol)
                Spacer()
                Text(size).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(12).contentShape(Rectangle())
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

struct Row<Icon: View, Detail: View>: View {
    let title: String
    let size: String
    let path: String
    var remove: (() -> Void)?
    @ViewBuilder let icon: Icon
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon.frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                detail.font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Text(size).monospacedDigit()
            Button { Model.reveal(path) } label: { Image(systemName: "folder") }
                .buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show \(title) in Finder")
            if let remove {
                Button(action: remove) { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Remove…").accessibilityLabel("Remove \(title)")
            }
        }
        .padding(.vertical, 5)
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
                            Row(title: app.name, size: bytes(app.totalSize), path: app.path,
                                remove: model.isProtected(path: app.path, id: app.bundleID) ? nil : { uninstall(app) }) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
                            } detail: {
                                ForEach(app.reasons, id: \.self) { Text($0).foregroundStyle(.primary) }
                                HStack(spacing: 6) {
                                    Text(summary(app))
                                    ProtectButton(model: model, name: app.name, path: app.path, bundleID: app.bundleID)
                                }
                            }
                        }
                    }
                }
            }
        }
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
            ContentUnavailableView("No leftovers found", systemImage: "checkmark.circle").frame(maxHeight: .infinity)
        } else {
            List {
                Section("Named after apps that Sift can't find on this Mac. Check each one, since command-line tools also use these names.") {
                    ForEach(items.filter { model.matches($0.bundleID) }) { item in
                        Row(title: item.bundleID, size: bytes(item.size), path: item.paths[0], remove: {
                            model.ask("Remove leftovers from \(item.bundleID)?", note: "Only do this if you no longer use the app.", items: item.items)
                        }) {
                            Image(systemName: "shippingbox").font(.title2).foregroundStyle(.secondary)
                        } detail: {
                            ForEach(item.paths, id: \.self) { path in
                                HStack {
                                    Button(tidy(path)) { model.browse(path) }.buttonStyle(.link).help("Look inside")
                                    SafetyBadge(advice: Explanations.describe(path).advice)
                                }
                            }
                        }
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
        List {
            Section("Programs that macOS can start without you opening them") {
                ForEach(items.filter { model.matches($0.label) }) { item in
                    Row(title: item.label, size: "", path: item.path, remove: item.isSystemWide ? nil : {
                        model.ask("Remove \(item.label)?", note: "It stops starting automatically after you next log in. Its app may add it again.", items: [RemovalItem(path: item.path, size: 4096)])
                    }) {
                        Image(systemName: item.isBroken ? "exclamationmark.triangle.fill" : "gearshape")
                            .font(.title2).foregroundStyle(item.isBroken ? .orange : .secondary)
                    } detail: {
                        if item.isBroken { Text("Broken: its program no longer exists").foregroundStyle(.primary) }
                        Text(item.program.map(tidy) ?? "No program listed")
                        Text(item.isSystemWide ? "Runs for everyone on this Mac" : "Runs for your account")
                    }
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

struct SafetyKey: View {
    var body: some View {
        HStack(spacing: 16) { ForEach(Advice.allCases, id: \.self) { SafetyBadge(advice: $0) }; Spacer() }
            .padding(.horizontal, 14).padding(.vertical, 7).background(.bar)
    }
}

struct HiddenPage: View {
    @ObservedObject var model: Model
    let report: HiddenReport

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(report.groups) { group in
                    Section("\(group.area.rawValue): \(bytes(group.size))") {
                        ForEach(group.items.filter { model.matches($0.path) }) { HiddenRow(model: model, node: $0) }
                        if group.smallItemsCount > 0, model.search.isEmpty {
                            LabeledContent("\(group.smallItemsCount.formatted()) other small files", value: bytes(group.smallItemsSize))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                ScanNotes(report: report)
            }
            SafetyKey()
        }
    }
}

struct HiddenRow: View {
    let model: Model
    let node: HiddenNode
    var body: some View {
        let note = Explanations.describe(node.path)
        HStack(spacing: 10) {
            Button { model.browse(node.path) } label: {
                HStack(spacing: 10) {
                    Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill").foregroundStyle(node.isDirectory ? .blue : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(node.name)
                        Text(note.text).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    SafetyBadge(advice: note.advice)
                    Text(bytes(node.size)).monospacedDigit().frame(minWidth: 76, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).opacity(node.isDirectory ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!node.isDirectory).accessibilityLabel("Open \(node.name)")
            Button { Model.reveal(node.path) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show \(node.name) in Finder")
        }
        .help(tidy(node.path))
        .contextMenu {
            Button("Show in Finder") { Model.reveal(node.path) }
            Button("Copy Path") { Model.copy(node.path) }
        }
    }
}
