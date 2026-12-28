import Foundation

/// A value macOS stores for a setting.
public enum SettingValue: Hashable, Sendable {
    case bool(Bool), int(Int), real(Double), text(String), seconds, cursorOff
    var plist: Any {
        switch self {
        case .bool(let v): v
        case .int(let v): v
        case .real(let v): v
        case .text(let v): v
        case .seconds: ["1": "HH:mm:ss"]
        case .cursorOff: ["Enabled": false]
        }
    }
    /// macOS accepts several spellings, such as 1, true and YES, so compare them as one.
    static func normal(_ value: Any) -> String {
        if let number = value as? NSNumber { return number.stringValue }
        if let text = value as? String { return ["yes": "1", "true": "1", "no": "0", "false": "0"][text.lowercased()] ?? text }
        return "\(value)".filter { !$0.isWhitespace }
    }
}

public enum SettingKind: Sendable {
    case toggle(on: SettingValue, off: SettingValue)
    case choice([(name: String, value: SettingValue)])
    case number(ClosedRange<Double>, step: Double, unit: String, scale: Double)
    case text(placeholder: String)
    case folder
}

/// What has to restart before a change shows.
public enum SettingNeeds: String, Sendable { case nothing, finder = "Finder", dock = "Dock", menuBar = "SystemUIServer", app = "the app", login = "your Mac" }

public struct MacSetting: Identifiable, Sendable {
    public let title: String
    public let page: String
    public let section: String
    public let domain: String
    public let key: String
    public let kind: SettingKind
    /// The value macOS uses when nothing is stored.
    public let normal: SettingValue
    public let needs: SettingNeeds
    public var currentHost = false
    /// Asked before moving away from macOS's normal value.
    public var warning: String?
    /// For settings where nothing stored doesn't clearly mean the normal value.
    public var alwaysStored = false
    public var id: String { domain + " " + key }
    /// Settings for every account live in /Library and need a password.
    public var needsPassword: Bool { domain.hasPrefix("/Library/") }
}

public enum MacSettings {
    static let global = "NSGlobalDomain", finder = "com.apple.finder", dock = "com.apple.dock", capture = "com.apple.screencapture", login = "/Library/Preferences/com.apple.loginwindow"
    public static let pages = ["General", "Finder", "Menus", "Dock", "Login", "Apps", "Security", "Other"]
    static let updates = "/Library/Preferences/com.apple.SoftwareUpdate"

    private static func yes(_ title: String, _ page: String, _ section: String, _ domain: String, _ key: String, normal: Bool, needs: SettingNeeds, inverted: Bool = false, host: Bool = false) -> MacSetting {
        MacSetting(title: title, page: page, section: section, domain: domain, key: key,
                   kind: .toggle(on: .bool(!inverted), off: .bool(inverted)), normal: .bool(normal != inverted), needs: needs, currentHost: host)
    }
    private static func pick(_ title: String, _ page: String, _ section: String, _ domain: String, _ key: String, _ choices: [(name: String, value: SettingValue)], needs: SettingNeeds) -> MacSetting {
        MacSetting(title: title, page: page, section: section, domain: domain, key: key, kind: .choice(choices), normal: choices[0].value, needs: needs)
    }
    private static func number(_ title: String, _ page: String, _ section: String, _ domain: String, _ key: String, _ range: ClosedRange<Double>, step: Double = 1, unit: String = "", scale: Double = 1, normal: Int, needs: SettingNeeds, host: Bool = false) -> MacSetting {
        MacSetting(title: title, page: page, section: section, domain: domain, key: key, kind: .number(range, step: step, unit: unit, scale: scale), normal: .int(normal), needs: needs, currentHost: host)
    }

    public static let all: [MacSetting] = [
        number("Delay before help tags appear", "General", "Help tags", global, "NSInitialToolTipDelay", 0...5, step: 0.5, unit: "s", scale: 1000, normal: 1500, needs: .app),
        number("Help tag text size", "General", "Help tags", global, "NSToolTipsFontSize", 9...20, normal: 11, needs: .app),
        pick("File type", "General", "Screenshots", capture, "type", [("PNG", .text("png")), ("JPEG", .text("jpg")), ("HEIC", .text("heic")), ("PDF", .text("pdf")), ("TIFF", .text("tiff"))], needs: .menuBar),
        yes("Add the date and time to names", "General", "Screenshots", capture, "include-date", normal: true, needs: .menuBar),
        yes("Shadow around window screenshots", "General", "Screenshots", capture, "disable-shadow", normal: true, needs: .menuBar, inverted: true),
        yes("Floating thumbnail", "General", "Screenshots", capture, "show-thumbnail", normal: true, needs: .menuBar),
        yes("Show the mouse pointer", "General", "Screenshots", capture, "showsCursor", normal: false, needs: .menuBar),
        MacSetting(title: "Save to", page: "General", section: "Screenshots", domain: capture, key: "location", kind: .folder, normal: .text("~/Desktop"), needs: .menuBar),
        MacSetting(title: "Name", page: "General", section: "Screenshots", domain: capture, key: "name", kind: .text(placeholder: "Screenshot"), normal: .text(""), needs: .menuBar),
        number("Recent files in each app's File menu", "General", "Saving and recent files", global, "NSRecentDocumentsLimit", 0...50, normal: 10, needs: .app),
        yes("Always show the full Save window", "General", "Saving and recent files", global, "NSNavPanelExpandedStateForSaveMode", normal: false, needs: .app),
        yes("Animate windows and alerts", "General", "Saving and recent files", global, "NSAutomaticWindowAnimationsEnabled", normal: true, needs: .app),

        yes("Show hidden files and folders", "Finder", "Files", finder, "AppleShowAllFiles", normal: false, needs: .finder),
        yes("Show icons on the desktop", "Finder", "Files", finder, "CreateDesktop", normal: true, needs: .finder),
        yes("Startup disk", "Finder", "Disks shown on the desktop", finder, "ShowHardDrivesOnDesktop", normal: false, needs: .finder),
        yes("External disks", "Finder", "Disks shown on the desktop", finder, "ShowExternalHardDrivesOnDesktop", normal: true, needs: .finder),
        yes("CDs, DVDs and iPods", "Finder", "Disks shown on the desktop", finder, "ShowRemovableMediaOnDesktop", normal: true, needs: .finder),
        yes("Connected servers", "Finder", "Disks shown on the desktop", finder, "ShowMountedServersOnDesktop", normal: false, needs: .finder),
        yes("Show the full path in window titles", "Finder", "Windows", finder, "_FXShowPosixPathInTitle", normal: false, needs: .finder),
        yes("Show the path bar", "Finder", "Windows", finder, "ShowPathbar", normal: false, needs: .finder),
        yes("Start the path bar at your home folder", "Finder", "Windows", finder, "PathBarRootAtHome", normal: false, needs: .finder),
        MacSetting(title: "Show seconds in list view times", page: "Finder", section: "Windows", domain: global, key: "AppleICUTimeFormatStrings",
                   kind: .toggle(on: .seconds, off: .text("")), normal: .text(""), needs: .finder),
        yes("Fit columns to their contents", "Finder", "Windows", finder, "_FXEnableColumnAutoSizing", normal: false, needs: .finder),
        MacSetting(title: "Show title icons without a delay", page: "Finder", section: "Windows", domain: global, key: "NSToolbarTitleViewRolloverDelay",
                   kind: .toggle(on: .real(0), off: .text("")), normal: .text(""), needs: .finder),
        yes("Zoom effect when opening windows", "Finder", "Effects", finder, "AnimateWindowZoom", normal: true, needs: .finder),
        yes("Animate the Info window", "Finder", "Effects", finder, "AnimateInfoPanes", normal: true, needs: .finder),
        yes("Keep Quick Look open when you switch apps", "Finder", "Quick Look", finder, "QLHidePanelOnDeactivate", normal: true, needs: .finder, inverted: true),
        MacSetting(title: "Quick Look closing effect", page: "Finder", section: "Quick Look", domain: global, key: "QLPanelAnimationDuration",
                   kind: .toggle(on: .text(""), off: .real(0)), normal: .text(""), needs: .finder),

        number("Space between menu bar icons", "Menus", "Menu bar", global, "NSStatusItemSpacing", 2...30, normal: 16, needs: .login, host: true),
        yes("Settings", "Menus", "Finder's menus show", finder, "ProhibitFinderPreferences", normal: true, needs: .finder, inverted: true),
        yes("Empty Trash", "Menus", "Finder's menus show", finder, "ProhibitEmptyTrash", normal: true, needs: .finder, inverted: true),
        yes("Quit Finder", "Menus", "Finder's menus show", finder, "QuitMenuItem", normal: false, needs: .finder),
        yes("Eject", "Menus", "Finder's menus show", finder, "ProhibitEject", normal: true, needs: .finder, inverted: true),
        yes("Go to Folder", "Menus", "Finder's menus show", finder, "ProhibitGoToFolder", normal: true, needs: .finder, inverted: true),
        yes("Connect to Server", "Menus", "Finder's menus show", finder, "ProhibitConnectTo", normal: true, needs: .finder, inverted: true),

        pick("Position", "Dock", "Look", dock, "orientation", [("Bottom", .text("bottom")), ("Left", .text("left")), ("Right", .text("right"))], needs: .dock),
        pick("Minimise effect", "Dock", "Look", dock, "mineffect", [("Genie", .text("genie")), ("Scale", .text("scale")), ("Suck", .text("suck"))], needs: .dock),
        yes("Highlight items in stacks", "Dock", "Look", dock, "mouse-over-hilite-stack", normal: false, needs: .dock),
        yes("Hide the Dock until you point at it", "Dock", "Hiding", dock, "autohide", normal: false, needs: .dock),
        MacSetting(title: "Hide and show instantly", page: "Dock", section: "Hiding", domain: dock, key: "autohide-time-modifier", kind: .toggle(on: .int(0), off: .text("")), normal: .text(""), needs: .dock),
        yes("Lock the icon size", "Dock", "Contents", dock, "size-immutable", normal: false, needs: .dock),
        yes("Lock which items are in the Dock", "Dock", "Contents", dock, "contents-immutable", normal: false, needs: .dock),
        yes("Show only open apps", "Dock", "Contents", dock, "static-only", normal: false, needs: .dock),
        number("Recent apps to show", "Dock", "Contents", dock, "show-recent-count", 1...10, normal: 3, needs: .dock),

        MacSetting(title: "Message on the login screen", page: "Login", section: "Login screen", domain: login, key: "LoginwindowText", kind: .text(placeholder: "None"), normal: .text(""), needs: .nothing),
        MacSetting(title: "Show the macOS version when you click the clock", page: "Login", section: "Login screen", domain: login, key: "AdminHostInfo",
                   kind: .toggle(on: .text("SystemVersion"), off: .text("")), normal: .text(""), needs: .nothing),
        yes("Administrators", "Login", "Show in the list of users", login, "HideAdminUsers", normal: true, needs: .nothing, inverted: true),
        yes("Standard users", "Login", "Show in the list of users", login, "HideLocalUsers", normal: true, needs: .nothing, inverted: true),
        yes("Network users", "Login", "Show in the list of users", login, "IncludeNetworkUser", normal: false, needs: .nothing),
        yes("Connect external disks before anyone logs in", "Login", "Starting up", "/Library/Preferences/SystemConfiguration/autodiskmount", "AutomountDisksWithoutUserLogin", normal: false, needs: .login),
        yes("Ask before shutting down when you hold the power button", "Login", "Starting up", "com.apple.loginwindow", "PowerButtonSleepsSystem", normal: false, needs: .login, inverted: true),

        MacSetting(title: "Block Restart, Shut Down and Log Out", page: "Login", section: "Starting up", domain: login, key: "Kiosk", kind: .toggle(on: .text("true"), off: .text("")), normal: .text(""), needs: .login,
                   warning: "You won't be able to restart, shut down or log out in the usual way until you turn this off here. It's meant for Macs in public places."),

        MacSetting(title: "Install background security fixes", page: "Security", section: "Updates", domain: updates, key: "SplatEnabled", kind: .toggle(on: .bool(true), off: .bool(false)), normal: .bool(true), needs: .nothing,
                   warning: "Your Mac won't get urgent security fixes between macOS updates.", alwaysStored: true),
        MacSetting(title: "Install system data files", page: "Security", section: "Updates", domain: updates, key: "ConfigDataInstall", kind: .toggle(on: .bool(true), off: .bool(false)), normal: .bool(true), needs: .nothing,
                   warning: "Your Mac will stop getting new malware definitions, so it won't recognise new threats.", alwaysStored: true),
        MacSetting(title: "Install critical updates", page: "Security", section: "Updates", domain: updates, key: "CriticalUpdateInstall", kind: .toggle(on: .bool(true), off: .bool(false)), normal: .bool(true), needs: .nothing,
                   warning: "Your Mac won't install critical security updates by itself.", alwaysStored: true),

        yes("Debug menu", "Apps", "Safari", "com.apple.Safari", "IncludeInternalDebugMenu", normal: false, needs: .app),
        number("Items in the History menu", "Apps", "Safari", "com.apple.Safari", "RecentHistoryMenuItemsLimit", 5...50, normal: 18, needs: .app),
        yes("Delete key goes back a page", "Apps", "Safari", "com.apple.Safari", "WebKitPreferences.backspaceKeyNavigationEnabled", normal: false, needs: .app),
        yes("Half-star ratings", "Apps", "Music", "com.apple.Music", "allow-half-stars", normal: false, needs: .app),
        yes("Open with a new document", "Apps", "TextEdit", "com.apple.TextEdit", "NSShowAppCentricOpenPanelInsteadOfUntitledFile", normal: false, needs: .app, inverted: true),
        MacSetting(title: "Focus follows the mouse", page: "Apps", section: "Terminal", domain: "com.apple.Terminal", key: "FocusFollowsMouse",
                   kind: .toggle(on: .text("YES"), off: .text("NO")), normal: .text("NO"), needs: .app),
        yes("Subject field", "Apps", "Messages", "com.apple.MobileSMS", "MMSShowSubject", normal: false, needs: .app),

        yes("Check disk images for damage before opening", "Other", "Files", "com.apple.frameworks.diskimages", "skip-verify", normal: true, needs: .nothing, inverted: true),
        yes("Keep .DS_Store files off network drives", "Other", "Files", "com.apple.desktopservices", "DSDontWriteNetworkStores", normal: false, needs: .login),
        pick("When an app crashes", "Other", "Apps", "com.apple.CrashReporter", "DialogType", [("Show a short message", .text("crashreport")), ("Show full details", .text("developer")), ("Show nothing", .text("none"))], needs: .nothing),
        yes("Slow down apps you aren't using (App Nap)", "Other", "Apps", global, "NSAppSleepDisabled", normal: true, needs: .login, inverted: true),
        yes("Slow-motion effects when you hold Shift", "Other", "Windows", dock, "slow-motion-allowed", normal: false, needs: .dock),
        number("Window corner size", "Other", "Windows", global, "NSConvolutionOverride1", 1...40, normal: 16, needs: .app),
        yes("Drag windows from anywhere with Control-Command", "Other", "Windows", global, "NSWindowShouldDragOnGesture", normal: false, needs: .app),
        yes("Hold a key for accented letters", "Other", "Typing", global, "ApplePressAndHoldEnabled", normal: true, needs: .app),
        MacSetting(title: "Show the Caps Lock and language indicator", page: "Other", section: "Typing", domain: "/Library/Preferences/FeatureFlags/Domain/UIKit", key: "redesigned_text_cursor",
                   kind: .toggle(on: .text(""), off: .cursorOff), normal: .text(""), needs: .login),

        // Not found in macOS 27, so these may do nothing. They work on older versions.
        yes("Fade the Dock icons of hidden apps", "Other", older, dock, "showhidden", normal: false, needs: .dock),
        yes("Icons beside menu items", "Other", older, global, "NSMenuEnableActionImages", normal: true, needs: .app),
        number("Recent places in Open and Save windows", "Other", older, global, "NSNavRecentPlacesLimit", 0...20, normal: 5, needs: .app),
        yes("Track numbers in Music's file names", "Other", older, "com.apple.Music", "create-filenames-with-tracknumber", normal: true, needs: .app),
        yes("Extra tools in Apple's Quartz Debug app", "Other", older, "com.apple.QuartzDebug", "QuartzDebugPrivateInterface", normal: false, needs: .app),
    ]
    static let older = "Older switches that macOS 27 may ignore"
}

/// Reads and changes settings with macOS's own `defaults` tool.
public enum SettingStore {
    /// What was stored before Sift first changed a setting, so it can go back exactly.
    static let originalsKey = "settingOriginals"

    /// Every stored value, by setting. A missing one means macOS is using its normal value.
    public static func read(_ settings: [MacSetting] = MacSettings.all) async -> [String: Data] {
        var found: [String: Data] = [:]
        for (_, group) in Dictionary(grouping: settings, by: { $0.domain + ($0.currentHost ? "|host" : "") }) {
            let first = group[0]
            var domain: [String: Any]?
            if first.needsPassword { domain = NSDictionary(contentsOfFile: first.domain + ".plist") as? [String: Any] }
            else {
                let result = await Command.run("/usr/bin/defaults", (first.currentHost ? ["-currentHost"] : []) + ["export", first.domain, "-"], limit: 50_000_000)
                domain = (try? PropertyListSerialization.propertyList(from: Data(result.output.utf8), format: nil)) as? [String: Any]
            }
            for setting in group { if let value = domain?[setting.key] { found[setting.id] = pack(value) } }
        }
        return found
    }

    static func pack(_ value: Any) -> Data? { try? PropertyListSerialization.data(fromPropertyList: ["v": value], format: .xml, options: 0) }
    static func unpack(_ data: Data) -> Any? { ((try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any])?["v"] }

    public static func matches(_ data: Data?, _ value: SettingValue, for setting: MacSetting) -> Bool {
        guard let data, let stored = unpack(data) else { return value == setting.normal }
        if case .text("") = value { return SettingValue.normal(stored).isEmpty }
        return SettingValue.normal(stored) == SettingValue.normal(value.plist)
    }

    public static func number(_ data: Data?, for setting: MacSetting) -> Double {
        let stored = data.flatMap(unpack) ?? setting.normal.plist
        return (stored as? NSNumber)?.doubleValue ?? Double("\(stored)") ?? 0
    }
    public static func text(_ data: Data?, for setting: MacSetting) -> String { "\(data.flatMap(unpack) ?? setting.normal.plist)" }

    /// Stores a value, or clears it when it is what macOS does anyway. Returns a problem, or nil.
    public static func set(_ setting: MacSetting, to value: SettingValue, was old: Data?) async -> String? {
        let isFirst = !changed().contains(setting.id)
        remember(setting, old)
        let problem = await write(setting, value == setting.normal && !setting.alwaysStored ? nil : value.plist, had: old != nil)
        // It failed or was cancelled, so there is nothing to undo.
        if problem != nil, isFirst {
            var originals = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: Data] ?? [:]
            originals[setting.id] = nil; UserDefaults.standard.set(originals, forKey: originalsKey)
        }
        return problem
    }

    static func remember(_ setting: MacSetting, _ old: Data?) {
        var originals = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: Data] ?? [:]
        if originals[setting.id] == nil { originals[setting.id] = old ?? Data() }
        UserDefaults.standard.set(originals, forKey: originalsKey)
    }

    public static func changed() -> Set<String> { Set((UserDefaults.standard.dictionary(forKey: originalsKey) ?? [:]).keys) }

    /// Puts a setting back to how it was before Sift touched it.
    public static func restore(_ setting: MacSetting, now: Data?) async -> String? {
        var originals = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: Data] ?? [:]
        guard let old = originals[setting.id] else { return nil }
        if let problem = await write(setting, old.isEmpty ? nil : unpack(old), had: now != nil) { return problem }
        originals[setting.id] = nil
        UserDefaults.standard.set(originals, forKey: originalsKey)
        return nil
    }

    static func arguments(_ setting: MacSetting, _ value: Any?) throws -> [String] {
        let host = setting.currentHost ? ["-currentHost"] : []
        guard let value else { return host + ["delete", setting.domain, setting.key] }
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
        return host + ["write", setting.domain, setting.key, String(decoding: data, as: UTF8.self)]
    }

    private static func write(_ setting: MacSetting, _ value: Any?, had: Bool) async -> String? {
        if value == nil, !had { return nil }
        do {
            let list = try arguments(setting, value)
            guard setting.needsPassword else { return await Command.run("/usr/bin/defaults", list).problem }
            // The file must stay readable, or the login screen ignores it.
            let script = (["/usr/bin/defaults"] + list.map(Command.quoted)).joined(separator: " ") + " && /bin/chmod 644 " + Command.quoted(setting.domain + ".plist")
            return await Command.admin(script, reason: "change a setting for every account on this Mac").problem
        } catch { return error.localizedDescription }
    }
}
