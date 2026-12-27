import Foundation
import SiftCore
import SwiftUI

@main enum Main {
    /// Must stay synchronous: starting SwiftUI from an async main blocks the main actor for good.
    @MainActor static func main() {
        ScanAccess.disableCloudDownloads()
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
    var body: some Scene {
        Window("Sift", id: "main") { RootView(model: model) }.defaultSize(width: 980, height: 680)
            .commands {
                CommandMenu("Clean") {
                    Button(model.isScanning ? "Stop Scanning" : "Scan This Mac") { model.isScanning ? model.cancel() : model.scan() }.keyboardShortcut("r")
                    Divider()
                    SweepButtons(model: model)
                }
                CommandMenu("Go") {
                    ForEach(Array(Place.allCases.enumerated()), id: \.element) { index, place in
                        if index < 9 { Button(place.rawValue) { model.place = place }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)"))) }
                        else { Button(place.rawValue) { model.place = place } }
                    }
                }
            }
    }
}
