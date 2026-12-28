import SiftCore
import SiftField
import SwiftUI

/// The window: one petrol surface with the disk on it as grains. Pages lay their lists over it.
struct RootView: View {
    @ObservedObject var model: Model
    static let bar: CGFloat = 52

    var body: some View {
        // The window has a fixed smallest size, so it never needs to measure a whole page to find one.
        GeometryReader { _ in screen }
        .ignoresSafeArea()
        .tint(Theme.control)
        .onExitCommand { model.back() }
        .sheet(item: $model.request) { RemovalSheet(model: model, request: $0) }
        .asks(model, inReview: false)
        .alert(item: $model.notice) { Alert(title: Text($0.title), message: Text($0.message)) }
        .frame(minWidth: 820, minHeight: 540)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshDisk(); model.checkTrash()
        }
        .onAppear { model.restore() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow, window.identifier?.rawValue.contains("main") == true else { return }
            if window.occlusionState.contains(.visible) { model.watcher.start() } else { model.watcher.stop() }
        }
    }

    private var screen: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                TopBar(model: model).frame(height: Self.bar)
                if !model.hasFullAccess { AccessBanner().environment(\.colorScheme, .dark).background(Theme.deep, ignoresSafeAreaEdges: []) }
                Group {
                    if let area = model.index { IndexPage(model: model, area: area).id(area) }
                    else if model.isHome { Group { if model.world.isOn { WorldHome(model: model, world: model.world) } else if model.world.mesh != nil { MeshList(model: model, world: model.world) } else { HomePage(model: model) } } }
                    else { PageFrame(model: model, page: model.page).id(model.page) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !model.isHome, model.isScanning && !model.isQuiet || model.waiting != nil || model.isCheckingLanguages { ScanBar(model: model) }
                if let landing = model.landing { LandingBar(model: model, landing: landing).id(landing.id) }
            }
            .disabled(model.isFinding).accessibilityHidden(model.isFinding)
            // The grains sit behind everything, in whatever room the screen has kept for them.
            .backgroundPreferenceValue(SlotKey.self) { slots in
                GeometryReader { space in
                    let spec = model.fieldSpec
                    ZStack(alignment: .top) {
                        LinearGradient(colors: [Theme.deep, Theme.depth], startPoint: .top, endPoint: .bottom)
                        WindowHandle().frame(height: Self.bar)
                        if model.world.isOn { StageLayer(model: model, world: model.world, hover: model.world.hover, monitor: model.monitor, area: slots[.world].map { space[$0] }) }
                        else { GrainField(spec: spec, area: slots[spec.shape].map { space[$0] }).opacity(model.isHome && model.world.mesh != nil ? 0 : 1).accessibilityHidden(true) }
                    }
                }
            }
            if model.isFinding { FindBox(model: model).transition(.opacity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            if World.canDraw {
                Button { model.world.isPlain.toggle(); model.objectWillChange.send() } label: {
                    Image(systemName: model.world.isPlain ? "circle.hexagongrid" : "list.bullet").font(.system(size: 14)).foregroundStyle(Theme.soft).frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .help(model.world.isPlain ? "Show the world of grains (⌘L)" : "Plain view: lists only (⌘L)").accessibilityLabel(model.world.isPlain ? "Show the world of grains" : "Plain view")
            }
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
            Text(model.waiting != nil ? "Checking the real files before the review…" : model.isScanning ? "Scanning your Mac…" : "Testing apps for unused languages…").foregroundStyle(.secondary)
            Spacer()
            Button("Stop") { if model.waiting != nil { model.stopWaiting(); if model.isScanning, !model.isQuiet { model.cancel() } } else if model.isScanning { model.cancel() } else { model.checkLanguages() } }.help("Stop and keep the previous results")
        }
        .strip().help(model.status)
    }
}

// MARK: Home

struct HomePage: View {
    @ObservedObject var model: Model
    @FocusState private var isFocused: Bool

    var body: some View {
        GeometryReader { space in
            VStack(alignment: .leading, spacing: 0) {
                Text(headline).font(Theme.display(min(space.size.height * 0.15, 88))).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.4).accessibilityAddTraits(.isHeader)
                HStack(spacing: 10) {
                    if model.isScanning { Button("Stop") { model.cancel() }.buttonStyle(.quiet).help("Stop and keep the previous results") }
                    else if model.found == nil { Button("Scan this Mac") { model.scan() }.buttonStyle(.main).lit(model.spot == "scan") }
                    else {
                        Button("Review") { model.open(.cleanup) }.buttonStyle(.main).help("Open Clean Up and choose what goes")
                        Button("Free Up Space") { model.needSpace() }.buttonStyle(.quiet).lit(model.spot == "aim").help("Say how much you need, and see the safest way to get it")
                        Button("Choose What Goes") { model.setMesh() }.buttonStyle(.quiet).lit(model.spot == "mesh").help("Sort by size, age, label and kind")
                        Button("Scan Again") { model.scan() }.buttonStyle(.quiet).lit(model.spot == "scan")
                    }
                    Text(caption).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle).padding(.leading, 6)
                    Spacer(minLength: 12)
                    SweepPair(model: model)
                }
                .controlSize(.large).padding(.top, 8)
                field.padding(.top, 22)
            }
            .padding(.horizontal, 32).padding(.top, 14).padding(.bottom, 20)
        }
        .environment(\.colorScheme, .dark)
    }

    /// The names under each cluster. Each one opens its page, by pointer or by arrow keys and Return.
    private var field: some View {
        GeometryReader { space in
            let groups = model.diskGroups, layout = FieldLayout.clusters(groups.map(\.count), in: space.size)
            ZStack(alignment: .topLeading) {
                Color.clear.grainSlot(.clusters)
                ForEach(Array(zip(groups, layout.clusters)), id: \.0.id) { group, cluster in
                    let kind = ShareKind(rawValue: group.id), isOn = model.hovered == group.id
                    Button { if let page = kind?.page { model.open(page) } } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Spacer(minLength: 0)
                            Text(group.name).font(.callout.weight(isOn ? .semibold : .regular)).foregroundStyle(isOn ? .white : Theme.soft)
                            Text(bytes(group.size)).font(Theme.display(15)).foregroundStyle(group.tone == .go ? Theme.citron : .white).monospacedDigit()
                        }
                        .lineLimit(1).minimumScaleFactor(0.75).frame(width: cluster.slot.width, height: cluster.slot.height, alignment: .bottomLeading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).offset(x: cluster.slot.minX)
                    .onHover { model.point(at: group.id, $0) }
                    .help(kind?.meaning ?? "")
                    .accessibilityLabel("\(group.name), \(bytes(group.size)). \(kind?.meaning ?? "")").accessibilityHint(kind?.page.map { "Opens \($0.rawValue)" } ?? "")
                }
            }
        }
        .focusable().focused($isFocused).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let ids = model.diskGroups.map(\.id), now = ids.firstIndex { $0 == model.hovered }
            guard !ids.isEmpty else { return .ignored }
            model.hovered = ids[press.key == .rightArrow ? min((now ?? -1) + 1, ids.count - 1) : max((now ?? ids.count) - 1, 0)]
            return .handled
        }
        .onKeyPress(.return) {
            guard let page = model.hovered.flatMap(ShareKind.init(rawValue:))?.page else { return .ignored }
            model.open(page); return .handled
        }
        // Once the page before this one has let go of the keyboard.
        .task { isFocused = true }
        .accessibilityElement(children: .contain).accessibilityLabel("Your disk")
    }

    private var headline: String { HomeText.headline(model) }

    private var caption: String {
        if model.isScanning { return "Nothing changes while Sift looks" }
        if let kind = model.hovered.flatMap(ShareKind.init(rawValue:)) { return kind.meaning }
        return "\(bytes(model.diskFree)) free. One grain is about \(bytes(model.diskTotal / Int64(FieldSpec.grains)))"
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
        GeometryReader { space in
            let size = min(max((space.size.height - 40) / CGFloat(area.pages.count) * 0.52, 26), 50)
            ZStack(alignment: .topLeading) {
                // Beside the names, never behind them.
                if model.world.isOn { Color.clear.grainSlot(.world).padding(.leading, space.size.width * 0.66).padding(.trailing, 32).padding(.vertical, 24) }
                else {
                    Color.clear.frame(width: space.size.height - 24, height: space.size.height - 24).grainSlot(.disc)
                        .offset(x: max(space.size.width * 0.58, space.size.width - space.size.height), y: 8)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(area.pages.enumerated()), id: \.element) { spot, page in
                            let isOn = spot == model.cursor
                            Button { model.open(page) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 18) {
                                    Text(page.rawValue).font(Theme.display(size)).foregroundStyle(isOn ? .white : Theme.soft).fixedSize()
                                    Text(figure(page)).font(.title3).monospacedDigit().foregroundStyle(isOn ? Theme.grain : Theme.soft).lineLimit(1).fixedSize()
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, size * 0.2).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).onHover { if $0 { model.cursor = spot } }
                            .accessibilityLabel(page.rawValue + (figure(page).isEmpty ? "" : ", " + figure(page)))
                        }
                    }
                    .padding(.horizontal, 32).padding(.vertical, 18)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .clipped()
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

    /// What the grains spell for a page that has no part of the disk to show.
    static func words(_ model: Model, _ page: Page) -> String? {
        guard page.share == nil else { return nil }
        return switch page {
        case .maintenance: "\(MaintenanceTask.allCases.filter(\.isAvailable).count)"
        case .settings: "\(model.tools.changed.isEmpty ? MacSettings.all.count : model.tools.changed.count)"
        case .brew: model.brew.report.map { "\($0.packages.count)" } ?? "brew"
        case .tools: "\(FileToolsPage.names.count)"
        case .monitor: "Live"
        case .info: "\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion)"
        case .duplicates: model.duplicates.map { bytes($0.reduce(0) { $0 + $1.size * Int64($1.paths.count - 1) }) }
        case .languages: model.languages.map { bytes($0.filter { model.canClean($0) }.reduce(0) { $0 + $1.size }) }
        case .background: model.bloat.map { "\($0.background.count)" }
        default: nil
        }
    }

    private var growthFigure: String {
        let count = model.grewDays.count
        return count > 1 ? "\(count) days saved" : count == 1 ? "1 day saved" : "No days saved yet"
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
        case .grew: return growthFigure
        case .system: return model.systemData.map { bytes($0.parts.filter { $0.keeper != .you }.compactMap(\.size).reduce(0, +)) } ?? "Not measured"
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
    /// The title and buttons answer a click at once. A long list takes longer to lay out, so it follows a moment later.
    private final class Turn: ObservableObject { @Published var isListed = false }
    @StateObject private var turn = Turn()

    var body: some View {
        let isTight = (NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible })?.frame.height ?? 680 < 620
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button { model.back() } label: {
                    HStack(spacing: 5) { Image(systemName: "chevron.left").font(.caption.weight(.semibold)); Text(model.backTitle ?? "Home") }
                        .foregroundStyle(Theme.soft).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Back (Esc)").accessibilityLabel("Back to \(model.backTitle ?? "Home")").padding(.top, 6)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(page.rawValue).font(Theme.display(isTight ? 34 : 44)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if page.showsLabels { LabelHelp(model: model) }
                    if model.deck != nil { Button("Full List") { model.deck = nil } }
                    else if model.canStartDeck { Button("One at a Time") { model.startDeck() }.help("Go through this list one thing at a time. Nothing is removed until you review it.") }
                    if page.usesScan, model.bloat != nil, !model.isScanning {
                        Button { model.scan() } label: { Image(systemName: "arrow.clockwise") }
                            .help("Scan again. Scanning changes nothing.").accessibilityLabel("Scan again")
                    }
                    if page.canFilter, model.deck == nil, page != .grew || model.growth != nil, page != .system || model.systemData != nil {
                        TextField("Filter", text: $model.search, prompt: Text("Filter by name")).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 160).focused($isFiltering)
                            .background { Button("") { isFiltering = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
                    }
                }
                .buttonStyle(.quiet)
                if model.world.isOn { Color.clear.frame(height: 2) } else if page.share != nil || page == .explorer { PageStrip(model: model, height: isTight ? 34 : 44).padding(.top, isTight ? 4 : 8) }
                else { Color.clear.frame(height: 6).grainSlot(.line).padding(.top, 8) }
            }
            .padding(.horizontal, 32).padding(.bottom, 14).environment(\.colorScheme, .dark)
            HStack(spacing: 0) {
            if model.pageHasWorld { WorldPane(model: model, world: model.world, hover: model.world.hover).frame(minWidth: 236, idealWidth: 300, maxWidth: 300) }
            ScrollViewReader { reader in
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: model.spot) {
                        guard let spot = model.spot else { return }
                        try? await Task.sleep(for: .milliseconds(350))
                        reader.scrollTo(spot, anchor: .center)
                    }
            }
            // Without a picture beside it, a list starts where the title does.
            .environment(\.edge, model.deck != nil || model.pageHasWorld ? 0 : 8).padding(.top, model.deck == nil ? 14 : 0)
            .background { if model.deck == nil { Theme.surface } }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let deck = model.deck { DeckView(model: model, deck: deck) } else if turn.isListed { list } else { Color.clear.onAppear { DispatchQueue.main.async { turn.isListed = true } } }
    }

    @ViewBuilder private var list: some View {
        switch page {
        case .overview: EmptyView()
        case .languages: LanguagesPage(model: model)
        case .explorer: ExplorerPage(model: model)
        case .duplicates: DuplicatesPage(model: model)
        case .maintenance: MaintenancePage(model: model)
        case .settings: SettingsPage(model: model, tools: model.tools)
        case .brew: BrewPage(model: model, brew: model.brew)
        case .grew: GrewPage(model: model)
        case .system: SystemDataPage(model: model)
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

/// The strip in a page's heading: this page's part of the disk, or the open folder divided up. Every part can be clicked.
private struct PageStrip: View {
    @ObservedObject var model: Model
    let height: CGFloat
    var body: some View {
        let isFolder = model.page == .explorer, groups = isFolder ? model.folderGroups : model.diskGroups
        let named = groups.first { $0.id == model.hovered } ?? groups.first { $0.id == model.page.share?.rawValue }
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { space in
                let layout = FieldLayout.strip(groups.map(\.count), in: space.size, rows: 5)
                ZStack(alignment: .topLeading) {
                    Color.clear.grainSlot(.strip)
                    ForEach(Array(zip(groups, layout.segments)), id: \.0.id) { group, part in
                        Button { open(group) } label: { Color.clear.frame(width: max(part.width, 8), height: space.size.height).contentShape(Rectangle()) }
                            .buttonStyle(.plain).offset(x: part.x)
                            .onHover { model.point(at: group.id, $0) }
                            .accessibilityLabel("\(group.name), \(bytes(group.size))")
                    }
                }
            }
            .frame(height: height)
            Text(named.map { "\($0.name): \(bytes($0.size))" + (isFolder ? "" : ". " + (ShareKind(rawValue: $0.id)?.meaning ?? "")) } ?? (isFolder ? "Point at a part to see what it is. Click a folder to go in." : "Your whole disk"))
                .font(.callout).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .contain).accessibilityLabel(isFolder ? "This folder, divided by size" : "This page's part of the disk")
    }

    private func open(_ group: FieldSpec.Group) {
        if model.page == .explorer { if DiskItem.isFolder(group.id) { model.browse(group.id) } else if group.id.hasPrefix("/") { model.selected = [group.id] } }
        else if let page = ShareKind(rawValue: group.id)?.page { model.open(page) }
    }
}

/// The picture beside a list. Clicking something in it does what clicking its row would.
private struct WorldPane: View {
    @ObservedObject var model: Model
    @ObservedObject var world: World
    @ObservedObject var hover: Hover
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Color.clear.grainSlot(.world)
            Group {
                if let place = world.pointed { Text(place.name).fontWeight(.semibold).foregroundStyle(.white) + Text("  " + bytes(place.size)).foregroundStyle(Theme.soft) }
                else { Text(model.page == .grew ? "Solid grains grew. Rings shrank." : model.page == .history ? "Newest on top. Rings are still in the Trash." : "One grain is about \(bytes(world.grain))" + (model.page == .monitor ? " of memory" : "")).foregroundStyle(Theme.soft) }
            }
            .font(.callout).monospacedDigit().lineLimit(1).truncationMode(.middle)
        }
        .padding(.leading, 32).padding(.trailing, 14).padding(.bottom, 14).environment(\.colorScheme, .dark).accessibilityHidden(true)
    }
}
