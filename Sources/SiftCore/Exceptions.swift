import Foundation

/// Exact places inside protected or macOS folders that are fine to clear, because you asked for that kind of clean-up.
/// Everything else in those folders stays locked. "*" never crosses a folder.
enum Exceptions {
    static let all: [(pattern: String, text: String, advice: Advice)] = [
        ("Library/Application Support/MobileSync/Backup/*", "A backup of an iPhone or iPad. You can't restore from it after this.", .personal),
        ("Library/Application Support/com.apple.wallpaper/aerials/videos/*", "A downloaded video wallpaper. macOS downloads it again if you pick it.", .rebuildable),
        ("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.Recent*", "A list of recent items.", .appData),
        ("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/*", "One app's recent files list.", .appData),
        ("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/*", "A copy of an attachment you opened in Mail.", .personal),
        ("Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies", "Safari's cookies. Websites will sign you out.", .appData),
        ("Library/Safari/History.db*", "Safari's browsing history.", .personal),
        ("Library/Safari/Favicon Cache", "Website icons.", .rebuildable),
        ("Library/Mail/V*/MailData/Envelope Index*", "Mail's index. Mail rebuilds it from your messages.", .rebuildable),
        ("Music/Music/Previous Libraries*/*", "An old copy of your Music library list, made before an update.", .personal),
        (".zsh_history", "Commands you typed in Terminal.", .personal),
        (".bash_history", "Commands you typed in Terminal.", .personal),
        ("Library/Caches/com.apple.helpd", "Help pages. macOS downloads them again.", .rebuildable),
        ("Library/Caches/com.apple.preferencepanes.*cache", "System Settings cache.", .rebuildable),
        ("Library/Caches/com.apple.systemsettings.menucache", "System Settings cache.", .rebuildable),
        ("Library/Caches/com.apple.tiswitcher.cache", "Keyboard menu cache.", .rebuildable),
        ("Library/Caches/com.apple.dt.Xcode", "Xcode's cache.", .rebuildable),
        ("Library/Caches/AudioUnitCache", "A list of audio plug-ins. Audio apps rebuild it.", .rebuildable),
    ]

    /// `inside` is a path below the home folder.
    static func match(_ inside: [String]) -> (text: String, advice: Advice)? {
        let path = inside.joined(separator: "/")
        return all.first { fnmatch($0.pattern, path, FNM_PATHNAME) == 0 }.map { ($0.text, $0.advice) }
    }
}
