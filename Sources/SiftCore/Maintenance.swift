import Foundation

public enum JobGroup: String, CaseIterable, Sendable {
    case check = "Check", rebuild = "Rebuild", clean = "Clean system files", restart = "Restart", dock = "Dock", power = "Starting up and Spotlight"
    public var note: String {
        switch self {
        case .check: "These only look."
        case .rebuild: "Fixes wrong icons, previews, search results and similar. Your files stay."
        case .clean: "These delete for good, and Put Back can't undo them."
        case .restart: "For something that's stuck."
        case .dock, .power: ""
        }
    }
}

/// OnyX-style jobs. Those with a warning ask first, and those that need a password use macOS's own window.
public enum MaintenanceTask: String, CaseIterable, Identifiable, Sendable {
    case diskHealth, verifyDisk
    case quickLook, openWith, spotlight, mailIndex, folderViews, folderNames, fonts, systemFonts, icons, dns
    case diskPositions
    case systemLogs, systemReports, coreDumps, printJobs, snapshots, memory, firefoxHistory, emptyTrash
    case dock, finder, menuBar
    case dockGap, resetDock
    case spotlightOff, spotlightOn, lidStartOff, lidStartOn, textStartOn, textStartOff, safeMode

    public var id: String { rawValue }
    public var group: JobGroup {
        switch self {
        case .diskHealth, .verifyDisk: .check
        case .quickLook, .openWith, .spotlight, .mailIndex, .folderViews, .folderNames, .fonts, .systemFonts, .icons, .dns, .diskPositions: .rebuild
        case .systemLogs, .systemReports, .coreDumps, .printJobs, .snapshots, .memory, .firefoxHistory, .emptyTrash: .clean
        case .dock, .finder, .menuBar: .restart
        case .dockGap, .resetDock: .dock
        case .spotlightOff, .spotlightOn, .lidStartOff, .lidStartOn, .textStartOn, .textStartOff, .safeMode: .power
        }
    }
    public var title: String {
        switch self {
        case .diskHealth: "Check disk health"
        case .verifyDisk: "Check the file system"
        case .quickLook: "Reset file previews"
        case .openWith: "Refresh the Open With menu"
        case .spotlight: "Rebuild the Spotlight index"
        case .mailIndex: "Rebuild Mail's index"
        case .folderViews: "Reset folder views"
        case .folderNames: "Repair folder name translations"
        case .fonts: "Clear your font cache"
        case .systemFonts: "Clear the system font cache"
        case .icons: "Rebuild app icons"
        case .dns: "Clear the DNS cache"
        case .systemLogs: "Archived system logs"
        case .systemReports: "System crash reports"
        case .coreDumps: "Core dump files"
        case .printJobs: "Stuck print jobs"
        case .snapshots: "Local snapshots"
        case .memory: "Free up inactive memory"
        case .emptyTrash: "Empty the Trash"
        case .dock: "Restart the Dock"
        case .finder: "Restart Finder"
        case .menuBar: "Restart the menu bar"
        case .dockGap: "Add a gap to the Dock"
        case .resetDock: "Reset the Dock"
        case .spotlightOff: "Turn Spotlight indexing off"
        case .spotlightOn: "Turn Spotlight indexing on"
        case .lidStartOff: "Don't start up when the lid opens or power connects"
        case .lidStartOn: "Start up when the lid opens or power connects"
        case .diskPositions: "Reset disk positions on the desktop"
        case .firefoxHistory: "Firefox history"
        case .textStartOn: "Show text while starting up"
        case .textStartOff: "Stop showing text while starting up"
        case .safeMode: "Start in safe mode"
        }
    }
    public var detail: String {
        switch self {
        case .diskHealth: "Asks your Mac's drive for its own S.M.A.R.T. health result."
        case .verifyDisk: "Looks for errors on your disk. Your Mac may freeze for a few minutes while it runs."
        case .quickLook: "Fixes thumbnails that are wrong or blank."
        case .openWith: "Updates the list of apps macOS offers for each file type."
        case .spotlight: "Fixes missing search results. Search is incomplete until it finishes."
        case .mailIndex: "Fixes missing messages or slow search in Mail. Quit Mail first."
        case .folderViews: "Deletes .DS_Store files, so windows go back to their usual layout."
        case .folderNames: "Fixes main folders that show in the wrong language."
        case .fonts: "Fixes garbled or missing text. Restart your Mac afterwards."
        case .systemFonts: "The same, for every account on this Mac."
        case .icons: "Fixes generic or outdated app icons. Restart your Mac afterwards."
        case .dns: "Helps when some websites won't load."
        case .systemLogs: "Old compressed logs in /private/var/log."
        case .systemReports: "Crash details macOS keeps for all accounts."
        case .coreDumps: "Large files left by some crashes, in /cores."
        case .printJobs: "Cancels everything waiting to print."
        case .snapshots: "Time Machine copies kept on this disk. Your backup drive isn't touched."
        case .memory: "Clears memory macOS keeps for speed. Things may be slower for a moment."
        case .emptyTrash: "Frees the space used by everything in your Trash."
        case .dock: "Fixes a stuck Dock or missing icons. Minimised windows reappear."
        case .finder: "Fixes a frozen Finder. Wait for any copying to finish first."
        case .menuBar: "Fixes missing or frozen menu bar icons."
        case .dockGap: "Adds an empty space you can drag into place. Drag it out to remove it."
        case .resetDock: "Goes back to the apps and settings of a new Mac."
        case .spotlightOff: "Stops Spotlight searching your files."
        case .spotlightOn: "Lets Spotlight search your files again."
        case .lidStartOff: "For Mac laptops with Apple chips. The power button still works."
        case .lidStartOn: "The normal setting."
        case .diskPositions: "Puts disk icons back in their usual places. Finder restarts."
        case .firefoxHistory: "Pages you visited. Your bookmarks stay."
        case .textStartOn: "Also called verbose mode. Many Macs with Apple chips don't allow it."
        case .textStartOff: "Goes back to the Apple logo."
        case .safeMode: "Shows the steps. Safe mode helps when something stops your Mac working properly."
        }
    }
    /// Asked before anything runs. Nil means it is harmless.
    public var warning: String? {
        switch self {
        case .verifyDisk: "Save your work first. Your Mac may stop responding for a few minutes while it checks."
        case .spotlight: "Search results will be missing or incomplete until macOS finishes, which can take hours."
        case .mailIndex: "The old index goes to the Trash, and Mail builds a new one from your messages when you open it. With a lot of mail, that can take a while."
        case .folderViews: "Folder window sizes, icon positions and view choices in your home folder will be forgotten. This can't be undone."
        case .systemLogs, .systemReports, .coreDumps: "These are deleted for good. You'd only need them to investigate a past problem."
        case .diskPositions: "macOS will forget where you placed disk icons on the desktop."
        case .firefoxHistory: "Firefox forgets every page you visited. A copy of its old file, bookmarks included, goes to the Trash first."
        case .textStartOn: "Your Mac will show lines of technical text each time it starts."
        case .printJobs: "Everything waiting to print is cancelled."
        case .snapshots: "You won't be able to restore files from the snapshots on this disk. This can't be undone."
        case .emptyTrash: "Everything in your Trash is deleted for good, including anything you removed with Sift. This can't be undone."
        case .resetDock: "Your Dock's apps, folders and settings are replaced. Sift saves a copy of the current one first."
        case .spotlightOff: "Search in Spotlight, Finder, Mail and Sift's Find page will stop finding files until you turn it on again."
        default: nil
        }
    }
    /// The script run after macOS asks for an administrator password. The "Clean system files" jobs have theirs in `SystemClean`. These never contain anything typed or found.
    var adminScript: String? {
        switch self {
        case .verifyDisk: "/usr/sbin/diskutil verifyVolume /System/Volumes/Data"
        case .spotlight: "/usr/bin/mdutil -E /"
        case .folderNames: "/usr/bin/touch /Users/.localized /Users/Shared/.localized /Library/.localized /Applications/.localized"
        case .systemFonts: "/usr/bin/atsutil databases -remove"
        case .icons: "/bin/rm -rf /Library/Caches/com.apple.iconservices.store; /usr/bin/killall Dock"
        case .dns: "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder"
        case .spotlightOff: "/usr/bin/mdutil -i off /"
        case .spotlightOn: "/usr/bin/mdutil -i on /"
        case .lidStartOff: "/usr/sbin/nvram BootPreference=%00"
        // Any other startup options were set by someone on purpose, so they are left alone.
        case .textStartOn: "[ -z \"$(/usr/sbin/nvram boot-args 2>/dev/null)\" ] || { echo 'Other startup options are already set, so Sift left them alone.' >&2; exit 1; }; /usr/sbin/nvram boot-args=-v"
        case .textStartOff: "[ \"$(/usr/sbin/nvram boot-args 2>/dev/null | /usr/bin/cut -f2)\" = '-v' ] || { echo 'This was already off.' >&2; exit 1; }; /usr/sbin/nvram -d boot-args"
        case .lidStartOn: "/usr/sbin/nvram -d BootPreference 2>/dev/null || true"
        default: nil
        }
    }
    public var needsPassword: Bool { adminScript != nil || [.systemLogs, .systemReports, .coreDumps, .snapshots, .memory].contains(self) }

    var command: (String, [String])? {
        switch self {
        case .quickLook: ("/usr/bin/qlmanage", ["-r", "cache"])
        case .openWith: ("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-r", "-domain", "local", "-domain", "user"])
        case .fonts: ("/usr/bin/atsutil", ["databases", "-removeUser"])
        case .dock: ("/usr/bin/killall", ["Dock"])
        case .finder: ("/usr/bin/killall", ["Finder"])
        case .menuBar: ("/usr/bin/killall", ["SystemUIServer", "ControlCenter"])
        case .diskHealth: ("/usr/sbin/diskutil", ["info", "-plist", "/"])
        default: nil
        }
    }
    public var isAvailable: Bool { self == .firefoxHistory ? FirefoxHistory.isAvailable : command.map { FileManager.default.isExecutableFile(atPath: $0.0) } ?? true }

    /// What to say afterwards, and whether it worked.
    public func run() async -> (ok: Bool, message: String) {
        // These have results of their own, and are run together.
        if group == .clean { let result = await SystemClean.run([self]).first; return (result?.ok ?? false, result?.message ?? "Nothing to run.") }
        if let adminScript {
            let result = await Command.admin(adminScript, reason: title.prefix(1).lowercased() + title.dropFirst())
            return (result.status == 0, result.problem ?? (self == .verifyDisk ? "No problems found." : self == .textStartOn ? "Restart your Mac to see it. If nothing changes, your Mac's startup security is ignoring it." : title))
        }
        switch self {
        case .diskHealth:
            let result = await Command.run(command!.0, command!.1)
            let info = try? PropertyListSerialization.propertyList(from: Data(result.output.utf8), format: nil) as? [String: Any]
            let status = info?["SMARTStatus"] as? String ?? "not reported"
            return status == "Verified" ? (true, "Your drive is healthy. Its S.M.A.R.T. status is Verified.")
                : (false, "The drive's health is: \(status). If it says Failing, back up your files now.")
        case .folderViews:
            let count = await Task.detached { FolderViews.reset() }.value
            return (true, "\(count.formatted()) .DS_Store files deleted. Restart Finder to see the change.")
        case .mailIndex: return await MailIndex.reset()
        case .safeMode:
            return (true, "1. Shut down your Mac and wait 10 seconds.\n2. Hold the power button until you see startup options.\n3. Select your disk.\n4. Hold Shift and click Continue in Safe Mode.\n\nRestart as usual to leave safe mode. These steps are for Macs with Apple chips.")
        case .diskPositions:
            let result = await Command.run("/usr/bin/defaults", ["delete", "com.apple.finder", "FXDesktopVolumePositions"])
            if result.status != 0 { return (true, "There were no saved positions to reset.") }
            _ = await Command.run("/usr/bin/killall", ["Finder"])
            return (true, "Disk icons are back in their usual places.")
        case .dockGap:
            let result = await Command.run("/usr/bin/defaults", ["write", "com.apple.dock", "persistent-apps", "-array-add", "{\"tile-type\"=\"spacer-tile\";}"])
            if let problem = result.problem { return (false, problem) }
            _ = await Command.run("/usr/bin/killall", ["Dock"])
            return (true, "Look for the gap at the end of your apps.")
        case .resetDock:
            let copy = NSHomeDirectory() + "/Library/Application Support/Sift/Dock before reset.plist"
            try? FileManager.default.createDirectory(atPath: (copy as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            // Without a saved copy there is no way back, so stop here.
            if let problem = await Command.run("/usr/bin/defaults", ["export", "com.apple.dock", copy]).problem { return (false, problem) }
            if let problem = await Command.run("/usr/bin/defaults", ["delete", "com.apple.dock"]).problem { return (false, problem) }
            _ = await Command.run("/usr/bin/killall", ["Dock"])
            return (true, "Your old Dock is saved as:\n\((copy as NSString).abbreviatingWithTildeInPath)")
        default:
            guard let command else { return (false, "Nothing to run.") }
            let result = await Command.run(command.0, command.1)
            return (result.status == 0, result.problem ?? title)
        }
    }
}

enum FolderViews {
    /// Deletes only regular files named .DS_Store, leaving cloud folders, Git data and app packages alone.
    static func reset(home: String = NSHomeDirectory()) -> Int {
        let skipped = Set(["Library/CloudStorage", "Library/Mobile Documents", ".Trash"].map { home + "/" + $0 })
        guard let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: home), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants, .producesRelativePathURLs]) else { return 0 }
        var count = 0
        for case let url as URL in walker {
            let path = home + "/" + url.relativePath
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFDIR {
                if skipped.contains(path) || url.lastPathComponent == ".git" || info.st_flags & DiskWalker.datalessFlag != 0 { walker.skipDescendants() }
            } else if info.st_mode & S_IFMT == S_IFREG, url.lastPathComponent == ".DS_Store", unlink(path) == 0 { count += 1 }
        }
        return count
    }
}

public enum Trash {
    static func clear(_ folder: String = NSHomeDirectory() + "/.Trash") -> JobResult {
        let files = FileManager.default, access = ScanAccess(fullDiskAccess: true)
        guard let names = try? files.contentsOfDirectory(atPath: folder) else { return JobResult(job: .emptyTrash, outcome: .failed, message: "macOS doesn't let Sift open the Trash. Turn on Full Disk Access, or empty it in Finder.") }
        var stayed: [String] = [], found = 0, freed: Int64 = 0
        for name in names {
            let path = folder + "/" + name, size = DiskWalker.size(of: path, access: access), isNote = name == ".DS_Store"
            if !isNote { found += 1 }
            do { try files.removeItem(atPath: path); freed += size } catch {
                // Part of a folder can go before something inside it refuses.
                freed += max(size - DiskWalker.size(of: path, access: access), 0)
                if !isNote { stayed.append(name) }
            }
        }
        let size = ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)
        if found == 0 { return JobResult(job: .emptyTrash, outcome: .nothing, message: "Your Trash was already empty.") }
        if stayed.isEmpty { return JobResult(job: .emptyTrash, outcome: .removed, message: "Your Trash is empty. \(found.formatted()) \(found == 1 ? "item" : "items") removed (\(size)).") }
        let left = "These couldn't be removed, so try emptying the Trash in Finder:\n" + stayed.prefix(6).joined(separator: "\n") + (stayed.count > 6 ? "\nand \(stayed.count - 6) more" : "")
        return found == stayed.count && freed == 0 ? JobResult(job: .emptyTrash, outcome: .failed, message: "Nothing was removed. " + left)
            : JobResult(job: .emptyTrash, outcome: .partly, message: "\((found - stayed.count).formatted()) of \(found.formatted()) items removed (\(size)). " + left)
    }
}

enum MailIndex {
    static func reset(home: String = NSHomeDirectory()) async -> (ok: Bool, message: String) {
        if await CleanScanner.appOpenNow(for: "com.apple.mail") != nil { return (false, "Quit Mail first, then run this again.") }
        let mail = home + "/Library/Mail"
        let files = FileManager.default
        guard let versions = try? files.contentsOfDirectory(atPath: mail) else { return (false, "No Mail data found, or Sift needs Full Disk Access to reach it.") }
        let indexes = versions.filter { $0.hasPrefix("V") }.flatMap { version -> [RemovalItem] in
            let folder = mail + "/" + version + "/MailData"
            return ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasPrefix("Envelope Index") }.map { RemovalItem(path: folder + "/" + $0, size: 0) }
        }
        guard !indexes.isEmpty else { return (false, "Mail has no index to rebuild.") }
        let outcome = Remover.trash(indexes, guardedBy: SafetyGuard(home: home))
        return outcome.failed.isEmpty ? (true, "Open Mail to build the new index.") : (false, outcome.failed.map(\.reason).joined(separator: "\n"))
    }
}
