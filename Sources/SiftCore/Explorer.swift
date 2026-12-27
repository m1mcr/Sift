import Foundation

public struct FolderEntry: Identifiable, Sendable {
    public let path: String
    public let isDirectory: Bool
    public let size: Int64
    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
}

public enum Explorer {
    /// The top of the disk that holds your files. "/" itself lists macOS as well, counting some folders twice.
    public static let disk = "/System/Volumes/Data"

    /// One name for each folder, since macOS shows the main ones both at "/" and on the data volume.
    public static func normal(_ path: String) -> String {
        if path == "/" || path.isEmpty { return disk }
        guard path.hasPrefix(disk + "/") else { return path }
        let rest = String(path.dropFirst(disk.count))
        let top = rest.split(separator: "/").first.map(String.init) ?? ""
        return ["Users", "Applications", "Library", "opt", "private"].contains(top) ? rest : path
    }

    public static func parent(of path: String) -> String? {
        path == disk ? nil : normal((path as NSString).deletingLastPathComponent)
    }

    /// The folders leading to `path`, for a clickable trail.
    public static func trail(to path: String, home: String = NSHomeDirectory()) -> [(name: String, path: String)] {
        var steps: [(String, String)] = [], current: String? = path
        while let step = current {
            if step == home { steps.append(("Home", step)); break }
            steps.append((step == disk ? "Disk" : (step as NSString).lastPathComponent, step))
            current = parent(of: step)
        }
        return steps.reversed()
    }

    /// Measures everything directly inside a folder, a few at a time, reporting each as it finishes.
    public static func entries(of folder: String, access: ScanAccess) -> AsyncStream<FolderEntry> {
        AsyncStream { stream in
            let task = Task.detached(priority: .userInitiated) {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
                await withTaskGroup(of: FolderEntry?.self) { group in
                    var waiting = names.makeIterator()
                    func addNext() {
                        guard let name = waiting.next() else { return }
                        let path = folder == "/" ? "/" + name : folder + "/" + name
                        group.addTask {
                            var info = stat()
                            guard !Task.isCancelled, !access.skips(path), lstat(path, &info) == 0 else { return nil }
                            let isDirectory = info.st_mode & S_IFMT == S_IFDIR
                            return FolderEntry(path: path, isDirectory: isDirectory,
                                               size: isDirectory ? DiskWalker.size(of: path, access: access) : Int64(info.st_blocks) * 512)
                        }
                    }
                    for _ in 0..<4 { addNext() }
                    while let entry = await group.next() {
                        if let entry { stream.yield(entry) }
                        addNext()
                    }
                }
                stream.finish()
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }
}
