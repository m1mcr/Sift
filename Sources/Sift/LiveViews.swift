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

    var body: some View {
        VStack(spacing: 0) {
            if Homebrew.tool == nil {
                ContentUnavailableView("Homebrew isn't installed", systemImage: "mug", description: Text("Homebrew installs command-line tools and apps. This page appears when you have it.")).frame(maxHeight: .infinity)
            } else {
                HStack {
                    if let report = brew.report { Text("\(report.packages.count) packages, \(bytes(report.packages.reduce(0) { $0 + $1.size }))").foregroundStyle(.secondary) }
                    Spacer()
                    if brew.isLoading || brew.working != nil { ProgressView().controlSize(.small); Text(brew.working ?? "Reading").foregroundStyle(.secondary) }
                    Button("Check for Updates") { brew.run("Checking for updates", ["update"]) }.disabled(brew.working != nil)
                }
                .padding(10)
                Divider()
                if let report = brew.report { list(report) } else {
                    ContentUnavailableView(brew.problem == nil ? "Reading Homebrew" : "Homebrew couldn't be read", systemImage: "mug", description: Text(brew.problem ?? "")).frame(maxHeight: .infinity)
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
        return List {
            Section("Tidy up") {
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
            if !old.isEmpty {
                Section {
                    ForEach(old) { row($0, report) }
                } header: {
                    HStack { Text("Updates: \(old.count)"); Spacer()
                        Button("Update All…") { brew.action = BrewAction(title: "Update everything", message: "Homebrew downloads and installs the newest versions. This can take a while.", button: "Update All", arguments: ["upgrade"]) }.controlSize(.small).disabled(brew.working != nil) }
                }
            }
            section("Apps", shown.filter { $0.isApp && $0.newVersion == nil }, report)
            section("Tools you installed", shown.filter { !$0.isApp && $0.onRequest && $0.newVersion == nil }, report)
            section("Installed because something needs them", shown.filter { !$0.isApp && !$0.onRequest && $0.newVersion == nil }, report)
            Section("Install something new") {
                HStack {
                    TextField("Name, such as ffmpeg", text: $brew.query).textFieldStyle(.roundedBorder).onSubmit { brew.search() }
                    if brew.isSearching { ProgressView().controlSize(.small) }
                    Button("Search") { brew.search() }.disabled(!Homebrew.isName(brew.query.trimmingCharacters(in: .whitespaces)))
                }
                if let found = brew.found {
                    if found.apps.isEmpty, found.tools.isEmpty { Text("Nothing found.").foregroundStyle(.secondary) }
                    ForEach(found.apps, id: \.self) { result($0, isApp: true, report) }
                    ForEach(found.tools, id: \.self) { result($0, isApp: false, report) }
                }
            }
            Section("Extra sources (taps)") {
                ForEach(report.taps, id: \.self) { tap in
                    line(tap, "") { Button("Remove…") { brew.action = BrewAction(title: "Remove \(tap)", message: "You won't get updates for anything installed from it.", button: "Remove", isRemoval: true, arguments: ["untap", tap]) }.disabled(brew.working != nil) }
                }
                HStack {
                    TextField("owner/name", text: $brew.tap).textFieldStyle(.roundedBorder)
                    Button("Add…") { brew.action = BrewAction(title: "Add \(brew.tap)", message: "Anyone can publish a source. Only add one you trust, because its installers run on your Mac.", button: "Add", arguments: ["tap", brew.tap]) }
                        .disabled(!Homebrew.isName(brew.tap) || brew.tap.split(separator: "/").count != 2 || brew.working != nil)
                }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ items: [BrewPackage], _ report: BrewReport) -> some View {
        if !items.isEmpty { Section("\(title): \(items.count)") { ForEach(items) { row($0, report) } } }
    }

    private func row(_ item: BrewPackage, _ report: BrewReport) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) { Text(item.title); Text(item.version + (item.newVersion.map { " → " + $0 } ?? "")).font(.caption).foregroundStyle(item.newVersion == nil ? Color.secondary : .orange) }
                Text(item.neededBy.isEmpty ? item.summary : "Needed by " + item.neededBy.prefix(4).joined(separator: ", ") + (item.neededBy.count > 4 ? " and \(item.neededBy.count - 4) more" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .help(item.summary)
            Spacer()
            Text(bytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
            if item.newVersion != nil {
                Button("Update") { brew.run("Updating \(item.title)", ["upgrade", item.isApp ? "--cask" : "--formula", item.name]) }.disabled(brew.working != nil || item.isPinned).help(item.isPinned ? "Kept at this version" : "")
            }
            if !item.isApp {
                Button { brew.run(item.isPinned ? "Unpinning \(item.title)" : "Pinning \(item.title)", [item.isPinned ? "unpin" : "pin", item.name]) } label: { Image(systemName: item.isPinned ? "pin.fill" : "pin").foregroundStyle(item.isPinned ? .orange : .secondary) }
                    .buttonStyle(.borderless).disabled(brew.working != nil).help(item.isPinned ? "Allow updates again" : "Keep this version").accessibilityLabel(item.isPinned ? "Unpin \(item.title)" : "Pin \(item.title)")
            }
            if item.neededBy.isEmpty {
                Button {
                    brew.action = BrewAction(title: "Uninstall \(item.title)", message: "Homebrew deletes it straight away, so it won't be in the Trash or History. You can install it again.", button: "Uninstall", isRemoval: true, arguments: ["uninstall", item.isApp ? "--cask" : "--formula", item.name])
                } label: { Image(systemName: "trash").frame(width: 18) }.buttonStyle(.borderless).disabled(brew.working != nil).help("Uninstall…").accessibilityLabel("Uninstall \(item.title)")
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 18).help("Other tools need this")
            }
        }
        .padding(.vertical, 1)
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
            VStack(alignment: .leading, spacing: 1) { Text(title); if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) } }
            Spacer()
            button()
        }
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
            VStack(alignment: .leading, spacing: 14) {
                Label(state.text, systemImage: state.isFine ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.headline).foregroundStyle(state.isFine ? .green : .orange)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                    card("Processor", percent(now.cpu), "Load \(now.load.formatted(.number.precision(.fractionLength(1))))", past.map(\.cpu), 1, .blue)
                    card("Memory", percent(Double(now.memoryUsed) / Double(max(now.memoryTotal, 1))), "\(bytes(now.memoryUsed)) of \(bytes(now.memoryTotal)), swap \(bytes(now.swap))", past.map { Double($0.memoryUsed) / Double(max($0.memoryTotal, 1)) }, 1, now.pressure > 1 ? .orange : .green)
                    if let gpu = now.gpu { card("Graphics", percent(gpu), "How busy the graphics chip is", past.map { $0.gpu ?? 0 }, 1, .purple) }
                    card("Network", rate(now.received) + " ↓", rate(now.sent) + " ↑", traffic, max(traffic.max() ?? 0, 100_000), .teal)
                    card("Disk", rate(now.read + now.written), "Read \(rate(now.read)), write \(rate(now.written))", disk, max(disk.max() ?? 0, 1_000_000), .indigo)
                    if let chip = now.chipHeat {
                        card("Temperature", degrees(chip), [now.storageHeat.map { "Storage \(degrees($0))" }, now.batteryHeat.map { "battery \(degrees($0))" }].compactMap { $0 }.joined(separator: ", "), past.map { $0.chipHeat ?? 0 }, 110, chip > 95 ? .red : .orange)
                    }
                    if let charge = now.battery {
                        card("Battery", "\(charge)%" + (now.isCharging ? ", charging" : ""), [now.batteryHealth.map { "Health about \($0)%" }, now.cycles.map { "\($0) cycles" }, nil].compactMap { $0 }.joined(separator: ", "), past.map { Double($0.battery ?? 0) }, 100, .mint)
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
                        .padding(.vertical, 5)
                        Divider()
                    }
                }
                Text("Updates every 2 seconds while this page is open. 100% in the list means one full processor core.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
        }
    }

    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
    private func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°C" }
    private func rate(_ value: Double) -> String { bytes(Int64(value)) + "/s" }

    private func card(_ title: String, _ value: String, _ detail: String, _ values: [Double], _ top: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Sparkline(values: values, top: top, color: color)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}
