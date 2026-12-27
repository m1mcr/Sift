import AppKit
import Foundation

public struct LanguageApp: Identifiable, Sendable {
    public enum Status: Equatable, Sendable {
        case ready, wouldBreak, alreadyDamaged, needsPassword, open
        public var explanation: String {
            switch self {
            case .ready: "Tested on a copy: safe to remove"
            case .wouldBreak: "Needs its language files, so Sift leaves it alone"
            case .alreadyDamaged: "Its signature is already damaged, so Sift can't check it safely"
            case .needsPassword: "Installed for all users, so macOS protects it"
            case .open: "Quit it, then check again"
            }
        }
    }
    public let path: String
    public let bundleID: String?
    public let version: String?
    /// Language folders relative to the app.
    public let folders: [String]
    public let size: Int64
    public var status: Status
    public var id: String { path }
    public var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
}

public enum LanguageCleaner {
    static let oldNames = ["english": "en", "french": "fr", "german": "de", "italian": "it", "spanish": "es", "japanese": "ja",
                           "dutch": "nl", "portuguese": "pt", "danish": "da", "swedish": "sv", "norwegian": "nb", "finnish": "fi"]

    /// The plain language code of a folder such as "pt-BR.lproj", or nil when Sift doesn't recognise it.
    public static func code(_ folder: String) -> String? {
        guard folder.hasSuffix(".lproj") else { return nil }
        let name = String(folder.dropLast(6)).lowercased()
        if name == "base" { return nil }
        let first = oldNames[name] ?? String(name.split(whereSeparator: { "-_".contains($0) }).first ?? "")
        let normal = ["no": "nb", "iw": "he", "in": "id", "tl": "fil"][first] ?? first
        return Locale.LanguageCode.isoLanguageCodes.contains(Locale.LanguageCode(normal)) || normal == "fil" ? normal : nil
    }

    /// English plus every language set in System Settings.
    public static var systemLanguages: Set<String> {
        Set(["en"] + Locale.preferredLanguages.compactMap { code($0 + ".lproj") })
    }

    static func unwanted(in app: String, keep: Set<String>) -> [String] {
        var found: [String] = []
        let files = FileManager.default
        func look(_ relative: String) {
            let folder = relative.isEmpty ? app : app + "/" + relative
            let names = (try? files.contentsOfDirectory(atPath: folder)) ?? []
            // Only thin out a folder that still has a language to fall back on.
            let hasFallback = names.contains { code($0).map(keep.contains) ?? false }
            for name in names {
                let child = relative.isEmpty ? name : relative + "/" + name
                var info = stat()
                guard lstat(app + "/" + child, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
                if name.hasSuffix(".lproj") {
                    if hasFallback, let language = code(name), !keep.contains(language) { found.append(child) }
                } else { look(child) }
            }
        }
        look("")
        return found.sorted()
    }

    /// Checks every app, testing the removal on a temporary copy before calling an app ready.
    public static func scan(keep: Set<String>, home: String = NSHomeDirectory(), access: ScanAccess,
                            progress: @escaping @Sendable (String) -> Void = { _ in }) async -> [LanguageApp] {
        let open = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        let paths = BloatScanner.findApps(home: home)
        return await withTaskGroup(of: LanguageApp?.self) { group in
            var waiting = paths.makeIterator()
            var results: [LanguageApp] = []
            func addNext() {
                guard let path = waiting.next() else { return }
                group.addTask {
                    if Task.isCancelled { return nil }
                    return await Task.detachedInheritingCancellation { inspect(path, keep: keep, open: open, access: access, progress: progress) }
                }
            }
            for _ in 0..<4 { addNext() }
            while let result = await group.next() {
                if let result { results.append(result) }
                addNext()
            }
            return results.sorted { $0.size > $1.size }
        }
    }

    static func inspect(_ path: String, keep: Set<String>, open: Set<String>, access: ScanAccess, progress: (String) -> Void = { _ in }) -> LanguageApp? {
        guard let info = BloatScanner.readApp(path), info.bundleID?.hasPrefix("com.apple.") != true, info.bundleID != "local.sift.Sift" else { return nil }
        let folders = unwanted(in: path, keep: keep)
        guard !folders.isEmpty else { return nil }
        progress(path)
        let size = folders.reduce(Int64(0)) { $0 + DiskWalker.size(of: path + "/" + $1, access: access) }
        let status: LanguageApp.Status
        if folders.contains(where: { access_((path + "/" + $0 as NSString).deletingLastPathComponent) == false }) { status = .needsPassword }
        else if open.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) { status = .open }
        else { status = rehearse(path, folders) }
        return LanguageApp(path: path, bundleID: info.bundleID, version: info.version, folders: folders, size: size, status: status)
    }

    private static func access_(_ folder: String) -> Bool { Darwin.access(folder, W_OK) == 0 }

    /// Removes the folders from a temporary copy and checks that the copy is still validly signed.
    /// On APFS the copy shares storage with the original, so it is quick and takes almost no space.
    static func rehearse(_ app: String, _ folders: [String]) -> LanguageApp.Status {
        guard isIntact(app) else { return .alreadyDamaged }
        let files = FileManager.default
        let temporary = files.temporaryDirectory.appendingPathComponent("sift-" + UUID().uuidString).path
        defer { try? files.removeItem(atPath: temporary) }
        let copy = temporary + "/" + (app as NSString).lastPathComponent
        do {
            try files.createDirectory(atPath: temporary, withIntermediateDirectories: true)
            try files.copyItem(atPath: app, toPath: copy)
            for folder in folders { try files.removeItem(atPath: copy + "/" + folder) }
        } catch { return .wouldBreak }
        return isIntact(copy) ? .ready : .wouldBreak
    }

    static func isIntact(_ app: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--verify", "--deep", "--strict", app]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        guard (try? process.run()) != nil else { return false }
        ended.wait()
        return process.terminationStatus == 0
    }

    /// Moves the folders out of the real app, checks it, and undoes everything if the app is no longer intact.
    public static func clean(_ app: LanguageApp, home: String = NSHomeDirectory()) -> (record: TrashRecord?, problem: String?) {
        let files = FileManager.default
        guard app.status == .ready else { return (nil, app.status.explanation) }
        guard app.path.hasPrefix("/Applications/") || app.path.hasPrefix(home + "/Applications/") else { return (nil, "It is not in an Applications folder") }
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.path.hasPrefix(app.path) == true }) { return (nil, "Quit it first") }
        guard BloatScanner.readApp(app.path)?.version == app.version else { return (nil, "It was updated since the check") }

        let stage = files.temporaryDirectory.appendingPathComponent("sift-" + UUID().uuidString + "/\(app.name) languages").path
        var moved: [String] = []
        func undo() -> String? {
            for folder in moved.reversed() {
                do { try files.moveItem(atPath: stage + "/" + folder, toPath: app.path + "/" + folder) }
                catch { return "Some files could not be put back. They are in \(stage)" }
            }
            return nil
        }
        do {
            for folder in app.folders {
                let target = stage + "/" + folder
                try files.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try files.moveItem(atPath: app.path + "/" + folder, toPath: target)
                moved.append(folder)
            }
            guard isIntact(app.path) else { return (nil, undo() ?? "It needed those files, so Sift put them back") }
            var result: NSURL?
            try files.trashItem(at: URL(fileURLWithPath: stage), resultingItemURL: &result)
            try? files.removeItem(atPath: (stage as NSString).deletingLastPathComponent)
            return (TrashRecord(id: UUID(), original: app.path, trashed: result?.path ?? "", size: app.size, date: Date(),
                                languageFolders: app.folders, appVersion: app.version), nil)
        } catch {
            return (nil, undo() ?? error.localizedDescription)
        }
    }

    static func putBack(_ record: TrashRecord) -> String? {
        let files = FileManager.default
        guard files.fileExists(atPath: record.original) else { return "The app is no longer there" }
        guard BloatScanner.readApp(record.original)?.version == record.appVersion else {
            return "The app was updated, and the update already includes its own language files"
        }
        do {
            for folder in record.languageFolders ?? [] {
                let from = record.trashed + "/" + folder, to = record.original + "/" + folder
                if files.fileExists(atPath: from), !files.fileExists(atPath: to) { try files.moveItem(atPath: from, toPath: to) }
            }
            return nil
        } catch { return error.localizedDescription }
    }
}
