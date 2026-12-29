import Combine
import Foundation

/// What became of one "Clean system files" job.
public struct JobResult: Identifiable, Equatable, Sendable {
    public enum Outcome: Sendable { case removed, nothing, partly, failed, cancelled }
    public let job: MaintenanceTask, outcome: Outcome, message: String
    public var id: String { job.id }
    public var ok: Bool { outcome == .removed || outcome == .nothing }

    /// Counts decide what is said, never whether a tool claimed to have worked.
    static func counted(_ job: MaintenanceTask, _ what: (one: String, many: String), found: Int, stayed: Int, freed: Int64? = nil, reason: String) -> JobResult {
        func count(_ number: Int) -> String { "\(number.formatted()) \(number == 1 ? what.one : what.many)" }
        let gone = max(found - stayed, 0), why = reason.isEmpty ? "" : " Reason: \(reason)."
        let size = freed.map { " (" + ByteCountFormatter.string(fromByteCount: max($0, 0), countStyle: .file) + ")" } ?? ""
        if gone == 0 {
            if stayed > 0 { return JobResult(job: job, outcome: .failed, message: "Nothing was removed. \(count(stayed)) stayed." + why) }
            return reason.isEmpty ? JobResult(job: job, outcome: .nothing, message: "Nothing to remove.") : JobResult(job: job, outcome: .failed, message: "Sift couldn't look at everything there." + why)
        }
        if stayed == 0, reason.isEmpty { return JobResult(job: job, outcome: .removed, message: "\(count(gone)) removed\(size).") }
        return JobResult(job: job, outcome: .partly, message: "\(count(gone)) removed\(size). " + (stayed > 0 ? "\(stayed.formatted()) stayed." : "Some may have been left.") + why)
    }
}

/// Runs any number of "Clean system files" jobs. Those that need a password share one script and one password window.
public enum SystemClean {
    /// Where the jobs work and what they use. The checks swap in temporary folders and stand-in tools, so nothing real is touched.
    struct Places: Sendable {
        var logs = "/private/var/log", reports = "/Library/Logs/DiagnosticReports", cores = "/cores"
        var tmutil = "/usr/bin/tmutil", purge = "/usr/sbin/purge", cancel = "/usr/bin/cancel", lpstat = "/usr/bin/lpstat"
        /// Says which password job is running. Only an administrator can write in this folder, so nobody can plant a link there.
        var progress = "/private/var/run/local.sift.clean"
        var trash = NSHomeDirectory() + "/.Trash", home = NSHomeDirectory()
        /// Where Firefox's old file is copied. Nil means the real Trash.
        var firefoxCopies: String?
        var admin: @Sendable (_ script: String, _ reason: String) async -> CommandResult = { await Command.admin($0, reason: $1) }
    }

    /// In the order they run. The password jobs come first, so the window appears while someone is still looking,
    /// and the Trash is emptied before Firefox puts its safety copy there.
    public static func order(_ jobs: some Sequence<MaintenanceTask>) -> [MaintenanceTask] {
        let all: [MaintenanceTask] = [.systemLogs, .systemReports, .coreDumps, .snapshots, .memory, .printJobs, .emptyTrash, .firefoxHistory], chosen = Set(jobs)
        return all.filter(chosen.contains)
    }

    /// `step` hears which job is running, and nil while macOS waits for the password. `done` hears each result as it is known.
    static func run(_ jobs: [MaintenanceTask], in places: Places = Places(), step: @escaping @Sendable (MaintenanceTask?) async -> Void = { _ in }, done: @escaping @Sendable (JobResult) async -> Void = { _ in }) async -> [JobResult] {
        let jobs = order(jobs), locked = jobs.filter(\.needsPassword)
        var results: [JobResult] = []
        if !locked.isEmpty {
            await step(nil)
            let started = Date()
            let watch = Task {
                var last: MaintenanceTask?
                while !Task.isCancelled {
                    if let job = running(places, since: started), job != last, locked.contains(job) { last = job; await step(job) }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
            let answer = await places.admin(script(for: locked, in: places), reason(locked))
            watch.cancel(); await watch.value
            for job in locked { let one = read(job, from: answer); results.append(one); await done(one) }
        }
        for job in jobs where !job.needsPassword {
            await step(job)
            let one: JobResult
            switch job {
            case .printJobs: one = await cancelPrinting(places)
            case .emptyTrash: one = await Task.detached { Trash.clear(places.trash) }.value
            default: one = await FirefoxHistory.clear(home: places.home, backups: places.firefoxCopies)
            }
            results.append(one); await done(one)
        }
        return results
    }

    /// Shown in macOS's password window.
    static func reason(_ jobs: [MaintenanceTask]) -> String {
        "run \(jobs.count == 1 ? "this job" : "these \(jobs.count) jobs"): " + jobs.map(\.title).joined(separator: ", ")
    }

    private static func running(_ places: Places, since: Date) -> MaintenanceTask? {
        // One left behind by an earlier run says nothing about this one.
        guard let changed = (try? FileManager.default.attributesOfItem(atPath: places.progress))?[.modificationDate] as? Date, changed >= since.addingTimeInterval(-1),
              let text = try? String(contentsOfFile: places.progress, encoding: .utf8) else { return nil }
        return MaintenanceTask(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: The password jobs

    /// Made only of the fixed text below. Every job runs whatever happened to the one before, and reports numbers it counted itself.
    static func script(for jobs: [MaintenanceTask], in places: Places = Places()) -> String {
        let q = Command.quoted
        let parts = order(jobs).compactMap { job -> String? in
            switch job {
            case .systemLogs: "files systemLogs \(q(places.logs)) -xdev -type f \\( -name '*.gz' -o -name '*.bz2' \\)"
            case .systemReports: "files systemReports \(q(places.reports)) -xdev -mindepth 1 -type f"
            case .coreDumps: "files coreDumps \(q(places.cores)) -xdev -maxdepth 1 -type f -name 'core.*'"
            case .snapshots: "snapshots \(q(places.tmutil))"
            case .memory: "memory \(q(places.purge))"
            default: nil
            }
        }
        return """
        export LC_ALL=C PATH=/usr/bin:/bin:/usr/sbin:/sbin
        umask 022
        now() { { echo "$1" > \(q(places.progress)); } 2>/dev/null || :; }
        why() { sed 's/.*: //' | sort -u | head -3 | tr '\\r\\n' '  ' | cut -c1-200; }
        measure() { find "$@" -exec stat -f %b {} + 2>/dev/null | awk '{ n++; b += $1 } END { printf "%d %.0f", n, b * 512 }'; }
        files() {
          job=$1; shift; now $job
          if [ ! -d "$1" ]; then echo "SIFT $job 0 0 0 0 "; return; fi
          before=$(measure "$@")
          problem=$(find "$@" -delete 2>&1 >/dev/null | why)
          echo "SIFT $job $before $(measure "$@") $problem"
        }
        snapshots() {
          now snapshots
          if ! list=$("$1" listlocalsnapshotdates / 2>&1); then echo "SIFT snapshots unknown $(echo "$list" | why)"; return; fi
          found=0; stayed=0; problem=
          for d in $(echo "$list" | grep -E '^[0-9][0-9-]+$'); do
            found=$((found + 1))
            said=$("$1" deletelocalsnapshots "$d" 2>&1); code=$?
            [ $code -ne 0 ] || said=
            if [ $code -ne 0 ] || "$1" listlocalsnapshotdates / 2>/dev/null | grep -qxF "$d"; then
              stayed=$((stayed + 1)); problem="$problem$(echo "${said:-macOS kept it}" | tail -1)
        "
            fi
          done
          echo "SIFT snapshots $found 0 $stayed 0 $(printf %s "$problem" | why)"
        }
        memory() { now memory; said=$("$1" 2>&1); echo "SIFT memory exit $? $(echo "$said" | why)"; }
        \(parts.joined(separator: "\n"))
        rm -f \(q(places.progress))
        exit 0
        """
    }

    static func read(_ job: MaintenanceTask, from answer: CommandResult) -> JobResult {
        if answer.status == -128 { return JobResult(job: job, outcome: .cancelled, message: "The password window was cancelled, so this didn't run.") }
        // osascript hands lines back with old Mac line endings.
        let lines = answer.output.split(whereSeparator: \.isNewline).map { $0.split(separator: " ", omittingEmptySubsequences: false).map(String.init) }
        guard let words = lines.last(where: { $0.count > 3 && $0[0] == "SIFT" && $0[1] == job.rawValue })?.dropFirst(2).map({ $0 }) else {
            return JobResult(job: job, outcome: .failed, message: "This didn't report back, so Sift can't say what it did." + (answer.problem.map { " " + $0 } ?? ""))
        }
        func reason(_ from: Int) -> String { plain(words.dropFirst(from).joined(separator: " ")) }
        if words[0] == "unknown" { return JobResult(job: job, outcome: .failed, message: "macOS wouldn't list the snapshots, so none were removed. Reason: \(reason(1)).") }
        if words[0] == "exit" {
            return words[1] == "0" ? JobResult(job: job, outcome: .removed, message: "Inactive memory cleared.")
                : JobResult(job: job, outcome: .failed, message: "Memory wasn't cleared." + (reason(2).isEmpty ? " It ended with error \(words[1])." : " Reason: \(reason(2))."))
        }
        guard words.count >= 4, let found = Int(words[0]), let before = Int64(words[1]), let stayed = Int(words[2]), let after = Int64(words[3]) else {
            return JobResult(job: job, outcome: .failed, message: "Sift couldn't read what this did.")
        }
        return .counted(job, job == .snapshots ? ("snapshot", "snapshots") : ("file", "files"), found: found, stayed: stayed, freed: job == .snapshots ? nil : before - after, reason: reason(4))
    }

    static func plain(_ reason: String) -> String {
        reason.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(["."]))
            .replacingOccurrences(of: "Operation not permitted", with: "macOS protects them").replacingOccurrences(of: "Permission denied", with: "macOS doesn't allow it")
    }

    // MARK: Printing

    private static func cancelPrinting(_ places: Places) async -> JobResult {
        func waiting() async -> Int? {
            let list = await Command.run(places.lpstat, ["-o"])
            return list.status == 0 ? list.output.split(whereSeparator: \.isNewline).count : nil
        }
        let before = await waiting()
        if before == 0 { return JobResult(job: .printJobs, outcome: .nothing, message: "Nothing was waiting to print.") }
        let result = await Command.run(places.cancel, ["-a"])
        let reason = plain(result.problem?.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
        // Without both counts, only the tool's own answer is left to go by, and the message says no more than that.
        guard let before, let after = await waiting() else {
            return result.status == 0 ? JobResult(job: .printJobs, outcome: .removed, message: "macOS accepted the request to cancel everything waiting to print.")
                : JobResult(job: .printJobs, outcome: .failed, message: "Printing wasn't cancelled. Reason: \(reason).")
        }
        return .counted(.printJobs, ("print job", "print jobs"), found: before, stayed: after, reason: reason)
    }
}

/// One review, one run and its results. It can only be started once, however often the button is clicked.
@MainActor public final class CleanRun: ObservableObject, Identifiable {
    public enum Phase: Sendable { case asking, running, finished }
    public nonisolated let id = UUID()
    public let jobs: [MaintenanceTask]
    @Published public private(set) var phase = Phase.asking
    /// Nil with `phase` running means macOS is waiting for the password.
    @Published public private(set) var current: MaintenanceTask?
    @Published public private(set) var results: [MaintenanceTask: JobResult] = [:]
    private let places: SystemClean.Places

    init(_ jobs: some Sequence<MaintenanceTask>, places: SystemClean.Places) { self.jobs = SystemClean.order(jobs); self.places = places }
    public convenience init(_ jobs: some Sequence<MaintenanceTask>) { self.init(jobs, places: SystemClean.Places()) }

    /// False if it was already started.
    @discardableResult public func start() async -> Bool {
        guard phase == .asking, !jobs.isEmpty else { return false }
        phase = .running
        _ = await SystemClean.run(jobs, in: places, step: { job in await self.set(job) }, done: { result in await self.add(result) })
        current = nil
        phase = .finished
        return true
    }
    private func set(_ job: MaintenanceTask?) { current = job }
    private func add(_ result: JobResult) { results[result.job] = result }

    /// Says how it went as a whole, without calling anything done that wasn't.
    public var summary: String {
        let all = jobs.compactMap { results[$0]?.outcome }, bad = all.filter { $0 == .failed || $0 == .partly }.count, stopped = all.filter { $0 == .cancelled }.count
        if stopped == all.count { return "Cancelled" }
        if bad == 0, stopped == 0 { return all.allSatisfy { $0 == .nothing } ? "Nothing to remove" : "Finished" }
        return [bad == 0 ? nil : "\(bad) didn't fully work", stopped == 0 ? nil : "\(stopped) cancelled"].compactMap { $0 }.joined(separator: ", ")
    }
}
