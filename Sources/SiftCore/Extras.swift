import Darwin
import Foundation
import ImageIO

/// macOS protections that aren't ordinary settings. Changing one always asks for your password.
public enum Protection: String, CaseIterable, Identifiable, Sendable {
    case firewall, stealth, blockAll, gatekeeper
    public var id: String { rawValue }
    static let wall = "/usr/libexec/ApplicationFirewall/socketfilterfw"

    public var title: String {
        switch self {
        case .firewall: "Firewall"
        case .stealth: "Stealth mode"
        case .blockAll: "Block all incoming connections"
        case .gatekeeper: "Check that apps come from known developers (Gatekeeper)"
        }
    }
    public var detail: String {
        switch self {
        case .firewall: "Asks before apps accept connections from the network."
        case .stealth: "Your Mac doesn't answer when other devices look for it."
        case .blockAll: "Also stops AirPlay, file sharing and screen sharing to this Mac. Needs the firewall on."
        case .gatekeeper: "macOS checks new apps before they open."
        }
    }
    /// What turning it off exposes. Nil when off is macOS's normal state.
    public var warning: String? {
        switch self {
        case .firewall: "Apps on this Mac will be able to accept connections from the network without you being asked. This matters most on public Wi-Fi."
        case .gatekeeper: "Apps from anyone will be able to open without macOS checking them first, including harmful ones. macOS will also ask you to confirm this in Privacy & Security."
        case .stealth, .blockAll: nil
        }
    }

    func script(_ on: Bool) -> String {
        switch self {
        case .firewall: Self.wall + " --setglobalstate " + (on ? "on" : "off")
        case .stealth: Self.wall + " --setstealthmode " + (on ? "on" : "off")
        case .blockAll: Self.wall + " --setblockall " + (on ? "on" : "off")
        case .gatekeeper: "/usr/sbin/spctl " + (on ? "--global-enable" : "--global-disable")
        }
    }

    /// Nil when macOS's answer isn't understood, rather than a guess.
    static func parse(_ answer: String) -> Bool? {
        let text = answer.lowercased()
        if ["disabled", "is off", "mode off"].contains(where: text.contains) { return false }
        return ["enabled", "is on", "mode on", "state = 2"].contains(where: text.contains) ? true : nil
    }
    public func isOn() async -> Bool? {
        let result = switch self {
        case .firewall: await Command.run(Self.wall, ["--getglobalstate"])
        case .stealth: await Command.run(Self.wall, ["--getstealthmode"])
        case .blockAll: await Command.run(Self.wall, ["--getblockall"])
        case .gatekeeper: await Command.run("/usr/sbin/spctl", ["--status"])
        }
        return Self.parse(result.output + result.errors)
    }
    public static func read() async -> [Protection: Bool] {
        var found: [Protection: Bool] = [:]
        for item in allCases { found[item] = await item.isOn() }
        return found
    }
    /// Returns a problem, or nil. The answer is read back, because these tools can fail quietly.
    public func set(_ on: Bool) async -> String? {
        let name = self == .gatekeeper ? "app checks" : title.lowercased()
        if let problem = await Command.admin(script(on), reason: "turn \(name) \(on ? "on" : "off")").problem { return problem }
        if await isOn() == on { return nil }
        return self == .gatekeeper && !on ? "macOS wants you to confirm this. Open Privacy & Security in System Settings, scroll to Security, and choose Anywhere." : "macOS didn't accept the change."
    }
}

/// From <membership.h>, which Swift doesn't include.
@_silgen_name("mbr_uid_to_uuid") private func mbr_uid_to_uuid(_ uid: uid_t, _ uuid: UnsafeMutablePointer<UInt8>) -> Int32

/// The picture behind the login window. macOS keeps one per account in a folder only an administrator can change.
public enum LoginPicture {
    static let store = NSHomeDirectory() + "/Library/Application Support/Sift/"
    static var original: String { store + "Login picture before.png" }

    static func path() -> String? {
        var id = uuid_t(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        guard withUnsafeMutablePointer(to: &id, { $0.withMemoryRebound(to: UInt8.self, capacity: 16) { mbr_uid_to_uuid(getuid(), $0) } }) == 0 else { return nil }
        let folder = "/private/var/db/Wallpapers/" + UUID(uuid: id).uuidString
        return FileManager.default.fileExists(atPath: folder) ? folder + "/Wallpaper.png" : nil
    }
    public static var isAvailable: Bool { path() != nil }
    /// Sift locks its picture so macOS doesn't replace it, which also shows whether one is set.
    public static func isChanged() -> Bool {
        var info = stat()
        return path().map { lstat($0, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0 } ?? false
    }

    /// A PNG no larger than a 5K screen, since macOS reads only that kind here.
    static func convert(_ source: String, to target: String) -> Bool {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 5120, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let file = CGImageSourceCreateWithURL(URL(fileURLWithPath: source) as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(file, 0, options),
              let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: target) as CFURL, "public.png" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out)
    }
    static func setScript(_ source: String, _ target: String) -> String {
        let to = Command.quoted(target)
        return "/usr/bin/chflags nouchg \(to) 2>/dev/null; /bin/cp \(Command.quoted(source)) \(to) && /bin/chmod 644 \(to) && /usr/bin/chflags uchg \(to)"
    }
    static func restoreScript(_ original: String?, _ target: String) -> String {
        let to = Command.quoted(target)
        // Without a saved copy, removing the picture makes macOS draw it again from your wallpaper.
        return "/usr/bin/chflags nouchg \(to) && " + (original.map { "/bin/cp \(Command.quoted($0)) \(to) && /bin/chmod 644 \(to)" } ?? "/bin/rm -f \(to)")
    }

    public static func set(_ source: String) async -> String? {
        guard let target = path() else { return "macOS hasn't made a login picture for your account yet. Change your wallpaper once, then try again." }
        let files = FileManager.default
        try? files.createDirectory(atPath: store, withIntermediateDirectories: true)
        if !isChanged(), files.fileExists(atPath: target) {
            try? files.removeItem(atPath: original)
            do { try files.copyItem(atPath: target, toPath: original) } catch { return "Sift couldn't save the current picture, so nothing changed." }
        }
        let ready = store + "Login picture.png"
        guard convert(source, to: ready) else { return "That file isn't a picture Sift can read." }
        return await Command.admin(setScript(ready, target), reason: "change the login screen picture").problem
    }
    public static func restore() async -> String? {
        guard let target = path(), isChanged() else { return nil }
        let saved = FileManager.default.fileExists(atPath: original) ? original : nil
        return await Command.admin(restoreScript(saved, target), reason: "put back the login screen picture").problem
    }
}

/// Hiding a whole disk from Finder. Your startup disk can't carry the mark, because macOS seals it.
public enum Disks {
    public struct Item: Identifiable, Sendable { public let path: String, name: String, isHidden: Bool; public var id: String { path } }

    public static func list() -> [Item] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey, .volumeIsReadOnlyKey], options: []) ?? []
        return urls.compactMap { url in
            var info = stat()
            // Recovery is macOS's own.
            guard url.path.hasPrefix("/Volumes/"), url.path != "/Volumes/Recovery", lstat(url.path, &info) == 0,
                  let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeIsReadOnlyKey]), values.volumeIsReadOnly == false else { return nil }
            return Item(path: url.path, name: values.volumeName ?? url.lastPathComponent, isHidden: info.st_flags & UInt32(UF_HIDDEN) != 0)
        }
    }
    public static func setHidden(_ hide: Bool, _ path: String) async -> String? {
        guard list().contains(where: { $0.path == path }) else { return "That disk is no longer connected." }
        let word = hide ? "hidden" : "nohidden"
        let result = await Command.run("/usr/bin/chflags", [word, path])
        guard result.status != 0 else { return nil }
        guard result.errors.contains("not permitted") || result.errors.contains("denied") else { return result.problem }
        return await Command.admin("/usr/bin/chflags \(word) \(Command.quoted(path))", reason: "\(hide ? "hide" : "show") a disk in Finder").problem
    }
}

/// Firefox keeps history and bookmarks in one file, so this edits the file and leaves every bookmarked page in place.
public enum FirefoxHistory {
    static func databases(_ home: String) -> [String] {
        let root = home + "/Library/Application Support/Firefox/Profiles"
        return ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).map { root + "/" + $0 + "/places.sqlite" }.filter { FileManager.default.fileExists(atPath: $0) }
    }
    public static var isAvailable: Bool { !databases(NSHomeDirectory()).isEmpty }

    static func script(tables: Set<String>) -> String {
        var lines = ["BEGIN IMMEDIATE", "DELETE FROM moz_historyvisits"]
        for table in ["moz_inputhistory", "moz_places_metadata"] where tables.contains(table) { lines.append("DELETE FROM \(table)") }
        // foreign_count is how Firefox itself marks pages used by bookmarks and keywords.
        lines += ["DELETE FROM moz_places WHERE foreign_count = 0 AND id NOT IN (SELECT fk FROM moz_bookmarks WHERE fk IS NOT NULL)", "UPDATE moz_places SET visit_count = 0, last_visit_date = NULL"]
        if tables.contains("moz_annos") { lines.append("DELETE FROM moz_annos WHERE place_id NOT IN (SELECT id FROM moz_places)") }
        if tables.contains("moz_origins") { lines.append("DELETE FROM moz_origins WHERE id NOT IN (SELECT origin_id FROM moz_places WHERE origin_id IS NOT NULL)") }
        return lines.joined(separator: ";\n") + ";\nCOMMIT;\nVACUUM;"
    }

    static func clear(home: String = NSHomeDirectory(), backups: String? = nil) async -> JobResult {
        func result(_ outcome: JobResult.Outcome, _ message: String) -> JobResult { JobResult(job: .firefoxHistory, outcome: outcome, message: message) }
        if backups == nil, await CleanScanner.appOpenNow(for: "Firefox") != nil { return result(.failed, "Firefox is open, so nothing changed. Quit it, then run this again.") }
        var visits = 0, cleared = 0, problems: [String] = []
        for path in databases(home) {
            // Each profile stands alone, so trouble with one doesn't stop the next.
            switch await clear(path, backups) {
            case .success(let count): if let count { visits += count; cleared += 1 }
            case .failure(let problem): problems.append(problem.text)
            }
        }
        let done = "\(visits.formatted()) \(visits == 1 ? "visit" : "visits") forgotten. Your bookmarks are still there. A copy of the old file is in your Trash until you empty it."
        if problems.isEmpty { return cleared == 0 ? result(.nothing, "There was no history to remove.") : result(.removed, done) }
        return cleared == 0 ? result(.failed, problems.joined(separator: "\n")) : result(.partly, done + "\nAnother Firefox profile wasn't cleared. " + problems.joined(separator: "\n"))
    }

    private struct Problem: Error { let text: String }
    /// How many visits went, or nil if there was nothing to forget.
    private static func clear(_ path: String, _ backups: String?) async -> Result<Int?, Problem> {
        let tool = "/usr/bin/sqlite3", files = FileManager.default
        let counts = await Command.run(tool, ["-bail", path, "SELECT (SELECT count(*) FROM moz_historyvisits), (SELECT count(*) FROM moz_places WHERE visit_count > 0 OR last_visit_date IS NOT NULL OR (foreign_count = 0 AND id NOT IN (SELECT fk FROM moz_bookmarks WHERE fk IS NOT NULL)))"])
        let numbers = counts.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|").compactMap { Int($0) }
        guard counts.status == 0, numbers.count == 2 else { return .failure(Problem(text: "Sift couldn't read Firefox's history, so nothing changed. \(counts.problem ?? "")")) }
        if numbers == [0, 0] { return .success(nil) }
        let copy = (backups ?? NSTemporaryDirectory()) + "/Firefox history and bookmarks \(UUID().uuidString.prefix(8)).sqlite"
        if let problem = await Command.run(tool, ["-bail", path, "VACUUM INTO '" + copy.replacingOccurrences(of: "'", with: "''") + "'"]).problem { return .failure(Problem(text: "Sift couldn't save a copy first, so nothing changed. " + problem)) }
        if backups == nil {
            do { try files.trashItem(at: URL(fileURLWithPath: copy), resultingItemURL: nil) } catch { try? files.removeItem(atPath: copy); return .failure(Problem(text: "Sift couldn't put a copy in the Trash, so nothing changed.")) }
        }
        let tables = Set(await Command.run(tool, [path, "SELECT name FROM sqlite_master WHERE type = 'table'"]).output.split(separator: "\n").map(String.init))
        if let problem = await Command.run(tool, ["-bail", path, script(tables: tables)]).problem { return .failure(Problem(text: problem)) }
        return .success(numbers[0])
    }
}

public struct BluetoothDevice: Identifiable, Sendable {
    public let name: String, kind: String, battery: String?
    public var id: String { name + kind }

    public static func connected() async -> [BluetoothDevice] {
        parse(Data(await Command.run("/usr/sbin/system_profiler", ["-json", "SPBluetoothDataType"]).output.utf8))
    }
    static func parse(_ data: Data) -> [BluetoothDevice] {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: [[String: Any]]]
        let list = json?["SPBluetoothDataType"]?.first?["device_connected"] as? [[String: [String: Any]]] ?? []
        return list.flatMap { $0 }.map { name, details in
            let parts = [("", "Main"), ("Left ", "Left"), ("Right ", "Right"), ("Case ", "Case")].compactMap { label, key in (details["device_batteryLevel" + key] as? String).map { label + $0 } }
            return BluetoothDevice(name: name, kind: details["device_minorType"] as? String ?? "Device", battery: parts.isEmpty ? nil : parts.joined(separator: ", "))
        }.sorted { $0.name < $1.name }
    }
}

/// Temperature sensors in Macs with Apple chips. Apple has no public way to read them, so a missing piece just means no reading.
enum Sensors {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias Number = @convention(c) (AnyObject, Int32) -> Double
    private typealias Property = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?

    private struct Kit { let client: AnyObject, services: Services, event: Event, number: Number, property: Property }
    private nonisolated(unsafe) static let kit: Kit? = {
        guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return nil }
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let create = find("IOHIDEventSystemClientCreate", Create.self), let match = find("IOHIDEventSystemClientSetMatching", Match.self),
              let services = find("IOHIDEventSystemClientCopyServices", Services.self), let event = find("IOHIDServiceClientCopyEvent", Event.self),
              let number = find("IOHIDEventGetFloatValue", Number.self), let property = find("IOHIDServiceClientCopyProperty", Property.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        _ = match(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        return Kit(client: client, services: services, event: event, number: number, property: property)
    }()

    static func read() -> [(name: String, degrees: Double)] {
        guard let kit, let list = kit.services(kit.client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        return list.compactMap { service in
            guard let name = kit.property(service, "Product" as CFString)?.takeRetainedValue() as? String, let event = kit.event(service, 15, 0, 0)?.takeRetainedValue() else { return nil }
            return (name, kit.number(event, 15 << 16))
        }
    }
    /// The hottest sensor of each kind, leaving out ones that report nonsense.
    static func hottest(_ all: [(name: String, degrees: Double)]) -> (chip: Double?, storage: Double?, battery: Double?) {
        func top(_ words: [String]) -> Double? { all.filter { item in (5...125).contains(item.degrees) && words.contains(where: item.name.contains) }.map(\.degrees).max() }
        return (top(["tdie", "pACC", "eACC", "SOC MTR"]), top(["NAND"]), top(["battery"]))
    }
}
