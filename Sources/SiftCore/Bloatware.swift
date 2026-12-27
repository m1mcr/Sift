import AppKit
import CoreServices
import Foundation

public enum Verdict: Int, Comparable, Sendable, CaseIterable {
    case fine, review, likely
    public static func < (a: Verdict, b: Verdict) -> Bool { a.rawValue < b.rawValue }
    public var title: String {
        switch self {
        case .likely: "Likely bloat"
        case .review: "Worth a look"
        case .fine: "Looks fine"
        }
    }
}

public struct AppFinding: Identifiable, Sendable {
    public let name: String
    public let bundleID: String?
    public let version: String?
    public let path: String
    public var appSize: Int64 = 0
    /// Files only this app uses. Anything another installed copy also uses is left out.
    public var support: [RemovalItem] = []
    public var sharesData = false
    public var lastUsed: Date?
    public var added: Date?
    public var isRunning = false
    public var isIntelOnly = false
    public var hasBackgroundItem = false
    public var verdict: Verdict = .fine
    public var reasons: [String] = []
    public var id: String { path }
    public var supportSize: Int64 { support.reduce(0) { $0 + $1.size } }
    public var totalSize: Int64 { appSize + supportSize }
}

public struct Leftover: Identifiable, Sendable {
    public let bundleID: String
    public var items: [RemovalItem]
    public var paths: [String] { items.map(\.path) }
    public var size: Int64 { items.reduce(0) { $0 + $1.size } }
    public var id: String { bundleID }
}

public struct BackgroundItem: Identifiable, Sendable {
    public let label: String
    public let path: String
    public let program: String?
    public let isSystemWide: Bool
    public let isBroken: Bool
    public var id: String { path }
}

public struct BloatReport: Sendable {
    public var apps: [AppFinding]
    public var leftovers: [Leftover]
    public var background: [BackgroundItem]
}

public enum BloatScanner {
    static let unusedAfterDays = 180
    static let newAppGraceDays = 30

    /// Bundle ID prefixes for software that is commonly pushed on people or hard to remove.
    static let knownBloat: [(prefix: String, reason: String)] = [
        ("com.mackeeper", "MacKeeper: known for aggressive marketing"),
        ("com.zeobit", "MacKeeper: known for aggressive marketing"),
        ("com.kromtech", "MacKeeper: known for aggressive marketing"),
        ("com.pcvark", "Advanced Mac Cleaner: widely flagged as unwanted"),
        ("com.systweak", "Systweak cleaner: widely flagged as unwanted"),
        ("com.genieo", "Genieo: known adware"),
        ("com.installmac", "InstallMac: known adware"),
        ("com.vsearch", "VSearch: known adware"),
        ("com.conduit", "Conduit: known browser hijacker"),
        ("com.mcafee", "McAfee: often preinstalled or bundled"),
        ("com.symantec", "Norton: often bundled, runs in the background"),
        ("com.norton", "Norton: often bundled, runs in the background"),
        ("com.avast", "Avast: often bundled, runs in the background"),
        ("com.avg", "AVG: often bundled, runs in the background"),
    ]

    /// Optional Apple apps that can be removed. Other Apple apps are part of macOS.
    static let optionalApple: Set<String> = [
        "com.apple.garageband10", "com.apple.iMovieApp", "com.apple.iWork.Pages",
        "com.apple.iWork.Numbers", "com.apple.iWork.Keynote",
    ]

    public static func scan(
        access: ScanAccess, home: String = NSHomeDirectory(), now: Date = Date(),
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> BloatReport {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        return await Task.detachedInheritingCancellation {
            let background = backgroundItems(home: home)
            let bundles = findApps(home: home)
            var apps: [AppFinding] = []
            var installedIDs = Set<String>()
            for path in bundles where !Task.isCancelled {
                progress(path)
                guard var app = readApp(path) else { continue }
                if let id = app.bundleID { installedIDs.insert(id.lowercased()) }
                if let id = app.bundleID, id.hasPrefix("com.apple."), !optionalApple.contains(id) { continue }
                if app.bundleID == Bundle.main.bundleIdentifier, app.bundleID != nil { continue }
                app.appSize = DiskWalker.size(of: path, access: access)
                app.support = supportPaths(for: app, home: home, access: access, background: background)
                    .map { RemovalItem(path: $0, size: DiskWalker.size(of: $0, access: access)) }
                app.isRunning = running.contains(path)
                app.hasBackgroundItem = hasBackgroundItem(app, background)
                apps.append(app)
            }
            separateSharedData(&apps)
            judge(&apps, now: now)
            apps.sort { ($0.verdict, $0.totalSize) > ($1.verdict, $1.totalSize) }
            progress("Leftovers")
            return BloatReport(
                apps: apps,
                leftovers: leftovers(home: home, installed: installedIDs, access: access),
                background: background
            )
        }
    }

    // MARK: Apps

    static func findApps(home: String) -> [String] {
        var found: [String] = []
        func look(_ folder: String, depth: Int) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
                let path = folder + "/" + name
                if name.hasSuffix(".app") {
                    found.append(path)
                } else if depth < 2 {
                    var isDir: ObjCBool = false
                    let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
                    if !isLink, FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                        look(path, depth: depth + 1)
                    }
                }
            }
        }
        look("/Applications", depth: 0)
        look(home + "/Applications", depth: 0)
        return found
    }

    static func readApp(_ path: String) -> AppFinding? {
        // iPhone and iPad apps keep the real bundle behind a WrappedBundle link.
        let plist = [path + "/Contents/Info.plist", path + "/WrappedBundle/Info.plist"]
            .lazy.compactMap { NSDictionary(contentsOfFile: $0) as? [String: Any] }.first
        var app = AppFinding(
            name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
            bundleID: plist?["CFBundleIdentifier"] as? String,
            version: plist?["CFBundleShortVersionString"] as? String,
            path: path
        )
        if let item = MDItemCreate(nil, path as CFString) {
            app.lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            app.added = MDItemCopyAttribute(item, "kMDItemDateAdded" as CFString) as? Date
        }
        if let archs = Bundle(path: path)?.executableArchitectures?.map(\.intValue), !archs.isEmpty {
            app.isIntelOnly = archs.contains(NSBundleExecutableArchitectureX86_64)
                && !archs.contains(NSBundleExecutableArchitectureARM64)
        }
        return app
    }

    static func supportPaths(for app: AppFinding, home: String, access: ScanAccess, background: [BackgroundItem] = []) -> [String] {
        let lib = home + "/Library/"
        var candidates = [lib + "Application Support/" + app.name, lib + "Caches/" + app.name, lib + "Logs/" + app.name]
        if let id = app.bundleID {
            candidates += ["Application Support/", "Caches/", "Containers/", "HTTPStorages/", "WebKit/", "Logs/", "Application Scripts/"]
                .map { lib + $0 + id }
            candidates.append(lib + "Preferences/\(id).plist")
            candidates.append(lib + "Saved Application State/\(id).savedState")
            candidates.append(lib + "Cookies/\(id).binarycookies")
        }
        candidates += background.filter { !$0.isSystemWide && $0.program?.hasPrefix(app.path + "/") == true }.map(\.path)
        var seen = Set<String>() // The disk ignores case, so "Foo" and "foo" are one folder.
        return candidates.filter { path in
            seen.insert(path.lowercased()).inserted &&
            !access.skippedPaths.contains((path as NSString).deletingLastPathComponent)
                && FileManager.default.fileExists(atPath: path)
        }
    }

    /// Two copies of one app share their data, so neither may take it when it is removed.
    static func separateSharedData(_ apps: inout [AppFinding]) {
        var owners: [String: Int] = [:]
        for app in apps { for item in app.support { owners[item.path.lowercased(), default: 0] += 1 } }
        for i in apps.indices {
            let own = apps[i].support.filter { owners[$0.path.lowercased()] == 1 }
            apps[i].sharesData = own.count < apps[i].support.count
            apps[i].support = own
        }
    }

    static func hasBackgroundItem(_ app: AppFinding, _ items: [BackgroundItem]) -> Bool {
        if items.contains(where: { $0.program?.hasPrefix(app.path + "/") == true }) { return true }
        return ["LoginItems", "LaunchAgents", "LaunchDaemons"].contains {
            let folder = app.path + "/Contents/Library/" + $0
            return !((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).isEmpty
        }
    }

    /// "Stremio 2", "Stremio mac" and "Stremio" all reduce to "stremio".
    static func baseName(_ name: String) -> String {
        let words = name.lowercased().split(whereSeparator: { " -_()".contains($0) })
        let kept = words.filter { word in
            !["mac", "macos", "copy", "app"].contains(word) && !word.allSatisfy { $0.isNumber || $0 == "." }
        }
        return kept.isEmpty ? name.lowercased() : kept.joined(separator: " ")
    }

    static func judge(_ apps: inout [AppFinding], now: Date) {
        func days(_ date: Date) -> Int { Int(now.timeIntervalSince(date) / 86_400) }
        let families = Dictionary(grouping: apps.indices) { baseName(apps[$0].name) }
        for i in apps.indices {
            func flag(_ verdict: Verdict, _ reason: String) {
                apps[i].verdict = max(apps[i].verdict, verdict)
                apps[i].reasons.append(reason)
            }
            let app = apps[i]
            if let id = app.bundleID?.lowercased(),
               let hit = knownBloat.first(where: { id == $0.prefix || id.hasPrefix($0.prefix + ".") }) {
                flag(.likely, hit.reason)
            }
            // Keep the most recently used copy and flag the others.
            let family = families[baseName(app.name)] ?? []
            if family.count > 1 {
                let keep = family.max { a, b in
                    (apps[a].isRunning ? 1 : 0, apps[a].lastUsed ?? .distantPast)
                        < (apps[b].isRunning ? 1 : 0, apps[b].lastUsed ?? .distantPast)
                }!
                if keep != i {
                    flag(.likely, "Looks like another copy of \(apps[keep].name), which you used more recently")
                }
            }
            // A running or background app may never update its "last opened" date.
            if !app.isRunning && !app.hasBackgroundItem {
                if let used = app.lastUsed {
                    if days(used) >= unusedAfterDays { flag(.likely, "Not opened for \(days(used)) days") }
                } else if let added = app.added, days(added) >= newAppGraceDays {
                    flag(.review, "No record of it being opened, added \(days(added)) days ago")
                }
            }
            if app.isIntelOnly { flag(.review, "Intel-only, so it needs Rosetta to run") }
        }
    }

    // MARK: Leftovers

    static func leftovers(home: String, installed: Set<String>, access: ScanAccess) -> [Leftover] {
        let lib = home + "/Library/"
        let vendors = Set(installed.compactMap(vendor))
        var found: [String: [String]] = [:]
        for folder in ["Application Support", "Caches", "Containers", "HTTPStorages", "WebKit",
                       "Saved Application State", "Preferences", "Logs"] {
            if access.skippedPaths.contains(lib + folder) { continue }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: lib + folder)) ?? [] {
                guard let id = bundleID(fromFileName: name), isOrphan(id, vendors: vendors) else { continue }
                found[id, default: []].append(lib + folder + "/" + name)
            }
        }
        return found.compactMap { id, paths in
            // Catches apps stored outside the Applications folders.
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil { return nil }
            let item = Leftover(bundleID: id, items: paths.sorted().map { RemovalItem(path: $0, size: DiskWalker.size(of: $0, access: access)) })
            return item.size > 0 ? item : nil
        }.sorted { $0.size > $1.size }
    }

    /// Frameworks and system tools that write files under their own names from inside other apps.
    static let sharedVendors: Set<String> = [
        "com.apple", "com.segment", "com.firebase", "com.revenuecat", "com.crashlytics",
        "org.sparkle-project", "org.swift", "org.cups",
    ]

    static func vendor(_ id: String) -> String? {
        let parts = id.lowercased().split(separator: ".")
        return parts.count >= 2 ? parts.prefix(2).joined(separator: ".") : nil
    }

    static func bundleID(fromFileName name: String) -> String? {
        var id = name
        for suffix in [".plist", ".savedState", ".binarycookies"] where id.hasSuffix(suffix) {
            id.removeLast(suffix.count)
        }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        let topLevels: Set<String> = ["com", "org", "net", "io", "app", "dev", "co", "me", "ai", "de", "uk", "us", "fr", "tv", "xyz"]
        guard parts.count >= 3, topLevels.contains(parts[0].lowercased()), !parts.contains(where: \.isEmpty),
              id.allSatisfy({ $0.isLetter || $0.isNumber || ".-_".contains($0) }) else { return nil }
        return id
    }

    /// Deliberately cautious: anything from a developer with an installed app is left out.
    static func isOrphan(_ id: String, vendors: Set<String>) -> Bool {
        guard let vendor = vendor(id), !sharedVendors.contains(vendor) else { return false }
        return !vendors.contains(vendor)
    }

    // MARK: Background items

    static func backgroundItems(home: String) -> [BackgroundItem] {
        var items: [BackgroundItem] = []
        for (folder, systemWide) in [(home + "/Library/LaunchAgents", false), ("/Library/LaunchAgents", true), ("/Library/LaunchDaemons", true)] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".plist") {
                let path = folder + "/" + name
                let plist = NSDictionary(contentsOfFile: path) as? [String: Any]
                let program = plist?["Program"] as? String ?? (plist?["ProgramArguments"] as? [String])?.first
                items.append(BackgroundItem(
                    label: plist?["Label"] as? String ?? (name as NSString).deletingPathExtension,
                    path: path, program: program, isSystemWide: systemWide, isBroken: isMissing(program)
                ))
            }
        }
        return items.sorted { ($0.isBroken ? 0 : 1, $0.label) < ($1.isBroken ? 0 : 1, $1.label) }
    }

    /// True only when an absolute path is confirmed absent, not merely unreadable.
    static func isMissing(_ program: String?) -> Bool {
        guard let program, program.hasPrefix("/") else { return false }
        var info = stat()
        return lstat(program, &info) != 0 && errno == ENOENT
    }
}
