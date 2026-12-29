import Foundation
@testable import SiftCore

// The "Clean system files" jobs, in temporary folders with stand-in tools. The password step is replaced by the same AppleScript without the administrator part.

/// Counts what was asked for, from any thread.
private final class Tally: @unchecked Sendable {
    private let lock = NSLock(); private var lines: [String] = []
    func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}

private struct Bench {
    let root: String, asked = Tally(), steps = Tally()
    var places = SystemClean.Places()
    let files = FileManager.default

    init(cancels: Bool = false, empty: Bool = false) throws {
        root = try fixture(["keep.txt": 1, "logs/plain.log": 10, "logs/deep/plain.txt": 10, "reports/.x": 0, "cores/other": 10, "trash/.DS_Store": 4, "fx/Library/Application Support/Firefox/Profiles/a.default/prefs.js": 5, "copies/x": 1, "bin/x": 1])
        try files.removeItem(atPath: root + "/reports/.x")
        if !empty {
            for (path, size) in ["logs/a.gz": 5000, "logs/deep/b.bz2": 9000, "logs/odd ' name\n$(touch hacked).gz": 10, "reports/one.ips": 100, "reports/in/two.diag": 100, "cores/core.12": 20_000, "trash/film.mov": 50_000, "trash/folder/a": 10] {
                let url = URL(fileURLWithPath: root + "/" + path)
                try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(count: size).write(to: url)
            }
            // Reached through a link, so it isn't part of the logs.
            try Data(count: 10).write(to: URL(fileURLWithPath: root + "/bin/outside.gz"))
            try files.createSymbolicLink(atPath: root + "/logs/link", withDestinationPath: root + "/bin")
        }
        try write("snaps", empty ? "" : "2026-12-01-010000\n2026-12-02-010000\n2026-12-03-010000\n")
        try write("queue", empty ? "" : "Printer-1 me 1024 Tue\nPrinter-2 me 2048 Tue\n")
        try tool("tmutil", """
        case "$1" in
        listlocalsnapshotdates) echo "Snapshot dates for disk /:"; cat '\(root)/snaps' ;;
        deletelocalsnapshots) echo "$2" >> '\(root)/tried'
          if [ -f '\(root)/stuck' ] && [ "$2" = 2026-12-02-010000 ]; then echo "tmutil: $2: Resource busy" >&2; exit 1; fi
          grep -vxF "$2" '\(root)/snaps' > '\(root)/snaps2'; mv '\(root)/snaps2' '\(root)/snaps'; echo "Deleted local snapshot '$2'" ;;
        esac
        """)
        try tool("purge", "sleep 0.5; echo ran >> '\(root)/purged'; [ ! -f '\(root)/nopurge' ] || { echo 'purge: Unable to purge disk buffers: Operation not permitted' >&2; exit 1; }")
        try tool("lpstat", "cat '\(root)/queue'")
        try tool("cancel", "[ ! -f '\(root)/noprint' ] || { echo 'cancel: The printer refused' >&2; exit 1; }; : > '\(root)/queue'")
        places.logs = root + "/logs"; places.reports = root + "/reports"; places.cores = root + "/cores"
        places.tmutil = root + "/bin/tmutil"; places.purge = root + "/bin/purge"; places.cancel = root + "/bin/cancel"; places.lpstat = root + "/bin/lpstat"
        places.progress = root + "/progress"; places.trash = root + "/trash"; places.home = root + "/fx"; places.firefoxCopies = root + "/trash"
        let asked = asked
        places.admin = { script, reason in
            asked.add(reason)
            if cancels { return CommandResult(status: -128, output: "", errors: "") }
            return await Command.run("/usr/bin/osascript", ["-e", "on run argv\ndo shell script (item 1 of argv)\nend run", script])
        }
    }
    func write(_ name: String, _ text: String) throws { try text.write(toFile: root + "/" + name, atomically: true, encoding: .utf8) }
    func tool(_ name: String, _ body: String) throws {
        try write("bin/" + name, "#!/bin/sh\n" + body + "\n"); chmod(root + "/bin/" + name, 0o755)
    }
    var database: String { root + "/fx/Library/Application Support/Firefox/Profiles/a.default/places.sqlite" }
    func firefox(visits: Bool = true) async {
        _ = await Command.run("/usr/bin/sqlite3", [database, "CREATE TABLE moz_places (id INTEGER PRIMARY KEY, visit_count INTEGER, last_visit_date INTEGER, foreign_count INTEGER); CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, place_id INTEGER); CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, fk INTEGER); INSERT INTO moz_places VALUES (1, 0, NULL, 1); INSERT INTO moz_bookmarks VALUES (1, 1);" + (visits ? "INSERT INTO moz_places VALUES (2, 3, 9, 0); INSERT INTO moz_historyvisits VALUES (1, 2), (2, 2);" : "")])
    }
    func has(_ path: String) -> Bool { files.fileExists(atPath: root + "/" + path) }
    func run(_ jobs: [MaintenanceTask]) async -> [MaintenanceTask: JobResult] {
        let steps = steps
        let all = await SystemClean.run(jobs, in: places, step: { steps.add($0?.rawValue ?? "password") })
        expect(all.map(\.job) == SystemClean.order(jobs))
        return Dictionary(uniqueKeysWithValues: all.map { ($0.job, $0) })
    }
    func clear() { chmod(root + "/logs/deep", 0o755); chmod(root + "/trash/folder", 0o755); try? files.removeItem(atPath: root) }
}

private let everyJob = MaintenanceTask.allCases.filter { $0.group == .clean }

func cleanJobsAllRunAndTellTheTruth() async throws {
    // All of them: one password window, every job, in order.
    var bench = try Bench(); await bench.firefox()
    var got = await bench.run(everyJob)
    expect(got.count == 8 && bench.asked.all.count == 1 && got.values.allSatisfy { $0.outcome == .removed })
    if !got.values.allSatisfy({ $0.outcome == .removed }) { print(got.values.map { "\($0.job): \($0.message)" }.joined(separator: "\n")) }
    expect(got[.systemLogs]!.message.hasPrefix("3 files removed") && got[.systemReports]!.message.hasPrefix("2 files removed") && got[.coreDumps]!.message.hasPrefix("1 file removed"))
    expect(got[.snapshots]!.message == "3 snapshots removed." && got[.printJobs]!.message == "2 print jobs removed." && got[.firefoxHistory]!.message.hasPrefix("2 visits"))
    expect(bench.has("logs/plain.log") && bench.has("logs/deep/plain.txt") && bench.has("cores/other") && bench.has("bin/outside.gz") && bench.has("keep.txt") && !bench.has("hacked") && !bench.has("logs/hacked"))
    // Firefox's safety copy arrives after the Trash was emptied, so it is still there.
    let left = try bench.files.contentsOfDirectory(atPath: bench.root + "/trash"); expect(left.count == 1 && left[0].hasPrefix("Firefox history"))
    // The slow job was seen running, and the note about it is gone.
    expect(bench.steps.all.first == "password" && bench.steps.all.contains("memory") && bench.steps.all.suffix(3) == ["printJobs", "emptyTrash", "firefoxHistory"] && !bench.has("progress"))
    // Again straight away: nothing is left, and nothing claims otherwise. Memory can always be cleared.
    try bench.files.removeItem(atPath: bench.root + "/trash/" + left[0])
    got = await bench.run(everyJob)
    expect(got.values.filter { $0.outcome == .nothing }.count == 7 && got[.memory]!.outcome == .removed)
    bench.clear()

    // Some of them: the others are left alone.
    bench = try Bench()
    got = await bench.run([.memory, .coreDumps, .printJobs])
    expect(got.count == 3 && got.values.allSatisfy(\.ok) && bench.has("logs/a.gz") && bench.has("reports/one.ips") && bench.has("trash/film.mov") && !bench.has("tried") && !bench.has("cores/core.12"))
    bench.clear()

    // Trouble in the middle: the ones after it still run, and the snapshots after the stuck one still go.
    bench = try Bench(); await bench.firefox()
    try bench.write("stuck", ""); try bench.write("nopurge", ""); try bench.write("noprint", ""); chmod(bench.root + "/logs/deep", 0o555); chmod(bench.root + "/trash/folder", 0o555)
    got = await bench.run(everyJob)
    expect(got[.systemLogs]!.outcome == .partly && got[.systemLogs]!.message.contains("2 files removed") && got[.systemLogs]!.message.contains("1 stayed. Reason: macOS doesn't allow it."))
    expect(got[.systemReports]!.outcome == .removed && got[.coreDumps]!.outcome == .removed)
    expect(got[.snapshots]!.outcome == .partly && got[.snapshots]!.message == "2 snapshots removed. 1 stayed. Reason: Resource busy.")
    expect(got[.memory]!.outcome == .failed && got[.memory]!.message.contains("macOS protects them"))
    expect(got[.printJobs]!.outcome == .failed && got[.printJobs]!.message.contains("2 print jobs stayed"))
    expect(got[.emptyTrash]!.outcome == .partly && got[.emptyTrash]!.message.contains("folder") && !bench.has("trash/film.mov") && got[.firefoxHistory]!.outcome == .removed)
    // With only protected files left, that is a failure and not "Done".
    got = await bench.run([.systemLogs]); expect(got[.systemLogs]!.outcome == .failed && got[.systemLogs]!.message.hasPrefix("Nothing was removed."))
    bench.clear()
}

func cleanJobsOutsideThePasswordWindow() async throws {
    // Cancelled: the password jobs say so, and the rest still run.
    var bench = try Bench(cancels: true); await bench.firefox()
    var got = await bench.run(everyJob)
    for job in everyJob { expect(got[job]!.outcome == (job.needsPassword ? .cancelled : .removed)) }
    expect(bench.asked.all.count == 1 && bench.has("logs/a.gz") && bench.has("cores/core.12") && !bench.has("tried") && !bench.has("purged"))
    bench.clear()

    // Nothing there, and folders that don't exist.
    bench = try Bench(empty: true); await bench.firefox(visits: false)
    try bench.files.removeItem(atPath: bench.root + "/cores")
    got = await bench.run(everyJob)
    for job in everyJob where job != .memory { expect(got[job]!.outcome == .nothing); if got[job]!.outcome != .nothing { print(job, got[job]!.message) } }
    // No copy is made when there is no history, and no password is asked for when no job needs one.
    expect(try bench.files.contentsOfDirectory(atPath: bench.root + "/trash").isEmpty)
    _ = await bench.run([.printJobs, .emptyTrash]); expect(bench.asked.all.count == 1)
    bench.clear()

    // Clicking Run twice runs once.
    bench = try Bench()
    let places = bench.places
    let run = await CleanRun(everyJob.filter { $0 != .firefoxHistory }, places: places)
    async let first = run.start(), second = run.start()
    let started = await [first, second]
    let again = await run.start(), summary = await run.summary, results = await run.results
    expect(started.filter { $0 }.count == 1 && !again && bench.asked.all.count == 1 && results.count == 7 && summary == "Finished")
    expect(try String(contentsOfFile: bench.root + "/purged", encoding: .utf8) == "ran\n" && String(contentsOfFile: bench.root + "/tried", encoding: .utf8).split(separator: "\n").count == 3)
    bench.clear()

    // The tools' own silence or refusal is never read as success.
    for answer in [CommandResult(status: 0, output: "", errors: ""), CommandResult(status: 1, output: "", errors: "Not authorised"), CommandResult(status: 0, output: "SIFT systemLogs what 1 2 3 ", errors: "")] {
        expect(SystemClean.read(.systemLogs, from: answer).outcome == .failed)
    }
    expect(SystemClean.read(.systemLogs, from: CommandResult(status: 0, output: "SIFT systemLogs 0 0 0 0 Operation not permitted", errors: "")).outcome == .failed)
    expect(SystemClean.read(.snapshots, from: CommandResult(status: 0, output: "SIFT snapshots unknown No such file\rSIFT memory exit 0 ", errors: "")).outcome == .failed)
}

/// What an administrator would run is the same text every time, and names only the places it should.
func cleanScriptsAreFixed() {
    let script = SystemClean.script(for: everyJob)
    expect(script == SystemClean.script(for: everyJob.reversed()))
    for part in ["files systemLogs '/private/var/log' -xdev -type f \\( -name '*.gz' -o -name '*.bz2' \\)", "files systemReports '/Library/Logs/DiagnosticReports' -xdev -mindepth 1 -type f", "files coreDumps '/cores' -xdev -maxdepth 1 -type f -name 'core.*'", "snapshots '/usr/bin/tmutil'", "memory '/usr/sbin/purge'"] { expect(script.contains("\n" + part + "\n")) }
    expect(!script.contains(NSHomeDirectory()) && !script.contains("/cancel") && !script.contains("moz_"))
    let one = SystemClean.script(for: [.memory, .emptyTrash]); expect(!one.contains("\nfiles ") && !one.contains("\nsnapshots '") && one.contains("\nmemory '"))
    expect(SystemClean.order([.firefoxHistory, .dock, .emptyTrash, .systemLogs]) == [.systemLogs, .emptyTrash, .firefoxHistory])
    expect(Set(SystemClean.order(MaintenanceTask.allCases)) == Set(everyJob))
}
