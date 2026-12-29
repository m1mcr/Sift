import AppKit
import SiftCore
import SiftField
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", cleanup = "Clean Up", languages = "Languages", apps = "Apps", leftovers = "Leftovers"
    case grew = "What Grew", system = "System Data", explorer = "Folder Sizes", duplicates = "Duplicates", similar = "Similar Photos", cloud = "iCloud Copies", hidden = "Hidden Files"
    case background = "Background Items", maintenance = "Maintenance", settings = "Mac Settings", find = "Find", tools = "File Tools", info = "System Info", brew = "Homebrew", monitor = "Live Monitor", history = "History"
    var id: String { rawValue }
    var area: Area? { Area.allCases.first { $0.pages.contains(self) } }
    /// Pages that show the results of the main scan.
    var usesScan: Bool { [.cleanup, .apps, .leftovers, .background, .hidden].contains(self) }
    var canFilter: Bool { ![.overview, .find, .tools, .info].contains(self) }
    var showsLabels: Bool { [.cleanup, .explorer, .find, .hidden, .leftovers].contains(self) }
}

/// The three places. Home and History are always on screen, so they belong to none.
enum Area: String, CaseIterable, Identifiable {
    case clear = "Clear", look = "Look", tune = "Tune"
    var id: String { rawValue }
    var pages: [Page] {
        switch self {
        case .clear: [.cleanup, .apps, .leftovers, .duplicates, .similar, .cloud, .languages, .background]
        case .look: [.grew, .explorer, .system, .find, .hidden, .monitor, .info]
        case .tune: [.maintenance, .settings, .brew, .tools]
        }
    }
}

/// What the confirmation sheet shows before anything moves.
struct RemovalRequest: Identifiable {
    let id = UUID()
    let title: String
    let note: String
    let items: [RemovalItem]
    var languages: [LanguageApp] = []
}

struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

@MainActor final class Model: ObservableObject {
    /// The page on screen. Overview is the home screen.
    /// The page and the open place change together, so moving around redraws the window once.
    private struct Spot: Equatable { var page = Page.overview, index: Area? }
    @Published private var place = Spot()
    var page: Page { place.page }
    var index: Area? { place.index }
    /// The place whose list of pages is showing, in front of `page`.
    /// The highlighted line in a place's list.
    @Published var cursor = 0
    /// Rows picked in the list on screen, by path or name.
    @Published var selected: Set<String> = []
    /// Something the search box pointed at, lit up on its page.
    @Published var spot: String?
    @Published var openGroups: Set<String> = []
    @Published var isFinding = false
    @Published var findText = "" { didSet { findCursor = 0 } }
    @Published var findCursor = 0

    /// The group of grains under the pointer.
    @Published var hovered: String?
    @Published var isSettingWarning = false
    let space = SpaceModel()
    /// Pictures that look alike, in the folder last picked. Nothing is kept once Sift closes.
    @Published var similar: [SimilarPhotos.Group]?
    @Published var similarChosen: Set<String> = []
    @Published var photoFolder: String?
    @Published var isMatching = false
    @Published var matching = SimilarPhotos.Progress()
    let photosKnown = PhotosKnown()
    var matchTask: Task<Void, Never>?
    /// Files that are safely in iCloud and also here. Looked for when asked.
    @Published var cloudFiles: [CloudCopies.Found]?
    @Published var isReadingCloud = false
    @Published var cloudToConfirm: [CloudCopies.Found] = []
    var cloudHooks = CloudHooks(), cloudTask: Task<Void, Never>?
    private var pointed: String?
    /// The pointer leaving a group only undoes what the pointer did, so it can't undo the arrow keys.
    func point(at group: String, _ isInside: Bool) {
        if isInside { pointed = group; set(\.hovered, group) } else if pointed == group { pointed = nil; if hovered == group { hovered = nil } }
    }
    /// The disk in groups that never overlap.
    @Published private(set) var shares: [Share] = []
    /// Going through a list one thing at a time, when that's open.
    @Published var deck: Deck? { didSet { if deck == nil { deliverHeld() } } }
    /// What the last removal or Put Back did.
    @Published var landing: Landing?
    var scannedAt = Date.distantPast
    /// Whether the results on screen come from a scan made since Sift was opened, and when they are from.
    @Published var isFresh = false
    @Published var shownDate: Date?
    @Published var isRestoring = false
    /// Looking again behind results that are already on screen.
    @Published var isQuiet = false
    @Published var pastScans: [PastScan] = []
    /// What fills the disk besides your own things. Read when asked, and kept until Sift closes.
    @Published var systemData: SystemData?
    @Published var macInstallers: [MacInstaller.Found] = []
    @Published var isReadingSystem = false
    @Published var systemStep = ""
    var systemDate: Date?, systemTask: Task<Void, Never>?
    /// The days picked on What Grew, and which half of the answer is showing.
    @Published var grewFrom: Date?
    @Published var grewTo: Date?
    @Published var grewFamily = Growth.Family.app
    var grewKnown: (key: String, growth: Growth?)?
    @Published var change: (since: Date, free: Int64, grew: [Change])?
    /// A review that waits for a new scan.
    @Published var waiting: (() -> Void)?
    var held: Results?, keepsChoices = false
    @Published var keepsResults = UserDefaults.standard.object(forKey: "keepsResults") as? Bool ?? true { didSet { UserDefaults.standard.set(keepsResults, forKey: "keepsResults"); if !keepsResults { try? Saved.clear() } } }
    /// The apps there were when the last finished scan began.
    var knownApps: [String: Date] = [:]
    private(set) var appsAtStart: [String: Date] = [:]
    private(set) lazy var watcher = Watcher { [weak self] in self?.touched($0) }
    /// Records whose files are still in the Trash. Checked to one side, since a slow disk would otherwise hold up the window.
    @Published private(set) var inTrash: Set<UUID> = []

    var isHome: Bool { index == nil && page == .overview }

    func open(_ page: Page, spot: String? = nil) {
        go(page)
        set(\.spot, spot)
        if page == .explorer { load(folder) }
    }
    func open(_ area: Area) { go(.overview, area); set(\.cursor, 0); set(\.spot, nil) }

    private func go(_ page: Page, _ index: Area? = nil, keepsTrail: Bool = false) {
        let next = Spot(page: page, index: index)
        if !keepsTrail, !trail.isEmpty { trail = [] }
        set(\.isFinding, false)
        if next == Spot(), next == place { world.home() }
        guard next != place else { return }
        world.mesh = nil; world.picked = []; world.point(at: nil)
        // Leaving is a change of mind, so a review that was still waiting for a scan won't open later.
        if waiting != nil { waiting = nil }
        // A filter or selection left over from another page would act on things out of sight.
        set(\.search, ""); set(\.selected, []); set(\.spot, nil); set(\.deck, nil); set(\.hovered, nil)
        // The page changes at once, and the grains do the moving.
        place = next
    }

    /// Setting a published value redraws the window even when nothing changed, so this skips that.
    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<Model, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    /// Where Back leads, and nil at home.
    var backTitle: String? {
        if deck != nil { return "Full list" }
        if index != nil { return "Home" }
        if page == .explorer, let last = trail.last { return last.page == .explorer ? (last.folder == NSHomeDirectory() ? "Home folder" : (last.folder as NSString).lastPathComponent) : last.page.rawValue }
        return page == .overview ? nil : page.area?.rawValue ?? "Home"
    }
    func back() {
        if isFinding { isFinding = false }
        else if landing != nil { landing = nil }
        else if deck != nil { deck = nil }
        else if isHome, world.isOn || world.mesh != nil, world.back() { }
        else if index != nil { open(.overview) }
        else if page == .explorer, let last = trail.popLast() {
            go(last.page, keepsTrail: true)
            search = ""
            if last.page == .explorer { load(last.folder) }
        }
        else if let area = page.area { open(area); cursor = 0 }
        else if page != .overview { open(.overview) }
    }

    @Published var bloat: BloatReport?
    @Published var hidden: HiddenReport?
    @Published var isScanning = false
    @Published var status = ""
    @Published var showsLabelHelp = false
    @Published var search = ""
    @Published var hasFullAccess = ScanAccess.detectFullDiskAccess()
    @Published var diskTotal: Int64 = 0
    @Published var diskFree: Int64 = 0
    @Published var clean: [CleanItem]?
    @Published var chosen: Set<String> = []
    @Published var request: RemovalRequest? { didSet { if request == nil { deliverHeld() } } }
    @Published var requestChosen: Set<String> = []
    @Published var notice: Notice?
    @Published var asking: Asking?
    @Published var isRemoving = false { didSet { if !isRemoving { deliverHeld() } } }
    @Published var history = History.load()
    @Published var folder = NSHomeDirectory()
    @Published var entries: [FolderEntry] = []
    @Published var isMeasuring = false
    @Published var duplicates: [DuplicateGroup]?
    @Published var isComparing = false
    @Published var duplicateFolders = Set(DuplicateFinder.defaultFolders)
    @Published var duplicateChosen: Set<String> = []
    @Published var runningTask: MaintenanceTask?
    @Published var jobToConfirm: MaintenanceTask?
    /// The "Clean system files" jobs being reviewed, run or reported on.
    @Published var cleanRun: CleanRun?
    let tools = ToolModel()
    let brew = BrewModel()
    let monitor = MonitorModel()
    /// Where you are on the disk, and what is in your hand.
    private(set) lazy var world = World(self)
    @Published var languages: [LanguageApp]?
    @Published var languageChosen: Set<String> = []
    @Published var isCheckingLanguages = false
    @Published var isPreparingSweep = false
    @Published var extraLanguages = Set(UserDefaults.standard.stringArray(forKey: "extraLanguages") ?? []) {
        didSet { UserDefaults.standard.set(extraLanguages.sorted(), forKey: "extraLanguages"); languages = nil; languageChosen = [] }
    }
    /// Bundle IDs, or paths for apps without one, that Sift must never clean or remove.
    @Published var protected = Set(UserDefaults.standard.stringArray(forKey: "protectedApps") ?? ["com.microsoft.OneDrive", "com.microsoft.OneDrive-mac"]) {
        didSet { UserDefaults.standard.set(protected.sorted(), forKey: "protectedApps") }
    }
    @Published var trail: [(page: Page, folder: String)] = []
    /// Folders already measured, so going back is instant.
    private var measured: [String: [FolderEntry]] = [:]
    private var languageTask: Task<Void, Never>?
    private var folderTask: Task<Void, Never>?
    private var isStartingLoad = false
    private var duplicateTask: Task<Void, Never>?
    var access: ScanAccess { ScanAccess(fullDiskAccess: hasFullAccess) }
    private var task: Task<Void, Never>?
    private var lastStatus = Date.distantPast

    init() { refreshDisk(); checkTrash() }

    /// Looks up which removed things are still in the Trash.
    func checkTrash() {
        let records = history
        Task {
            let there = await Task.detached(priority: .userInitiated) { Set(records.filter { !$0.trashed.isEmpty && FileManager.default.fileExists(atPath: $0.trashed) }.map(\.id)) }.value
            let still = there.intersection(history.map(\.id)).union(history.filter { one in !records.contains { $0.id == one.id } }.map(\.id))
            if still != inTrash { inTrash = still; recount() }
        }
    }

    func refreshDisk() {
        hasFullAccess = ScanAccess.detectFullDiskAccess()
        let values = try? URL(fileURLWithPath: "/System/Volumes/Data")
            .resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        diskTotal = Int64(values?.volumeTotalCapacity ?? 0)
        diskFree = Int64(values?.volumeAvailableCapacity ?? 0)
        recount()
    }

    /// Works out the groups again, to one side. Only called when something they depend on changes.
    private func recount() {
        counting += 1
        let turn = counting, clears = worldIsOld, total = diskTotal, free = diskFree
        guard let clean, let bloat, let hidden else {
            worldIsOld = false
            shares = DiskShares.beforeScan(total: total, free: free)
            world.rebuild(DiskShares.Detail(shares: shares), clears: clears); return
        }
        // Another disk has its own Trash, which takes no space on this one.
        let trashed = history.filter { inTrash.contains($0.id) && !$0.trashed.hasPrefix("/Volumes/") }.map { DiskShares.Trashed(original: $0.original, size: $0.size, wasScanned: $0.date < scannedAt) }
        Task {
            let detail = await Task.detached(priority: .userInitiated) {
                DiskShares.detailed(total: total, free: free, clean: clean.flatMap(\.parts), apps: bloat.apps.flatMap { [RemovalItem(path: $0.path, size: $0.appSize)] + $0.support }, hidden: hidden, trashed: trashed)
            }.value
            // Something newer is on its way.
            guard turn == counting else { return }
            shares = detail.shares
            let clears = worldIsOld; worldIsOld = false
            world.rebuild(detail, clears: clears)
        }
    }
    private var counting = 0
    /// Files have moved since the folders in the world were measured.
    var worldIsOld = false

    /// Looks again without disturbing what is on screen.
    func scanQuietly() { guard !isScanning else { return }; isQuiet = true; begin() }
    func scan() {
        guard !isScanning else { isQuiet = false; return }
        landing = nil; deck = nil; isQuiet = false; keepsChoices = false
        begin()
    }
    private func begin() {
        appsAtStart = AppFolders.all()
        refreshDisk()
        isScanning = true
        let started = Date()
        status = "Starting…"
        let access = ScanAccess(fullDiskAccess: hasFullAccess)
        task = Task {
            async let bloatResult = BloatScanner.scan(access: access) { path in
                Task { @MainActor in self.show(path) }
            }
            async let hiddenResult = HiddenScanner.scan(access: access) { path, _ in
                Task { @MainActor in self.show(path) }
            }
            async let cleanResult = CleanScanner.scan(access: access)
            let (b, h, c) = await (bloatResult, hiddenResult, cleanResult)
            // A cancelled scan is incomplete, so keep the previous results.
            let isWhole = !Task.isCancelled
            isScanning = false; isQuiet = false
            if isWhole { measured = [:]; deliver(Results(bloat: b, hidden: h, clean: c, started: started, isLimited: !access.hasFullDiskAccess)) } else { waiting = nil }
        }
    }

    func cancel() { task?.cancel() }

    /// What Clean Up found, and nil before a scan.
    var found: Int64? { clean.map { $0.reduce(0) { $0 + $1.size } } }

    // MARK: Protected apps

    func isProtected(path: String, id: String?) -> Bool { protected.contains(id ?? path) }

    func setProtected(_ on: Bool, path: String, id: String?) {
        if on { protected.insert(id ?? path) } else { protected.remove(id ?? path) }
        languageChosen = languageChosen.filter { !($0 == path && on) }
        if let clean { chosen.subtract(clean.filter { !canClean($0) }.map(\.id)) }
    }

    /// The protected app a cache or log belongs to, if any.
    func protector(of item: CleanItem) -> String? {
        guard !item.owner.isEmpty else { return nil }
        if protected.contains(where: { CleanScanner.belongs(item.owner, toApp: "?", id: $0) }) { return item.owner }
        return bloat?.apps.first { isProtected(path: $0.path, id: $0.bundleID) && CleanScanner.belongs(item.owner, toApp: $0.name, id: $0.bundleID) }?.name
    }

    func canClean(_ item: CleanItem) -> Bool { item.openApp == nil && protector(of: item) == nil }

    /// One switch for a whole kind of clean-up.
    func isOn(_ items: [CleanItem]) -> Binding<Bool> {
        let ids = items.filter { canClean($0) }.map(\.id)
        return Binding { !ids.isEmpty && ids.allSatisfy(self.chosen.contains) } set: { on in
            if on { self.chosen.formUnion(ids) } else { self.chosen.subtract(ids) }
        }
    }

    // MARK: Languages and sweeps

    var keptLanguages: Set<String> { LanguageCleaner.systemLanguages.union(extraLanguages) }

    func canClean(_ app: LanguageApp) -> Bool { app.status == .ready && !isProtected(path: app.path, id: app.bundleID) }

    func checkLanguages() {
        if isCheckingLanguages { languageTask?.cancel(); return }
        isCheckingLanguages = true
        let access = access, keep = keptLanguages
        languageTask = Task {
            let found = await LanguageCleaner.scan(keep: keep, access: access) { path in Task { @MainActor in self.show(path) } }
            if !Task.isCancelled, keep == keptLanguages {
                languages = found
                languageChosen = Set(found.filter { canClean($0) }.map(\.path))
            }
            isCheckingLanguages = false
        }
    }

    func askLanguages(_ apps: [LanguageApp]) {
        ask("Remove unused languages from \(apps.count) \(apps.count == 1 ? "app" : "apps")?",
            note: "Sift checks each app again afterwards, and puts the files back if the app needs them. App updates may bring languages back.", items: [], languages: apps)
    }

    /// Quick: caches and logs. Full: also developer caches, build files from idle projects, and unused languages.
    func sweep(full: Bool) {
        guard !isPreparingSweep, !isRemoving else { return }
        isPreparingSweep = true
        // New results wait while someone is choosing, and a sweep must never start from old ones.
        world.mesh = nil; deck = nil
        Task {
            if isQuiet { isQuiet = false } else if !isScanning { scan() }
            await task?.value
            // Stopping the scan stops the sweep. What an earlier scan found isn't offered instead.
            if task?.isCancelled == true { isPreparingSweep = false; return }
            guard isFresh else { isPreparingSweep = false; notice = Notice(title: "Scan again first", message: "Sift couldn't check what is on this Mac now, so there's nothing to review."); return }
            if full {
                if !isCheckingLanguages, languages == nil { checkLanguages() }
                await languageTask?.value
                if languageTask?.isCancelled == true { isPreparingSweep = false; return }
            }
            isPreparingSweep = false
            let items = (clean ?? []).filter { item in
                guard canClean(item) else { return false }
                switch item.category {
                case .caches, .browsers, .logs, .reports: return true
                case .developer, .derived, .windows: return full
                case .projects: return full && item.isOld
                default: return false
                }
            }
            let apps = full ? (languages ?? []).filter { canClean($0) } : []
            if items.isEmpty && apps.isEmpty { notice = Notice(title: "Nothing to clean", message: "Quit your open apps and try again to include their caches."); return }
            ask(full ? "Full Sweep" : "Quick Sweep",
                note: full ? "Caches, logs, developer downloads, build files from projects idle for 30 days, and unused languages. Open and protected apps are skipped."
                    : "Caches and logs that apps rebuild by themselves. Open and protected apps are skipped.", items: items.flatMap(\.parts), languages: apps)
        }
    }

    // MARK: Removing

    func ask(_ title: String, note: String, items: [RemovalItem], languages: [LanguageApp] = []) {
        requestChosen = Set(items.map(\.path) + languages.map { "languages:" + $0.path })
        request = RemovalRequest(title: title, note: note, items: items, languages: languages)
    }

    func confirmRemoval() {
        guard let current = request, !isRemoving else { return }
        // An app may have been opened since the scan, and changing its files now could damage them.
        var blocked: [String: String] = [:]
        for item in clean ?? [] { if let app = CleanScanner.appOpenNow(for: item.owner) { for part in item.parts { blocked[part.path] = "Quit \(app) first" } } }
        // The lists already leave protected apps out. This catches one that gets here some other way.
        for app in bloat?.apps ?? [] where isProtected(path: app.path, id: app.bundleID) { for path in [app.path] + app.support.map(\.path) { blocked[path] = "You protected \(app.name)" } }
        let picked = current.items.filter { requestChosen.contains($0.path) }
        let items = picked.filter { blocked[$0.path] == nil }
        let refusedOpen = picked.compactMap { item in blocked[item.path].map { (path: item.path, reason: $0) } }
        let apps = current.languages.filter { requestChosen.contains("languages:" + $0.path) && canClean($0) }
        let groups = duplicates ?? [], alike = similar ?? []
        request = nil
        landing = nil
        isRemoving = true
        Task {
            let (outcome, languageRecords) = await Task.detached {
                // Anything listed as a duplicate is compared again right before it moves.
                let copies = Set(groups.flatMap(\.paths)).intersection(items.map(\.path))
                let (safe, refused) = DuplicateFinder.confirm(copies, in: groups)
                // And at least one picture of a group has to be staying.
                let pictures = Set(alike.flatMap { $0.photos.map(\.path) }).intersection(items.map(\.path)).subtracting(copies), (sure, unsure) = SimilarPhotos.confirm(pictures, in: alike)
                var result = Remover.trash(items.filter { !copies.contains($0.path) && !pictures.contains($0.path) } + safe + sure)
                result.failed += refused + unsure + refusedOpen
                var records: [TrashRecord] = []
                for app in apps {
                    let (record, problem) = LanguageCleaner.clean(app)
                    if let record { records.append(record) } else { result.failed.append((app.path, problem ?? "Unknown problem")) }
                }
                return (result, records)
            }.value
            if !outcome.removed.isEmpty { world.finish() }
            history.insert(contentsOf: languageRecords + outcome.removed, at: 0)
            inTrash.formUnion(outcome.removed.map(\.id))
            forget(outcome.removed.map(\.original))
            languages?.removeAll { app in languageRecords.contains { $0.original == app.path } }
            languageChosen.subtract(languageRecords.map(\.original))
            isRemoving = false
            let moved = outcome.removed + languageRecords
            let freed = moved.reduce(0) { $0 + $1.size }
            var message = ""
            if !outcome.failed.isEmpty {
                message = "Not moved:\n" + outcome.failed.prefix(8).map { "\(($0.path as NSString).lastPathComponent): \($0.reason)" }.joined(separator: "\n")
                if outcome.failed.count > 8 { message += "\nand \(outcome.failed.count - 8) more" }
                if !moved.isEmpty { message += "\n\n" }
            }
            if !moved.isEmpty { message += "Empty the Trash when you're sure, and the space will be freed. Until then you can put items back from History." }
            message += saveHistory()
            if moved.isEmpty { notice = Notice(title: "Nothing was moved", message: message) } else {
                deck = nil
                land(Landing(title: "\(bytes(freed)) moved to the Trash" + (outcome.failed.isEmpty ? "" : ", \(outcome.failed.count) stayed"), message: message, moved: moved.count, stayed: outcome.failed.count, isLifting: false, records: moved))
            }
        }
    }

    private func land(_ new: Landing) {
        landing = new
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: new.title + ". " + new.message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func saveHistory() -> String {
        do { try History.save(history); return "" } catch { return "\n\nHistory could not be saved: \(error.localizedDescription)" }
    }

    /// Takes removed items out of the results without a full rescan.
    func forget(_ paths: [String]) {
        macInstallers.removeAll { found in !FileManager.default.fileExists(atPath: found.path) }
        let gone = Set(paths)
        bloat?.apps.removeAll { gone.contains($0.path) }
        if let apps = bloat?.apps { for i in apps.indices { bloat?.apps[i].support.removeAll { gone.contains($0.path) } } }
        bloat?.leftovers = (bloat?.leftovers ?? []).compactMap { item in
            var item = item
            item.items.removeAll { gone.contains($0.path) }
            return item.items.isEmpty ? nil : item
        }
        bloat?.background.removeAll { gone.contains($0.path) }
        clean = clean?.compactMap { item in
            var item = item
            item.parts.removeAll { gone.contains($0.path) }
            return item.parts.isEmpty ? nil : item
        }
        duplicates = duplicates?.compactMap { group in
            var group = group
            group.paths.removeAll(where: gone.contains)
            return group.paths.count > 1 ? group : nil
        }
        duplicateChosen.subtract(gone)
        similar = similar?.compactMap { group in var group = group; group.photos.removeAll { gone.contains($0.path) }; return group.photos.count > 1 ? group : nil }
        similarChosen.subtract(gone)
        selected.subtract(gone)
        entries.removeAll { gone.contains($0.path) }
        measured = [:]; worldIsOld = true
        refreshDisk()
    }

    func putBack(_ records: [TrashRecord]) {
        guard !isRemoving, !records.isEmpty else { return }
        isRemoving = true
        // To one side, since a slow or external disk would otherwise freeze the window.
        Task {
            let (done, failed) = await Task.detached {
                var done: [TrashRecord] = [], failed: [String] = []
                for record in records {
                    if let reason = Remover.putBack(record) { failed.append((record.original as NSString).lastPathComponent + ": " + reason) } else { done.append(record) }
                }
                return (done, failed)
            }.value
            isRemoving = false
            finishPutBack(done, failed)
        }
    }

    private func finishPutBack(_ done: [TrashRecord], _ failed: [String]) {
        let ids = Set(done.map(\.id))
        history.removeAll { ids.contains($0.id) }; inTrash.subtract(ids)
        selected = []
        measured = [:]
        // Start the measurement over. Carrying on would leave a partial list that looks complete.
        folderTask?.cancel(); isMeasuring = false; entries = []
        if page == .explorer { load(folder) }
        var message = done.isEmpty ? "" : (done.count == 1 ? tidy(done[0].original) : "\(done.count) items are back where they were.") + "\nScan again to refresh the lists."
        if !failed.isEmpty {
            message += (message.isEmpty ? "" : "\n\nNot put back:\n") + failed.prefix(8).joined(separator: "\n")
            if failed.count > 8 { message += "\nand \(failed.count - 8) more" }
        }
        if !done.isEmpty { message += saveHistory(); worldIsOld = true }
        refreshDisk()
        landing = nil
        if done.isEmpty { notice = Notice(title: "Could not put it back", message: message) } else {
            land(Landing(title: "Put back", message: message, moved: done.count, stayed: failed.count, isLifting: true))
        }
    }

    // MARK: Folder sizes, duplicates and repairs

    /// Opens a folder inside Sift, remembering where you were.
    func browse(_ path: String) {
        let path = Explorer.normal(path)
        guard page != .explorer || path != folder else { return }
        trail.append((page, folder))
        go(.explorer, keepsTrail: true)
        set(\.search, "")
        load(path)
    }

    func load(_ path: String) {
        // Opening the page and the page appearing both ask for this, and one measurement is enough. The page can ask
        // in the middle of this function, before the published values below have changed, so a plain flag stops that.
        if isStartingLoad || (path == folder && isMeasuring) { return }
        isStartingLoad = true
        defer { isStartingLoad = false }
        folderTask?.cancel()
        isMeasuring = true
        if path != folder { selected = [] }
        folder = path
        if let known = measured[path] { entries = known; isMeasuring = false; return }
        entries = []
        let access = access
        folderTask = Task {
            for await entry in Explorer.entries(of: path, access: access) {
                if Task.isCancelled { return }
                let index = entries.firstIndex { $0.size < entry.size } ?? entries.endIndex
                entries.insert(entry, at: index)
            }
            if !Task.isCancelled { isMeasuring = false; measured[path] = entries }
        }
    }

    func findDuplicates() {
        if isComparing { duplicateTask?.cancel(); return }
        isComparing = true
        let access = access, folders = duplicateFolders.sorted().map { NSHomeDirectory() + "/" + $0 }
        duplicateTask = Task {
            let found = await DuplicateFinder.scan(folders: folders, access: access)
            if !Task.isCancelled { duplicates = found; duplicateChosen = [] }
            isComparing = false
        }
    }

    func run(_ job: MaintenanceTask) {
        guard job.group != .clean else { review([job]); return }
        guard runningTask == nil, cleanRun == nil else { return }
        runningTask = job
        Task {
            let result = await job.run()
            runningTask = nil
            notice = Notice(title: result.ok ? "Done" : "That didn't work", message: result.message)
        }
    }

    /// Shows what the chosen "Clean system files" jobs will do. Nothing runs until that is confirmed.
    func review(_ jobs: [MaintenanceTask]) {
        let jobs = jobs.filter { $0.group == .clean && $0.isAvailable }
        guard runningTask == nil, cleanRun == nil, !jobs.isEmpty else { return }
        cleanRun = CleanRun(jobs)
    }
    func start(_ run: CleanRun) {
        Task {
            guard await run.start() else { return }
            selected.subtract(run.jobs.map(\.rawValue))
            refreshDisk(); checkTrash()
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: run.summary, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// The one way a list starts a removal. Locked rows are left out here, whatever was selected.
    func askToRemove(_ picks: [Pick]) {
        // Judged again first, if all Sift has to go on is what it saved.
        guard isFresh || clean == nil else {
            let renew = renewer(for: picks)
            whenFresh { [weak self] in
                let now = renew()
                if now.isEmpty { self?.notice = Notice(title: "Nothing to remove", message: "Sift looked again, and that has changed or is already gone.") } else { self?.askToRemove(now) }
            }
            return
        }
        let free = picks.filter { $0.lock() == nil }
        guard let first = free.first, !isRemoving else { return }
        let title = free.count == 1 ? "Remove \(first.removalName)?" : "Remove \(free.count) items?"
        let left = picks.count - free.count
        let note = (free.count == 1 ? first.removalNote : first.groupNote) + (left == 0 ? "" : left == 1 ? " The locked item you selected is left alone." : " The \(left) locked items you selected are left alone.")
        if free.allSatisfy({ $0.items != nil }) { ask(title, note: note, items: Self.distinct(free.flatMap { $0.items ?? [] })); return }
        let access = access
        Task {
            let items = await Task.detached { free.map(\.id).map { RemovalItem(path: $0, size: DiskWalker.size(of: $0, access: access)) } }.value
            ask(title, note: note, items: Self.distinct(items))
        }
    }
    /// Leaves out repeats, and anything inside a folder that is already going.
    static func distinct(_ items: [RemovalItem]) -> [RemovalItem] {
        var seen = Set<String>()
        let paths = Set(items.map(\.path))
        return items.filter { item in
            guard seen.insert(item.path).inserted else { return false }
            var up = (item.path as NSString).deletingLastPathComponent
            while up.count > 1 { if paths.contains(up) { return false }; up = (up as NSString).deletingLastPathComponent }
            return true
        }
    }

    /// One job at a time in most of Maintenance, and picking one clears the ticks of the "Clean system files" jobs. Empty space in the list leaves them alone.
    var singleJob: Binding<String?> {
        func isTicked(_ id: String) -> Bool { MaintenanceTask(rawValue: id)?.group == .clean }
        return Binding { self.selected.first { !isTicked($0) } } set: { id in
            if let id { self.selected = [id] } else if !self.selected.contains(where: isTicked) { self.selected = [] }
        }
    }
    /// The ticks of the "Clean system files" jobs. What is ticked is what the bar offers to run, so ticking one lets go of any other job.
    func isTicked(_ jobs: [MaintenanceTask]) -> Binding<Bool> {
        let ids = Set(jobs.map(\.rawValue)), others = Set(MaintenanceTask.allCases.filter { $0.group != .clean }.map(\.rawValue))
        return Binding { !ids.isEmpty && ids.isSubset(of: self.selected) } set: { on in
            self.selected = on ? self.selected.subtracting(others).union(ids) : self.selected.subtracting(ids)
        }
    }
    /// For lists where one row is picked at a time.
    var single: Binding<String?> { Binding { self.selected.first } set: { self.selected = $0.map { [$0] } ?? [] } }

    func isOn(_ set: ReferenceWritableKeyPath<Model, Set<String>>, _ id: String) -> Binding<Bool> {
        Binding { self[keyPath: set].contains(id) } set: { on in
            if on { self[keyPath: set].insert(id) } else { self[keyPath: set].remove(id) }
        }
    }

    static func openTrash() { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }

    private func show(_ path: String) {
        guard Date().timeIntervalSince(lastStatus) > 0.1 else { return }
        lastStatus = Date()
        status = tidy(path)
    }

    func matches(_ text: String) -> Bool { search.isEmpty || text.localizedCaseInsensitiveContains(search) }

    static func reveal(_ path: String) { reveal([path]) }
    static func reveal(_ paths: [String]) { NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) }) }

    static func copy(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    static func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}

func bytes(_ size: Int64) -> String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }

func tidy(_ path: String) -> String {
    (path.replacingOccurrences(of: "/System/Volumes/Data/", with: "/") as NSString).abbreviatingWithTildeInPath
}

/// One row of a list, and what Sift knows about it. The closures touch the disk, so they run only for rows on screen or selected.
struct Pick: Identifiable, @unchecked Sendable {
    let id: String
    let name: String
    var size: Int64?
    /// Nil when it has to be measured first.
    var items: [RemovalItem]?
    var advice: Advice?
    var place: String?
    var isFolder: () -> Bool = { false }
    /// Why Sift won't remove it.
    var lock: () -> String? = { nil }
    var notes: () -> [String] = { [] }
    var removalName: String
    var removalNote: String
    var groupNote: String
    var app: AppFinding?
    var isWarning = false
}
