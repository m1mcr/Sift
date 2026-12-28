import SiftCore
import SwiftUI

/// The window: one petrol surface that fills the screen at home, and folds up to the top bar when a page opens.
struct RootView: View {
    @ObservedObject var model: Model
    static let bar: CGFloat = 52

    var body: some View {
        let isOpen = model.index == nil && !model.isHome
        ZStack(alignment: .top) {
            Theme.surface
            Theme.deep.frame(maxHeight: isOpen ? Self.bar : .infinity)
            WindowHandle().frame(height: Self.bar)
            VStack(spacing: 0) {
                TopBar(model: model).frame(height: Self.bar)
                if !model.hasFullAccess { AccessBanner().environment(\.colorScheme, .dark).background(Theme.deep, ignoresSafeAreaEdges: []) }
                Group {
                    if let area = model.index { IndexPage(model: model, area: area).id(area) }
                    else if model.isHome { HomePage(model: model) }
                    else { PageFrame(model: model, page: model.page).id(model.page) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
                .disabled(model.isFinding).accessibilityHidden(model.isFinding)
                if !model.isHome, model.isScanning || model.isCheckingLanguages { ScanBar(model: model) }
            }
            if model.isFinding { FindBox(model: model).transition(.opacity) }
        }
        .ignoresSafeArea()
        .tint(Theme.control)
        .onExitCommand { model.back() }
        .sheet(item: $model.request) { RemovalSheet(model: model, request: $0) }
        .alert(item: $model.notice) { Alert(title: Text($0.title), message: Text($0.message)) }
        .frame(minWidth: 820, minHeight: 540)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshDisk()
        }
    }
}

/// Lets the top bar move the window, and centres the window's buttons in it.
private struct WindowHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}
    private final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            let empty = NSToolbar(); empty.showsBaselineSeparator = false
            window.toolbar = empty; window.toolbarStyle = .unified; window.titlebarSeparatorStyle = .none
        }
    }
}

struct TopBar: View {
    @ObservedObject var model: Model
    var body: some View {
        let area = model.index ?? model.page.area
        HStack(spacing: 22) {
            Button { model.open(.overview) } label: { SieveMark(size: 26).contentShape(Rectangle()) }
                .help("Home").accessibilityLabel("Home").accessibilityAddTraits(model.isHome ? .isSelected : [])
            ForEach(Area.allCases) { item in
                let isOn = item == area
                Button { model.open(item) } label: {
                    Text(item.rawValue).font(.system(size: 14, weight: isOn ? .semibold : .regular)).foregroundStyle(isOn ? .white : Theme.soft)
                        .padding(.vertical, 6).contentShape(Rectangle())
                }
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer()
            Button { model.findText = ""; model.isFinding.toggle() } label: {
                HStack(spacing: 7) { Image(systemName: "magnifyingglass"); Text("Find anything"); Text("⌘K").foregroundStyle(Theme.hole) }
                    .foregroundStyle(Theme.soft).padding(.horizontal, 11).padding(.vertical, 6)
                    .background(.white.opacity(0.07), in: Capsule()).contentShape(Capsule())
            }
            .help("Find any page, setting or job by name").accessibilityLabel("Find anything")
            Button { model.open(.history) } label: {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 15)).foregroundStyle(model.page == .history ? .white : Theme.soft).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .help("History: put back what you removed").accessibilityLabel("History").accessibilityAddTraits(model.page == .history ? .isSelected : [])
        }
        .buttonStyle(.plain).padding(.leading, 92).padding(.trailing, 18)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain).accessibilityLabel("Places")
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
        .padding(.horizontal, 24).padding(.vertical, 9)
        .background(.orange.opacity(0.18), ignoresSafeAreaEdges: [])
    }
}

struct ScanBar: View {
    @ObservedObject var model: Model
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(model.isScanning ? "Scanning your Mac…" : "Testing apps for unused languages…").foregroundStyle(.secondary)
            Spacer()
            Button("Stop") { if model.isScanning { model.cancel() } else { model.checkLanguages() } }.help("Stop and keep the previous results")
        }
        .strip().help(model.status)
    }
}

// MARK: Home

struct HomePage: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 12)
            Text(headline).font(Theme.display(46)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
            Text(model.isScanning ? "Looking through your Mac. Nothing changes while Sift looks." : "\(bytes(model.diskFree)) free of \(bytes(model.diskTotal))")
                .font(.title3).monospacedDigit().foregroundStyle(Theme.soft).padding(.top, 6)
            HStack(spacing: 10) {
                if model.isScanning { Button("Stop") { model.cancel() }.buttonStyle(.quiet).help("Stop and keep the previous results") }
                else if model.found == nil { Button("Scan this Mac") { model.scan() }.buttonStyle(.main).lit(model.spot == "scan") }
                else {
                    Button("Review") { model.open(.cleanup) }.buttonStyle(.main).help("Open Clean Up and choose what goes")
                    Button("Scan Again") { model.scan() }.buttonStyle(.quiet).lit(model.spot == "scan")
                }
                Spacer(minLength: 12)
                Group {
                    Button(model.isPreparingSweep ? "Checking…" : "Quick Sweep…") { model.sweep(full: false) }.lit(model.spot == "quick")
                        .help("Caches and logs. Good for every week or so. You review the list first.")
                    Button("Full Sweep…") { model.sweep(full: true) }.lit(model.spot == "full")
                        .help("Adds developer downloads, idle projects' build files and unused languages. You review the list first.")
                }
                .buttonStyle(.quiet).disabled(model.isPreparingSweep || model.isRemoving)
            }
            .controlSize(.large).padding(.top, 20)
            Spacer(minLength: 24)
            DiskGrains(model: model)
        }
        .padding(.horizontal, 40).padding(.bottom, 28).frame(maxWidth: 1100).frame(maxWidth: .infinity)
        .environment(\.colorScheme, .dark)
    }

    private var headline: String {
        if model.isScanning { return "Sifting…" }
        guard let found = model.found else { return "See what can go" }
        return found == 0 ? "Nothing to clear" : "\(bytes(found)) could go"
    }
}

extension View {
    /// Rings something the search box pointed at.
    func lit(_ isOn: Bool) -> some View { overlay { if isOn { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.citron, lineWidth: 2).padding(-4) } } }
}

// MARK: A place's pages

struct IndexPage: View {
    @ObservedObject var model: Model
    let area: Area
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(area.pages.enumerated()), id: \.element) { spot, page in
                    let isOn = spot == model.cursor
                    Button { model.open(page) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(page.rawValue).font(Theme.display(32)).foregroundStyle(isOn ? .white : Theme.soft).lineLimit(1).minimumScaleFactor(0.6)
                            Spacer(minLength: 20)
                            Text(figure(page)).font(.title3).monospacedDigit().foregroundStyle(isOn ? Theme.grain : Theme.soft).lineLimit(1)
                        }
                        .padding(.vertical, 12).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).onHover { if $0 { model.cursor = spot } }
                    .accessibilityLabel(page.rawValue + (figure(page).isEmpty ? "" : ", " + figure(page)))
                }
            }
            .padding(.horizontal, 40).padding(.vertical, 28).frame(maxWidth: 1100).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .focusable().focused($isFocused).focusEffectDisabled()
        .onMoveCommand { way in
            if way == .down { model.cursor = min(model.cursor + 1, area.pages.count - 1) }
            if way == .up { model.cursor = max(model.cursor - 1, 0) }
        }
        .onKeyPress(.return) { model.open(area.pages[min(model.cursor, area.pages.count - 1)]); return .handled }
        .onAppear { isFocused = true }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain).accessibilityLabel(area.rawValue)
    }

    /// One figure for each page, from what Sift already knows. Nothing is measured just to fill this in.
    private func figure(_ page: Page) -> String {
        switch page {
        case .cleanup: return model.found.map(bytes) ?? "Not scanned"
        case .apps:
            guard let apps = model.bloat?.apps else { return "Not scanned" }
            let flagged = apps.filter { $0.verdict == .likely }.count
            return flagged == 0 ? "\(apps.count)" : flagged == 1 ? "1 looks like bloat" : "\(flagged) look like bloat"
        case .leftovers: return model.bloat.map { bytes($0.leftovers.reduce(0) { $0 + $1.size }) } ?? "Not scanned"
        case .duplicates: return model.duplicates.map { bytes($0.reduce(0) { $0 + $1.size * Int64($1.paths.count - 1) }) } ?? "Not checked"
        case .languages: return model.languages.map { bytes($0.filter { model.canClean($0) }.reduce(0) { $0 + $1.size }) } ?? "Not checked"
        case .background:
            guard let items = model.bloat?.background else { return "Not scanned" }
            let broken = items.filter(\.isBroken).count
            return broken == 0 ? "\(items.count)" : "\(items.count), \(broken) broken"
        case .explorer: return bytes(max(model.diskTotal - model.diskFree, 0))
        case .find: return model.tools.results.map { "\($0.count) found" } ?? ""
        case .hidden: return model.hidden.map { bytes($0.total) } ?? "Not scanned"
        case .monitor: return "Live"
        case .info: return "macOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion)"
        case .maintenance: return "\(MaintenanceTask.allCases.filter(\.isAvailable).count) jobs"
        case .settings: return model.tools.changed.isEmpty ? "\(MacSettings.all.count) settings" : "\(model.tools.changed.count) changed"
        case .brew:
            guard Homebrew.tool != nil else { return "Not installed" }
            return model.brew.report.map { report in let old = report.packages.filter { $0.newVersion != nil }.count; return old == 0 ? "Up to date" : old == 1 ? "1 update" : "\(old) updates" } ?? ""
        case .tools: return "\(FileToolsPage.names.count) tools"
        case .overview, .history: return ""
        }
    }
}

// MARK: One page

struct PageFrame: View {
    @ObservedObject var model: Model
    let page: Page
    @FocusState private var isFiltering: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.back() } label: {
                HStack(spacing: 5) { Image(systemName: "chevron.left").font(.caption.weight(.semibold)); Text(model.backTitle ?? "Home") }
                    .foregroundStyle(Theme.accent).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Back (Esc)").accessibilityLabel("Back to \(model.backTitle ?? "Home")").padding(.horizontal, 24).padding(.top, 14)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(page.rawValue).font(Theme.display(30)).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if page.showsLabels { LabelHelp(model: model) }
                if page.usesScan, model.bloat != nil, !model.isScanning {
                    Button { model.scan() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
                        .help("Scan again. Scanning changes nothing.").accessibilityLabel("Scan again")
                }
                if page.canFilter {
                    TextField("Filter", text: $model.search, prompt: Text("Filter by name")).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 170).focused($isFiltering)
                        .background { Button("") { isFiltering = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
                }
            }
            .padding(.horizontal, 24).padding(.top, 2).padding(.bottom, 14)
            ScrollViewReader { reader in
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: model.spot) {
                        guard let spot = model.spot else { return }
                        try? await Task.sleep(for: .milliseconds(350))
                        reader.scrollTo(spot, anchor: .center)
                    }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .overview: EmptyView()
        case .languages: LanguagesPage(model: model)
        case .explorer: ExplorerPage(model: model)
        case .duplicates: DuplicatesPage(model: model)
        case .maintenance: MaintenancePage(model: model)
        case .settings: SettingsPage(model: model, tools: model.tools)
        case .brew: BrewPage(model: model, brew: model.brew)
        case .monitor: MonitorPage(model: model, monitor: model.monitor)
        case .find: FindPage(model: model, tools: model.tools)
        case .tools: FileToolsPage(tools: model.tools, model: model)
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
