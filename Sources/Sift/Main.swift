import Foundation
import SiftCore
import SwiftUI

@main enum Main {
    /// Must stay synchronous: starting SwiftUI from an async main blocks the main actor for good.
    @MainActor static func main() {
        ScanAccess.disableCloudDownloads()
        if CommandLine.arguments.contains("--check-space") { SpaceWatch.run() }
        if CommandLine.arguments.contains("--report") {
            Task.detached { await printReport(); exit(0) }
            dispatchMain()
        }
        SiftApp.main()
    }

    /// `Sift --report [--limited]` prints the results instead of opening a window.
    static func printReport() async {
        let limited = CommandLine.arguments.contains("--limited")
        let access = ScanAccess(fullDiskAccess: !limited && ScanAccess.detectFullDiskAccess())
        async let bloatScan = BloatScanner.scan(access: access)
        async let hiddenScan = HiddenScanner.scan(access: access)
        let (bloat, hidden) = await (bloatScan, hiddenScan)
        print("APPS")
        for app in bloat.apps {
            print("  [\(app.verdict.title)] \(app.name)  \(bytes(app.totalSize))  \(app.reasons.joined(separator: "; "))")
        }
        print("LEFTOVERS")
        for item in bloat.leftovers { print("  \(item.bundleID)  \(bytes(item.size))") }
        print("BACKGROUND")
        for item in bloat.background { print("  \(item.isBroken ? "BROKEN " : "")\(item.label)  \(item.program ?? "-")") }
        print("CLEAN UP")
        for item in await CleanScanner.scan(access: access) {
            print("  [\(item.category.rawValue)] \(item.title)  \(bytes(item.size))\(item.openApp.map { "  (\($0) is open)" } ?? "")")
        }
        print("LANGUAGES")
        for app in await LanguageCleaner.scan(keep: LanguageCleaner.systemLanguages, access: access) {
            print("  \(app.name)  \(bytes(app.size))  \(app.status)")
        }
        print("HIDDEN  \(bytes(hidden.total))")
        for group in hidden.groups {
            print("  \(group.area.rawValue)  \(bytes(group.size))")
            for node in group.items.prefix(12) { print("    \(tidy(node.path))  \(bytes(node.size))  [\(node.size)]") }
        }
        print("SKIPPED \(hidden.skipped.count)  UNREADABLE \(hidden.unreadable.count)")
    }
}

struct SiftApp: App {
    @StateObject private var model = Model()
    /// The same numbers as in 3.3, for the places people reach most.
    private static let keys: [Page: KeyboardShortcut] = [.cleanup: .init("2"), .apps: .init("3"), .duplicates: .init("4"), .brew: .init("5"), .explorer: .init("6"), .monitor: .init("7"), .maintenance: .init("8"), .settings: .init("9")]
    var body: some Scene {
        Window("Sift", id: "main") { RootView(model: model) }.windowStyle(.hiddenTitleBar).defaultSize(width: 980, height: 680)
            .commands {
                CommandMenu("Clean") {
                    Button(model.isScanning ? "Stop Scanning" : "Scan This Mac") { model.isScanning ? model.cancel() : model.scan() }.keyboardShortcut("r")
                    Divider()
                    SweepButtons(model: model)
                    Divider()
                    Button("Free Up Space") { model.needSpace() }.disabled(model.clean == nil).keyboardShortcut("u")
                    Button("Choose What Goes") { model.setMesh() }.disabled(model.clean == nil).keyboardShortcut("e")
                    Button("Choose One at a Time") { model.startDeck() }.keyboardShortcut("d")
                    Divider()
                    Button("Low Space Warning…") { model.isSettingWarning = true }
                    Button("Is This Safe to Delete?…") { model.askAboutChoice() }.keyboardShortcut("j")
                }
                CommandGroup(before: .toolbar) {
                    Button(model.world.isPlain ? "Show the World" : "Plain View") { model.world.isPlain.toggle(); model.objectWillChange.send() }.keyboardShortcut("l").disabled(!World.canDraw)
                }
                CommandMenu("Go") {
                    Button("Find Anything…") { model.findText = ""; model.isFinding.toggle() }.keyboardShortcut("k")
                    Button("Back") { model.back() }.keyboardShortcut("[")
                    Divider()
                    Button("Home") { model.open(.overview) }.keyboardShortcut("1")
                    ForEach(Area.allCases) { area in
                        Section(area.rawValue) { ForEach(area.pages) { page in Button(page.rawValue) { model.open(page) }.keyboardShortcut(Self.keys[page]) } }
                    }
                    Divider()
                    Button("History") { model.open(.history) }.keyboardShortcut("y")
                }
            }
    }
}
