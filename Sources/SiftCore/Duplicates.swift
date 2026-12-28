import CryptoKit
import Foundation

public struct DuplicateGroup: Identifiable, Sendable {
    public let id: String
    public let size: Int64
    /// The first is the suggested one to keep: a Music or TV library copy if there is one, otherwise the oldest.
    public var paths: [String]
    /// Copies the Music or TV app relies on. These can't be selected.
    public var managed: Set<String> = []
    /// Everything it is reasonable to remove in one go.
    public var extras: [String] { paths.dropFirst().filter { !managed.contains($0) } }
    public var wasted: Int64 { Self.times(size, max(paths.count - 1, 0)) }
    /// A sparse file can claim any size, so this stops at the most a number can hold instead of crashing.
    static func times(_ size: Int64, _ count: Int) -> Int64 { let (all, over) = size.multipliedReportingOverflow(by: Int64(count)); return over ? Int64.max / 4096 : min(all, Int64.max / 4096) }
    public var whole: Int64 { Self.times(size, paths.count) }
}

public enum DuplicateFinder {
    public static let defaultFolders = ["Downloads", "Desktop", "Documents", "Movies", "Music", "Pictures"]

    public static func scan(folders: [String], access: ScanAccess, minimumSize: Int64 = 1_000_000,
                            safety: SafetyGuard = SafetyGuard(),
                            progress: @escaping @Sendable (String) -> Void = { _ in }) async -> [DuplicateGroup] {
        await Task.detachedInheritingCancellation {
            struct File { let path: String; let created: Date }
            var bySize: [Int64: [File]] = [:]
            var inodes = Set<String>()
            for folder in folders where !access.skips(folder) {
                let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .creationDateKey, .isDirectoryKey]
                let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: Array(keys),
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let url = walker?.nextObject() as? URL, !Task.isCancelled {
                    var info = stat()
                    guard lstat(url.path, &info) == 0 else { continue }
                    // Cloud-only files take no space and would have to download to be compared.
                    if info.st_flags & DiskWalker.datalessFlag != 0 || url.lastPathComponent == "node_modules" { walker?.skipDescendants(); continue }
                    guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= minimumSize,
                          inodes.insert("\(info.st_dev):\(info.st_ino)").inserted else { continue }
                    bySize[Int64(info.st_size), default: []].append(
                        File(path: url.path, created: Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec))))
                }
            }
            var groups: [DuplicateGroup] = []
            for (size, files) in bySize where files.count > 1 {
                // A quick look at both ends rules out most files before reading them in full.
                for likely in Dictionary(grouping: files, by: { ends(of: $0.path, size: size) }) where likely.key != nil && likely.value.count > 1 {
                    if Task.isCancelled { return [] }
                    progress(likely.value[0].path)
                    for exact in Dictionary(grouping: likely.value, by: { hash(of: $0.path) }) {
                        guard let key = exact.key, exact.value.count > 1 else { continue }
                        let managed = Set(exact.value.map(\.path).filter(safety.isManagedMedia))
                        let paths = exact.value.sorted {
                            (managed.contains($0.path) ? 0 : 1, $0.created, $0.path) < (managed.contains($1.path) ? 0 : 1, $1.created, $1.path)
                        }.map(\.path)
                        if managed.count == paths.count { continue } // Nothing here can be removed.
                        groups.append(DuplicateGroup(id: key, size: size, paths: paths, managed: managed))
                    }
                }
            }
            return groups.sorted { $0.wasted > $1.wasted }
        }
    }

    /// Keeps a removal only if an unselected copy still exists and still has the same contents.
    public static func confirm(_ selected: Set<String>, in groups: [DuplicateGroup]) -> (safe: [RemovalItem], refused: [(path: String, reason: String)]) {
        var safe: [RemovalItem] = [], refused: [(path: String, reason: String)] = []
        for group in groups {
            let chosen = group.paths.filter(selected.contains)
            if chosen.isEmpty { continue }
            let hasCopy = group.paths.contains { !selected.contains($0) && hash(of: $0) == group.id }
            for path in chosen {
                if !hasCopy { refused.append((path, "No identical copy would be left")) }
                else if hash(of: path) != group.id { refused.append((path, "It changed since the scan")) }
                else { safe.append(RemovalItem(path: path, size: group.size)) }
            }
        }
        return (safe, refused)
    }

    private static func ends(of path: String, size: Int64) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        var hasher = SHA256()
        guard let head = try? file.read(upToCount: 65_536) else { return nil }
        hasher.update(data: head)
        if size > 131_072, (try? file.seek(toOffset: UInt64(size - 65_536))) != nil, let tail = try? file.read(upToCount: 65_536) { hasher.update(data: tail) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func hash(of path: String) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        var hasher = SHA256()
        while !Task.isCancelled {
            let more: Bool? = autoreleasepool {
                guard let chunk = try? file.read(upToCount: 4 << 20) else { return chunkEnd(file) }
                if chunk.isEmpty { return false }
                hasher.update(data: chunk)
                return true
            }
            if more == nil { return nil }
            if more == false { return hasher.finalize().map { String(format: "%02x", $0) }.joined() }
        }
        return nil
    }

    /// `read` returns nil at the end of the file and also on failure. Only the first means the hash is complete.
    private static func chunkEnd(_ file: FileHandle) -> Bool? {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, let position = try? file.offset() else { return nil }
        return position == UInt64(info.st_size) ? false : nil
    }
}
