import AppKit
import Foundation

extension CleanScanner {
    /// Where each Chromium browser keeps its profiles, below Application Support, and which app owns it.
    static let chromium = [("BraveSoftware/Brave-Browser", "BraveSoftware"), ("Google/Chrome", "Google"), ("Microsoft Edge", "Microsoft Edge"),
                           ("Chromium", "Chromium"), ("Vivaldi", "Vivaldi"), ("Arc/User Data", "Arc"), ("Comet", "Comet"),
                           ("net.imput.helium", "net.imput.helium"), ("com.operasoftware.Opera", "com.operasoftware.Opera")]

    /// Things that only go when you switch them on: history, cookies, backups and similar.
    static func collectPrivate(home: String, names: (String) -> [String], add: (String, CleanCategory, [String], String?) -> Void) {
        let lib = home + "/Library/", support = lib + "Application Support/"
        func existing(_ base: String, _ list: [String]) -> [String] {
            list.map { base + "/" + $0 }.filter { FileManager.default.fileExists(atPath: $0) }
        }
        func journaled(_ list: [String]) -> [String] { list.flatMap { [$0, $0 + "-journal", $0 + "-wal", $0 + "-shm"] } }

        for (folder, owner) in chromium {
            let root = support + folder
            let profiles = names(root).filter { $0 == "Default" || $0.hasPrefix("Profile ") }.map { root + "/" + $0 } + (folder.contains("opera") ? [root] : [])
            for profile in profiles {
                let title = (folder as NSString).lastPathComponent + (profile.hasSuffix("/Default") || profile == root ? "" : ", " + (profile as NSString).lastPathComponent)
                add(title, .history, existing(profile, journaled(["History", "Top Sites", "Shortcuts"]) + ["Visited Links"]), owner)
                add(title, .cookies, existing(profile, journaled(["Cookies", "Network/Cookies"])), owner)
                add(title, .icons, existing(profile, journaled(["Favicons"])), owner)
                add(title, .tabs, existing(profile, ["Sessions"]), owner)
                // Extensions keep real data in IndexedDB, so only website folders are listed.
                let sites = names(profile + "/IndexedDB").filter { $0.hasPrefix("http") }.map { profile + "/IndexedDB/" + $0 }
                add(title, .siteData, existing(profile, ["Service Worker/CacheStorage"]) + sites, owner)
            }
        }
        for name in names(support + "Firefox/Profiles") {
            // Firefox keeps bookmarks in the same file as history, so history is left to Firefox.
            let profile = support + "Firefox/Profiles/" + name
            add("Firefox", .cookies, existing(profile, journaled(["cookies.sqlite"])), "Firefox")
            add("Firefox", .icons, existing(profile, journaled(["favicons.sqlite"])), "Firefox")
            add("Firefox", .tabs, existing(profile, ["sessionstore.jsonlz4", "sessionstore-backups"]), "Firefox")
        }
        let safari = "com.apple.Safari"
        add("Safari", .history, names(lib + "Safari").filter { $0.hasPrefix("History.db") }.map { lib + "Safari/" + $0 }, safari)
        add("Safari", .cookies, existing(lib + "Containers/com.apple.Safari/Data/Library/Cookies", ["Cookies.binarycookies"]), safari)
        add("Safari", .icons, existing(lib + "Safari", ["Favicon Cache"]), safari)

        let mail = lib + "Containers/com.apple.mail/Data/Library/Mail Downloads"
        add("Mail attachments", .mailDownloads, names(mail).map { mail + "/" + $0 }, "com.apple.mail")
        add("Help, System Settings and Xcode", .macCaches, names(lib + "Caches").filter { Exceptions.match(["Library", "Caches", $0]) != nil }.map { lib + "Caches/" + $0 }, "com.apple.dt.Xcode")
        let videos = support + "com.apple.wallpaper/aerials/videos"
        add("Video wallpapers", .wallpapers, names(videos).map { videos + "/" + $0 }, nil)
        for folder in names(home + "/Music/Music").filter({ $0.hasPrefix("Previous Libraries") }) {
            let path = home + "/Music/Music/" + folder
            for name in names(path) where !name.hasPrefix(".") { add(name, .musicLibraries, [path + "/" + name], "com.apple.Music") }
        }
        let lists = support + "com.apple.sharedfilelist", recent = "com.apple.LSSharedFileList."
        add("Recent files, apps and servers", .recents, names(lists).filter { $0.hasPrefix(recent + "Recent") }.map { lists + "/" + $0 }
            + names(lists + "/" + recent + "ApplicationRecentDocuments").map { lists + "/" + recent + "ApplicationRecentDocuments/" + $0 }, nil)
        add("Command history", .shell, existing(home, [".zsh_history", ".bash_history"]), "Terminal")
        for name in names(support + "MobileSync/Backup") {
            let path = support + "MobileSync/Backup/" + name
            let info = NSDictionary(contentsOfFile: path + "/Info.plist")
            let day = (info?["Last Backup Date"] as? Date).map { ", " + $0.formatted(date: .abbreviated, time: .omitted) } ?? ""
            add((info?["Device Name"] as? String ?? "Device backup") + day, .backups, [path], nil)
        }
    }

    /// Asked again right before removal, since an app may have been opened after the scan.
    @MainActor public static func appOpenNow(for owner: String) -> String? {
        guard !owner.isEmpty else { return nil }
        return openApp(owner, NSWorkspace.shared.runningApplications.compactMap { app in
            guard let name = app.localizedName, let id = app.bundleIdentifier else { return nil }
            return RunningApp(name: name, id: id.lowercased())
        })
    }
}
