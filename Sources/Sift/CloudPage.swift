import SiftCore
import SiftField
import SwiftUI

extension Model {
    func findCloud() {
        guard !isReadingCloud, hasFullAccess else { return }
        isReadingCloud = true
        let access = access, look = cloudHooks.find
        cloudTask = Task {
            let work = Task.detached(priority: .userInitiated) { look(access) }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            isReadingCloud = false
            guard !Task.isCancelled else { return }
            cloudFiles = found; if page == .cloud { selected.formIntersection(found.map(\.path)) }
        }
    }
    func stopCloud() { cloudTask?.cancel() }

    var pickedCloud: [CloudCopies.Found] { (cloudFiles ?? []).filter { selected.contains($0.path) } }

    func letGoOfCopies() {
        let files = cloudToConfirm; cloudToConfirm = []
        guard !files.isEmpty, !isReadingCloud else { return }
        isReadingCloud = true
        let act = cloudHooks.letGo
        cloudTask = Task {
            let done = await Task.detached(priority: .userInitiated) { act(files) }.value
            isReadingCloud = false
            let gone = Set(done.freed.map(\.path)); cloudFiles?.removeAll { gone.contains($0.path) }; selected.subtract(gone)
            refreshDisk()
            let size = done.freed.reduce(0) { $0 + $1.size }
            let stayed = done.stayed.prefix(5).map { "\($0.file.name): \($0.reason)." }.joined(separator: "\n") + (done.stayed.count > 5 ? "\nand \(done.stayed.count - 5) more." : "")
            notice = Notice(title: done.freed.isEmpty ? "Nothing changed" : "\(bytes(size)) freed on this Mac", message: (done.freed.isEmpty ? "" : "\(done.freed.count == 1 ? "The file is" : "\(done.freed.count) files are") still in iCloud. Opening one downloads it again." + (done.stayed.isEmpty ? "" : "\n\n")) + (done.stayed.isEmpty ? "" : "These kept their copy:\n" + stayed))
        }
    }
}

/// Kept apart so that tests can stand in for iCloud.
struct CloudHooks: Sendable {
    var find: @Sendable (ScanAccess) -> [CloudCopies.Found] = { CloudCopies.find(access: $0) }
    var letGo: @Sendable ([CloudCopies.Found]) -> CloudCopies.Outcome = { CloudCopies.letGo($0) }
}

struct CloudPage: View {
    @ObservedObject var model: Model
    var body: some View {
        if !model.hasFullAccess {
            EmptyPage("Sift can't look in iCloud Drive yet", description: Text("It needs Full Disk Access for this, so that macOS doesn't ask about each folder.")) { Button("Open System Settings") { Model.openPrivacySettings() }.buttonStyle(.main) }
        } else if let files = model.cloudFiles {
            if files.isEmpty { EmptyPage("Nothing to let go of", description: Text("No file over 5 MB in iCloud Drive is both safely uploaded and taking up room here.")) { Button("Look Again") { model.findCloud() }.disabled(model.isReadingCloud) } }
            else { list(files.filter { model.matches($0.path) }) }
        } else if model.isReadingCloud {
            VStack(spacing: 12) { ProgressView(); Text("Asking iCloud what is safely uploaded").font(Theme.display(17)); Button("Stop") { model.stopCloud() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyPage("Keep files in iCloud, not on this Mac", description: Text("Sift can find large files in iCloud Drive that also take up room here. You choose which copies to let go of. The files stay in iCloud, and you need the internet to open them again.")) {
                Button("Look in iCloud Drive") { model.findCloud() }.buttonStyle(.main)
            }
        }
    }

    static func place(_ path: String) -> String { tidy((path as NSString).deletingLastPathComponent).replacingOccurrences(of: "~/Library/Mobile Documents/com~apple~CloudDocs", with: "iCloud Drive") }

    private func list(_ files: [CloudCopies.Found]) -> some View {
        let picked = model.pickedCloud, size = picked.reduce(0) { $0 + $1.size }
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(bytes(files.reduce(0) { $0 + $1.size })) in \(files.count == 1 ? "1 file" : "\(files.count) files") is also in iCloud").monospacedDigit()
                Spacer()
                if model.isReadingCloud { ProgressView().controlSize(.small) }
                Button("Look Again") { model.findCloud() }.disabled(model.isReadingCloud)
            }
            .strip(top: true)
            List(selection: $model.selected) {
                ForEach(files) { file in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name).lineLimit(1).truncationMode(.middle)
                            Text(Self.place(file.path) + (file.opened.map { ", last opened \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 12); SizeText(size: file.size)
                    }
                    .plainRow(model.selected.contains(file.path)).tag(file.path).id(file.path).accessibilityElement(children: .combine)
                }
            }
            .quietList()
            .contextMenu(forSelectionType: String.self) { ids in if !ids.isEmpty { Button("Show in Finder") { Model.reveal(Array(ids)) } } }
            ActionBar(title: picked.isEmpty ? "Select files to stop keeping here" : "\(picked.count == 1 ? picked[0].name : "\(picked.count) files"), \(bytes(size))", lines: [picked.isEmpty ? "Nothing is deleted. The files stay in iCloud." : "Stays in iCloud. You need the internet to open \(picked.count == 1 ? "it" : "them") again."]) {
                Button(picked.count > 1 ? "Remove Local Copies…" : "Remove Local Copy…") { model.cloudToConfirm = picked }.buttonStyle(.main).disabled(picked.isEmpty || model.isReadingCloud)
            }
        }
        .confirmationDialog("Stop keeping \(model.cloudToConfirm.count == 1 ? "this file" : "\(model.cloudToConfirm.count) files") on this Mac?", isPresented: Binding { !model.cloudToConfirm.isEmpty } set: { if !$0 { model.cloudToConfirm = [] } }) {
            Button("Remove Local \(model.cloudToConfirm.count == 1 ? "Copy" : "Copies")") { model.letGoOfCopies() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This frees \(bytes(model.cloudToConfirm.reduce(0) { $0 + $1.size })) here. Nothing is deleted from iCloud. Sift asks iCloud about each file once more first, and leaves any that isn't safely uploaded.") }
    }
}
