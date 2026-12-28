import AppKit
import SiftCore
import SwiftUI

/// State for the settings, search, file tools and info pages.
@MainActor final class ToolModel: ObservableObject {
    @Published var problem: Notice?
    // Settings
    @Published var stored: [String: Data]?
    @Published var changed = SettingStore.changed()
    @Published var settingsPage = MacSettings.pages[0]
    @Published var drafts: [String: String] = [:]
    @Published var busy: Set<String> = []
    @Published var needs: Set<SettingNeeds> = []
    @Published var protections: [Protection: Bool] = [:]
    @Published var isProtecting = false
    @Published var disks: [Disks.Item] = []
    @Published var loginPictureChanged = LoginPicture.isChanged()
    @Published var question: Question?
    // Find
    @Published var query = ""
    @Published var searchContents = false
    @Published var searchEverywhere = false
    @Published var searchHidden = false
    @Published var results: [String]?
    @Published var isSearching = false
    private var searchTask: Task<Void, Never>?
    // File tools
    @Published var checkFile: String?
    @Published var sums: FileTools.Checksums?
    @Published var expected = ""
    @Published var manualName = ""
    @Published var manual: String?
    @Published var schedule: String?
    @Published var action = "shutdown"
    @Published var days = Set(PowerSchedule.days.map(\.1))
    @Published var time = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date()) ?? Date()
    @Published var isWorking = false
    /// Which tools are unfolded.
    @Published var openTools: Set<String> = []
    // Info
    @Published var info: [InfoSection]?

    // MARK: Settings

    func loadSettings() {
        Task { stored = await SettingStore.read() }
        Task { protections = await Self.readProtections() }
        disks = Disks.list()
    }

    /// Each answer comes from a separate tool, so all of them are asked at once.
    static func readProtections() async -> [Protection: Bool] {
        await withTaskGroup(of: (Protection, Bool?).self) { group in
            for item in Protection.allCases { group.addTask { (item, await item.isOn()) } }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    /// Something to confirm before a change that weakens your Mac or gets in your way.
    struct Question: Identifiable { let id = UUID(); let title: String, message: String, button: String; let action: @MainActor () -> Void }

    func protect(_ item: Protection, _ on: Bool) {
        let work = { @MainActor in
            self.isProtecting = true
            Task {
                let problem = await item.set(on)
                self.protections = await Self.readProtections()
                self.isProtecting = false
                if let problem { self.problem = Notice(title: "Not changed", message: problem) }
            }
        }
        if !on, let warning = item.warning { question = Question(title: "Turn this off?", message: warning, button: "Turn Off", action: { work() }) } else { work() }
    }

    func hide(_ disk: Disks.Item, _ hide: Bool) {
        Task {
            if let reason = await Disks.setHidden(hide, disk.path) { problem = Notice(title: "Not changed", message: reason) } else { needs.insert(.finder) }
            disks = Disks.list()
        }
    }

    func setLoginPicture() {
        guard let path = Self.choose(folders: false, message: "Choose a picture for the login screen") else { return }
        changePicture { await LoginPicture.set(path) }
    }
    func restoreLoginPicture() { changePicture { await LoginPicture.restore() } }
    private func changePicture(_ work: @escaping () async -> String?) {
        isWorking = true
        Task {
            if let reason = await work() { problem = Notice(title: "Not changed", message: reason) }
            loginPictureChanged = LoginPicture.isChanged()
            isWorking = false
        }
    }

    func isOn(_ setting: MacSetting, _ value: SettingValue) -> Bool { SettingStore.matches(stored?[setting.id], value, for: setting) }

    func ask(_ setting: MacSetting, to value: SettingValue) {
        if let warning = setting.warning, value != setting.normal { question = Question(title: setting.alwaysStored ? "Turn this off?" : "Turn this on?", message: warning, button: "Continue") { self.set(setting, to: value) } }
        else { set(setting, to: value) }
    }
    func set(_ setting: MacSetting, to value: SettingValue) { perform(setting) { await SettingStore.set(setting, to: value, was: $0) } }
    func restore(_ setting: MacSetting) { perform(setting) { await SettingStore.restore(setting, now: $0) } }

    private func perform(_ setting: MacSetting, _ work: @escaping (Data?) async -> String?) {
        guard stored != nil, !busy.contains(setting.id) else { return }
        busy.insert(setting.id)
        Task {
            let problem = await work(stored?[setting.id])
            // Read it back rather than assume, so the switch always shows what macOS has.
            let fresh = await SettingStore.read([setting])
            stored?[setting.id] = fresh[setting.id]
            drafts[setting.id] = nil
            changed = SettingStore.changed()
            busy.remove(setting.id)
            if let problem { self.problem = Notice(title: "Not changed", message: problem) }
            else if setting.needs != .nothing { needs.insert(setting.needs) }
        }
    }

    func restoreAll() {
        Task {
            for setting in MacSettings.all where changed.contains(setting.id) {
                if let problem = await SettingStore.restore(setting, now: stored?[setting.id]) { self.problem = Notice(title: "Stopped at \(setting.title)", message: problem); break }
                if setting.needs != .nothing { needs.insert(setting.needs) }
            }
            stored = await SettingStore.read()
            changed = SettingStore.changed()
        }
    }

    func restart(_ need: SettingNeeds) {
        Task { _ = await Command.run("/usr/bin/killall", [need.rawValue]); needs.remove(need) }
    }

    // MARK: Find

    func find(access: ScanAccess) {
        if isSearching { searchTask?.cancel(); isSearching = false; return }
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        isSearching = true
        let contents = searchContents, everywhere = searchEverywhere, hidden = searchHidden
        searchTask = Task {
            let work = Task.detached { () -> [String] in
                hidden ? SiftCore.Finder.walk(text, in: everywhere ? Explorer.disk : NSHomeDirectory(), access: access) : await SiftCore.Finder.spotlight(text, contents: contents, everywhere: everywhere)
            }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            results = found.map(Explorer.normal)
            isSearching = false
        }
    }

    // MARK: File tools

    static func choose(folders: Bool, message: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.showsHiddenFiles = true
        panel.message = message
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    func checksum() {
        guard let path = Self.choose(folders: false, message: "Choose a file to check") else { return }
        checkFile = path; sums = nil; isWorking = true
        Task {
            do { sums = try await Task.detached { try FileTools.checksums(path) }.value } catch { problem = Notice(title: "Couldn't read the file", message: error.localizedDescription) }
            isWorking = false
        }
    }

    func setHidden(_ hide: Bool, folder: Bool) {
        guard let path = Self.choose(folders: folder, message: hide ? "Choose what to hide" : "Choose what to show again") else { return }
        let name = (path as NSString).lastPathComponent
        if let reason = FileTools.setHidden(hide, path) { problem = Notice(title: "Nothing changed", message: reason) }
        else { problem = Notice(title: hide ? "\(name) is hidden" : "\(name) is visible", message: hide ? "It still uses space and works as before. Use Show here to bring it back." : "You'll see it in Finder again.") }
    }

    func cleanDots() {
        guard let path = Self.choose(folders: true, message: "Choose a folder, usually on a USB drive") else { return }
        isWorking = true
        Task {
            let reason = await Command.run("/usr/sbin/dot_clean", [path]).problem
            isWorking = false
            problem = Notice(title: reason == nil ? "Done" : "That didn't work", message: reason ?? "The ._ files in \((path as NSString).lastPathComponent) were merged into the files they belong to.")
        }
    }

    func openManual() {
        let name = manualName.trimmingCharacters(in: .whitespaces)
        Task { manual = await FileTools.manual(name) ?? "There's no manual for “\(name)”." }
    }

    func loadSchedule() { Task { schedule = await PowerSchedule.current() } }

    func setSchedule() {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        Task {
            if let reason = await PowerSchedule.set(action, days: days, hour: parts.hour ?? 0, minute: parts.minute ?? 0) { problem = Notice(title: "Schedule not set", message: reason) }
            schedule = await PowerSchedule.current()
        }
    }
    func clearSchedule() {
        Task {
            if let reason = await PowerSchedule.clear() { problem = Notice(title: "Schedule not removed", message: reason) }
            schedule = await PowerSchedule.current()
        }
    }

    func loadInfo() { Task { info = await SystemInfo.read() } }
}
