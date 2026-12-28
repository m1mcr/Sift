import Foundation

// Made-up results for measuring. Copied into the test copy's SiftCore only.
extension AppFinding {
    public init(madeUp name: String, size: Int64) {
        self.init(name: name, bundleID: "test." + name, version: nil, path: "/Applications/\(name).app")
        appSize = size; support = [RemovalItem(path: NSHomeDirectory() + "/Library/Application Support/\(name)", size: size / 4)]
    }
}
extension BloatReport { public init(madeUp apps: [AppFinding]) { self.init(apps: apps, leftovers: [], background: []) } }
extension CleanItem {
    public init(madeUp title: String, _ category: CleanCategory, size: Int64) {
        self.init(title: title, category: category, parts: [RemovalItem(path: NSHomeDirectory() + "/Library/Caches/" + title, size: size)], openApp: nil, owner: "", isOld: false)
    }
}
extension HiddenReport {
    public init(madeUp items: [(String, Int64)]) {
        let nodes = items.map { name, size in let node = HiddenNode(path: NSHomeDirectory() + "/Library/" + name, isDirectory: true); node.size = size; return node }
        self.init(groups: [HiddenGroup(area: .library, items: nodes, smallItemsSize: 0, smallItemsCount: 0)], unreadable: [], skipped: [])
    }
}
