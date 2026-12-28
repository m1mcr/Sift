import AppKit
import Foundation

/// Decides whether Sift may move something to the Trash. Every removal passes through here.
public struct SafetyGuard: Sendable {
    let home: String

    public init(home: String = NSHomeDirectory()) { self.home = Self.canonical(home) ?? home }

    /// Library folders that hold personal data, credentials or synced files.
    static let protectedLibrary: Set<String> = [
        "Keychains", "Mail", "Messages", "Calendars", "Reminders", "Contacts", "Photos", "Accounts", "CloudStorage",
        "Mobile Documents", "Safari", "Metadata", "Biome", "IdentityServices", "Passes", "Finance", "HomeKit",
        "Daemon Containers", "Sharing", "Suggestions", "Shortcuts", "com.apple.appleaccountd",
    ]
    static let protectedSupport: Set<String> = ["AddressBook", "CloudDocs", "FileProvider", "MobileSync", "CallHistoryDB", "Knowledge", "Sift"]
    static let protectedDotFolders: Set<String> = [".ssh", ".gnupg", ".aws", ".kube", ".Trash", ".config", ".claude", ".codex"]
    static let libraries = [".photoslibrary", ".musiclibrary", ".tvlibrary", ".imovielibrary", ".fcpbundle", ".logicx", ".band"]

    /// Folders the Music and TV apps manage. Removing a file here leaves a broken entry in the app.
    static let managedMedia = ["Music/Music", "Music/iTunes", "Movies/TV"]

    public func isManagedMedia(_ path: String) -> Bool {
        let real = Self.canonical(path) ?? path
        return Self.managedMedia.contains { (real + "/").lowercased().hasPrefix((home + "/" + $0 + "/").lowercased()) }
    }

    /// Resolves links in the parent folders but not in the item itself, since a link is trashed as a link.
    static func canonical(_ path: String) -> String? {
        let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        guard let real = realpath(parent, nil) else { return nil }
        defer { free(real) }
        let base = String(cString: real)
        return base == "/" ? "/" + name : base + "/" + name
    }

    /// Returns why `path` must not be removed, or nil when it is allowed.
    /// `isFinal` is for the moment before something moves, when a macOS installer is checked file by file.
    public func refusal(_ path: String, isFinal: Bool = false) -> String? {
        guard path.hasPrefix("/"), (path as NSString).standardizingPath == path || Self.canonical(path) == path,
              !path.split(separator: "/").contains(".."),
              path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || $0 == "\r" })
        else { return "The path is not valid" }
        guard let real = Self.canonical(path) else { return "It no longer exists" }
        var info = stat()
        guard lstat(real, &info) == 0 else { return "It no longer exists" }
        let isDirectory = info.st_mode & S_IFMT == S_IFDIR
        let parts = real.split(separator: "/").map(String.init)

        if parts.dropLast().contains(where: { $0.hasSuffix(".app") }) { return "Changing files inside an app can stop it opening" }
        if real.hasSuffix(".app"), real.hasPrefix("/Applications/") || real.hasPrefix(home + "/Applications/") {
            return refusalForApp(real, isFinal)
        }
        guard real.hasPrefix(home + "/") else { return "It is outside your home folder" }
        let inside = real.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        if inside.contains(".git") { return "It is part of a project's Git history" }
        if Exceptions.match(inside) != nil { return nil }
        if inside.contains(where: { part in Self.libraries.contains { part.lowercased().hasSuffix($0) } }) {
            return "It belongs to a media library"
        }
        if isManagedMedia(real) { return "It is in your Music or TV library. Remove it in that app instead" }
        if Self.protectedDotFolders.contains(inside[0]) { return "It holds settings or credentials" }
        if inside.count == 1, isDirectory || inside[0].hasPrefix(".") { return "It is a main folder or setting in your home folder" }
        if inside[0] == "Library" {
            if inside.count < 3 { return "It is a main Library folder" }
            if Self.protectedLibrary.contains(inside[1]) { return "It holds personal, synced or system data" }
            if inside[1] == "Application Support", Self.protectedSupport.contains(inside[2]) { return "It holds personal or system data" }
            if SystemFolders.own(inside) { return "It belongs to macOS" }
        }
        return nil
    }

    private func refusalForApp(_ path: String, _ isFinal: Bool) -> String? {
        guard let app = BloatScanner.readApp(path) else { return "It could not be identified" }
        if let id = app.bundleID {
            if MacInstaller.isFamily(id) { if let reason = MacInstaller.refusal(path, id: id, isThorough: isFinal) { return reason } }
            else if id.hasPrefix("com.apple."), !BloatScanner.optionalApple.contains(id) { return "It is part of macOS" }
            if id == "local.sift.Sift" { return "Sift cannot remove itself" }
        }
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.path == path }) { return "Quit it first" }
        return nil
    }
}

public struct RemovalItem: Identifiable, Hashable, Sendable {
    public let path: String
    public let size: Int64
    public var id: String { path }
    public init(path: String, size: Int64) { self.path = path; self.size = size }
}

public struct TrashRecord: Codable, Identifiable, Sendable {
    public let id: UUID
    public let original: String
    public let trashed: String
    public let size: Int64
    public let date: Date
    /// Set only when language files were taken out of an app that is still installed.
    public var languageFolders: [String]?
    public var appVersion: String?
}

public struct RemovalOutcome: Sendable {
    public var removed: [TrashRecord] = []
    public var failed: [(path: String, reason: String)] = []
}

public enum Remover {
    /// Moves items to the Trash. Nothing is deleted permanently.
    public static func trash(_ items: [RemovalItem], guardedBy safety: SafetyGuard = SafetyGuard()) -> RemovalOutcome {
        var outcome = RemovalOutcome()
        for item in withoutNested(items) {
            if let reason = safety.refusal(item.path, isFinal: true) {
                outcome.failed.append((item.path, reason))
                continue
            }
            do {
                var result: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: &result)
                outcome.removed.append(TrashRecord(id: UUID(), original: item.path, trashed: result?.path ?? "", size: item.size, date: Date()))
            } catch {
                // Some apps are installed for all users. Finder can ask for the password they need; Sift doesn't.
                let needsPassword = item.path.hasSuffix(".app") && (error as NSError).code == NSFileWriteNoPermissionError
                outcome.failed.append((item.path, needsPassword ? "macOS needs your password for this one. Drag it to the Trash in Finder" : error.localizedDescription))
            }
        }
        return outcome
    }

    /// Drops anything already covered by a selected parent folder.
    static func withoutNested(_ items: [RemovalItem]) -> [RemovalItem] {
        var kept: [RemovalItem] = []
        for item in items.sorted(by: { $0.path.count < $1.path.count })
        where !kept.contains(where: { item.path == $0.path || item.path.hasPrefix($0.path + "/") }) { kept.append(item) }
        return kept
    }

    /// Returns nil on success, or the reason it could not be restored. Never overwrites.
    public static func putBack(_ record: TrashRecord) -> String? {
        let files = FileManager.default
        guard !record.trashed.isEmpty, files.fileExists(atPath: record.trashed) else { return "It is no longer in the Trash" }
        if record.languageFolders != nil { return LanguageCleaner.putBack(record) }
        guard !files.fileExists(atPath: record.original) else { return "Something new already exists in its place" }
        do {
            try files.createDirectory(atPath: (record.original as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try files.moveItem(atPath: record.trashed, toPath: record.original)
            return nil
        } catch { return error.localizedDescription }
    }
}

public enum History {
    static var file: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Sift/history.json")
    }
    public static func load() -> [TrashRecord] {
        load(from: file)
    }
    /// Reads whatever can still be read. A damaged file is set aside first, since the next save would replace it.
    static func load(from file: URL) -> [TrashRecord] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        struct Entry: Decodable { let record: TrashRecord?; init(from decoder: Decoder) { record = try? TrashRecord(from: decoder) } }
        let entries = try? JSONDecoder().decode([Entry].self, from: data), records = (entries ?? []).compactMap(\.record)
        // A size no disk can hold would overflow the totals.
        let sound = records.filter { $0.size >= 0 && $0.size < 1 << 52 }
        if entries == nil || sound.count != entries?.count {
            let aside = file.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: file, to: aside)
        }
        return sound
    }
    public static func save(_ records: [TrashRecord]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(records.prefix(2000))).write(to: file, options: .atomic)
    }
}
