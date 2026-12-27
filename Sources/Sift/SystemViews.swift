import SiftCore
import SwiftUI

struct MaintenancePage: View {
    @ObservedObject var model: Model
    var body: some View {
        List {
            ForEach(JobGroup.allCases, id: \.self) { group in
                Section {
                    ForEach(MaintenanceTask.allCases.filter { $0.group == group && $0.isAvailable && model.matches($0.title) }) { row($0) }
                } header: {
                    HStack { Text(group.rawValue); if !group.note.isEmpty { Text(group.note).fontWeight(.regular).foregroundStyle(.secondary) } }
                }
            }
        }
        .alert(item: $model.jobToConfirm) { job in
            Alert(title: Text(job.title + "?"), message: Text(job.warning ?? ""),
                  primaryButton: job.group == .clean ? .destructive(Text(job == .emptyTrash ? "Empty Trash" : "Continue")) { model.run(job) } : .default(Text("Continue")) { model.run(job) },
                  secondaryButton: .cancel())
        }
    }

    private func row(_ job: MaintenanceTask) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).font(.body.weight(.medium))
                Text(job.detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if job.needsPassword { Image(systemName: "key.fill").foregroundStyle(.tertiary).help("macOS will ask for your password").accessibilityLabel("Needs your password") }
            if model.runningTask == job { ProgressView().controlSize(.small) }
            Button(job.warning == nil ? "Run" : "Run…") { if job.warning == nil { model.run(job) } else { model.jobToConfirm = job } }
                .disabled(model.runningTask != nil).accessibilityLabel("Run \(job.title)")
        }
        .padding(.vertical, 4)
    }
}

struct SettingsPage: View {
    @ObservedObject var model: Model
    @ObservedObject var tools: ToolModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tools.settingsPage) { ForEach(MacSettings.pages, id: \.self) { Text($0) } }
                .pickerStyle(.segmented).labelsHidden().padding(10)
            Divider()
            if tools.stored == nil {
                ProgressView("Reading your settings").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let shown = MacSettings.all.filter { model.search.isEmpty ? $0.page == tools.settingsPage : model.matches($0.title) }
                let sections = shown.map(\.section).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                List {
                    if model.search.isEmpty, tools.settingsPage == "Security" { ProtectionRows(tools: tools) }
                    if model.search.isEmpty, tools.settingsPage == "Login" { LoginPictureRow(tools: tools) }
                    ForEach(sections, id: \.self) { section in
                        Section(section) { ForEach(shown.filter { $0.section == section }) { SettingRow(tools: tools, setting: $0) } }
                    }
                    if model.search.isEmpty, tools.settingsPage == "Finder" { DiskRows(tools: tools) }
                }
            }
            footer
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
            if restartable.isEmpty, !tools.needs.contains(.login), !tools.needs.contains(.app) {
                Text("Sift remembers how each setting was before you changed it.").foregroundStyle(.secondary)
            }
            ForEach(restartable, id: \.self) { need in
                Button("Restart \(need == .menuBar ? "Menu Bar" : need.rawValue) to Apply") { tools.restart(need) }
            }
            if tools.needs.contains(.login) { Text("Some changes need a restart of your Mac.").foregroundStyle(.secondary) }
            else if tools.needs.contains(.app) { Text("Reopen apps to see some changes.").foregroundStyle(.secondary) }
            Spacer()
            Button(tools.changed.count == 1 ? "Undo 1 Change" : "Undo \(tools.changed.count) Changes") { tools.restoreAll() }.disabled(tools.changed.isEmpty)
        }
        .padding(12).background(.bar)
    }
}

struct KeyMark: View {
    var body: some View { Image(systemName: "key.fill").foregroundStyle(.tertiary).help("macOS will ask for your password").accessibilityLabel("Needs your password") }
}

struct ProtectionRows: View {
    @ObservedObject var tools: ToolModel
    var body: some View {
        Section("Protection") {
            ForEach(Protection.allCases) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) { Text(item.title); Text(item.detail).font(.callout).foregroundStyle(.secondary) }
                    KeyMark()
                    Spacer()
                    if let isOn = tools.protections[item] {
                        Toggle(item.title, isOn: Binding { isOn } set: { tools.protect(item, $0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
                            .disabled(tools.isProtecting || (item == .blockAll && !isOn && tools.protections[.firewall] == false))
                    } else { Text("Unknown").foregroundStyle(.secondary) }
                }
                .padding(.vertical, 3)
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
            .disabled(tools.isWorking).padding(.vertical, 3)
        }
    }
}

struct DiskRows: View {
    @ObservedObject var tools: ToolModel
    var body: some View {
        Section("Hide a whole disk from Finder") {
            ForEach(tools.disks) { disk in
                HStack {
                    Image(systemName: "externaldrive").foregroundStyle(.secondary)
                    Text(disk.name)
                    Spacer()
                    Toggle("Hide \(disk.name)", isOn: Binding { disk.isHidden } set: { tools.hide(disk, $0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                .padding(.vertical, 3)
            }
            if tools.disks.isEmpty { Text("Connect a disk to hide it. macOS doesn't allow this for your startup disk, but you can take it off the desktop above.").foregroundStyle(.secondary) }
        }
    }
}

struct SettingRow: View {
    @ObservedObject var tools: ToolModel
    let setting: MacSetting

    var body: some View {
        HStack(spacing: 10) {
            Text(setting.title)
            if setting.needsPassword { Image(systemName: "key.fill").foregroundStyle(.tertiary).help("macOS will ask for your password").accessibilityLabel("Needs your password") }
            Spacer()
            if tools.changed.contains(setting.id) {
                Button { tools.restore(setting) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless).help("Back to how it was before Sift changed it").accessibilityLabel("Undo \(setting.title)")
            }
            control.disabled(tools.busy.contains(setting.id))
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var control: some View {
        let data = tools.stored?[setting.id]
        switch setting.kind {
        case .toggle(let on, let off):
            Toggle(setting.title, isOn: Binding { tools.isOn(setting, on) } set: { tools.ask(setting, to: $0 ? on : off) })
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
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
            TextField(placeholder, text: Binding { draft } set: { tools.drafts[setting.id] = $0 }).textFieldStyle(.roundedBorder).frame(width: 240)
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
                Toggle("Whole disk", isOn: $tools.searchEverywhere)
                Toggle("Hidden files too", isOn: $tools.searchHidden).help("Slower, because Spotlight leaves these out")
                Toggle("Text inside", isOn: $tools.searchContents).disabled(tools.searchHidden)
                if tools.isSearching { ProgressView().controlSize(.small) }
                Button(tools.isSearching ? "Stop" : "Find") { tools.find(access: model.access) }
            }
            .padding(10)
            Divider()
            if let results = tools.results, !results.isEmpty {
                List {
                    Section(results.count == 500 ? "First 500 results" : "\(results.count) results") { ForEach(results, id: \.self) { row($0) } }
                }
                SafetyKey()
            } else {
                ContentUnavailableView(tools.isSearching ? "Searching" : tools.results == nil ? "Find any file" : "Nothing found", systemImage: "magnifyingglass",
                                       description: Text(tools.searchHidden ? "Looks at every name, so it can take a while. Cloud folders are left out." : "Turn on “Hidden files too” to look in places Spotlight leaves out."))
                    .frame(maxHeight: .infinity)
            }
        }
    }

    private func row(_ path: String) -> some View {
        let isFolder = DiskItem.isFolder(path), note = Explanations.describe(path), refusal = SafetyGuard().refusal(path)
        return HStack(spacing: 10) {
            Button { model.browse(isFolder ? path : (path as NSString).deletingLastPathComponent) } label: {
                HStack(spacing: 10) {
                    Image(systemName: isFolder ? "folder.fill" : "doc").foregroundStyle(isFolder ? .blue : .secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(tidy((path as NSString).deletingLastPathComponent)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    SafetyBadge(advice: note.advice)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open in Folder Sizes")
            Button { Model.reveal(path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show in Finder")
            if let refusal {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 18).help("Sift won't remove this. \(refusal).")
            } else {
                Button { model.askMeasured(path) } label: { Image(systemName: "trash").frame(width: 18) }.buttonStyle(.borderless).help("Remove…").accessibilityLabel("Remove")
            }
        }
    }
}

struct FileToolsPage: View {
    @ObservedObject var tools: ToolModel

    static let appleApps: [String] = {
        let folder = "/System/Library/CoreServices/Applications"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.sorted().map { folder + "/" + $0 }
    }()

    var body: some View {
        List {
            Section("Check a download") {
                line("Checksum", tools.checkFile.map(tidy) ?? "Compare a file with the code its website gives, to be sure it arrived intact.") { Button("Choose File…") { tools.checksum() }.disabled(tools.isWorking) }
                if let sums = tools.sums {
                    ForEach(sums.all, id: \.0) { name, value in
                        LabeledContent(name) { Text(value).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                    TextField("Paste the website's code to compare", text: $tools.expected).textFieldStyle(.roundedBorder)
                    let wanted = tools.expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !wanted.isEmpty {
                        let match = sums.all.first { $0.1 == wanted }
                        Label(match.map { "Matches (\($0.0))" } ?? "Doesn't match this file", systemImage: match == nil ? "xmark.circle.fill" : "checkmark.circle.fill").foregroundStyle(match == nil ? .red : .green)
                    }
                }
            }
            Section("Files and folders") {
                line("Hide from Finder", "It still uses space and works as before.") { Button("File…") { tools.setHidden(true, folder: false) }; Button("Folder…") { tools.setHidden(true, folder: true) } }
                line("Show again", "For things hidden this way.") { Button("File…") { tools.setHidden(false, folder: false) }; Button("Folder…") { tools.setHidden(false, folder: true) } }
                line("Tidy ._ files", "Merges the extra files Macs leave on USB and network drives.") { Button("Choose Folder…") { tools.cleanDots() }.disabled(tools.isWorking) }
            }
            Section("Start, sleep or shut down on a schedule") {
                Text(tools.schedule ?? "No repeating schedule is set.").foregroundStyle(.secondary)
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
                Text("Setting a schedule replaces the current one. macOS will ask for your password.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Terminal manuals") {
                HStack {
                    TextField("Command, such as diskutil", text: $tools.manualName).textFieldStyle(.roundedBorder).onSubmit { tools.openManual() }
                    Button("Open") { tools.openManual() }.disabled(!FileTools.isManualName(tools.manualName.trimmingCharacters(in: .whitespaces)))
                }
                if let manual = tools.manual {
                    ScrollView { Text(manual).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 320)
                }
            }
            Section("Apple's hidden apps") {
                ForEach(Self.appleApps, id: \.self) { path in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 22, height: 22)
                        Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                        Spacer()
                        Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    }
                }
            }
        }
        .onAppear { tools.loadSchedule() }
        .alert(item: $tools.problem) { Alert(title: Text($0.title), message: Text($0.message)) }
    }

    private func line(_ title: String, _ detail: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            Spacer()
            buttons()
        }
        .padding(.vertical, 3)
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
                                LabeledContent(name) { Text(value).textSelection(.enabled).foregroundStyle(section.title == "Security" && value == "Off" ? .orange : .secondary) }
                            }
                            if section.title == "Security" {
                                HStack {
                                    Text("Change the firewall and app checks in Mac Settings, Security.").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Open Privacy & Security") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!) }
                                }
                            }
                        }
                    }
                }
            } else { ProgressView("Reading").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onAppear { tools.loadInfo() }
    }
}
