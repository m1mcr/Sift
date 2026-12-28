import AppKit
import CoreServices
import SiftCore
import SiftField
import SwiftUI

/// Opening to an answer. The last scan's results show at once, dated, while Sift looks again.
/// They are only for looking at: a review never opens on them. It waits until a new scan has judged the same things.
extension Model {
    struct Results: Sendable { let bloat: BloatReport, hidden: HiddenReport, clean: [CleanItem], started: Date, isLimited: Bool }

    /// Shows what the last scan found, if it can be trusted. Reading it happens to one side.
    func restore() {
        guard clean == nil, !isScanning else { isRestoring = false; return }
        isRestoring = true
        Task {
            let (scan, past) = await Task.detached(priority: .userInitiated) { (Saved.load(), Saved.past()) }.value
            isRestoring = false
            pastScans = past
            // A scan someone started in the meantime knows better.
            guard let scan, clean == nil, !isScanning else { return }
            bloat = scan.bloat; hidden = scan.hidden; clean = scan.clean
            chosen = Set(scan.clean.filter { $0.category.selectedByDefault && canClean($0) }.map(\.id))
            shownDate = scan.date; isFresh = false
            work(out: PastScan(scan))
            refreshDisk()
            // Looking again costs some battery, so a very recent answer is left alone, and so is a Mac that has little to spare.
            if Date().timeIntervalSince(scan.date) > 600, !Power.isLight { scanQuietly() }
        }
    }

    /// Results come in when nobody is in the middle of choosing from the old ones.
    func deliver(_ results: Results) {
        guard deck == nil, request == nil, !isRemoving, world.mesh == nil || waiting != nil else { held = results; return }
        held = nil
        let known = Set((clean ?? []).map(\.id)), before = chosen, wasEmpty = clean == nil || !keepsChoices
        bloat = results.bloat; hidden = results.hidden; clean = results.clean
        // What someone ticked or unticked stays that way. Only things Sift hadn't seen start from the usual choice.
        chosen = Set(results.clean.filter { canClean($0) && (wasEmpty || !known.contains($0.id) ? $0.category.selectedByDefault : before.contains($0.id)) }.map(\.id))
        scannedAt = results.started; shownDate = results.started; isFresh = true; knownApps = appsAtStart; worldIsOld = true; keepsChoices = true
        // Something removed while the scan was running may still be in what it found.
        let gone = history.filter { $0.date >= results.started && $0.languageFolders == nil && !FileManager.default.fileExists(atPath: $0.original) }.map(\.original)
        if gone.isEmpty { refreshDisk() } else { forget(gone) }
        keep(results)
        let next = waiting; waiting = nil
        next?()
    }
    func deliverHeld() { if let held { DispatchQueue.main.async { [weak self] in if self?.held != nil { self?.deliver(held) } } } }

    private func keep(_ results: Results) {
        let scan = SavedScan(date: results.started, isLimited: results.isLimited, total: diskTotal, free: diskFree, clean: results.clean, bloat: results.bloat, hidden: results.hidden), past = PastScan(scan)
        work(out: past)
        guard keepsResults else { return }
        Task { [weak self] in
            // Nearly full or not, a failed save only means the next start shows less.
            let all = await Task.detached(priority: .utility) { try? Saved.save(scan); try? Saved.remember(past); return Saved.past() }.value
            self?.pastScans = all
        }
    }
    private func work(out now: PastScan) { change = Saved.changes(now, since: pastScans) }

    /// Forgets the saved results. History isn't touched, since it is needed to put things back.
    func forgetSaved() {
        do { try Saved.clear(); pastScans = []; change = nil; notice = Notice(title: "Saved results cleared", message: "Sift will start empty next time, unless you scan again. History is unchanged.") }
        catch { notice = Notice(title: "That didn't work", message: error.localizedDescription) }
    }

    /// Runs `action` once the results on screen come from a scan made since Sift was opened.
    func whenFresh(_ action: @escaping () -> Void) {
        if isFresh || clean == nil { action(); return }
        waiting = action
        if !isScanning { scanQuietly() }
    }
    func stopWaiting() { waiting = nil }

    /// The same thing as `pick`, as the new scan sees it. Nil when it is gone, or is no longer what it was.
    func renewer(for picks: [Pick]) -> () -> [Pick] {
        let leftovers = Set((bloat?.leftovers ?? []).map { Pick.leftover($0).id }), cleaned = Dictionary((clean ?? []).compactMap { item in item.parts.first.map { ($0.path, item.id) } }, uniquingKeysWith: { a, _ in a })
        return { [weak self] in
            guard let self else { return [] }
            return picks.compactMap { pick in
                if let app = pick.app { return self.bloat?.apps.first { $0.path == app.path && $0.bundleID == app.bundleID }.map(self.pick) }
                if leftovers.contains(pick.id) { return (self.bloat?.leftovers ?? []).map(Pick.leftover).first { $0.id == pick.id } }
                if let id = cleaned[pick.id], let item = self.clean?.first(where: { $0.id == id }) { return self.pick(item) }
                if cleaned[pick.id] != nil { return nil }
                var info = stat()
                return lstat(pick.id, &info) == 0 ? pick : nil
            }
        }
    }

    /// How old the answer on screen is, in words.
    var age: String? {
        guard let shownDate, !isFresh else { return nil }
        let day = Calendar.current.isDateInToday(shownDate) ? "today" : Calendar.current.isDateInYesterday(shownDate) ? "yesterday" : shownDate.formatted(.dateTime.day().month(.wide))
        return "From \(day) at \(shownDate.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: Following the disk while Sift is open

    /// Files under something Clean Up lists have changed, so just those things are measured again.
    func touched(_ paths: [String]) {
        guard isFresh, !isScanning, !isRemoving, deck == nil, request == nil, let clean else { return }
        if paths.contains(where: { path in ["/Applications/", NSHomeDirectory() + "/Applications/"].contains { path.hasPrefix($0) && AppFolders.isNews(path.dropFirst($0.count)) } }) {
            // Opening an app marks its folder as used, which is no reason to scan.
            let now = AppFolders.all(); if now != knownApps { scanQuietly(); return }
        }
        let hit = clean.filter { item in item.parts.contains { part in paths.contains { $0 == part.path || $0.hasPrefix(part.path + "/") } } }.prefix(12)
        guard !hit.isEmpty else { return }
        let access = access, started = scannedAt, began = ContinuousClock.now
        Task {
            let sizes = await Task.detached(priority: .utility) { hit.map { ($0.id, $0.parts.map { RemovalItem(path: $0.path, size: DiskWalker.size(of: $0.path, access: access)) }) } }.value
            watcher.cost(began.duration(to: .now))
            guard started == scannedAt, deck == nil, request == nil, !isRemoving, var all = self.clean else { return }
            var isNew = false
            for (id, parts) in sizes { if let i = all.firstIndex(where: { $0.id == id }), all[i].parts != parts { all[i].parts = parts; isNew = true } }
            if isNew { self.clean = all; refreshDisk() }
        }
    }
}

/// Hears from macOS when files change, so that Sift never has to go and look. It stops while the window is out of sight.
@MainActor final class Watcher {
    private var stream: FSEventStreamRef?, waiting = Set<String>(), last = Date.distantPast, isDue = false, pause = 120.0
    private let act: ([String]) -> Void
    init(_ act: @escaping ([String]) -> Void) { self.act = act }

    func start() {
        guard stream == nil else { return }
        let home = NSHomeDirectory(), paths = ["/Applications", home + "/Applications", home + "/Library/Caches", home + "/Library/Logs"].filter { FileManager.default.fileExists(atPath: $0) }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
            MainActor.assumeIsolated { Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue().heard(paths) }
        }
        guard let made = FSEventStreamCreate(nil, heard, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 15, FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagIgnoreSelf)) else { return }
        FSEventStreamSetDispatchQueue(made, .main); FSEventStreamStart(made); stream = made
    }
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream); self.stream = nil; waiting = []
    }
    /// Measuring a large, busy cache takes work, so the longer it took, the longer the wait before the next time. This keeps it under a twentieth of a percent of one core.
    func cost(_ time: Duration) { pause = Self.pause(after: time) }
    nonisolated static func pause(after time: Duration) -> Double { min(max(120, Double(time.components.seconds) * 2000 + Double(time.components.attoseconds) / 1e18 * 2000), 7200) }

    /// Caches change all the time, so news is gathered and passed on at most every two minutes.
    private func heard(_ paths: [String]) {
        for path in paths where waiting.count < 500 { waiting.insert(path.hasSuffix("/") ? String(path.dropLast()) : path) }
        guard !isDue, !waiting.isEmpty else { return }
        isDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(pause - Date().timeIntervalSince(last), 1)) { [weak self] in
            guard let self else { return }
            isDue = false; last = Date()
            let all = Array(waiting); waiting = []
            if stream != nil, !all.isEmpty { act(all) }
        }
    }
}

enum AppFolders {
    /// Every app and when it was last changed, down to a folder in a folder. Marking one as used changes neither.
    static func all(in roots: [String] = ["/Applications", NSHomeDirectory() + "/Applications"]) -> [String: Date] {
        let fm = FileManager.default; var found: [String: Date] = [:]
        func look(_ folder: String, _ depth: Int) {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
                let path = folder + "/" + name; var info = stat()
                guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
                if name.hasSuffix(".app") {
                    if stat(path + "/Contents", &info) != 0 { _ = stat(path, &info) }
                    found[path] = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
                } else if depth < 2 { look(path, depth + 1) }
            }
        }
        for root in roots { look(root, 0) }
        return found
    }
    /// Whether a change below an Applications folder means an app came or went, also in a folder of apps. Changes inside an app don't count.
    static func isNews(_ path: Substring) -> Bool {
        let parts = path.split(separator: "/")
        return parts.count <= 3 && !parts.dropLast().contains { $0.hasSuffix(".app") }
    }
}
