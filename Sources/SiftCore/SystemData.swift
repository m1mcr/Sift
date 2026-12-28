import Foundation

/// What fills the disk besides your own files and apps. It is only something to read: most of it belongs to macOS.
/// It doesn't try to match the figure in System Settings, which Apple doesn't explain part by part.
public struct SystemData: Equatable, Sendable {
    public enum Keeper: Equatable, Sendable {
        /// macOS makes room here by itself.
        case macOS
        /// There is a job or a page in Sift for some of it.
        case sift
        /// Yours: counted so that the rest adds up.
        case you
    }
    public struct Part: Equatable, Sendable, Identifiable {
        public let id: String, name: String, note: String, keeper: Keeper
        /// Nil when macOS doesn't say.
        public let size: Int64?
        public init(id: String, name: String, note: String, keeper: Keeper, size: Int64?) { self.id = id; self.name = name; self.note = note; self.keeper = keeper; self.size = size }
    }
    public let parts: [Part], used: Int64
    public var explained: Int64 { Saved.sum(parts.compactMap(\.size)) }
    /// What Sift can't put a name to, such as folders only macOS may read. Never less than nothing.
    public var unexplained: Int64 { max(0, used - explained) }
    public init(parts: [Part], used: Int64) { self.parts = parts; self.used = used }

    public struct Volumes: Equatable, Sendable { public var roles: [String: Int64] = [:], used: Int64 = 0 }

    /// Reads `diskutil apfs list -plist`, and picks the container that holds `device`, such as disk3s5.
    public static func volumes(_ plist: Data, holding device: String) -> Volumes? {
        guard let all = (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any], let containers = all["Containers"] as? [[String: Any]] else { return nil }
        for container in containers {
            guard let volumes = container["Volumes"] as? [[String: Any]], volumes.contains(where: { $0["DeviceIdentifier"] as? String == device }),
                  let most = (container["CapacityCeiling"] as? NSNumber)?.int64Value, let free = (container["CapacityFree"] as? NSNumber)?.int64Value, most >= free, free >= 0 else { continue }
            var found = Volumes(used: most - free)
            for volume in volumes {
                guard let size = (volume["CapacityInUse"] as? NSNumber)?.int64Value, Saved.isSize(size) else { continue }
                found.roles[(volume["Roles"] as? [String])?.first ?? "Other", default: 0] += size
            }
            return found
        }
        return nil
    }

    /// Folders on the data volume, none inside another.
    static let folders: [(id: String, name: String, note: String, keeper: Keeper, paths: [String])] = [
        ("temporary", "Temporary files", "Working files of macOS and open apps. Restarting clears much of it.", .macOS, ["/private/var/folders", "/private/var/tmp"]),
        ("logs", "System logs", "What macOS writes down to find faults. Maintenance can clear some of it.", .sift, ["/private/var/db/diagnostics", "/private/var/db/uuidtext", "/private/var/log", "/Library/Logs"]),
        ("updates", "Update downloads", "Updates macOS has fetched. It removes them once they are installed.", .macOS, ["/Library/Updates", "/private/var/db/softwareupdate", "/macOS Install Data"]),
        ("assets", "Voices, languages and models", "Extras macOS downloads for Siri, dictation, translation and Apple Intelligence.", .macOS, ["/System/Library/AssetsV2"]),
        ("shared", "Shared by all apps", "Caches, sounds, printers and support files in the main Library folder.", .macOS, ["/Library/Caches", "/Library/Application Support", "/Library/Audio", "/Library/Printers", "/Library/Developer", "/Library/Frameworks"]),
        ("tools", "Command-line tools", "Homebrew and other tools added for all accounts.", .sift, ["/opt", "/usr/local"]),
        ("apps", "Your apps", "Everything in Applications.", .you, ["/Applications"]),
        ("people", "Home folders", "Your files, and the data apps keep for you. Look and Clear go through these.", .you, ["/Users"]),
    ]

    /// Going through every folder takes a while, so `leaving` can skip some when timing it.
    public static func read(access: ScanAccess, leaving skipped: Set<String> = [], progress: @escaping @Sendable (String) -> Void = { _ in }) async -> SystemData? {
        var info = statfs()
        guard statfs("/System/Volumes/Data", &info) == 0 else { return nil }
        let device = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }.replacingOccurrences(of: "/dev/", with: "")
        async let listing = Command.run("/usr/sbin/diskutil", ["apfs", "list", "-plist"])
        async let copies = Command.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"])
        let sizes = await withTaskGroup(of: (String, Int64).self) { group in
            for folder in folders where !skipped.contains(folder.id) {
                group.addTask(priority: .utility) { let size = Saved.sum(folder.paths.map { FileManager.default.fileExists(atPath: $0) ? DiskWalker.size(of: $0, access: access) : 0 }); progress(folder.name); return (folder.id, size) }
            }
            return await group.reduce(into: [String: Int64]()) { $0[$1.0] = $1.1 }
        }
        guard let volumes = Self.volumes(Data(await listing.output.utf8), holding: device), !Task.isCancelled else { return nil }
        return make(volumes, sizes, snapshots: snapshots(await copies.output))
    }

    static func snapshots(_ text: String) -> Int { text.split(separator: "\n").filter { $0.hasPrefix("com.apple.TimeMachine.") }.count }

    static func make(_ volumes: Volumes, _ sizes: [String: Int64], snapshots: Int) -> SystemData {
        func volume(_ role: String, _ id: String, _ name: String, _ note: String) -> Part? { volumes.roles[role].map { Part(id: id, name: name, note: note, keeper: .macOS, size: $0) } }
        var parts = [volume("System", "macos", "macOS itself", "The system, sealed so that nothing can change it."),
                     volume("VM", "swap", "Memory on disk", "Swap and the sleep image. It grows when memory is tight, and shrinks after a restart."),
                     volume("Preboot", "preboot", "Startup files", "What your Mac needs to start, and to prepare updates."),
                     volume("Recovery", "recovery", "Recovery", "For repairing or reinstalling macOS."),
                     volume("Update", "update", "Update workspace", "Used while an update is being installed.")].compactMap { $0 }
        parts += folders.map { Part(id: $0.id, name: $0.name, note: $0.note, keeper: $0.keeper, size: sizes[$0.id] ?? 0) }
        if snapshots > 0 {
            parts.append(Part(id: "snapshots", name: snapshots == 1 ? "1 Time Machine snapshot" : "\(snapshots) Time Machine snapshots", note: "Copies kept on this disk until your backup drive is connected. macOS removes them when space runs low, and doesn't say how much they use.", keeper: .sift, size: nil))
        }
        // The ones without a size come last, and nothing that is empty is worth a line.
        return SystemData(parts: parts.filter { $0.size != 0 }.sorted { ($0.size ?? -1, $1.id) > ($1.size ?? -1, $0.id) }, used: volumes.used)
    }
}
