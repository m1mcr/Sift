import SiftCore
import SwiftUI

struct BrewAction: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let button: String
    var isRemoval = false
    let arguments: [String]
}

@MainActor final class BrewModel: ObservableObject {
    @Published var report: BrewReport?
    @Published var problem: String?
    @Published var isLoading = false
    @Published var working: String?
    @Published var log = ""
    @Published var action: BrewAction?
    @Published var query = ""
    @Published var found: (tools: [String], apps: [String])?
    @Published var isSearching = false
    @Published var tap = ""
    /// Which parts are unfolded.
    @Published var open: Set<String> = []

    func load() {
        guard !isLoading else { return }
        isLoading = true
        Task {
            let result = await Homebrew.read()
            if let report = result.report { self.report = report }
            problem = result.problem
            isLoading = false
        }
    }

    func run(_ title: String, _ arguments: [String]) {
        guard working == nil else { return }
        working = title
        log = ""
        Task {
            let result = await Homebrew.run(arguments)
            log = Homebrew.explain(result, arguments) ?? (title + ": done.\n" + result.output.suffix(1500)).trimmingCharacters(in: .whitespacesAndNewlines)
            working = nil
            load()
        }
    }

    func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard Homebrew.isName(text), !isSearching else { return }
        isSearching = true
        Task { found = await Homebrew.search(text); isSearching = false }
    }
}

struct BrewPage: View {
    @ObservedObject var model: Model
    @ObservedObject var brew: BrewModel

    /// The parts that open in place, for the search box too.
    static let parts: [(title: String, words: String)] = [("Install something new", "search add package app"), ("Tidy up", "cleanup old versions downloads autoremove unused doctor problems"), ("Extra sources (taps)", "tap repository add")]

    var body: some View {
        VStack(spacing: 0) {
            if Homebrew.tool == nil {
                EmptyPage("Homebrew isn't installed", description: Text("Homebrew installs command-line tools and apps. This page appears when you have it."))
            } else {
                HStack {
                    if let report = brew.report { Text("\(report.packages.count) packages, \(bytes(report.packages.reduce(0) { $0 + $1.size }))").foregroundStyle(.secondary) }
                    Spacer()
                    if brew.isLoading || brew.working != nil { ProgressView().controlSize(.small); Text(brew.working ?? "Reading").foregroundStyle(.secondary) }
                    Button("Check for Updates") { brew.run("Checking for updates", ["update"]) }.disabled(brew.working != nil)
                }
                .strip(top: true)
                if let report = brew.report {
                    list(report)
                    if let item = report.packages.first(where: { model.selected.contains($0.id) }) { bar(item) }
                } else {
                    EmptyPage(brew.problem == nil ? "Reading Homebrew" : "Homebrew couldn't be read", description: Text(brew.problem ?? ""))
                }
                if !brew.log.isEmpty {
                    Divider()
                    ScrollView { Text(brew.log).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }.frame(height: 110)
                }
            }
        }
        .onAppear { if Homebrew.tool != nil, brew.report == nil { brew.load() } }
        .alert(item: $brew.action) { action in
            let go = { brew.run(action.title, action.arguments) }
            return Alert(title: Text(action.title + "?"), message: Text(action.message), primaryButton: action.isRemoval ? .destructive(Text(action.button), action: go) : .default(Text(action.button), action: go), secondaryButton: .cancel())
        }
    }

    private func list(_ report: BrewReport) -> some View {
        let shown = report.packages.filter { model.matches($0.title) || model.matches($0.name) }
        let old = shown.filter { $0.newVersion != nil }
        return List(selection: model.single) {
            if !old.isEmpty {
                Section {
                    ForEach(old) { row($0) }
                } header: {
                    HStack { Text("Updates: \(old.count)"); Spacer()
                        Button("Update All…") { brew.action = BrewAction(title: "Update everything", message: "Homebrew downloads and installs the newest versions. This can take a while.", button: "Update All", arguments: ["upgrade"]) }.controlSize(.small).disabled(brew.working != nil) }
                }
            }
            section("Apps", shown.filter { $0.isApp && $0.newVersion == nil })
            section("Tools you installed", shown.filter { !$0.isApp && $0.onRequest && $0.newVersion == nil })
            let needed = shown.filter { !$0.isApp && !$0.onRequest && $0.newVersion == nil }
            if !needed.isEmpty {
                // A filter shows what it finds, so this part opens by itself then.
                if model.search.isEmpty { Fold(title: Self.needed, note: "\(needed.count)", open: $brew.open) { ForEach(needed) { row($0) } } } else { section(Self.needed, needed) }
            }
            Fold(title: "Install something new", isLit: model.spot == "Install something new", open: $brew.open) {
                HStack {
                    TextField("Name, such as ffmpeg", text: $brew.query).textFieldStyle(.roundedBorder).onSubmit { brew.search() }
                    if brew.isSearching { ProgressView().controlSize(.small) }
                    Button("Search") { brew.search() }.disabled(!Homebrew.isName(brew.query.trimmingCharacters(in: .whitespaces)))
                }
                .plainRow()
                if let found = brew.found {
                    if found.apps.isEmpty, found.tools.isEmpty { Text("Nothing found.").foregroundStyle(.secondary).plainRow() }
                    ForEach(found.apps, id: \.self) { result($0, isApp: true, report) }
                    ForEach(found.tools, id: \.self) { result($0, isApp: false, report) }
                }
            }
            Fold(title: "Extra sources (taps)", note: "\(report.taps.count)", isLit: model.spot == "Extra sources (taps)", open: $brew.open) {
                ForEach(report.taps, id: \.self) { tap in
                    line(tap, "") { Button("Remove…") { brew.action = BrewAction(title: "Remove \(tap)", message: "You won't get updates for anything installed from it.", button: "Remove", isRemoval: true, arguments: ["untap", tap]) }.disabled(brew.working != nil) }
                }
                HStack {
                    TextField("owner/name", text: $brew.tap).textFieldStyle(.roundedBorder)
                    Button("Add…") { brew.action = BrewAction(title: "Add \(brew.tap)", message: "Anyone can publish a source. Only add one you trust, because its installers run on your Mac.", button: "Add", arguments: ["tap", brew.tap]) }
                        .disabled(!Homebrew.isName(brew.tap) || brew.tap.split(separator: "/").count != 2 || brew.working != nil)
                }
                .plainRow()
            }
            Fold(title: "Tidy up", note: report.cleanup.map { "About \($0)" } ?? "", isLit: model.spot == "Tidy up", open: $brew.open) {
                line("Old versions and downloads", report.cleanup.map { "About \($0) that Homebrew no longer needs." } ?? "Nothing to clean.") {
                    Button("Clean Up…") { brew.action = BrewAction(title: "Clean up Homebrew", message: "Deletes old versions and downloads for good. Installed tools keep working.", button: "Clean Up", isRemoval: true, arguments: ["cleanup"]) }
                        .disabled(report.cleanup == nil || brew.working != nil)
                }
                line("Tools nothing needs any more", report.unused.isEmpty ? "None." : report.unused.joined(separator: ", ")) {
                    Button("Remove…") { brew.action = BrewAction(title: "Remove unused tools", message: "Homebrew installed these for something you've since removed:\n" + report.unused.joined(separator: ", "), button: "Remove", isRemoval: true, arguments: ["autoremove"]) }
                        .disabled(report.unused.isEmpty || brew.working != nil)
                }
                line("Check for problems", "Runs Homebrew's own check, called doctor.") { Button("Check") { brew.run("Checking Homebrew", ["doctor"]) }.disabled(brew.working != nil) }
            }
        }
        .quietList()
    }

    private static let needed = "Installed because something needs them"
    @ViewBuilder private func section(_ title: String, _ items: [BrewPackage]) -> some View {
        if !items.isEmpty { Section("\(title): \(items.count)") { ForEach(items) { row($0) } } }
    }

    private func row(_ item: BrewPackage) -> some View {
        HStack(spacing: 10) {
            Text(item.title).lineLimit(1)
            if let new = item.newVersion { Text("\(item.version) → \(new)").foregroundStyle(.secondary).lineLimit(1) }
            if item.isPinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange).help("Kept at this version").accessibilityLabel("Kept at this version") }
            if !item.neededBy.isEmpty { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).help("Other tools need this").accessibilityLabel("Locked. Other tools need this") }
            Spacer()
            SizeText(size: item.size)
        }
        .plainRow(model.selected.contains(item.id)).tag(item.id).help(item.summary)
    }

    private func bar(_ item: BrewPackage) -> some View {
        ActionBar(title: "\(item.title) \(item.version)", lines: [item.summary].filter { !$0.isEmpty } + (item.isPinned ? ["Kept at this version"] : []) + (item.neededBy.isEmpty ? ["Uninstalling skips the Trash, so Put Back can't undo it."] : []),
                  warnings: item.neededBy.isEmpty ? [] : ["Other tools need this: " + item.neededBy.prefix(4).joined(separator: ", ") + (item.neededBy.count > 4 ? " and \(item.neededBy.count - 4) more" : "") + "."],
                  isBusy: brew.working != nil) {
            Group {
                if !item.isApp {
                    Button(item.isPinned ? "Unpin" : "Pin") { brew.run(item.isPinned ? "Unpinning \(item.title)" : "Pinning \(item.title)", [item.isPinned ? "unpin" : "pin", item.name]) }
                        .help(item.isPinned ? "Allow updates again" : "Keep this version").accessibilityLabel(item.isPinned ? "Unpin \(item.title)" : "Pin \(item.title)")
                }
                if item.neededBy.isEmpty {
                    Button("Uninstall…") {
                        brew.action = BrewAction(title: "Uninstall \(item.title)", message: "Homebrew deletes it straight away, so it won't be in the Trash or History. You can install it again.", button: "Uninstall", isRemoval: true, arguments: ["uninstall", item.isApp ? "--cask" : "--formula", item.name])
                    }
                    .help("Homebrew deletes it straight away, so it won't be in the Trash or History.").accessibilityLabel("Uninstall \(item.title)")
                }
                if item.newVersion != nil {
                    Button("Update") { brew.run("Updating \(item.title)", ["upgrade", item.isApp ? "--cask" : "--formula", item.name]) }.buttonStyle(.main).disabled(item.isPinned).help(item.isPinned ? "Kept at this version" : "")
                }
            }
            .fixedSize().disabled(brew.working != nil)
        }
    }

    private func result(_ name: String, isApp: Bool, _ report: BrewReport) -> some View {
        let has = report.packages.contains { $0.isApp == isApp && ($0.name == name || $0.title == name) }
        return line(name, isApp ? "App" : "Tool") {
            Button(has ? "Installed" : "Install…") { brew.action = BrewAction(title: "Install \(name)", message: "Homebrew downloads and installs it, with anything it needs.", button: "Install", arguments: ["install", isApp ? "--cask" : "--formula", name]) }
                .disabled(has || brew.working != nil)
        }
    }

    private func line(_ title: String, _ detail: String, @ViewBuilder _ button: () -> some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) { Text(title); if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2) } }
            Spacer()
            button()
        }
        .plainRow()
    }
}

@MainActor final class MonitorModel: ObservableObject {
    @Published var now: SystemReading?
    @Published var past: [SystemReading] = []
    @Published var byMemory = false
    @Published var bluetooth: [BluetoothDevice]?
    private var bluetoothTask: Task<Void, Never>?
    private var task: Task<Void, Never>?

    /// Runs only while the page is open, so it costs nothing the rest of the time.
    func start() {
        guard task == nil else { return }
        bluetoothTask = Task {
            while !Task.isCancelled {
                bluetooth = await BluetoothDevice.connected()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        task = Task {
            var last = SystemMonitor.counters()
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled {
                let next = SystemMonitor.counters()
                let reading = await SystemMonitor.read(from: last, to: next)
                if Task.isCancelled { break }
                last = next
                now = reading
                past = (past + [reading]).suffix(60)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    func stop() { task?.cancel(); task = nil; bluetoothTask?.cancel(); bluetoothTask = nil }
}

struct Sparkline: View {
    let values: [Double]
    let top: Double
    let color: Color
    var body: some View {
        GeometryReader { space in
            let step = space.size.width / 59, start = space.size.width - step * Double(max(values.count - 1, 0))
            let line = Path { path in
                for (i, value) in values.enumerated() {
                    let point = CGPoint(x: start + step * Double(i), y: space.size.height * (1 - min(max(value / max(top, 0.0001), 0), 1)))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            line.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .frame(height: 34).accessibilityHidden(true)
    }
}

struct MonitorPage: View {
    @ObservedObject var model: Model
    @ObservedObject var monitor: MonitorModel

    var body: some View {
        Group {
            if let now = monitor.now { content(now) } else { ProgressView("Measuring").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private func content(_ now: SystemReading) -> some View {
        let past = monitor.past, state = SystemMonitor.summary(now, freeDisk: model.diskFree, totalDisk: model.diskTotal)
        let traffic = past.map { $0.received + $0.sent }, disk = past.map { $0.read + $0.written }
        let processes = Array((monitor.byMemory ? now.processes.sorted { $0.memory > $1.memory } : now.processes).filter { model.matches($0.name) }.prefix(12))
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Label(state.text, systemImage: state.isFine ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.headline).foregroundStyle(state.isFine ? .green : .orange)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 36)], spacing: 26) {
                    card("Processor", percent(now.cpu), "Load \(now.load.formatted(.number.precision(.fractionLength(1))))", past.map(\.cpu), 1, Theme.accent)
                    card("Memory", percent(Double(now.memoryUsed) / Double(max(now.memoryTotal, 1))), "\(bytes(now.memoryUsed)) of \(bytes(now.memoryTotal)), swap \(bytes(now.swap))", past.map { Double($0.memoryUsed) / Double(max($0.memoryTotal, 1)) }, 1, now.pressure > 1 ? .orange : Theme.accent)
                    if let gpu = now.gpu { card("Graphics", percent(gpu), "How busy the graphics chip is", past.map { $0.gpu ?? 0 }, 1, Theme.accent) }
                    card("Network", rate(now.received) + " ↓", rate(now.sent) + " ↑", traffic, max(traffic.max() ?? 0, 100_000), Theme.accent)
                    card("Disk", rate(now.read + now.written), "Read \(rate(now.read)), write \(rate(now.written))", disk, max(disk.max() ?? 0, 1_000_000), Theme.accent)
                    if let chip = now.chipHeat {
                        card("Temperature", degrees(chip), [now.storageHeat.map { "Storage \(degrees($0))" }, now.batteryHeat.map { "battery \(degrees($0))" }].compactMap { $0 }.joined(separator: ", "), past.map { $0.chipHeat ?? 0 }, 110, chip > 95 ? .red : Theme.accent)
                    }
                    if let charge = now.battery {
                        card("Battery", "\(charge)%" + (now.isCharging ? ", charging" : ""), [now.batteryHealth.map { "Health about \($0)%" }, now.cycles.map { "\($0) cycles" }, nil].compactMap { $0 }.joined(separator: ", "), past.map { Double($0.battery ?? 0) }, 100, Theme.accent)
                    }
                }
                if let devices = monitor.bluetooth, !devices.isEmpty {
                    Text("Bluetooth").font(.headline)
                    ForEach(devices) { device in
                        HStack { Text(device.name).lineLimit(1); Text(device.kind).foregroundStyle(.secondary); Spacer(); Text(device.battery ?? "Battery not reported").monospacedDigit().foregroundStyle(.secondary) }
                    }
                }
                HStack {
                    Text("Busiest right now").font(.headline)
                    Spacer()
                    Picker("Sort by", selection: $monitor.byMemory) { Text("Processor").tag(false); Text("Memory").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                VStack(spacing: 0) {
                    ForEach(processes) { item in
                        HStack {
                            Text(item.name).lineLimit(1)
                            Spacer()
                            Text("\(item.cpu.formatted(.number.precision(.fractionLength(1))))%").monospacedDigit().frame(width: 70, alignment: .trailing)
                            Text(bytes(item.memory)).monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                        }
                        .padding(.vertical, 6)
                    }
                }
                Text("Updates every 2 seconds while this page is open. 100% in the list means one full processor core.").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
    }

    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
    private func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°C" }
    private func rate(_ value: Double) -> String { bytes(Int64(value)) + "/s" }

    private func card(_ title: String, _ value: String, _ detail: String, _ values: [Double], _ top: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value).font(Theme.display(24)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Sparkline(values: values, top: top, color: color)
            Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
