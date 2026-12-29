import SiftCore
import SwiftUI

/// One line for each job. Picking one says what it does, what it costs and whether it asks for a password, and only then offers to run it.
/// The "Clean system files" jobs have ticks, so any number of them can go together. What the bar names is exactly what runs.
struct MaintenancePage: View {
    @ObservedObject var model: Model
    var body: some View {
        let shown = MaintenanceTask.allCases.filter { $0.isAvailable && model.matches($0.title) }
        let picked = shown.filter { model.selected.contains($0.rawValue) }
        VStack(spacing: 0) {
            List(selection: model.singleJob) {
                ForEach(JobGroup.allCases, id: \.self) { group in
                    let jobs = shown.filter { $0.group == group }
                    if !jobs.isEmpty {
                        Section {
                            if group == .clean { ticks(jobs, picked) } else {
                                ForEach(jobs) { job in
                                    HStack(spacing: 10) {
                                        JobName(job: job)
                                        Spacer()
                                        if model.runningTask == job { ProgressView().controlSize(.small) }
                                    }
                                    .plainRow(picked == [job]).id(job.rawValue).tag(job.rawValue)
                                }
                            }
                        } header: {
                            HStack(spacing: 8) { Text(group.rawValue); if !group.note.isEmpty { Text(group.note).fontWeight(.regular).foregroundStyle(.secondary) } }
                        }
                    }
                }
            }
            .quietList()
            if picked.isEmpty { ActionBar(title: "Select a job to see what it does") { EmptyView() } } else if picked[0].group == .clean { bar(picked) } else { bar(picked[0]) }
        }
        .alert(item: $model.jobToConfirm) { job in
            Alert(title: Text(job.title + "?"), message: Text(job.warning ?? ""), primaryButton: .default(Text("Continue")) { model.run(job) }, secondaryButton: .cancel())
        }
        .sheet(item: $model.cleanRun) { CleanSheet(model: model, run: $0) }
    }

    @ViewBuilder private func ticks(_ jobs: [MaintenanceTask], _ picked: [MaintenanceTask]) -> some View {
        if jobs.count > 1 {
            Toggle(isOn: model.isTicked(jobs)) {
                HStack { Text("Choose all \(jobs.count)").fontWeight(.semibold); Spacer(); if picked.first?.group == .clean { Text("\(picked.count) chosen").monospacedDigit().foregroundStyle(.secondary) } }
            }
            .toggleStyle(GrainTick(goes: true)).plainRow().selectionDisabled()
        }
        ForEach(jobs) { job in
            Toggle(isOn: model.isTicked([job])) { HStack { JobName(job: job); Spacer() } }
                .toggleStyle(GrainTick(goes: true)).plainRow(picked.contains(job)).selectionDisabled().id(job.rawValue)
        }
    }

    private func bar(_ job: MaintenanceTask) -> some View {
        ActionBar(title: job.title, lines: [job.detail] + (job.needsPassword ? ["macOS will ask for your password."] : []),
                  warnings: job.warning.map { [$0] } ?? [], isBusy: model.runningTask != nil) {
            Button(job.warning == nil ? "Run" : "Run…") { if job.warning == nil { model.run(job) } else { model.jobToConfirm = job } }
                .buttonStyle(.main).disabled(model.runningTask != nil).accessibilityLabel("Run \(job.title)")
        }
    }
    private func bar(_ jobs: [MaintenanceTask]) -> some View {
        let one = jobs.count == 1 ? jobs[0] : nil
        let password = jobs.contains(where: \.needsPassword) ? [one == nil ? "macOS will ask for your password once." : "macOS will ask for your password."] : []
        let warning = one?.warning ?? (jobs.contains(.emptyTrash) ? "This includes emptying your Trash." : nil)
        return ActionBar(title: one?.title ?? "\(jobs.count) jobs chosen", lines: [one?.detail ?? jobs.map(\.title).joined(separator: ", ")] + password,
                         warnings: [JobGroup.clean.note] + (warning.map { [$0] } ?? []), isBusy: model.runningTask != nil) {
            Button(one == nil ? "Run \(jobs.count) Jobs…" : "Run…") { model.review(jobs) }
                .buttonStyle(.main).disabled(model.runningTask != nil).accessibilityLabel(one.map { "Run \($0.title)" } ?? "Run \(jobs.count) jobs")
        }
    }
}

private struct JobName: View {
    let job: MaintenanceTask
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 10) { Text(job.title); if job.needsPassword { KeyMark() } }
            Text(job.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(job.detail)
        }
    }
}

/// The review, the run and the results of "Clean system files" jobs, all in one place.
private struct CleanSheet: View {
    @ObservedObject var model: Model
    @ObservedObject var run: CleanRun

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.display(18)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if run.phase == .asking, run.jobs.contains(.emptyTrash) {
                Label { Text("This empties your Trash. Everything in it is deleted for good, including anything you removed with Sift.").fontWeight(.semibold) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    .fixedSize(horizontal: false, vertical: true)
            }
            List { ForEach(run.jobs) { line($0).plainRow() } }
                .quietList().background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 160)
            HStack {
                if run.phase == .asking, run.jobs.contains(where: \.needsPassword) { KeyMark(); Text("macOS will ask for your password once.").foregroundStyle(.secondary) }
                Spacer()
                switch run.phase {
                case .asking:
                    Button("Cancel") { model.cleanRun = nil }.keyboardShortcut(.cancelAction)
                    Button(run.jobs == [.emptyTrash] ? "Empty Trash" : run.jobs.count == 1 ? "Run" : "Run \(run.jobs.count) Jobs") { model.start(run) }.buttonStyle(.main)
                case .running: ProgressView().controlSize(.small)
                case .finished: Button("Close") { model.cleanRun = nil }.buttonStyle(.main).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20).frame(width: 620, height: min(CGFloat(run.jobs.count) * 62 + 200, 600)).background(Theme.surface).tint(Theme.control)
        .interactiveDismissDisabled(run.phase == .running)
    }

    private var title: String {
        switch run.phase {
        case .asking: run.jobs.count == 1 ? run.jobs[0].title + "?" : "Run these \(run.jobs.count) jobs?"
        case .running: "Cleaning system files"
        case .finished: run.summary
        }
    }
    private var note: String {
        switch run.phase {
        case .asking: JobGroup.clean.note + (run.jobs.count > 1 ? " They run in this order." : "")
        case .running: run.current.map { "Running: \($0.title)" } ?? "Waiting for your password in macOS's own window."
        case .finished: "What each job did:"
        }
    }

    private func line(_ job: MaintenanceTask) -> some View {
        let result = run.results[job], isNow = run.phase == .running && run.current == job && result == nil
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            mark(result?.outcome, isNow).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) { Text(job.title).fontWeight(.semibold); if run.phase == .asking, job.needsPassword { KeyMark() } }
                Text(result?.message ?? (run.phase == .asking ? about(job) : isNow ? "Running" : hasRun(job) ? "Ran. Its result shows when the password jobs are finished." : "Waiting")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
    /// The password jobs answer together at the end, so an earlier one has run before its result is known.
    private func hasRun(_ job: MaintenanceTask) -> Bool {
        guard run.phase == .running, let now = run.current.flatMap(run.jobs.firstIndex), let own = run.jobs.firstIndex(of: job) else { return false }
        return own < now
    }
    private func about(_ job: MaintenanceTask) -> String {
        let text = job.warning ?? job.detail
        return job == .firefoxHistory && run.jobs.contains(.emptyTrash) ? text + " Your Trash is emptied before that, so this copy stays." : text
    }
    @ViewBuilder private func mark(_ outcome: JobResult.Outcome?, _ isNow: Bool) -> some View {
        switch outcome {
        case .removed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Worked")
        case .nothing: Image(systemName: "circle.dashed").foregroundStyle(.secondary).accessibilityLabel("Nothing to do")
        case .partly: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Partly worked")
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
        case .cancelled: Image(systemName: "minus.circle").foregroundStyle(.secondary).accessibilityLabel("Cancelled")
        case nil: if isNow { ProgressView().controlSize(.mini) } else { Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.tertiary).accessibilityHidden(true) }
        }
    }
}
