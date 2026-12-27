import Foundation

public enum HiddenArea: String, CaseIterable, Sendable, Identifiable {
    case library = "Your Library folder"
    case home = "Hidden items in your home folder"
    case nested = "Hidden inside your other folders"
    case system = "Hidden system locations"
    public var id: String { rawValue }
}

public struct HiddenGroup: Identifiable, Sendable {
    public let area: HiddenArea
    public let items: [HiddenNode]
    /// Many tiny files with the same name, such as .DS_Store.
    public let smallItemsSize: Int64
    public let smallItemsCount: Int
    public var id: String { area.id }
    public var size: Int64 { items.reduce(0) { $0 + $1.size } + smallItemsSize }
}

public struct HiddenReport: Sendable {
    public var groups: [HiddenGroup]
    public var unreadable: [String]
    public var skipped: [String]
    public var total: Int64 { groups.reduce(0) { $0 + $1.size } }
}

public enum HiddenScanner {
    public static func scan(
        home: String = NSHomeDirectory(), includeSystem: Bool = true, access: ScanAccess,
        progress: @escaping @Sendable (String, Int64) -> Void = { _, _ in }
    ) async -> HiddenReport {
        let library = home + "/Library"
        async let libraryWalk = Task.detachedInheritingCancellation {
            DiskWalker.findHidden(in: library, rootIsHidden: true, access: access, progress: progress)
        }
        async let homeWalk = Task.detachedInheritingCancellation {
            DiskWalker.findHidden(in: home, excluding: [library], access: access, progress: progress)
        }
        async let systemWalk = Task.detachedInheritingCancellation {
            includeSystem ? scanSystem(access: access, progress: progress) : WalkResult()
        }
        let (lib, own, system) = await (libraryWalk, homeWalk, systemWalk)

        let top = own.hidden.filter { ($0.path as NSString).deletingLastPathComponent == home }
        let nested = own.hidden.filter { ($0.path as NSString).deletingLastPathComponent != home }
        return HiddenReport(
            groups: [
                group(.library, lib.hidden.flatMap { flattenRoot($0) }, remainderOf: lib.hidden.first),
                group(.home, top), group(.nested, nested), group(.system, system.hidden),
            ],
            unreadable: lib.unreadable + own.unreadable + system.unreadable,
            skipped: lib.skipped + own.skipped + system.skipped
        )
    }

    private static func flattenRoot(_ root: HiddenNode) -> [HiddenNode] { root.children }

    static func group(_ area: HiddenArea, _ nodes: [HiddenNode], remainderOf root: HiddenNode? = nil) -> HiddenGroup {
        let big = nodes.filter { $0.size >= 1_000_000 }.sorted { $0.size > $1.size }
        let small = nodes.filter { $0.size < 1_000_000 }
        var smallSize = small.reduce(0) { $0 + $1.size }
        var smallCount = small.reduce(0) { $0 + $1.fileCount }
        if let root {
            smallSize = root.size - big.reduce(0) { $0 + $1.size }
            smallCount = root.fileCount - big.reduce(0) { $0 + $1.fileCount }
        }
        return HiddenGroup(area: area, items: big, smallItemsSize: smallSize, smallItemsCount: smallCount)
    }

    /// Hidden folders at the top of the disk, plus swap, which lives on its own volume.
    private static func scanSystem(access: ScanAccess, progress: (String, Int64) -> Void) -> WalkResult {
        let data = "/System/Volumes/Data"
        var merged = WalkResult()
        var roots = ["/System/Volumes/VM"]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: data)) ?? [] {
            if ["Volumes", "home"].contains(name) { continue } // mount points
            let url = URL(fileURLWithPath: data + "/" + name)
            let flagged = (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden ?? false
            if name.hasPrefix(".") || flagged { roots.append(url.path) }
        }
        for root in roots where !Task.isCancelled {
            let part = DiskWalker.findHidden(in: root, rootIsHidden: true, access: access, progress: progress)
            merged.hidden += part.hidden
            merged.unreadable += part.unreadable
            merged.skipped += part.skipped
        }
        return merged
    }
}

extension Task where Failure == Never, Success: Sendable {
    /// Runs blocking work off the caller's actor while still honouring cancellation.
    static func detachedInheritingCancellation(_ work: @escaping @Sendable () -> Success) async -> Success {
        let task = Task.detached(priority: .userInitiated) { work() }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
