import CryptoKit
import Foundation

public enum FileTools {
    public struct Checksums: Sendable { public let sha256, sha1, md5, sha512: String
        public var all: [(String, String)] { [("SHA-256", sha256), ("SHA-512", sha512), ("SHA-1", sha1), ("MD5", md5)] }
    }

    /// Reads the file in pieces, so large ones don't fill memory.
    public static func checksums(_ path: String) throws -> Checksums {
        let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? file.close() }
        var a = SHA256(), b = Insecure.SHA1(), c = Insecure.MD5(), d = SHA512()
        while let data = try file.read(upToCount: 4 << 20), !data.isEmpty {
            try Task.checkCancellation()
            a.update(data: data); b.update(data: data); c.update(data: data); d.update(data: data)
        }
        func hex(_ digest: some Sequence<UInt8>) -> String { digest.map { String(format: "%02x", $0) }.joined() }
        return Checksums(sha256: hex(a.finalize()), sha1: hex(b.finalize()), md5: hex(c.finalize()), sha512: hex(d.finalize()))
    }

    public static func isHidden(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(UF_HIDDEN) != 0
    }

    /// Hides something from Finder, or shows it again. Its contents don't change.
    public static func setHidden(_ hide: Bool, _ path: String, home: String = NSHomeDirectory()) -> String? {
        guard (SafetyGuard.canonical(path) ?? "").hasPrefix((SafetyGuard.canonical(home) ?? home) + "/") else { return "Choose something inside your home folder." }
        var info = stat()
        guard lstat(path, &info) == 0 else { return "It no longer exists." }
        let flags = hide ? info.st_flags | UInt32(UF_HIDDEN) : info.st_flags & ~UInt32(UF_HIDDEN)
        return lchflags(path, flags) == 0 ? nil : String(cString: strerror(errno))
    }

    /// The commands a manual can be opened for never contain anything but these characters.
    public static func isManualName(_ name: String) -> Bool { name.range(of: "^[A-Za-z0-9][A-Za-z0-9._+-]*$", options: .regularExpression) != nil }

    public static func manual(_ name: String) async -> String? {
        guard isManualName(name) else { return nil }
        let result = await Command.run("/usr/bin/env", ["MANPAGER=cat", "PAGER=cat", "MANWIDTH=88", "/usr/bin/man", name])
        guard result.status == 0, !result.output.isEmpty else { return nil }
        // Manuals make bold and underline by typing over letters.
        return result.output.replacingOccurrences(of: ".\u{8}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
    }
}

public enum Finder {
    /// Uses Spotlight, which is quick but leaves out hidden and system files.
    public static func spotlight(_ text: String, contents: Bool, everywhere: Bool) async -> [String] {
        let words = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "*", with: "\\*")
        let query = "\(contents ? "kMDItemTextContent" : "kMDItemFSName") == \"*\(words)*\"cd"
        let result = await Command.run("/usr/bin/mdfind", (everywhere ? [] : ["-onlyin", NSHomeDirectory()]) + [query])
        return Array(result.output.split(separator: "\n").prefix(500).map(String.init))
    }

    /// Looks at every name in a folder, hidden ones too.
    public static func walk(_ text: String, in root: String, access: ScanAccess) -> [String] {
        guard let start = strdup(root) else { return [] }
        defer { free(start) }
        var starts: [UnsafeMutablePointer<CChar>?] = [start, nil]
        // Reading names alone, without asking about each file, is many times faster. Links aren't followed.
        guard let walk = fts_open(&starts, FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT | FTS_XDEV, nil) else { return [] }
        defer { fts_close(walk) }
        var found: [String] = []
        while let entry = fts_read(walk) {
            if Task.isCancelled || found.count >= 500 { break }
            guard Int32(entry.pointee.fts_info) != FTS_DP, entry.pointee.fts_level > 0 else { continue }
            let path = String(cString: entry.pointee.fts_path)
            // Opening a folder that lives only in the cloud could make macOS download its list.
            if access.skips(path) || path.hasSuffix("/Library/CloudStorage") || path.hasSuffix("/Library/Mobile Documents") { fts_set(walk, entry, FTS_SKIP) }
            if (path as NSString).lastPathComponent.range(of: text, options: .caseInsensitive) != nil { found.append(path) }
        }
        return found
    }
}

public struct InfoSection: Identifiable, Sendable {
    public let title: String
    public let rows: [(String, String)]
    public var id: String { title }
}

public enum SystemInfo {
    public static func read() async -> [InfoSection] {
        async let profile = Command.run("/usr/sbin/system_profiler", ["-json", "SPHardwareDataType", "SPMemoryDataType", "SPDisplaysDataType", "SPSoftwareDataType"])
        async let disk = Command.run("/usr/sbin/diskutil", ["info", "-plist", "/System/Volumes/Data"])
        async let sip = Command.run("/usr/bin/csrutil", ["status"])
        async let vault = Command.run("/usr/bin/fdesetup", ["status"])
        async let gate = Command.run("/usr/sbin/spctl", ["--status"])
        async let wall = Command.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"])
        async let memory = Command.run("/usr/bin/memory_pressure", ["-Q"])
        async let swap = Command.run("/usr/sbin/sysctl", ["-n", "vm.swapusage"])

        let json = (try? JSONSerialization.jsonObject(with: Data(await profile.output.utf8))) as? [String: [[String: Any]]] ?? [:]
        func text(_ type: String, _ key: String) -> String? { json[type]?.first?[key].map { "\($0)" } }
        func rows(_ list: [(String, String?)]) -> [(String, String)] { list.compactMap { row in row.1.map { (row.0, $0) } } }
        let cores = text("SPHardwareDataType", "number_processors").map { value -> String in
            let parts = value.replacingOccurrences(of: "proc ", with: "").split(separator: ":").compactMap { Int($0) }
            // Newer chips add a third kind of core, so only spell out the simple case.
            return parts.count >= 2 ? "\(parts[0])" + (parts.count == 4 && parts[1] == 0 ? " (\(parts[2]) performance, \(parts[3]) efficiency)" : "") : value
        }
        let screen = (json["SPDisplaysDataType"]?.first?["spdisplays_ndrvs"] as? [[String: Any]])?.first?["_spdisplays_resolution"] as? String
        let volume = (try? PropertyListSerialization.propertyList(from: Data(await disk.output.utf8), format: nil)) as? [String: Any] ?? [:]
        func size(_ key: String) -> String? { (volume[key] as? NSNumber).map { ByteCountFormatter.string(fromByteCount: $0.int64Value, countStyle: .file) } }
        let up = Int(ProcessInfo.processInfo.systemUptime)
        let xprotect = NSDictionary(contentsOfFile: "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist")?["CFBundleShortVersionString"] as? String

        let hardware = InfoSection(title: "Hardware", rows: rows([
            ("Model", text("SPHardwareDataType", "machine_name")), ("Identifier", text("SPHardwareDataType", "machine_model")), ("Chip", text("SPHardwareDataType", "chip_type")),
            ("Processor cores", cores), ("Graphics cores", text("SPDisplaysDataType", "sppci_cores")), ("Screen", screen),
            ("Firmware", text("SPHardwareDataType", "boot_rom_version")), ("Serial number", text("SPHardwareDataType", "serial_number")), ("Hardware UUID", text("SPHardwareDataType", "platform_UUID"))]))
        let used = await swap.output.split(separator: " ").map(String.init)
        let free = await memory.output.split(separator: "\n").last.map(String.init)?.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) }
        let ram = InfoSection(title: "Memory", rows: rows([
            ("Installed", text("SPHardwareDataType", "physical_memory")), ("Type", text("SPMemoryDataType", "dimm_type")), ("Maker", text("SPMemoryDataType", "dimm_manufacturer")),
            ("Available now", free), ("Swap in use", used.count > 5 ? used[5] : nil)]))
        let storage = InfoSection(title: "Disk", rows: rows([
            ("Volume", volume["VolumeName"] as? String), ("Format", volume["FilesystemUserVisibleName"] as? String), ("Size", size("TotalSize")), ("Free", size("APFSContainerFree")),
            ("Drive", volume["MediaName"] as? String), ("Health", volume["SMARTStatus"] as? String)]))
        let software = InfoSection(title: "Software", rows: rows([
            ("macOS", text("SPSoftwareDataType", "os_version")), ("Kernel", text("SPSoftwareDataType", "kernel_version")), ("Started up in", text("SPSoftwareDataType", "boot_mode") == "normal_boot" ? "Normal mode" : text("SPSoftwareDataType", "boot_mode")),
            ("Running for", "\(up / 86_400) days, \(up % 86_400 / 3600) hours")]))
        func state(_ text: String, on: String, off: String) -> String { let t = text.lowercased(); return t.contains(on) ? "On" : t.contains(off) ? "Off" : "Unknown" }
        let security = InfoSection(title: "Security", rows: rows([
            ("System Integrity Protection", state(await sip.output, on: "status: enabled", off: "status: disabled")), ("FileVault disk encryption", state(await vault.output, on: "filevault is on", off: "filevault is off")),
            ("Gatekeeper app checks", state(await gate.output + gate.errors, on: "assessments enabled", off: "assessments disabled")), ("Firewall", state(await wall.output, on: "is enabled", off: "is disabled")),
            ("Malware definitions (XProtect)", xprotect)]))
        return [security, hardware, ram, storage, software]
    }
}

/// The repeating sleep, shut down or start time that `pmset` keeps.
public enum PowerSchedule {
    public static let actions = [("Shut down", "shutdown"), ("Sleep", "sleep"), ("Restart", "restart"), ("Start up or wake", "wakeorpoweron")]
    public static let days = [("Mon", "M"), ("Tue", "T"), ("Wed", "W"), ("Thu", "R"), ("Fri", "F"), ("Sat", "S"), ("Sun", "U")]

    /// Only fixed words and digits reach the script.
    static func script(_ action: String, days chosen: Set<String>, hour: Int, minute: Int) -> String? {
        let letters = days.map(\.1).filter(chosen.contains).joined()
        guard actions.contains(where: { $0.1 == action }), !letters.isEmpty, (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return "/usr/bin/pmset repeat \(action) \(letters) " + String(format: "%02d:%02d:00", hour, minute)
    }
    public static func set(_ action: String, days: Set<String>, hour: Int, minute: Int) async -> String? {
        guard let script = script(action, days: days, hour: hour, minute: minute) else { return "Choose at least one day." }
        return await Command.admin(script, reason: "set a power schedule").problem
    }
    public static func clear() async -> String? { await Command.admin("/usr/bin/pmset repeat cancel", reason: "remove the power schedule").problem }

    public static func current() async -> String? {
        let output = await Command.run("/usr/bin/pmset", ["-g", "sched"]).output
        return parse(output)
    }
    static func parse(_ output: String) -> String? {
        guard let start = output.range(of: "Repeating power events:") else { return nil }
        let lines = output[start.upperBound...].split(separator: "\n").prefix { !$0.contains("Scheduled power events") }
        let text = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }
}
