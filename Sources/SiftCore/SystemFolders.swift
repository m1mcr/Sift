import Foundation

/// Which parts of your Library belong to macOS. The labels and the removal rules both use this, so they can't disagree.
enum SystemFolders {
    /// Library folders where apps from other developers keep things. macOS uses the rest, and adds more over time,
    /// so anything not listed here is treated as belonging to macOS.
    static let appFolders: Set<String> = [
        "Application Support", "Application Scripts", "Caches", "Containers", "Group Containers", "HTTPStorages", "WebKit", "Cookies",
        "Preferences", "Saved Application State", "Logs", "LaunchAgents", "Developer", "ScreenRecordings", "Screen Savers",
        "Fonts", "Audio", "Internet Plug-Ins", "PreferencePanes", "Services", "QuickLook", "Input Methods", "ColorPickers",
        "Google", "Android", "Arduino15", "Python", "pnpm", "org.swift.swiftpm", "Frameworks",
    ]
    static let support: Set<String> = [
        "addressbook", "animoji", "app store", "appplaceholdersyncd", "callhistorydb", "callhistorytransactions", "campouiinternal",
        "categories", "clouddocs", "contactsd", "controlcenter", "crashreporter", "differentialprivacy", "diskimages", "facetime",
        "fileprovider", "homeenergyd", "icdd", "icloud", "icloudmailagent", "identityservicesd", "intelligenceflow", "knowledge",
        "locationaccessstored", "music", "networkserviceproxy", "spotlight", "stickersd", "syncservices", "tipsd", "videosubscriptionsd",
    ]
    static let logs: Set<String> = ["assistant", "baseband", "crashreporter", "discrecording.log", "fsck_hfs.log",
                                    "privacypreservingmeasurement", "siritts", "sirittsservice"]

    /// `inside` is a path below the home folder, starting with "Library".
    static func own(_ inside: [String]) -> Bool {
        guard inside.count > 1, inside[0] == "Library" else { return false }
        guard appFolders.contains(inside[1]) else { return true }
        guard inside.count > 2 else { return false }
        let name = inside[2].lowercased()
        if name.hasPrefix("com.apple.") || name.contains(".com.apple.") { return true }
        switch inside[1] {
        case "Application Support": return support.contains(name)
        case "Caches": return CleanScanner.isSystemCache(name)
        case "Logs": return logs.contains(name) || CleanScanner.isSystemCache(name)
        case "Preferences": return name.hasPrefix(".")
        default: return false
        }
    }
}
