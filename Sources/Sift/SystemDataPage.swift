import SiftCore
import SiftField
import SwiftUI

/// What is on the disk besides your own things. It explains; the few parts that can go are handed to the page that already does it safely.
extension Model {
    func readSystem() {
        guard !isReadingSystem else { return }
        isReadingSystem = true; systemStep = ""
        let access = access
        systemTask = Task {
            async let installers = Task.detached(priority: .utility) { MacInstaller.look(access: access) }.value
            let read = await SystemData.read(access: access) { step in Task { @MainActor [weak self] in if self?.isReadingSystem == true { self?.systemStep = step } } }
            let found = await installers
            isReadingSystem = false
            guard !Task.isCancelled else { return }
            if let read { systemData = read; systemDate = Date(); macInstallers = found }
            else { notice = Notice(title: "Sift couldn't read the disk", message: "macOS didn't say how the disk is divided. Try again in a moment.") }
        }
    }
    func stopReadingSystem() { systemTask?.cancel(); systemTask = nil; isReadingSystem = false }

    /// Where Sift can already help with a part, if it can.
    func helpWith(_ part: SystemData.Part) -> (title: String, go: () -> Void)? {
        switch part.id {
        case "logs": ("Show the Job", { [self] in open(.maintenance, spot: MaintenanceTask.systemLogs.rawValue); selected = [MaintenanceTask.systemLogs.rawValue] })
        case "snapshots": ("Show the Job", { [self] in open(.maintenance, spot: MaintenanceTask.snapshots.rawValue); selected = [MaintenanceTask.snapshots.rawValue] })
        case "tools": Homebrew.tool == nil ? nil : ("Open Homebrew", { [self] in open(.brew) })
        case "apps": ("Open Apps", { [self] in open(.apps) })
        case "people": ("Open Folder Sizes", { [self] in browse(NSHomeDirectory()) })
        default: nil
        }
    }
    func removeInstaller(_ found: MacInstaller.Found) {
        // Asked again, because an update may have started since.
        if let reason = SafetyGuard().refusal(found.path) { notice = Notice(title: "\(found.name) stays", message: reason + "."); return }
        ask("Let \(found.name) go?", note: "Your Mac doesn't need it to run. You can download it again from Apple, which takes a while. Keep it if you plan to install macOS from it.", items: [RemovalItem(path: found.path, size: found.size)])
    }

    /// The parts as grains: solid for what you or Sift can do something about, dim for what macOS keeps, rings for what has no name.
    func systemPlaces(_ data: SystemData) -> [Place] {
        var all = data.parts.filter { matches($0.name) }.compactMap { part in part.size.map { Place(id: "system:" + part.id, name: part.name, size: $0, tone: part.keeper == .you ? .mid : part.keeper == .sift ? .pale : .dim) } }
        if data.unexplained > 0, search.isEmpty { all.append(Place(id: "system:rest", name: "Not explained", size: data.unexplained, tone: .hole)) }
        return all
    }
}

struct SystemDataPage: View {
    @ObservedObject var model: Model

    var body: some View {
        if let data = model.systemData { shown(data) }
        else if model.isReadingSystem {
            VStack(spacing: 12) {
                ProgressView(); Text("Measuring what's on your disk").font(Theme.display(17))
                Text(model.systemStep.isEmpty ? "This reads every folder once, so it can take a minute or two." : "Done: \(model.systemStep)").foregroundStyle(.secondary)
                Button("Stop") { model.stopReadingSystem() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyPage("What is System Data?", description: Text("Sift can go through the disk once and say what fills it besides your own files. It only looks, and nothing changes.")) {
                Button("Measure It") { model.readSystem() }.buttonStyle(.main)
            }
        }
    }

    private func shown(_ data: SystemData) -> some View {
        let part = data.parts.first { "system:" + $0.id == model.selected.first }, installer = model.macInstallers.first { $0.path == model.selected.first }, isRest = model.selected.first == "system:rest"
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(bytes(data.used)) used, measured \(model.systemDate?.formatted(date: .omitted, time: .shortened) ?? "")").monospacedDigit()
                Spacer()
                if model.isReadingSystem { ProgressView().controlSize(.small); Button("Stop") { model.stopReadingSystem() } } else { Button("Measure Again") { model.readSystem() } }
            }
            .strip(top: true)
            List(selection: model.single) {
                if !model.macInstallers.isEmpty {
                    Section("macOS installers") {
                        ForEach(model.macInstallers.filter { model.matches($0.name) }) { found in
                            row(found.name, found.refusal.map { "\($0), so it stays." } ?? "Left over from installing macOS, or downloaded for later.", found.size, found.refusal == nil ? "Can go" : "Stays", found.path)
                        }
                    }
                }
                section("Kept by macOS", data, .macOS)
                section("Sift can help with some of it", data, .sift)
                section("Yours", data, .you)
                if data.unexplained > 0, model.search.isEmpty {
                    Section("The rest") { row("Not explained", "Folders only macOS may read, and files that share their space.", data.unexplained, "Unknown", "system:rest") }
                }
            }
            .quietList()
            .contextMenu(forSelectionType: String.self) { ids in if let id = ids.first, id.hasPrefix("/") { Button("Show in Finder") { Model.reveal(id) }; Button("Copy Path") { Model.copy(id) } } }
            if let part { bar(part) }
            else if let installer {
                ActionBar(title: "\(installer.name), \(bytes(installer.size))", lines: installer.refusal == nil ? [tidy(installer.path)] : [], warnings: installer.refusal.map { ["\($0), so Sift won't remove it."] } ?? []) {
                    AskButton { model.askAbout(paths: [(installer.path, installer.size)]) }
                    if installer.refusal == nil { Button("Remove…") { model.removeInstaller(installer) }.buttonStyle(.main).disabled(model.isRemoving) }
                }
            } else if isRest {
                ActionBar(title: "Not explained, \(bytes(data.unexplained))", lines: ["Sift won't guess what this is." + (model.hasFullAccess ? "" : " With Full Disk Access it could name more of it.")]) { EmptyView() }
            } else { ActionBar(title: "Select a part to see what it is", lines: ["These figures won't match System Data in System Settings. Apple doesn't say what it counts there."]) { EmptyView() } }
        }
    }

    @ViewBuilder private func section(_ title: String, _ data: SystemData, _ keeper: SystemData.Keeper) -> some View {
        let parts = data.parts.filter { $0.keeper == keeper && model.matches($0.name) }
        if !parts.isEmpty { Section(title) { ForEach(parts) { row($0.name, $0.note, $0.size, nil, "system:" + $0.id) } } }
    }

    private func row(_ name: String, _ note: String, _ size: Int64?, _ word: String?, _ id: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) { Text(name).lineLimit(1).truncationMode(.middle); Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 12)
            if let word { Text(word).font(.callout).foregroundStyle(.secondary).fixedSize() }
            if let size { SizeText(size: size) } else { Text("Size unknown").foregroundStyle(.secondary).fixedSize() }
        }
        .plainRow(model.selected.contains(id)).tag(id).id(id).accessibilityElement(children: .combine)
    }

    private func bar(_ part: SystemData.Part) -> some View {
        ActionBar(title: part.size.map { "\(part.name), \(bytes($0))" } ?? part.name, lines: [part.note, part.keeper == .macOS ? "macOS looks after this, so Sift leaves it alone." : ""].filter { !$0.isEmpty }) {
            if let help = model.helpWith(part) { Button(help.title) { help.go() } }
        }
    }
}
