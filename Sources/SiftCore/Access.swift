import Darwin
import Foundation

/// Which places a scan may touch.
///
/// Without Full Disk Access, macOS interrupts with a prompt for each protected folder.
/// Sift skips those folders instead and reports them as not scanned.
public struct ScanAccess: Sendable {
    public let hasFullDiskAccess: Bool
    public let skippedPaths: Set<String>

    /// Browser add-on folders. Opening one can also make macOS ask, wherever the browser keeps it.
    static let promptingNames: Set<String> = ["NativeMessagingHosts"]

    func skips(_ path: String) -> Bool {
        skippedPaths.contains(path)
            || (!hasFullDiskAccess && Self.promptingNames.contains((path as NSString).lastPathComponent))
    }

    public init(fullDiskAccess: Bool, home: String = NSHomeDirectory()) {
        hasFullDiskAccess = fullDiskAccess
        skippedPaths = fullDiskAccess ? [] : Set([
            "Desktop", "Documents", "Downloads", "Music", "Pictures", "Movies/TV",
            "Library/Containers", "Library/Group Containers", "Library/Daemon Containers",
            "Library/CloudStorage", "Library/Mobile Documents",
            "Library/Calendars", "Library/Reminders", "Library/Photos",
            "Library/Application Support/AddressBook",
        ].map { home + "/" + $0 })
    }

    /// The system TCC database is readable only with Full Disk Access, and trying never prompts.
    public static func detectFullDiskAccess() -> Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// Stops this process from making macOS download cloud-only files while it looks around.
    public static func disableCloudDownloads() {
        // IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, ..._OFF
        _ = setiopolicy_np(3, 0, 1)
    }
}
