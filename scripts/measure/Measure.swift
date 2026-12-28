import AppKit
import SiftCore
import SwiftUI

/// Goes through the main journeys three times with made-up data, then sits still. Only ever part of the test copy.
@MainActor enum Measure {
    private static var started = false, log = ""
    private static let out = ProcessInfo.processInfo.environment["MEASURE_OUT"] ?? "/dev/null"

    private final class Tape: @unchecked Sendable {
        private let lock = NSLock()
        private var readings: [Stage.Reading] = []
        func add(_ one: Stage.Reading) { lock.lock(); readings.append(one); lock.unlock() }
        func take() -> [Stage.Reading] { lock.lock(); defer { readings = []; lock.unlock() }; return readings.filter { $0.shown > 0 }.sorted { $0.shown < $1.shown } }
    }
    private struct Use { var cpu = 0.0, energy = 0.0, memory = 0 }
    private static func use() -> Use {
        var info = rusage_info_v6(), time = mach_timebase_info_data_t()
        mach_timebase_info(&time)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }
        let ticks = Double(info.ri_user_time + info.ri_system_time) * Double(time.numer) / Double(time.denom)
        return Use(cpu: ticks / 1e9, energy: Double(info.ri_energy_nj) / 1e9, memory: Int(info.ri_phys_footprint / 1_000_000))
    }
    private static func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private static func note(_ line: String) { log += line + "\n"; try? log.write(toFile: out + ".part", atomically: true, encoding: .utf8) }

    static func run(_ model: Model) {
        guard !started else { return }
        started = true
        // Never in someone's real home folder.
        guard NSHomeDirectory().hasSuffix("/sift-measure-home") else { exit(3) }
        Task { await journey(model); try? log.write(toFile: out, atomically: true, encoding: .utf8); exit(0) }
    }

    private static func fill(_ model: Model) {
        let unit: Int64 = 50_000_000, kinds = Array(CleanCategory.allCases.prefix(6))
        var apps: [AppFinding] = [], clean: [CleanItem] = [], hidden: [(String, Int64)] = []
        for i in 0..<60 { apps.append(AppFinding(madeUp: "Sample \(i)", size: Int64(i % 9 + 1) * unit * 10)) }
        for i in 0..<120 { clean.append(CleanItem(madeUp: "Cache \(i)", kinds[i % kinds.count], size: Int64(i % 13 + 1) * unit)) }
        for i in 0..<30 { hidden.append(("Thing \(i)", Int64(i + 1) * unit * 2)) }
        model.bloat = BloatReport(madeUp: apps); model.hidden = HiddenReport(madeUp: hidden); model.clean = clean
        model.isFresh = true; model.hasFullAccess = true; model.refreshDisk()
    }

    private static func journey(_ model: Model) async {
        await wait(1.5)
        guard let window = NSApp.windows.first(where: \.isVisible) else { note("No window."); return }
        window.title = "Test copy, made-up data"; window.setContentSize(NSSize(width: 1000, height: 700))
        model.world.isPlain = false; fill(model); await wait(3)
        guard let stage = model.world.view?.stage else { note("This Mac can't draw the grains."); return }
        let tape = Tape(), world = model.world
        stage.measure { tape.add($0) }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { note("Low Power Mode is on, so Sift draws at half speed.") }
        let start = use(), began = Date()
        var frames = 0, late = 0, slowest = 0.0
        func sum(_ name: String) async {
            await wait(0.3)
            let shown = tape.take(), gaps = zip(shown.dropFirst(), shown).filter { !$0.0.starts }.map { ($0.shown - $1.shown) * 1000 }
            guard let worst = gaps.max() else { note("\(name): nothing was shown. Keep the window in view."); return }
            let over = gaps.filter { $0 > 33.4 }.count
            frames += shown.count; late += over; slowest = max(slowest, worst)
            note(String(format: "%@: %d frames, %.1f a second, longest %.1f ms, %d over 33 ms", name, shown.count, 1000 * Double(gaps.count) / gaps.reduce(0, +), worst, over))
        }
        for round in 1...max(1, Int(ProcessInfo.processInfo.environment["MEASURE_ROUNDS"] ?? "") ?? 3) {
            note("Round \(round)")
            world.home(); await wait(2); _ = tape.take()
            for _ in 0..<2 { world.openDisk(); await wait(1.4); world.home(); await wait(1.4) }; await sum("opening the disk")
            world.openDisk(); await wait(1.4); for place in world.root.children.prefix(3) { world.go(to: place); await wait(1.3) }; await sum("going in")
            world.openDisk(); await wait(1.4); for i in 0..<240 { stage.zoom(by: i < 120 ? 1.02 : 1 / 1.02, around: CGPoint(x: 420, y: 420)); try? await Task.sleep(for: .milliseconds(16)) }; await sum("pinching")
            for page in [Page.cleanup, .overview, .apps, .overview, .hidden, .overview] { model.open(page); await wait(1.2) }; await sum("between pages")
            model.setMesh(); await wait(1.4); for i in 0..<8 { world.mesh?.smallest = [0, 100_000_000, 250_000_000, 500_000_000][i % 4]; await wait(0.8) }; world.mesh = nil; await wait(1.4); await sum("the sieve")
            model.open(.cleanup); await wait(1); model.startDeck(); await wait(1); for i in 0..<8 { model.decide { if i % 2 == 0 { _ = $0.letGo() } else { $0.keep() } }; await wait(0.5) }; model.deck = nil; await sum("one at a time")
            for _ in 0..<12 { model.open(.apps); await wait(0.09); model.open(.overview); await wait(0.07); world.openDisk(); await wait(0.08); world.home(); await wait(0.06) }; await wait(1.4); await sum("interrupting everything")
        }
        stage.measure(nil)
        let end = use(), moving = Date().timeIntervalSince(began)
        note(String(format: "Moving: %d frames, %d over 33 ms, longest %.1f ms. %.0f s took %.1f s of processor time and %.1f J. Memory %d MB.", frames, late, slowest, moving, end.cpu - start.cpu, end.energy - start.energy, end.memory))
        world.home(); await wait(10)
        let idle = Double(CommandLine.arguments.last ?? "") ?? 60, before = use(), drawn = stage.frames, from = Date()
        // Someone using the Mac makes the window answer the pointer, so that is counted too.
        var looks = 0, seen = 0, touches = 0
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .any) { touches += 1; return $0 }
        defer { monitor.map(NSEvent.removeMonitor) }
        while Date().timeIntervalSince(from) < idle { await wait(5); looks += 1; if window.occlusionState.contains(.visible) { seen += 1 } }
        let after = use(), rested = Date().timeIntervalSince(from)
        note(String(format: "Still: %.0f s, %.3f%% of a core, %d frames, %.3f J. Memory %d MB. In view %d of %d times, in front: %@, events: %d.", rested, (after.cpu - before.cpu) / rested * 100, stage.frames - drawn, after.energy - before.energy, after.memory, seen, looks, NSApp.isActive ? "yes" : "no", touches))
    }
}
