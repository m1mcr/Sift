import Foundation

/// Files in iCloud Drive that also take up room on this Mac. Letting go of the copy here leaves the file in iCloud, where opening it downloads it again.
/// This never deletes: the only call it makes is Apple's own for giving up a local copy, and only when macOS says the file is safely uploaded.
public enum CloudCopies {
    /// What macOS says about one file. Anything it doesn't say counts against it.
    public struct Facts: Equatable, Sendable {
        public var isPlainFile = false, isInCloud = false, isUploaded = false, isUploading = true, isCurrent = false, isDownloading = true, hasConflict = true, hasError = true, isKeptOut = true
        public var size: Int64 = 0, changed: Date?
        public init() {}
    }
    public struct Found: Identifiable, Equatable, Sendable {
        public let path: String, size: Int64, changed: Date, opened: Date?
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
        public init(path: String, size: Int64, changed: Date, opened: Date?) { self.path = path; self.size = size; self.changed = changed; self.opened = opened }
    }
    public struct Outcome: Sendable { public var freed: [Found] = [], stayed: [(file: Found, reason: String)] = []; public init() {} }

    /// Why the copy here has to stay, or nil.
    public static func refusal(_ facts: Facts) -> String? {
        if !facts.isPlainFile { return "It isn't an ordinary file" }
        if !facts.isInCloud { return "It isn't in iCloud" }
        if facts.isKeptOut { return "It is kept out of iCloud" }
        if facts.hasConflict { return "iCloud has two versions of it" }
        if facts.hasError { return "iCloud reports a problem with it" }
        if facts.isUploading || !facts.isUploaded { return "It hasn't finished uploading" }
        if facts.isDownloading || !facts.isCurrent { return "It isn't the latest version" }
        if facts.size <= 0 || facts.changed == nil { return "It takes no room here" }
        return nil
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .linkCountKey, .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey, .ubiquitousItemUploadingErrorKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey, .ubiquitousItemDownloadingErrorKey, .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemIsExcludedFromSyncKey, .totalFileAllocatedSizeKey, .contentModificationDateKey, .contentAccessDateKey]

    public static func facts(_ path: String) -> Facts {
        // A new URL each time, because one remembers what it was told before.
        var facts = Facts()
        guard let now = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys) else { return facts }
        facts.isPlainFile = now.isRegularFile == true && now.isSymbolicLink == false && now.isPackage != true && now.linkCount == 1
        facts.isInCloud = now.isUbiquitousItem == true
        facts.isUploaded = now.ubiquitousItemIsUploaded == true; facts.isUploading = now.ubiquitousItemIsUploading != false
        facts.isCurrent = now.ubiquitousItemDownloadingStatus == .current; facts.isDownloading = now.ubiquitousItemIsDownloading != false
        facts.hasConflict = now.ubiquitousItemHasUnresolvedConflicts != false
        facts.hasError = now.ubiquitousItemUploadingError != nil || now.ubiquitousItemDownloadingError != nil
        facts.isKeptOut = now.ubiquitousItemIsExcludedFromSync == true
        facts.size = Int64(now.totalFileAllocatedSize ?? 0); facts.changed = now.contentModificationDate
        return facts
    }

    /// iCloud Drive, and Desktop and Documents where they are part of it. Apps' own iCloud folders are left out.
    public static func roots(home: String = NSHomeDirectory()) -> [String] { ["/Library/Mobile Documents/com~apple~CloudDocs", "/Desktop", "/Documents"].map { home + $0 } }
    static func isInside(_ path: String, _ roots: [String]) -> Bool {
        guard !path.split(separator: "/").contains("..") else { return false }
        // Links on the way there are followed first, so a folder that points elsewhere doesn't count.
        let real = ((path as NSString).deletingLastPathComponent as NSString).resolvingSymlinksInPath + "/"
        return roots.contains { real.hasPrefix(($0 as NSString).resolvingSymlinksInPath + "/") }
    }

    /// The largest files that could give up their copy here. It only looks, and never downloads.
    public static func find(access: ScanAccess, home: String = NSHomeDirectory(), least: Int64 = 5_000_000, limit: Int = 400, facts: (String) -> Facts = CloudCopies.facts) -> [Found] {
        var found: [Found] = [], seen = Set<String>()
        for root in roots(home: home) where !access.skips(root) && !access.skips(home + "/Library/Mobile Documents") {
            guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .contentAccessDateKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walk {
                if Task.isCancelled { return [] }
                guard let quick = try? url.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .contentAccessDateKey]), quick.isRegularFile == true, Int64(quick.totalFileAllocatedSize ?? 0) >= least else { continue }
                let now = facts(url.path)
                guard refusal(now) == nil, let changed = now.changed, seen.insert((url.path as NSString).resolvingSymlinksInPath).inserted else { continue }
                found.append(Found(path: url.path, size: now.size, changed: changed, opened: quick.contentAccessDate))
            }
        }
        return Array(found.sorted { $0.size != $1.size ? $0.size > $1.size : $0.path < $1.path }.prefix(limit))
    }

    /// Asks everything again for each file, right before letting go of its copy.
    public static func letGo(_ files: [Found], home: String = NSHomeDirectory(), facts: (String) -> Facts = CloudCopies.facts,
                             evict: (URL) throws -> Void = { try FileManager.default.evictUbiquitousItem(at: $0) }) -> Outcome {
        var outcome = Outcome()
        for file in files {
            if Task.isCancelled { outcome.stayed.append((file, "Stopped")); continue }
            let now = facts(file.path)
            let reason = !isInside(file.path, roots(home: home)) ? "It isn't in iCloud Drive" : refusal(now) ?? (now.changed != file.changed ? "It changed since you looked" : nil)
            if let reason { outcome.stayed.append((file, reason)); continue }
            do { try evict(URL(fileURLWithPath: file.path)); outcome.freed.append(file) } catch { outcome.stayed.append((file, error.localizedDescription)) }
        }
        return outcome
    }
}
