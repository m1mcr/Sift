import AppKit
import Foundation
import Security

/// The one kind of Apple app that may go besides the optional ones: a downloaded "Install macOS" app.
/// Everything here has to hold, and anything unclear means no.
public enum MacInstaller {
    /// com.apple.InstallAssistant. and one plain word, as in com.apple.InstallAssistant.macOSSonoma.
    static func isFamily(_ id: String) -> Bool {
        let start = "com.apple.InstallAssistant."
        let name = id.dropFirst(start.count)
        return id.hasPrefix(start) && !name.isEmpty && name.count <= 40 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// What the rule needs to know about the Mac, so that checks can stand in for it.
    struct Surroundings {
        var isApples: (_ path: String, _ id: String, _ isThorough: Bool) -> Bool = MacInstaller.isApples
        var programs: () -> [String] = MacInstaller.programs
        var isUpdatePending: () -> Bool = { ["/macOS Install Data", "/System/Volumes/Data/macOS Install Data"].contains { FileManager.default.fileExists(atPath: $0) } }
    }

    /// Why this installer must stay, or nil. `isThorough` also checks every file inside it, which takes a while.
    static func refusal(_ path: String, id: String, isThorough: Bool, in mac: Surroundings = Surroundings()) -> String? {
        let name = (path as NSString).lastPathComponent
        guard isFamily(id), name.hasPrefix("Install "), name.hasSuffix(".app") else { return "It is part of macOS" }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return "It is part of macOS" }
        // The installer runs from inside its own folder, and hands over to a helper that macOS starts.
        if mac.programs().contains(where: { $0.hasPrefix(path + "/") || ["osinstallersetupd", "startosinstall"].contains(($0 as NSString).lastPathComponent) }) { return "macOS is using it to install" }
        if mac.isUpdatePending() { return "An update is waiting to finish. Restart your Mac first" }
        guard mac.isApples(path, id, isThorough) else { return "Its signature isn't Apple's, or it was changed" }
        return nil
    }

    /// Signed by Apple itself, under exactly this name, and not altered since.
    static func isApples(_ path: String, _ id: String, _ isThorough: Bool) -> Bool {
        guard !id.contains("\""), !id.contains("\\") else { return false }
        var code: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple and identifier \"\(id)\"" as CFString, [], &rule) == errSecSuccess, let rule else { return false }
        let flags = isThorough ? kSecCSStrictValidate | kSecCSCheckAllArchitectures : kSecCSDoNotValidateResources
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), rule) == errSecSuccess
    }

    /// Where every running program is, as far as macOS tells.
    static func programs() -> [String] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var ids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        var name = [CChar](repeating: 0, count: 4096)
        return ids.prefix(max(0, Int(found))).compactMap { proc_pidpath($0, &name, 4096) > 0 ? String(cString: name) : nil }
    }

    public struct Found: Identifiable, Equatable, Sendable {
        public let path: String, name: String, size: Int64
        /// Why it has to stay, or nil when it may go to the review.
        public let refusal: String?
        public var id: String { path }
        public init(path: String, name: String, size: Int64, refusal: String?) { self.path = path; self.name = name; self.size = size; self.refusal = refusal }
    }
    public static func look(access: ScanAccess, home: String = NSHomeDirectory()) -> [Found] {
        let safety = SafetyGuard(home: home)
        return find(home: home).map { Found(path: $0, name: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension, size: DiskWalker.size(of: $0, access: access), refusal: safety.refusal($0)) }
    }

    /// The installers in the Applications folders, whether or not they may go.
    public static func find(home: String = NSHomeDirectory()) -> [String] {
        BloatScanner.findApps(home: home).filter { NSDictionary(contentsOfFile: $0 + "/Contents/Info.plist").flatMap { $0["CFBundleIdentifier"] as? String }.map(isFamily) ?? false }
    }
}
