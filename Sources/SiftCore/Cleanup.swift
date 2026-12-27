import AppKit
import Foundation

public enum CleanGroup: String, CaseIterable, Sendable {
    case applications = "Applications", internet = "Internet", system = "System", developer = "Developer", other = "Other"
    public var categories: [CleanCategory] { CleanCategory.allCases.filter { $0.group == self } }
}

public enum CleanCategory: String, CaseIterable, Sendable {
    case caches = "App caches", browsers = "Browser caches", partial = "Incomplete downloads"
    case logs = "App logs", reports = "Crash reports", terminal = "Saved Terminal sessions"
    case savers = "Downloaded screen savers", windows = "Windows thumbnail files"
    case derived = "Xcode build data", archives = "Xcode archives", developer = "Developer downloads", projects = "Project build files"
    case history = "Browsing history", cookies = "Cookies", siteData = "Website data", icons = "Bookmark icons", tabs = "Tabs from last time"
    case mailDownloads = "Mail attachments you opened", macCaches = "macOS caches", wallpapers = "Downloaded wallpapers"
    case musicLibraries = "Old Music libraries", recents = "Recent items", shell = "Terminal command history", backups = "iPhone and iPad backups"
    case recordings = "Leftover screen recordings", installers = "Old installers"

    public var group: CleanGroup {
        switch self {
        case .caches, .musicLibraries: .applications
        case .browsers, .partial, .history, .cookies, .siteData, .icons, .tabs, .mailDownloads: .internet
        case .logs, .reports, .terminal, .savers, .windows, .macCaches, .wallpapers: .system
        case .derived, .archives, .developer, .projects: .developer
        case .recordings, .installers, .recents, .shell, .backups: .other
        }
    }
    public var note: String {
        switch self {
        case .caches: "Temporary files. Apps rebuild them, and may be slower the first time."
        case .browsers: "Saved copies of web pages. Your history, cookies and sign-ins stay."
        case .partial: "Downloads that stopped partway, untouched for a day. A paused one can't resume after this."
        case .logs: "Records apps keep for troubleshooting."
        case .reports: "Details saved when an app crashed."
        case .terminal: "Text and commands Terminal saved from closed windows. Your main command history stays."
        case .savers: "Screen savers you added. Skip any you use."
        case .windows: "Thumbs.db, ZbThumbnail.info and desktop.ini files made by Windows. Macs don't use them."
        case .derived: "Build output and indexes. Xcode makes them again."
        case .archives: "Finished builds of your apps. You need them to read crash reports from released versions."
        case .developer: "Downloaded packages and tools. They download again when needed."
        case .projects: "Installed packages and build output. Building the project again recreates them."
        case .history: "Pages you visited. Your browser forgets them, and address suggestions reset."
        case .cookies: "Signs you out of websites in that browser."
        case .siteData: "Files websites keep for offline use. Some sites may sign you out or lose unsent drafts."
        case .icons: "Small website icons. They come back as you visit each site."
        case .tabs: "Your browser opens without the tabs you had. Pinned tabs may go too."
        case .mailDownloads: "Copies made when you opened an attachment. The originals stay in your email."
        case .macCaches: "Help pages, System Settings and Xcode caches. macOS makes them again."
        case .wallpapers: "Video wallpapers from System Settings. The one you use downloads again."
        case .musicLibraries: "Copies of your library list saved before updates. Your songs stay."
        case .recents: "Empties recent files, apps and servers. The files themselves stay. Restart your Mac to see it everywhere."
        case .shell: "Every command you typed. Terminal can't suggest them any more."
        case .backups: "Often very large. If your phone breaks, you can't restore from a backup you removed."
        case .recordings: "Videos the Screenshot app left in a hidden folder. Watch them first."
        case .installers: "Disk images and packages. Keep any you can't download again."
        }
    }
    public var advice: Advice {
        switch self {
        case .caches, .browsers, .logs, .reports, .windows, .derived, .developer, .projects, .icons, .macCaches, .wallpapers: .rebuildable
        case .terminal, .savers, .cookies, .siteData, .tabs, .recents: .appData
        case .partial, .archives, .recordings, .installers, .history, .mailDownloads, .musicLibraries, .shell, .backups: .personal
        }
    }
    /// Only things that apps rebuild by themselves start out selected.
    public var selectedByDefault: Bool { [.caches, .browsers, .logs, .reports].contains(self) }
}

public struct CleanItem: Identifiable, Sendable {
    public let title: String
    public let category: CleanCategory
    public var parts: [RemovalItem]
    /// Set when the owning app is open, since clearing a live cache can confuse it.
    public let openApp: String?
    /// The folder name, used to match the item to an app.
    public let owner: String
    /// Build files count as old when nothing beside them changed for 30 days.
    public let isOld: Bool
    public var id: String { category.rawValue + (parts.first?.path ?? title) }
    public var size: Int64 { parts.reduce(0) { $0 + $1.size } }
}

public enum CleanScanner {
    struct RunningApp: Sendable { let name: String; let id: String }

    static let browserNames = ["bravesoftware", "google", "chrom", "firefox", "mozilla", "microsoft edge", "com.microsoft.edgemac", "com.brave.",
                               "com.google.chrome", "org.mozilla.", "arc", "company.thebrowser", "opera", "com.operasoftware", "vivaldi", "com.vivaldi",
                               "net.imput.helium", "helium", "zen", "app.zen-browser", "librewolf", "orion", "com.kagi", "duckduckgo", "com.duckduckgo"]

    static func isBrowser(_ owner: String) -> Bool {
        let key = owner.lowercased()
        // Short names must match whole, so "arc" doesn't claim "archiver".
        return browserNames.contains { key == $0 || (($0.count > 5 || $0.hasSuffix(".")) && key.hasPrefix($0)) }
    }

    static let electronCaches = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "CachedData", "ShaderCache"]
    static let vendorOwners = ["bravesoftware": "com.brave.browser", "google": "com.google.chrome",
                               "firefox": "org.mozilla.firefox", "mozilla": "org.mozilla.firefox", "microsoft edge": "com.microsoft.edgemac"]
    /// macOS services whose caches don't carry an Apple name.
    static let systemCaches = ["geoservices", "passkit", "sirientitycache", "gamestorekit", "pfscenetaxonomydata", "phtphenotype",
                               "familycircle", "cloudkit", "gamekit", "askpermission", "animoji", "photosupgrade", "photossearch", "icloudmailagent", "siritts", "ssu"]
    /// Folder name, and a file that must sit beside it to prove what it is. "*" means a marker inside it.
    static let artifacts: [String: [String]] = [
        "node_modules": ["package.json"], ".next": ["package.json"], ".nuxt": ["package.json"], ".turbo": ["package.json"],
        ".parcel-cache": ["package.json"], ".svelte-kit": ["package.json"], ".angular": ["package.json"],
        "target": ["Cargo.toml", "pom.xml"], ".build": ["Package.swift"], "Pods": ["Podfile"],
        ".gradle": ["build.gradle", "build.gradle.kts", "settings.gradle"], ".dart_tool": ["pubspec.yaml"],
        "venv": ["*pyvenv.cfg"], ".venv": ["*pyvenv.cfg"],
    ]

    public static func scan(access: ScanAccess, home: String = NSHomeDirectory()) async -> [CleanItem] {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard let name = app.localizedName, let id = app.bundleIdentifier else { return nil }
            return RunningApp(name: name, id: id.lowercased())
        }
        return await Task.detachedInheritingCancellation { collect(access: access, home: home, running: running) }
    }

    static func collect(access: ScanAccess, home: String, running: [RunningApp]) -> [CleanItem] {
        let safety = SafetyGuard(home: home)
        var items: [CleanItem] = []
        func names(_ folder: String) -> [String] {
            access.skips(folder) ? [] : ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0 != ".DS_Store" }
        }
        func add(_ title: String, _ category: CleanCategory, _ paths: [String], owner: String? = nil, minimum: Int64 = 100_000) {
            guard !Task.isCancelled else { return }
            let parts = paths.filter { safety.refusal($0) == nil }
                .map { RemovalItem(path: $0, size: DiskWalker.size(of: $0, access: access)) }.filter { $0.size > 0 }
            let item = CleanItem(title: title, category: category, parts: parts, openApp: owner.flatMap { openApp($0, running) },
                                 owner: owner ?? "", isOld: category == .projects && paths.allSatisfy(isOld))
            if item.size >= minimum { items.append(item) }
        }

        let lib = home + "/Library/"
        for name in names(lib + "Caches") where !isSystemCache(name) { add(name, isBrowser(name) ? .browsers : .caches, [lib + "Caches/" + name], owner: name) }
        for name in names(lib + "Application Support") {
            let base = lib + "Application Support/" + name + "/"
            add(name + " (web cache)", isBrowser(name) ? .browsers : .caches, electronCaches.map { base + $0 }.filter { FileManager.default.fileExists(atPath: $0) }, owner: name)
        }
        for name in names(lib + "Logs") where !SystemFolders.own(["Library", "Logs", name]) {
            if name == "DiagnosticReports" {
                add("Crash reports", .reports, names(lib + "Logs/DiagnosticReports").map { lib + "Logs/DiagnosticReports/" + $0 }, minimum: 1)
            } else { add(name, .logs, [lib + "Logs/" + name], owner: name, minimum: 20_000) }
        }
        add("Saved Terminal sessions", .terminal, names(home + "/.zsh_sessions").map { home + "/.zsh_sessions/" + $0 }, owner: "Terminal", minimum: 1)
        for name in names(lib + "Screen Savers") { add(name, .savers, [lib + "Screen Savers/" + name], minimum: 1) }
        for name in names(lib + "ScreenRecordings") { add(name, .recordings, [lib + "ScreenRecordings/" + name], minimum: 1) }
        add("Xcode build data", .derived, [lib + "Developer/Xcode/DerivedData"])
        for name in names(lib + "Developer/Xcode/Archives") { add(name, .archives, [lib + "Developer/Xcode/Archives/" + name]) }
        for name in names(home + "/Downloads") where partialTypes.contains((name as NSString).pathExtension.lowercased()) {
            let path = home + "/Downloads/" + name
            if untouched(path, days: 1) { add(name, .partial, [path], minimum: 1) }
        }
        let thumbnails = ["Documents", "Desktop", "Downloads", "Pictures", "Movies"].flatMap { findThumbnails(home + "/" + $0, access: access) }
        add("Windows thumbnail files", .windows, thumbnails, minimum: 1)

        // Without Full Disk Access, looking inside these would make macOS interrupt with a prompt for each one.
        if access.hasFullDiskAccess { collectPrivate(home: home, names: names, add: { add($0, $1, $2, owner: $3, minimum: 1) }) }

        for (title, path) in [("npm downloads", ".npm/_cacache"), ("Cargo downloads", ".cargo/registry/cache"),
                              ("Gradle caches", ".gradle/caches"), ("Go downloads", "go/pkg/mod/cache"), ("Bun downloads", ".bun/install/cache"),
                              ("Simulator caches", "Library/Developer/CoreSimulator/Caches")] {
            add(title, .developer, [home + "/" + path])
        }
        for name in names(home + "/.cache") { add("~/.cache/" + name, .developer, [home + "/.cache/" + name]) }

        for root in ["Developer", "Projects", "Code", "dev", "src", "GitHub", "Documents", "Desktop"] {
            for path in findArtifacts(home + "/" + root, access: access) {
                let project = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
                add("\(project): \((path as NSString).lastPathComponent)", .projects, [path], minimum: 1_000_000)
            }
        }
        for folder in ["Downloads", "Desktop", "Documents"] {
            for name in names(home + "/" + folder) where ["dmg", "pkg", "mpkg", "xip"].contains((name as NSString).pathExtension.lowercased()) {
                add(name, .installers, [home + "/" + folder + "/" + name])
            }
        }
        return items.sorted { $0.size > $1.size }
    }

    static func openApp(_ owner: String, _ running: [RunningApp]) -> String? {
        running.first { belongs(owner, toApp: $0.name, id: $0.id) }?.name
    }

    /// Whether a cache or log folder looks like it belongs to an app.
    public static func belongs(_ owner: String, toApp name: String, id: String?) -> Bool {
        let key = owner.lowercased(), name = name.lowercased(), id = id?.lowercased() ?? "?"
        return id == key || name == key || id == vendorOwners[key] || key.hasPrefix(id + ".")
            || ["-", " ", "_"].contains { key.hasPrefix(name + $0) }
    }

    static func isOld(_ path: String) -> Bool {
        let project = (path as NSString).deletingLastPathComponent
        let newest = ((try? FileManager.default.contentsOfDirectory(atPath: project)) ?? []).compactMap { name -> Int? in
            var info = stat()
            return lstat(project + "/" + name, &info) == 0 ? info.st_mtimespec.tv_sec : nil
        }.max() ?? Int.max
        return Double(newest) < Date().timeIntervalSince1970 - 30 * 86_400
    }

    static func isSystemCache(_ name: String) -> Bool { systemCaches.contains { name.lowercased().hasPrefix($0) } }

    static let partialTypes = ["crdownload", "download", "part", "partial", "opdownload"]

    static func untouched(_ path: String, days: Double) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && Double(info.st_mtimespec.tv_sec) < Date().timeIntervalSince1970 - days * 86_400
    }

    static func findThumbnails(_ root: String, access: ScanAccess) -> [String] {
        guard !access.skips(root), let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants, .producesRelativePathURLs])
        else { return [] }
        var found: [String] = []
        for case let url as URL in walker {
            if Task.isCancelled { break }
            if ["node_modules", ".git"].contains(url.lastPathComponent) { walker.skipDescendants(); continue }
            var info = stat()
            if ["thumbs.db", "zbthumbnail.info", "desktop.ini"].contains(url.lastPathComponent.lowercased()),
               lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG { found.append(root + "/" + url.relativePath) }
        }
        return found
    }

    static func findArtifacts(_ root: String, access: ScanAccess) -> [String] {
        var found: [String] = []
        let files = FileManager.default
        func look(_ folder: String, depth: Int) {
            guard depth < 7, !Task.isCancelled, !access.skips(folder) else { return }
            for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] {
                let path = folder + "/" + name
                var info = stat()
                guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                      info.st_flags & DiskWalker.datalessFlag == 0 else { continue }
                if let markers = artifacts[name] {
                    if markers.contains(where: { files.fileExists(atPath: $0.hasPrefix("*") ? path + "/" + $0.dropFirst() : folder + "/" + $0) }) {
                        found.append(path)
                    }
                    if name != "target" { continue }
                    if found.last == path { continue }
                }
                if name.hasPrefix(".") || name.hasSuffix(".app") || name == "node_modules" { continue }
                look(path, depth: depth + 1)
            }
        }
        look(root, depth: 0)
        return found
    }
}
