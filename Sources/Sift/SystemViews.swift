import SiftCore
import SwiftUI

/// One line for each job. Picking one says what it does, what it costs and whether it asks for a password, and only then offers to run it.
struct MaintenancePage: View {
    @ObservedObject var model: Model
    var body: some View {
        let picked = model.selected.first.flatMap(MaintenanceTask.init(rawValue:))
        VStack(spacing: 0) {
            List(selection: model.single) {
                ForEach(JobGroup.allCases, id: \.self) { group in
                    let jobs = MaintenanceTask.allCases.filter { $0.group == group && $0.isAvailable && model.matches($0.title) }
                    if !jobs.isEmpty {
                        Section {
                            ForEach(jobs) { job in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 10) { Text(job.title); if job.needsPassword { KeyMark() } }
                                        Text(job.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(job.detail)
                                    }
                                    Spacer()
                                    if model.runningTask == job { ProgressView().controlSize(.small) }
                                }
                                .plainRow(picked == job).id(job.rawValue).tag(job.rawValue)
                            }
                        } header: {
                            HStack(spacing: 8) { Text(group.rawValue); if !group.note.isEmpty { Text(group.note).fontWeight(.regular).foregroundStyle(.secondary) } }
                        }
                    }
                }
            }
            .quietList()
            if let job = picked { bar(job) } else { ActionBar(title: "Select a job to see what it does") { EmptyView() } }
        }
        .alert(item: $model.jobToConfirm) { job in
            Alert(title: Text(job.title + "?"), message: Text(job.warning ?? ""),
                  primaryButton: job.group == .clean ? .destructive(Text(job == .emptyTrash ? "Empty Trash" : "Continue")) { model.run(job) } : .default(Text("Continue")) { model.run(job) },
                  secondaryButton: .cancel())
        }
    }

    private func bar(_ job: MaintenanceTask) -> some View {
        ActionBar(title: job.title, lines: [job.detail] + (job.needsPassword ? ["macOS will ask for your password."] : []),
                  warnings: (job.group == .clean ? [job.group.note] : []) + (job.warning.map { [$0] } ?? []), isBusy: model.runningTask != nil) {
            Button(job.warning == nil ? "Run" : "Run…") { if job.warning == nil { model.run(job) } else { model.jobToConfirm = job } }
                .buttonStyle(.main).disabled(model.runningTask != nil).accessibilityLabel("Run \(job.title)")
        }
    }
}

struct SettingsPage: View {
    @ObservedObject var model: Model
    @ObservedObject var tools: ToolModel

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(items: MacSettings.pages, current: tools.settingsPage, title: { $0 }) { tools.settingsPage = $0 }
                .frame(maxWidth: .infinity, alignment: .leading).strip(top: true)
            if tools.stored == nil {
                ProgressView("Reading your settings").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let shown = MacSettings.all.filter { model.search.isEmpty ? $0.page == tools.settingsPage : model.matches($0.title) }
                let sections = shown.map(\.section).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                List {
                    if model.search.isEmpty, tools.settingsPage == "Security" { ProtectionRows(tools: tools, spot: model.spot) }
                    if model.search.isEmpty, tools.settingsPage == "Login" { LoginPictureRow(tools: tools).plainRow(model.spot == "loginPicture").id("loginPicture") }
                    ForEach(sections, id: \.self) { section in
                        Section(section) { ForEach(shown.filter { $0.section == section }) { SettingRow(tools: tools, setting: $0).plainRow(model.spot == $0.id).id($0.id) } }
                    }
                    if model.search.isEmpty, tools.settingsPage == "Finder" { DiskRows(tools: tools, isLit: model.spot == "hideDisk") }
                }
                .quietList()
            }
            if !tools.changed.isEmpty || !tools.needs.isEmpty { footer }
        }
        // Not a second alert, since SwiftUI shows only one of two on the same page.
        .confirmationDialog(tools.question?.title ?? "", isPresented: Binding { tools.question != nil } set: { if !$0 { tools.question = nil } }, titleVisibility: .visible, presenting: tools.question) { item in
            Button(item.button, role: .destructive) { item.action() }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
        .onAppear { tools.loadSettings() }
        .alert(item: $tools.problem) { Alert(title: Text($0.title), message: Text($0.message)) }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            let restartable = [SettingNeeds.finder, .dock, .menuBar].filter(tools.needs.contains)
            ForEach(restartable, id: \.self) { need in
                Button("Restart \(need == .menuBar ? "Menu Bar" : need.rawValue) to Apply") { tools.restart(need) }
            }
            if tools.needs.contains(.login) { Text("Some changes need a restart of your Mac.").foregroundStyle(.secondary) }
            else if tools.needs.contains(.app) { Text("Reopen apps to see some changes.").foregroundStyle(.secondary) }
            Spacer()
            if !tools.changed.isEmpty {
                Button(tools.changed.count == 1 ? "Undo 1 Change" : "Undo \(tools.changed.count) Changes") { tools.restoreAll() }
                    .help("Puts each setting back to how it was before Sift changed it")
            }
        }
        .strip()
    }
}

struct KeyMark: View {
    var body: some View { Image(systemName: "key.fill").foregroundStyle(.tertiary).help("macOS will ask for your password").accessibilityLabel("Needs your password") }
}

struct ProtectionRows: View {
    @ObservedObject var tools: ToolModel
    let spot: String?
    var body: some View {
        Section("Protection") {
            ForEach(Protection.allCases) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) { Text(item.title); Text(item.detail).font(.callout).foregroundStyle(.secondary) }
                    KeyMark()
                    Spacer()
                    if let isOn = tools.protections[item] {
                        Toggle(item.title, isOn: Binding { isOn } set: { tools.protect(item, $0) }).toggleStyle(GrainSwitch())
                            .disabled(tools.isProtecting || (item == .blockAll && !isOn && tools.protections[.firewall] == false))
                    } else { Text("Unknown").foregroundStyle(.secondary) }
                }
                .plainRow(spot == item.rawValue).id(item.rawValue)
            }
        }
    }
}

struct LoginPictureRow: View {
    @ObservedObject var tools: ToolModel
    var body: some View {
        Section("Login screen picture") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tools.loginPictureChanged ? "Your own picture" : "Same as your wallpaper")
                    Text(LoginPicture.isAvailable ? "With FileVault on, the first screen after a restart may still show the old one." : "macOS hasn't made one for your account yet. Change your wallpaper once first.").font(.callout).foregroundStyle(.secondary)
                }
                KeyMark()
                Spacer()
                if tools.loginPictureChanged { Button("Put Back") { tools.restoreLoginPicture() } }
                Button("Choose…") { tools.setLoginPicture() }.disabled(!LoginPicture.isAvailable)
            }
            .disabled(tools.isWorking)
        }
    }
}

struct DiskRows: View {
    @ObservedObject var tools: ToolModel
    let isLit: Bool
    var body: some View {
        Section("Hide a whole disk from Finder") {
            ForEach(tools.disks) { disk in
                HStack {
                    Image(systemName: "externaldrive").foregroundStyle(.secondary)
                    Text(disk.name)
                    Spacer()
                    Toggle("Hide \(disk.name)", isOn: Binding { disk.isHidden } set: { tools.hide(disk, $0) }).toggleStyle(GrainSwitch())
                }
                .plainRow(isLit)
            }
            Text(tools.disks.isEmpty ? "Connect a disk to hide it. macOS doesn't allow this for your startup disk, but you can take it off the desktop above." : "The disk keeps working, and its files stay.").foregroundStyle(.secondary).plainRow(isLit && tools.disks.isEmpty).id("hideDisk")
        }
    }
}

struct SettingRow: View {
    @ObservedObject var tools: ToolModel
    let setting: MacSetting

    var body: some View {
        HStack(spacing: 10) {
            Text(setting.title)
            if setting.needsPassword { KeyMark() }
            Spacer()
            if tools.changed.contains(setting.id) {
                Button { tools.restore(setting) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless).help("Back to how it was before Sift changed it").accessibilityLabel("Undo \(setting.title)")
            }
            control.disabled(tools.busy.contains(setting.id))
        }
    }

    @ViewBuilder private var control: some View {
        let data = tools.stored?[setting.id]
        switch setting.kind {
        case .toggle(let on, let off):
            Toggle(setting.title, isOn: Binding { tools.isOn(setting, on) } set: { tools.ask(setting, to: $0 ? on : off) })
                .toggleStyle(GrainSwitch())
        case .choice(let choices):
            Picker(setting.title, selection: Binding { choices.first { tools.isOn(setting, $0.value) }?.value ?? choices[0].value } set: { tools.set(setting, to: $0) }) {
                ForEach(choices, id: \.value) { Text($0.name).tag($0.value) }
            }
            .labelsHidden().fixedSize()
        case .number(let range, let step, let unit, let scale):
            let value = SettingStore.number(data, for: setting) / scale
            Text(value.formatted() + unit).monospacedDigit().foregroundStyle(.secondary)
            Stepper(setting.title, value: Binding { value } set: { tools.set(setting, to: .int(Int($0 * scale))) }, in: range, step: step).labelsHidden()
        case .text(let placeholder):
            let now = SettingStore.text(data, for: setting)
            let draft = tools.drafts[setting.id] ?? now
            TextField(setting.title, text: Binding { draft } set: { tools.drafts[setting.id] = $0 }, prompt: Text(placeholder)).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 220)
            Button("Apply") { tools.set(setting, to: .text(draft)) }.disabled(draft == now)
        case .folder:
            Text(tidy(SettingStore.text(data, for: setting))).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Button("Choose…") {
                if let path = ToolModel.choose(folders: true, message: "Choose where screenshots are saved") { tools.set(setting, to: .text(path)) }
            }
        }
    }
}

struct FindPage: View {
    @ObservedObject var model: Model
    @ObservedObject var tools: ToolModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("File or folder name", text: $tools.query).textFieldStyle(.roundedBorder).onSubmit { tools.find(access: model.access) }
                Toggle("Whole disk", isOn: $tools.searchEverywhere).toggleStyle(GrainTick())
                Toggle("Hidden files too", isOn: $tools.searchHidden).toggleStyle(GrainTick()).help("Slower, because Spotlight leaves these out")
                Toggle("Text inside", isOn: $tools.searchContents).toggleStyle(GrainTick()).disabled(tools.searchHidden)
                if tools.isSearching { ProgressView().controlSize(.small) }
                Button(tools.isSearching ? "Stop" : "Find") { tools.find(access: model.access) }
            }
            .strip(top: true)
            if let results = tools.results, !results.isEmpty {
                PickList(model: model, sections: [PickSection(title: results.count == 500 ? "First 500 results" : "\(results.count) results", picks: results.map { path in
                    Pick.file(path, name: (path as NSString).lastPathComponent, size: nil, items: nil, isFolder: { DiskItem.isFolder(path) }, place: tidy((path as NSString).deletingLastPathComponent))
                })])
            } else {
                EmptyPage(tools.isSearching ? "Searching" : tools.results == nil ? "Find any file" : "Nothing found",
                                       description: Text(tools.searchHidden ? "Looks at every name, so it can take a while. Cloud folders are left out." : "Turn on “Hidden files too” to look in places Spotlight leaves out."))
                    .frame(maxHeight: .infinity)
            }
        }
    }

}

struct FileToolsPage: View {
    @ObservedObject var tools: ToolModel
    @ObservedObject var model: Model

    /// Every tool here, for the search box too.
    static let names: [(title: String, words: String)] = [
        ("Checksum", "check a download verify hash sha256 md5"), ("Hide from Finder", "invisible file folder show again"), ("Tidy ._ files", "dot underscore usb network drive clean"),
        ("Start, sleep or shut down on a schedule", "power timer wake restart"), ("Terminal manuals", "man command help"), ("Apple's hidden apps", "utilities coreservices open"),
    ]

    static let appleApps: [String] = {
        let folder = "/System/Library/CoreServices/Applications"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.sorted().map { folder + "/" + $0 }
    }()

    var body: some View {
        List {
            fold(0) {
                line("Check a download", tools.checkFile.map(tidy) ?? "Compare a file with the code its website gives, to be sure it arrived intact.") { Button("Choose File…") { tools.checksum() }.disabled(tools.isWorking) }
                if let sums = tools.sums {
                    ForEach(sums.all, id: \.0) { name, value in
                        HStack { Text(name); Spacer(); Text(value).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }.plainRow()
                    }
                    TextField("Website's code", text: $tools.expected, prompt: Text("Paste the website's code to compare")).labelsHidden().textFieldStyle(.roundedBorder).plainRow()
                    let wanted = tools.expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !wanted.isEmpty {
                        let match = sums.all.first { $0.1 == wanted }
                        Label(match.map { "Matches (\($0.0))" } ?? "Doesn't match this file", systemImage: match == nil ? "xmark.circle.fill" : "checkmark.circle.fill").foregroundStyle(match == nil ? .red : .green).plainRow()
                    }
                }
            }
            fold(1) {
                line("Hide", "It still uses space and works as before.") { Button("File…") { tools.setHidden(true, folder: false) }; Button("Folder…") { tools.setHidden(true, folder: true) } }
                line("Show again", "For things hidden this way.") { Button("File…") { tools.setHidden(false, folder: false) }; Button("Folder…") { tools.setHidden(false, folder: true) } }
            }
            fold(2) {
                line("Merge them", "Merges the extra files Macs leave on USB and network drives.") { Button("Choose Folder…") { tools.cleanDots() }.disabled(tools.isWorking) }
            }
            fold(3) {
                Text(tools.schedule ?? "No repeating schedule is set.").foregroundStyle(.secondary).plainRow()
                HStack {
                    Picker("Action", selection: $tools.action) { ForEach(PowerSchedule.actions, id: \.1) { Text($0.0).tag($0.1) } }.labelsHidden().fixedSize()
                    DatePicker("Time", selection: $tools.time, displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                    ForEach(PowerSchedule.days, id: \.1) { name, code in
                        Toggle(name, isOn: Binding { tools.days.contains(code) } set: { if $0 { tools.days.insert(code) } else { tools.days.remove(code) } }).toggleStyle(.button).controlSize(.small)
                    }
                    Spacer()
                    Button("Set") { tools.setSchedule() }.disabled(tools.days.isEmpty)
                    Button("Remove") { tools.clearSchedule() }.disabled(tools.schedule == nil)
                }
                .plainRow()
                HStack(spacing: 8) { KeyMark(); Text("Setting a schedule replaces the current one. macOS will ask for your password.").foregroundStyle(.secondary) }.plainRow()
            }
            fold(4) {
                HStack {
                    TextField("Command", text: $tools.manualName, prompt: Text("Command, such as diskutil")).labelsHidden().textFieldStyle(.roundedBorder).onSubmit { tools.openManual() }
                    Button("Open") { tools.openManual() }.disabled(!FileTools.isManualName(tools.manualName.trimmingCharacters(in: .whitespaces)))
                }
                .plainRow()
                if let manual = tools.manual {
                    ScrollView { Text(manual).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 320).plainRow()
                }
            }
            fold(5) {
                ForEach(Self.appleApps, id: \.self) { path in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 22, height: 22)
                        Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                        Spacer()
                        Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }.accessibilityLabel("Open " + ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                    }
                    .plainRow()
                }
            }
        }
        .quietList()
        .onAppear { tools.loadSchedule() }
        .alert(item: $tools.problem) { Alert(title: Text($0.title), message: Text($0.message)) }
    }

    /// One large line for each tool, with its controls folded away until it's opened.
    private func fold(_ index: Int, @ViewBuilder _ content: () -> some View) -> some View {
        let title = Self.names[index].title
        return Fold(title: title, isLit: model.spot == title, open: $tools.openTools, content: content)
    }

    private func line(_ title: String, _ detail: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            Spacer()
            buttons()
        }
        .plainRow()
    }
}

/// A large title that opens in place.
struct Fold<Content: View>: View {
    let title: String
    var note = ""
    var isLit = false
    @Binding var open: Set<String>
    @ViewBuilder let content: Content
    var body: some View {
        let isOpen = open.contains(title)
        DisclosureGroup(isExpanded: Binding { isOpen } set: { if $0 { open.insert(title) } else { open.remove(title) } }) { content } label: {
            Button { if isOpen { open.remove(title) } else { open.insert(title) } } label: {
                HStack(alignment: .firstTextBaseline) { Text(title).font(Theme.display(17)).lineLimit(1).minimumScaleFactor(0.7); Spacer(minLength: 12); Text(note).monospacedDigit().foregroundStyle(.secondary) }
                    .padding(.vertical, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint(isOpen ? "Closes this" : "Opens this")
        }
        .plainRow(isLit).id(title)
    }
}

struct InfoPage: View {
    @ObservedObject var tools: ToolModel
    var body: some View {
        Group {
            if let info = tools.info {
                List {
                    ForEach(info) { section in
                        Section(section.title) {
                            ForEach(section.rows, id: \.0) { name, value in
                                HStack { Text(name); Spacer(); Text(value).textSelection(.enabled).foregroundStyle(section.title == "Security" && value == "Off" ? .orange : .secondary) }.plainRow().accessibilityElement(children: .combine)
                            }
                            if section.title == "Security" {
                                HStack {
                                    Text("Change the firewall and app checks in Mac Settings, Security.").foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Open Privacy & Security") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!) }
                                }
                                .plainRow()
                            }
                        }
                    }
                }
                .quietList()
            } else { ProgressView("Reading").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onAppear { tools.loadInfo() }
    }
}
