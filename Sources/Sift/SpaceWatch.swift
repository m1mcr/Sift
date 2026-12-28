import AppKit
import ServiceManagement
import SiftCore
import SiftField
import SwiftUI
import UserNotifications

/// The low space warning. Nothing stays running for it: macOS starts Sift for a moment every few hours, it reads one number, and it ends.
/// Off until it is turned on here, and only then does macOS ask about notifications.
enum SpaceWatch {
    static let plist = "local.sift.Sift.space.plist"
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sift/low-space.json")
    static func load() -> LowSpace { (try? JSONDecoder().decode(LowSpace.self, from: Data(contentsOf: file))) ?? LowSpace() }
    static func save(_ rule: LowSpace) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(rule).write(to: file, options: .atomic)
    }
    /// The same figure Home shows.
    static func free() -> Int64? { (try? URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init) }

    /// What macOS runs. No window, no scan, and no file but its own small note.
    static func run() -> Never {
        var rule = load(); let before = rule, free = free()
        let warns = rule.check(free: free, now: Date())
        if warns, let free {
            let note = UNMutableNotificationContent()
            note.title = "Your Mac is running low on space"
            note.body = "\(bytes(free)) is free. Open Sift to see what can go. Nothing is removed until you review it."
            let done = DispatchSemaphore(value: 0)
            // Only kept as said once macOS has taken it, so a failure is tried again next time.
            nonisolated(unsafe) var wasTaken = false
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low-space", content: note, trigger: nil)) { problem in wasTaken = problem == nil; done.signal() }
            _ = done.wait(timeout: .now() + 10)
            if !wasTaken { exit(1) }
        }
        if rule != before { save(rule) }
        exit(0)
    }
}

/// What macOS is asked to do, kept apart so that tests never touch the real thing.
struct SpaceHooks: Sendable {
    enum State: Sendable { case off, on, needsApproval }
    var state: @Sendable () -> State = { switch SMAppService.agent(plistName: SpaceWatch.plist).status { case .enabled: .on; case .requiresApproval: .needsApproval; default: .off } }
    var mayNotify: @Sendable () async -> Bool = { let now = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus; return now == .authorized || now == .provisional }
    var askToNotify: @Sendable () async -> Bool = { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }
    var start: @Sendable () throws -> Void = { try SMAppService.agent(plistName: SpaceWatch.plist).register() }
    var stop: @Sendable () async throws -> Void = { try await SMAppService.agent(plistName: SpaceWatch.plist).unregister() }
}

@MainActor final class SpaceModel: ObservableObject {
    @Published private(set) var state = SpaceHooks.State.off
    @Published private(set) var mayNotify = true
    @Published private(set) var isWorking = false
    @Published private(set) var problem: String?
    @Published private(set) var limit = SpaceWatch.load().limit
    var hooks = SpaceHooks()
    var isOn: Bool { state != .off }

    /// Reads how things stand. It never asks for anything.
    func refresh() {
        state = hooks.state(); limit = SpaceWatch.load().limit
        guard isOn else { mayNotify = true; return }
        Task { mayNotify = await hooks.mayNotify() }
    }
    func turn(_ on: Bool) {
        guard !isWorking, on != isOn else { return }
        isWorking = true; problem = nil
        Task {
            defer { state = hooks.state(); isWorking = false }
            if on {
                guard await hooks.askToNotify() else { mayNotify = false; problem = "macOS isn't letting Sift send notifications, so there would be nothing to see. Allow them in System Settings, Notifications, Sift, then try again."; return }
                mayNotify = true
                var rule = SpaceWatch.load(); rule.warned = nil; SpaceWatch.save(rule)
                do { try hooks.start() } catch { problem = "macOS didn't let Sift turn this on. \(error.localizedDescription)" }
            } else {
                do { try await hooks.stop() } catch { problem = "macOS didn't let Sift turn this off. You can also do it in System Settings, General, Login Items. \(error.localizedDescription)" }
            }
        }
    }
    func set(_ limit: Int64) { self.limit = limit; SpaceWatch.save(LowSpace(limit: limit)) }
}

struct SpaceSheet: View {
    @ObservedObject var model: Model
    @ObservedObject var space: SpaceModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Low space warning").font(Theme.display(24)).accessibilityAddTraits(.isHeader)
            Text("Sift can tell you when your disk is getting full, even when it isn't open. macOS starts it for a moment every few hours to read how much is free, and then it closes again. It never scans or removes anything by itself.").fixedSize(horizontal: false, vertical: true)
            HStack { Text("Warn me"); Spacer(); if space.isWorking { ProgressView().controlSize(.small) }; Toggle("Warn me when space is low", isOn: Binding { space.isOn } set: { space.turn($0) }).toggleStyle(GrainSwitch()).disabled(space.isWorking).padding(1) }
            HStack {
                Text("When less than this is free"); Spacer()
                Picker("When less than this is free", selection: Binding { space.limit } set: { space.set($0) }) { ForEach(LowSpace.limits, id: \.self) { Text(bytes($0)).tag($0) } }.labelsHidden().fixedSize()
            }
            if let line = status { Label(line, systemImage: space.problem == nil && space.state != .needsApproval && space.mayNotify ? "checkmark.circle" : "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if space.state == .needsApproval { Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() } }
                Spacer(); Button("Done") { model.isSettingWarning = false }.buttonStyle(.main).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440).onAppear { space.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in space.refresh() }
    }
    private var status: String? {
        if let problem = space.problem { return problem }
        if space.isWorking { return nil }
        switch space.state {
        case .off: return "If you turn this on, macOS asks to allow notifications, and lists Sift under Login Items."
        case .needsApproval: return "macOS is waiting for you to allow Sift under Login Items in System Settings."
        case .on: return space.mayNotify ? "On. You have \(bytes(model.diskFree)) free now." : "Notifications for Sift are off in System Settings, so you wouldn't see the warning."
        }
    }
}

/// Clicking the warning opens Free Up Space.
@MainActor final class NoteReader: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NoteReader()
    weak var model: Model?
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { NoteReader.shared.model?.showSpace() }
    }
}
