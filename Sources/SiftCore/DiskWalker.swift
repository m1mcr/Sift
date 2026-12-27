import Darwin
import Foundation

/// One hidden folder or large hidden file. Sizes are space allocated on disk, not file length.
public final class HiddenNode: Identifiable, @unchecked Sendable {
    public let path: String
    public let isDirectory: Bool
    public internal(set) var size: Int64 = 0
    public internal(set) var fileCount = 0
    public internal(set) var children: [HiddenNode] = []

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }

    init(path: String, isDirectory: Bool) {
        self.path = path
        self.isDirectory = isDirectory
    }

    /// Drops tiny children and sorts the rest, largest first.
    func finish(minimumChildSize: Int64) {
        children = children.filter { $0.size >= minimumChildSize }.sorted { $0.size > $1.size }
        children.forEach { $0.finish(minimumChildSize: minimumChildSize) }
    }
}

public struct WalkResult: Sendable {
    public var hidden: [HiddenNode] = []
    public var unreadable: [String] = []
    public var skipped: [String] = []
}

public enum DiskWalker {
    static let datalessFlag: UInt32 = 0x4000_0000 // SF_DATALESS: cloud-only, nothing on disk
    static let maxDepth = 4
    static let largeFile: Int64 = 50_000_000

    static let traceFolders = CommandLine.arguments.contains("--trace")

    private struct InodeKey: Hashable { let dev: dev_t; let ino: ino_t }

    /// Visits every entry under `root` without following symlinks or crossing volumes.
    /// `enter` returns false to skip a folder.
    private static func walk(
        _ root: String, access: ScanAccess, isCancelled: () -> Bool,
        onProblem: (String, _ skipped: Bool) -> Void,
        enter: (_ entry: UnsafeMutablePointer<FTSENT>) -> Void,
        leave: (_ entry: UnsafeMutablePointer<FTSENT>) -> Void,
        file: (_ entry: UnsafeMutablePointer<FTSENT>, _ allocated: Int64) -> Void
    ) {
        guard let cRoot = strdup(root) else { return }
        defer { free(cRoot) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cRoot, nil]
        guard let stream = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
        defer { fts_close(stream) }

        var hardLinks = Set<InodeKey>()
        var visited = 0
        // After FTS_SKIP, fts still returns the folder once more as FTS_DP. It was never entered, so ignore that.
        var ignoreNextLeave = false
        while let entry = fts_read(stream) {
            visited += 1
            if visited & 0x3FF == 0, isCancelled() { return }
            switch Int32(entry.pointee.fts_info) {
            case FTS_D:
                let stat = entry.pointee.fts_statp.pointee
                // Only folders near the top can be on the skip list, so avoid building every path.
                if entry.pointee.fts_level <= 5, !access.hasFullDiskAccess || !access.skippedPaths.isEmpty {
                    let path = String(cString: entry.pointee.fts_path)
                    if access.skips(path) {
                        onProblem(path, true)
                        fts_set(stream, entry, FTS_SKIP)
                        ignoreNextLeave = true
                        continue
                    }
                }
                if stat.st_flags & datalessFlag != 0 {
                    fts_set(stream, entry, FTS_SKIP)
                    ignoreNextLeave = true
                    continue
                }
                // Written before the folder is opened, so the last line names one that is waiting on a prompt.
                if traceFolders, entry.pointee.fts_level <= 3 {
                    FileHandle.standardError.write(Data((String(cString: entry.pointee.fts_path) + "\n").utf8))
                }
                enter(entry)
            case FTS_DP:
                if ignoreNextLeave { ignoreNextLeave = false } else { leave(entry) }
            case FTS_DNR:
                // Delivered in place of FTS_DP after a folder that could not be opened.
                onProblem(String(cString: entry.pointee.fts_path), false)
                leave(entry)
            case FTS_ERR, FTS_NS:
                onProblem(String(cString: entry.pointee.fts_path), false)
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                let stat = entry.pointee.fts_statp.pointee
                if stat.st_nlink > 1,
                   !hardLinks.insert(InodeKey(dev: stat.st_dev, ino: stat.st_ino)).inserted { continue }
                file(entry, Int64(stat.st_blocks) * 512)
            default:
                break
            }
        }
    }

    /// Total allocated size of a file or folder.
    public static func size(of path: String, access: ScanAccess) -> Int64 {
        var total: Int64 = 0
        walk(path, access: access, isCancelled: { Task.isCancelled }, onProblem: { _, _ in },
             enter: { _ in }, leave: { _ in }, file: { total += $1 })
        return total
    }

    /// Finds everything hidden under `root`: dot-names, items with the hidden flag, and all their contents.
    public static func findHidden(
        in root: String, alwaysHidden: Set<String> = [], rootIsHidden: Bool = false,
        excluding: Set<String> = [], access: ScanAccess,
        progress: (_ path: String, _ bytes: Int64) -> Void = { _, _ in }
    ) -> WalkResult {
        struct Frame { var node: HiddenNode?; var depth: Int; var ownsNode: Bool }
        var result = WalkResult()
        var stack: [Frame] = []
        var found: Int64 = 0
        var ticks = 0

        func isHidden(_ entry: UnsafeMutablePointer<FTSENT>) -> Bool {
            if entry.pointee.fts_level == 0 { return rootIsHidden }
            if entry.pointee.fts_statp.pointee.st_flags & UInt32(UF_HIDDEN) != 0 { return true }
            let start = Int(entry.pointee.fts_pathlen) - Int(entry.pointee.fts_namelen)
            if entry.pointee.fts_path[start] == 46 { return true } // "."
            return entry.pointee.fts_level == 1 && !alwaysHidden.isEmpty
                && alwaysHidden.contains(String(cString: entry.pointee.fts_path))
        }

        let combined = excluding.isEmpty ? access : access.adding(excluding)
        walk(root, access: combined, isCancelled: { Task.isCancelled }, onProblem: { path, skipped in
            if skipped {
                if !excluding.contains(path) { result.skipped.append(path) }
            } else {
                result.unreadable.append(path)
            }
        }, enter: { entry in
            let parent = stack.last
            if let node = parent?.node {
                if parent!.depth < maxDepth {
                    let child = HiddenNode(path: String(cString: entry.pointee.fts_path), isDirectory: true)
                    node.children.append(child)
                    stack.append(Frame(node: child, depth: parent!.depth + 1, ownsNode: true))
                } else {
                    stack.append(Frame(node: node, depth: parent!.depth + 1, ownsNode: false))
                }
            } else if isHidden(entry) {
                let node = HiddenNode(path: String(cString: entry.pointee.fts_path), isDirectory: true)
                result.hidden.append(node)
                stack.append(Frame(node: node, depth: 0, ownsNode: true))
            } else {
                stack.append(Frame(node: nil, depth: 0, ownsNode: false))
            }
        }, leave: { _ in
            guard let frame = stack.popLast() else { return }
            if frame.ownsNode, let node = frame.node, let parent = stack.last?.node {
                parent.size += node.size
                parent.fileCount += node.fileCount
            }
        }, file: { entry, allocated in
            ticks += 1
            if ticks & 0x7FF == 0 { progress(String(cString: entry.pointee.fts_path), found) }
            if let frame = stack.last, let node = frame.node {
                node.size += allocated
                node.fileCount += 1
                found += allocated
                if allocated >= largeFile, frame.depth < maxDepth {
                    let leaf = HiddenNode(path: String(cString: entry.pointee.fts_path), isDirectory: false)
                    leaf.size = allocated
                    leaf.fileCount = 1
                    node.children.append(leaf)
                }
            } else if isHidden(entry) {
                let leaf = HiddenNode(path: String(cString: entry.pointee.fts_path), isDirectory: false)
                leaf.size = allocated
                leaf.fileCount = 1
                result.hidden.append(leaf)
                found += allocated
            }
        })
        result.hidden.forEach { $0.finish(minimumChildSize: 1_000_000) }
        return result
    }
}

extension ScanAccess {
    private init(fullDiskAccess: Bool, skipped: Set<String>) {
        hasFullDiskAccess = fullDiskAccess
        skippedPaths = skipped
    }

    func adding(_ paths: Set<String>) -> ScanAccess {
        ScanAccess(fullDiskAccess: hasFullDiskAccess, skipped: skippedPaths.union(paths))
    }
}
