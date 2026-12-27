import Foundation

/// How sensitive something is, in the words shown beside it.
public enum Advice: String, CaseIterable, Sendable {
    case rebuildable = "Safe to remove"
    case app = "App"
    case appData = "App data"
    case personal = "Your files"
    case system = "macOS"
    public var meaning: String {
        switch self {
        case .rebuildable: "Temporary. It is made or downloaded again when needed."
        case .app: "An app, or part of one."
        case .appData: "Settings, sign-ins or files an app saved. Removing it can reset the app."
        case .personal: "Yours, and nothing will recreate it."
        case .system: "Used by macOS or an Apple app. Leave it alone."
        }
    }
}

/// Plain-language notes about what a file or folder is.
public enum Explanations {
    static let dataVolume = "/System/Volumes/Data"

    public static func describe(_ original: String, home: String = NSHomeDirectory()) -> (text: String, advice: Advice) {
        if let exact = known[original] { return exact }
        let path = original.hasPrefix(dataVolume + "/") ? String(original.dropFirst(dataVolume.count)) : original
        let parts = path.split(separator: "/").map(String.init)
        if path == home { return ("Your home folder.", .personal) }
        guard path.hasPrefix(home + "/") else { return outsideHome(path, parts) }
        let inside = Array(parts.dropFirst(home.split(separator: "/").count))
        if let exact = known["~/" + inside.joined(separator: "/")] { return exact }
        if inside.contains(".git") { return ("A project's Git history. Deleting it loses that history.", .personal) }
        if let exact = Exceptions.match(inside) { return exact }
        if inside[0] == "Library" { return library(inside) }
        if inside.contains(where: { $0.hasSuffix(".app") }) { return ("An app, or part of one.", .app) }
        if inside.contains(where: { ["node_modules", ".build", ".venv"].contains($0) }) {
            return ("Build output or installed packages for a project.", .rebuildable)
        }
        if inside[0].hasPrefix(".") {
            if [".ssh", ".gnupg", ".aws", ".kube"].contains(inside[0]) { return ("Keys and sign-ins.", .personal) }
            if [".cache", ".npm"].contains(inside[0]) { return ("Cache from a command-line tool.", .rebuildable) }
            return known["~/" + inside[0]] ?? ("Settings or data for a command-line tool.", .appData)
        }
        if inside.contains(where: { part in SafetyGuard.libraries.contains { part.lowercased().hasSuffix($0) } }) {
            return ("A media library. Change it in its own app.", .personal)
        }
        if ["dmg", "pkg", "mpkg", "xip"].contains((path as NSString).pathExtension.lowercased()) { return ("An installer.", .personal) }
        return ("Your own file or folder.", .personal)
    }

    private static func outsideHome(_ path: String, _ parts: [String]) -> (String, Advice) {
        if parts.contains(where: { $0.hasSuffix(".app") }) || path == "/Applications" { return ("An app, or part of one.", .app) }
        switch parts.first {
        case "Users": return parts.count > 1 && parts[1] == "Shared" ? ("Shared between accounts on this Mac.", .personal) : ("Belongs to an account on this Mac.", .personal)
        case "Volumes": return ("On another disk.", .personal)
        case "Applications": return ("Inside your Applications folder.", .app)
        case "opt": return ("Command-line software such as Homebrew.", .appData)
        case "usr" where parts.count > 1 && parts[1] == "local": return ("Command-line software.", .appData)
        case "Library": return ("Shared by macOS and apps for every account.", .system)
        default: return ("Part of macOS, or managed by it.", .system)
        }
    }

    private static func library(_ inside: [String]) -> (String, Advice) {
        guard inside.count > 1 else { return ("Where macOS and apps keep your settings and data.", .system) }
        let folder = inside[1]
        if ["Mail", "Messages", "Photos", "CloudStorage", "Mobile Documents", "Safari", "Calendars", "Contacts", "Reminders"].contains(folder) {
            return known["~/Library/" + folder] ?? ("Personal data kept by an Apple app.", .personal)
        }
        if folder == "Keychains" { return ("Your saved passwords and keys.", .system) }
        if SafetyGuard.protectedLibrary.contains(folder) { return ("Used by macOS.", .system) }
        if folder == "Application Support", inside.count > 2, SafetyGuard.protectedSupport.contains(inside[2]) {
            return inside[2] == "MobileSync" ? ("Backups of your iPhone or iPad.", .personal) : ("Personal or system data.", .system)
        }
        if SystemFolders.own(inside) { return ("Belongs to macOS or an Apple app.", .system) }
        if folder == "Caches" { return ("Cache for one app. It is recreated when needed.", .rebuildable) }
        if folder == "Logs" { return ("Log files kept for troubleshooting.", .rebuildable) }
        if inside.contains("DerivedData") { return ("Xcode build output.", .rebuildable) }
        if ["Application Support", "Containers", "Group Containers"].contains(folder),
           inside.dropFirst(3).contains(where: { $0 == "Caches" || CleanScanner.electronCaches.contains($0) }) {
            return ("Cache for one app. It is recreated when needed.", .rebuildable)
        }
        switch folder {
        case "Preferences": return ("An app's settings.", .appData)
        case "LaunchAgents": return ("Starts a program automatically.", .appData)
        case "WebKit", "HTTPStorages", "Cookies": return ("Website data and sign-ins.", .appData)
        case "ScreenRecordings": return ("A screen recording.", .personal)
        case "Developer": return ("Developer tools, simulators or archives.", .appData)
        default: return ("Data saved by an app.", .appData)
        }
    }

    private static let known: [String: (text: String, advice: Advice)] = [
        "~/Library/Application Support": ("Where apps keep their data. Look inside for the big ones.", .appData),
        "~/Library/Caches": ("Temporary copies that apps rebuild when needed.", .rebuildable),
        "~/Library/Containers": ("Private storage for sandboxed apps, including documents and downloads.", .appData),
        "~/Library/Group Containers": ("Storage shared between apps from one developer.", .appData),
        "~/Library/Developer": ("Developer tools, simulators and build output.", .appData),
        "~/Library/Logs": ("App log files.", .rebuildable),
        "~/Library/Mail": ("Your downloaded email.", .personal),
        "~/Library/Messages": ("Your message history and attachments.", .personal),
        "~/Library/Mobile Documents": ("Local copies of iCloud Drive files.", .personal),
        "~/Library/CloudStorage": ("Local copies of OneDrive, Google Drive and similar files.", .personal),
        "~/Library/Metadata": ("Spotlight and system indexes.", .system),
        "~/.Trash": ("Files in the Trash. They still use space until you empty it.", .personal),
        "~/.npm": ("Downloaded npm packages.", .rebuildable),
        "~/.cache": ("Caches from command-line tools.", .rebuildable),
        "~/.android": ("Android tools, sometimes with large emulator images.", .appData),
        "~/.claude": ("Claude Code settings, sessions and history.", .appData),
        "~/.codex": ("Codex settings, sessions and history.", .appData),
        "~/.config": ("Settings for command-line tools.", .appData),
        "~/.local": ("Programs and data installed by command-line tools.", .appData),
        "~/.swiftpm": ("Swift package settings and caches.", .appData),
        "/System/Volumes/VM": ("Swap and sleep files. macOS manages these, and a restart usually shrinks them.", .system),
        "/System/Volumes/Data/private": ("System logs, databases and temporary files.", .system),
        "/System/Volumes/Data/opt": ("Command-line software such as Homebrew.", .appData),
        "/System/Volumes/Data/usr": ("Command-line software in /usr/local.", .appData),
        "/System/Volumes/Data/.Spotlight-V100": ("The Spotlight search index.", .system),
        "/System/Volumes/Data/.fseventsd": ("A log of file changes used by Time Machine and others.", .system),
        "/System/Volumes/Data/.DocumentRevisions-V100": ("Saved versions of your documents.", .system),
    ]
}
