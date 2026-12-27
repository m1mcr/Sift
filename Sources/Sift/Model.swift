import AppKit
import SiftCore
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", cleanup = "Clean Up", languages = "Languages", apps = "Apps", leftovers = "Leftovers"
    case explorer = "Folder Sizes", duplicates = "Duplicates", hidden = "Hidden Files"
    case background = "Background Items", maintenance = "Maintenance", settings = "Mac Settings", find = "Find", tools = "File Tools", info = "System Info", brew = "Homebrew", monitor = "Live Monitor", history = "History"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .cleanup: "sparkles"
        case .languages: "globe"
        case .apps: "app.badge"
        case .leftovers: "shippingbox"
        case .explorer: "chart.bar.doc.horizontal"
        case .duplicates: "doc.on.doc"
        case .hidden: "eye.slash"
        case .background: "gearshape.2"
        case .maintenance: "wrench.and.screwdriver"
        case .settings: "switch.2"
        case .find: "magnifyingglass"
        case .tools: "hammer"
        case .info: "info.circle"
        case .brew: "mug"
        case .monitor: "waveform.path.ecg"
        case .history: "clock.arrow.circlepath"
        }
    }
    /// The name on the tab, where the place already says the rest.
    var tab: String { self == .apps ? "Installed" : rawValue }
    var place: Place { Place.allCases.first { $0.pages.contains(self) } ?? .overview }
    /// Pages that show the results of the main scan.
    var usesScan: Bool { [.overview, .cleanup, .apps, .leftovers, .background, .hidden].contains(self) }
    var canFilter: Bool { ![.overview, .find, .tools, .info].contains(self) }
    var showsLabels: Bool { [.explorer, .find, .hidden].contains(self) }
}

/// What the sidebar lists. A place with several pages shows them as tabs.
enum Place: String, CaseIterable, Identifiable {
    case overview = "Overview", cleanup = "Clean Up", apps = "Apps", duplicates = "Duplicates", brew = "Homebrew"
    case files = "Files", mac = "This Mac"
    case maintenance = "Maintenance", settings = "Mac Settings", tools = "File Tools", history = "History"
    var id: String { rawValue }
    var pages: [Page] {
        switch self {
        case .overview: [.overview]
        case .cleanup: [.cleanup]
        case .apps: [.apps, .leftovers, .languages, .background]
        case .duplicates: [.duplicates]
        case .brew: [.brew]
        case .files: [.explorer, .find, .hidden]
        case .mac: [.monitor, .info]
        case .maintenance: [.maintenance]
        case .settings: [.settings]
        case .tools: [.tools]
        case .history: [.history]
        }
    }
    var symbol: String {
        switch self {
        case .files: "folder"
        case .mac: "laptopcomputer"
        default: pages[0].symbol
        }
    }
    static let groups: [(String, [Place])] = [
        ("", [.overview]), ("Clean", [.cleanup, .apps, .duplicates, .brew]),
        ("Explore", [.files, .mac]), ("Tools", [.maintenance, .settings, .tools, .history]),
    ]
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
    @Published var page: Page? = .overview {
        didSet {
            guard let page, page != oldValue else { return }
            lastTab[page.place] = page
            // A filter left over from another page would hide things without saying so.
            search = ""
        }
    }
    /// The tab last used in each place, so coming back returns to it.
    private var lastTab: [Place: Page] = [:]
    var place: Place? {
        get { page?.place }
        set { if let newValue, newValue != page?.place { page = lastTab[newValue] ?? newValue.pages[0] } }
    }
    @Published var bloat: BloatReport?
    @Published var hidden: HiddenReport?
    @Published var isScanning = false
    @Published var status = ""
    @Published var showsLabelHelp = false
    @Published var columns = NavigationSplitViewVisibility.all
    @Published var search = ""
    @Published var hasFullAccess = ScanAccess.detectFullDiskAccess()
    @Published var diskTotal: Int64 = 0
    @Published var diskFree: Int64 = 0
    @Published var clean: [CleanItem]?
    @Published var chosen: Set<String> = []
    @Published var request: RemovalRequest?
    @Published var requestChosen: Set<String> = []
    @Published var notice: Notice?
    @Published var isRemoving = false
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
    let tools = ToolModel()
    let brew = BrewModel()
    let monitor = MonitorModel()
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
    private var duplicateTask: Task<Void, Never>?
    var access: ScanAccess { ScanAccess(fullDiskAccess: hasFullAccess) }
    private var task: Task<Void, Never>?
    private var lastStatus = Date.distantPast

    init() { refreshDisk() }

    func refreshDisk() {
        hasFullAccess = ScanAccess.detectFullDiskAccess()
        let values = try? URL(fileURLWithPath: "/System/Volumes/Data")
            .resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        diskTotal = Int64(values?.volumeTotalCapacity ?? 0)
        diskFree = Int64(values?.volumeAvailableCapacity ?? 0)
    }

    func scan() {
        guard !isScanning else { return }
        refreshDisk()
        isScanning = true
        status = "Starting…"
        measured = [:]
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
            if !Task.isCancelled {
                bloat = b; hidden = h; clean = c
                chosen = Set(c.filter { $0.category.selectedByDefault && canClean($0) }.map(\.id))
            }
            isScanning = false
        }
    }

    func cancel() { task?.cancel() }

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
        Task {
            if !isScanning { scan() }
            await task?.value
            if full {
                if !isCheckingLanguages, languages == nil { checkLanguages() }
                await languageTask?.value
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
        let picked = current.items.filter { requestChosen.contains($0.path) }
        let items = picked.filter { blocked[$0.path] == nil }
        let refusedOpen = picked.compactMap { item in blocked[item.path].map { (path: item.path, reason: $0) } }
        let apps = current.languages.filter { requestChosen.contains("languages:" + $0.path) && canClean($0) }
        let groups = duplicates ?? []
        request = nil
        isRemoving = true
        Task {
            let (outcome, languageRecords) = await Task.detached {
                // Anything listed as a duplicate is compared again right before it moves.
                let copies = Set(groups.flatMap(\.paths)).intersection(items.map(\.path))
                let (safe, refused) = DuplicateFinder.confirm(copies, in: groups)
                var result = Remover.trash(items.filter { !copies.contains($0.path) } + safe)
                result.failed += refused + refusedOpen
                var records: [TrashRecord] = []
                for app in apps {
                    let (record, problem) = LanguageCleaner.clean(app)
                    if let record { records.append(record) } else { result.failed.append((app.path, problem ?? "Unknown problem")) }
                }
                return (result, records)
            }.value
            history.insert(contentsOf: languageRecords + outcome.removed, at: 0)
            forget(outcome.removed.map(\.original))
            languages?.removeAll { app in languageRecords.contains { $0.original == app.path } }
            languageChosen.subtract(languageRecords.map(\.original))
            isRemoving = false
            let moved = outcome.removed + languageRecords
            let freed = moved.reduce(0) { $0 + $1.size }
            var message = moved.isEmpty ? "" : "Empty the Trash when you're sure, and the space will be freed. Until then you can put items back from History."
            if !outcome.failed.isEmpty {
                message += (message.isEmpty ? "" : "\n\n") + "Not moved:\n" + outcome.failed.prefix(8).map { "\(($0.path as NSString).lastPathComponent): \($0.reason)" }.joined(separator: "\n")
                if outcome.failed.count > 8 { message += "\nand \(outcome.failed.count - 8) more" }
            }
            message += saveHistory()
            notice = Notice(title: moved.isEmpty ? "Nothing was moved" : "\(bytes(freed)) moved to the Trash", message: message)
        }
    }

    private func saveHistory() -> String {
        do { try History.save(history); return "" } catch { return "\n\nHistory could not be saved: \(error.localizedDescription)" }
    }

    /// Takes removed items out of the results without a full rescan.
    private func forget(_ paths: [String]) {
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
        entries.removeAll { gone.contains($0.path) }
        measured = [:]
        refreshDisk()
    }

    func putBack(_ record: TrashRecord) {
        if let reason = Remover.putBack(record) {
            notice = Notice(title: "Could not put it back", message: reason)
            return
        }
        history.removeAll { $0.id == record.id }
        measured = [:]
        entries = []
        let problem = saveHistory()
        notice = Notice(title: "Put back", message: tidy(record.original) + "\nScan again to refresh the lists." + problem)
    }

    // MARK: Folder sizes, duplicates and repairs

    /// Opens a folder inside Sift, remembering where you were.
    func browse(_ path: String) {
        let path = Explorer.normal(path)
        guard page != .explorer || path != folder else { return }
        trail.append((page ?? .overview, folder))
        page = .explorer
        search = ""
        load(path)
    }

    func goBack() {
        guard let last = trail.popLast() else { return }
        page = last.page
        search = ""
        if last.page == .explorer { load(last.folder) }
    }

    func load(_ path: String) {
        folderTask?.cancel()
        folder = path
        if let known = measured[path] { entries = known; isMeasuring = false; return }
        entries = []
        isMeasuring = true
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
        guard runningTask == nil else { return }
        runningTask = job
        Task {
            let result = await job.run()
            runningTask = nil
            notice = Notice(title: result.ok ? "Done" : "That didn't work", message: result.message)
            if job == .emptyTrash { refreshDisk() }
        }
    }

    /// Measures something found by search, then asks before removing it.
    func askMeasured(_ path: String) {
        let access = access
        Task {
            let size = await Task.detached { DiskWalker.size(of: path, access: access) }.value
            let note = Explanations.describe(path)
            ask("Remove \((path as NSString).lastPathComponent)?", note: note.text + " " + note.advice.meaning, items: [RemovalItem(path: path, size: size)])
        }
    }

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

    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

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
