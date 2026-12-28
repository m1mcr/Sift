import Foundation

/// What the last scan found, kept so that Sift can open to an answer. It is only ever something to look at:
/// a saved result says nothing about what is on the disk now, so nothing is removed because of one.
public struct SavedScan: Sendable {
    public var date: Date, isLimited: Bool, total: Int64, free: Int64
    public var clean: [CleanItem], bloat: BloatReport, hidden: HiddenReport
    public init(date: Date, isLimited: Bool, total: Int64, free: Int64, clean: [CleanItem], bloat: BloatReport, hidden: HiddenReport) {
        self.date = date; self.isLimited = isLimited; self.total = total; self.free = free; self.clean = clean; self.bloat = bloat; self.hidden = hidden
    }
}

/// The few totals kept from each day, to say later what grew. No file names, only apps and kinds.
public struct PastScan: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public let id: String, name: String, size: Int64
        public init(id: String, name: String, size: Int64) { self.id = id; self.name = name; self.size = size }
    }
    public let date: Date, isLimited: Bool, free: Int64, parts: [Part]
    public init(date: Date, isLimited: Bool, free: Int64, parts: [Part]) { self.date = date; self.isLimited = isLimited; self.free = free; self.parts = parts }
    public init(_ scan: SavedScan) {
        var parts = Dictionary(grouping: scan.clean, by: \.category).map { Part(id: "clean:" + $0.rawValue, name: $0.rawValue, size: Saved.sum($1.map(\.size))) }
        parts += scan.bloat.apps.map { Part(id: "app:" + ($0.bundleID ?? $0.path), name: $0.name, size: $0.totalSize) }
        self.init(date: scan.date, isLimited: scan.isLimited, free: scan.free, parts: parts.sorted { $0.id < $1.id })
    }
}

public struct Change: Equatable, Sendable, Identifiable {
    public let id: String, name: String, by: Int64
    /// Not there at all the last time.
    public let isNew: Bool
}

public enum Saved {
    static let version = 1
    /// More than any real scan, so a damaged file can't fill the memory.
    static let longest = 48_000_000, mostDays = 40
    public static var folder: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Sift") }
    static let name = "last-scan.json", pastName = "past-scans.json"

    // MARK: The last scan

    public static func save(_ scan: SavedScan, in folder: URL = folder, home: String = NSHomeDirectory()) throws {
        try write(File(version: version, home: home, scan: Scan(scan)), name, folder)
    }
    /// Nil when there is nothing, or nothing that can be trusted.
    public static func load(from folder: URL = folder, home: String = NSHomeDirectory(), now: Date = Date()) -> SavedScan? {
        guard let file = read(File.self, name, folder), file.version == version, file.home == home else { return nil }
        return file.scan.sound(now)
    }
    /// Forgets everything saved. History, which is needed to put things back, is not part of this.
    public static func clear(in folder: URL = folder) throws {
        for one in [name, pastName] { let url = folder.appendingPathComponent(one); if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
    }
    public static func size(in folder: URL = folder) -> Int64 {
        sum([name, pastName].map { ((try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path))?[.size] as? Int64) ?? 0 })
    }

    // MARK: What changed

    public static func past(in folder: URL = folder) -> [PastScan] {
        guard let file = read(Past.self, pastName, folder), file.version == version else { return [] }
        return file.scans.filter { $0.parts.allSatisfy { isSize($0.size) } && isSize($0.free) }
    }
    /// One scan a day is enough to compare with, so a later one takes the place of an earlier one.
    public static func remember(_ scan: PastScan, in folder: URL = folder, calendar: Calendar = .current) throws {
        let kept = past(in: folder).filter { !(calendar.isDate($0.date, inSameDayAs: scan.date) && $0.isLimited == scan.isLimited) && $0.date < scan.date }
        try write(Past(version: version, scans: Array((kept + [scan]).suffix(mostDays))), pastName, folder)
    }

    /// What grew since an earlier day, largest first. A limited scan sees less, so it is only compared with another limited one.
    public static func changes(_ now: PastScan, since past: [PastScan], least: Int64 = 50_000_000, calendar: Calendar = .current) -> (since: Date, free: Int64, grew: [Change])? {
        guard let before = past.last(where: { $0.isLimited == now.isLimited && $0.date < now.date && !calendar.isDate($0.date, inSameDayAs: now.date) }) else { return nil }
        let old = Dictionary(before.parts.map { ($0.id, $0.size) }, uniquingKeysWith: max)
        let grew = now.parts.map { Change(id: $0.id, name: $0.name, by: $0.size - (old[$0.id] ?? 0), isNew: old[$0.id] == nil) }.filter { $0.by >= least }
        return (before.date, now.free - before.free, grew.sorted { $0.by != $1.by ? $0.by > $1.by : $0.id < $1.id })
    }

    // MARK: Files

    static func sum(_ sizes: [Int64]) -> Int64 { sizes.reduce(0) { let (all, isOver) = $0.addingReportingOverflow($1); return isOver ? .max : all } }
    static func isSize(_ size: Int64) -> Bool { size >= 0 && size < 1 << 50 }
    static func isPath(_ path: String) -> Bool { path.hasPrefix("/") && !path.contains("\0") && !path.split(separator: "/").contains { $0 == ".." || $0 == "." } }

    private static func write<T: Encodable>(_ value: T, _ name: String, _ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name), data = try JSONEncoder().encode(value)
        // Written beside the old one and swapped in, so a full disk leaves the old one whole. Only this account can read it.
        let new = folder.appendingPathComponent(".\(name).new")
        try? FileManager.default.removeItem(at: new)
        guard FileManager.default.createFile(atPath: new.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = try FileHandle(forWritingTo: new)
            try handle.write(contentsOf: data); try handle.close()
            guard rename(new.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch { try? FileManager.default.removeItem(at: new); throw error }
    }
    private static func read<T: Decodable>(_ type: T.Type, _ name: String, _ folder: URL) -> T? {
        let url = folder.appendingPathComponent(name)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size <= longest, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private struct Past: Codable { let version: Int, scans: [PastScan] }
    private struct File: Codable { let version: Int, home: String, scan: Scan }

    /// The shape on disk, apart from the types the app uses, so that changing one doesn't quietly change the other.
    private struct Scan: Codable {
        struct Item: Codable { let p: String, s: Int64 }
        struct Clean: Codable { let title, category: String, parts: [Item], openApp: String?, owner: String, isOld: Bool }
        struct App: Codable { let name: String, id, version: String?, path: String, size: Int64, support: [Item], shares: Bool, used, added: Date?, runs, intel, background: Bool, verdict: Int, reasons: [String] }
        struct Left: Codable { let id: String, items: [Item] }
        struct Back: Codable { let label, path: String, program: String?, wide, broken: Bool }
        struct Node: Codable { let p: String, d: Bool, s: Int64, n: Int, c: [Node]? }
        struct Group: Codable { let area: String, items: [Node], small: Int64, count: Int }
        let date: Date, limited: Bool, total, free: Int64, clean: [Clean], apps: [App], left: [Left], back: [Back], groups: [Group], unreadable, skipped: [String]

        init(_ scan: SavedScan) {
            func items(_ all: [RemovalItem]) -> [Item] { all.map { Item(p: $0.path, s: $0.size) } }
            // Two levels are enough to draw. Opening a folder measures it afresh anyway.
            func node(_ one: HiddenNode, _ depth: Int) -> Node { Node(p: one.path, d: one.isDirectory, s: one.size, n: one.fileCount, c: depth > 1 || one.children.isEmpty ? nil : one.children.prefix(40).map { node($0, depth + 1) }) }
            date = scan.date; limited = scan.isLimited; total = scan.total; free = scan.free
            clean = scan.clean.map { Clean(title: $0.title, category: $0.category.rawValue, parts: items($0.parts), openApp: $0.openApp, owner: $0.owner, isOld: $0.isOld) }
            apps = scan.bloat.apps.map { App(name: $0.name, id: $0.bundleID, version: $0.version, path: $0.path, size: $0.appSize, support: items($0.support), shares: $0.sharesData, used: $0.lastUsed, added: $0.added, runs: $0.isRunning, intel: $0.isIntelOnly, background: $0.hasBackgroundItem, verdict: $0.verdict.rawValue, reasons: $0.reasons) }
            left = scan.bloat.leftovers.map { Left(id: $0.bundleID, items: items($0.items)) }
            back = scan.bloat.background.map { Back(label: $0.label, path: $0.path, program: $0.program, wide: $0.isSystemWide, broken: $0.isBroken) }
            groups = scan.hidden.groups.map { Group(area: $0.area.rawValue, items: $0.items.map { node($0, 0) }, small: $0.smallItemsSize, count: $0.smallItemsCount) }
            unreadable = scan.hidden.unreadable; skipped = scan.hidden.skipped
        }

        /// The scan, or nil if anything in it can't be true. One bad entry means the file can't be trusted.
        func sound(_ now: Date) -> SavedScan? {
            guard Saved.isSize(total), Saved.isSize(free), free <= total, date <= now.addingTimeInterval(60) else { return nil }
            var isSound = true
            func items(_ all: [Item]) -> [RemovalItem] { all.map { if !Saved.isSize($0.s) || !Saved.isPath($0.p) { isSound = false }; return RemovalItem(path: $0.p, size: $0.s) } }
            func node(_ one: Node, _ depth: Int) -> HiddenNode {
                let made = HiddenNode(path: one.p, isDirectory: one.d)
                guard depth < 4, Saved.isSize(one.s), Saved.isPath(one.p), one.n >= 0, one.n < 1 << 40 else { isSound = false; return made }
                made.size = one.s; made.fileCount = one.n; made.children = (one.c ?? []).map { node($0, depth + 1) }
                return made
            }
            let clean = clean.compactMap { one -> CleanItem? in
                guard let category = CleanCategory(rawValue: one.category) else { isSound = false; return nil }
                return CleanItem(title: one.title, category: category, parts: items(one.parts), openApp: one.openApp, owner: one.owner, isOld: one.isOld)
            }
            let apps = apps.map { one -> AppFinding in
                var app = AppFinding(name: one.name, bundleID: one.id, version: one.version, path: one.path)
                if !Saved.isSize(one.size) || !Saved.isPath(one.path) || Verdict(rawValue: one.verdict) == nil { isSound = false }
                app.appSize = one.size; app.support = items(one.support); app.sharesData = one.shares; app.lastUsed = one.used; app.added = one.added
                app.isRunning = one.runs; app.isIntelOnly = one.intel; app.hasBackgroundItem = one.background; app.verdict = Verdict(rawValue: one.verdict) ?? .fine; app.reasons = one.reasons
                return app
            }
            let left = left.map { Leftover(bundleID: $0.id, items: items($0.items)) }
            let back = back.map { one -> BackgroundItem in if !Saved.isPath(one.path) { isSound = false }; return BackgroundItem(label: one.label, path: one.path, program: one.program, isSystemWide: one.wide, isBroken: one.broken) }
            let groups = groups.compactMap { one -> HiddenGroup? in
                guard let area = HiddenArea(rawValue: one.area), Saved.isSize(one.small), one.count >= 0 else { isSound = false; return nil }
                return HiddenGroup(area: area, items: one.items.map { node($0, 0) }, smallItemsSize: one.small, smallItemsCount: one.count)
            }
            guard isSound else { return nil }
            return SavedScan(date: date, isLimited: limited, total: total, free: free, clean: clean, bloat: BloatReport(apps: apps, leftovers: left, background: back), hidden: HiddenReport(groups: groups, unreadable: unreadable, skipped: skipped))
        }
    }
}
