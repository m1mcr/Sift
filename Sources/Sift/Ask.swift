import AppKit
import SiftCore
import SiftField
import SwiftUI

/// Things someone wants a second opinion on.
struct Asking: Identifiable {
    let id = UUID()
    let subjects: [Question.Subject]
}

extension Model {
    func askAbout(_ picks: [Pick]) {
        ask(about: picks.map { pick in
            if pick.app == nil, let item = bloat?.background.first(where: { $0.path == pick.id }) { return subject(item) }
            let path = pick.app?.path ?? pick.items?.first?.path ?? pick.id
            let kind = pick.app != nil ? "App" : (pick.isFolder() || DiskItem.isFolder(path)) ? "Folder" : "File"
            return Question.Subject(name: pick.name, kind: kind, size: pick.size, owner: pick.app?.bundleID, path: path, advice: pick.app != nil ? .app : pick.advice, lock: pick.lock())
        })
    }
    func askAbout(paths: [(path: String, size: Int64)]) {
        ask(about: paths.map { one in Question.Subject(name: (one.path as NSString).lastPathComponent, kind: DiskItem.isFolder(one.path) ? "Folder" : "File", size: one.size, path: one.path, advice: Explanations.describe(one.path).advice) })
    }
    func askAbout(_ card: Deck.Card) {
        ask(about: [Question.Subject(name: card.title, kind: card.kind, size: card.size, path: card.place, advice: card.advice, lock: card.lock)])
    }
    private func subject(_ item: BackgroundItem) -> Question.Subject {
        Question.Subject(name: item.label, kind: "Background item", owner: item.program.map { ($0 as NSString).lastPathComponent }, path: item.path, advice: Explanations.describe(item.path).advice)
    }
    /// Always as your own files, so names and folders stay out unless you put them in.
    func askAboutPhotos() { ask(about: pickedPhotos.map { Question.Subject(name: $0.name, kind: "Photo", size: $0.size, path: $0.path, advice: .personal) }) }
    func ask(about subjects: [Question.Subject]) { if !subjects.isEmpty { asking = Asking(subjects: subjects) } }

    /// What is chosen right now, wherever that is, so that one key and the search box can ask about it.
    func askAboutChoice() {
        if let request {
            let items = request.items.filter { requestChosen.contains($0.path) }
            askAbout(paths: (items.isEmpty ? request.items : items).map { ($0.path, $0.size) })
        } else if let card = deck?.current { askAbout(card) }
        else if isHome {
            let places = world.picked.isEmpty ? [world.pointed].compactMap { $0 } : world.picked
            if world.mesh != nil, places.isEmpty { askAbout(paths: world.passingFiles.map { ($0.path, $0.size) }) } else { askAbout(places.compactMap(world.pick)) }
        } else {
            switch page {
            case .cleanup: askAbout((clean ?? []).filter { chosen.contains($0.id) }.compactMap { pick($0) })
            case .duplicates: askAbout(paths: (duplicates ?? []).flatMap { group in group.paths.filter(duplicateChosen.contains).map { ($0, group.size) } })
            case .similar: askAboutPhotos()
            case .apps: askAbout((bloat?.apps ?? []).filter { selected.contains($0.path) }.map(pick))
            case .background: ask(about: (bloat?.background ?? []).filter { selected.contains($0.path) }.map(subject))
            case .leftovers: askAbout((bloat?.leftovers ?? []).map(Pick.leftover).filter { selected.contains($0.id) })
            case .explorer: askAbout(paths: entries.filter { selected.contains($0.path) }.map { ($0.path, $0.size) })
            default: askAbout(paths: selected.filter { $0.hasPrefix("/") }.sorted().map { ($0, 0) })
            }
        }
        if asking == nil { notice = Notice(title: "Choose something first", message: "Select a file, folder or app, then ask whether it's safe to delete.") }
    }
}

/// Asks someone else. Everything that would leave the Mac is on screen first, and can be changed.
struct AskSheet: View {
    @ObservedObject var model: Model
    let asking: Asking
    @StateObject private var draft: Draft

    @MainActor final class Draft: ObservableObject {
        let subjects: [Question.Subject]
        @Published var service: Question.Service { didSet { UserDefaults.standard.set(service.rawValue, forKey: "askService") } }
        @Published var showsPersonal = false { didSet { write() } }
        @Published var text = ""
        @Published var search = ""
        @Published var problem: String?
        private(set) var question: Question
        init(_ subjects: [Question.Subject]) {
            self.subjects = subjects
            service = UserDefaults.standard.string(forKey: "askService").flatMap(Question.Service.init(rawValue:)) ?? .claude
            question = Question(subjects); text = question.text; search = question.search
        }
        private func write() { question = Question(subjects, showsPersonal: showsPersonal); text = question.text; search = question.search }
        var isWeb: Bool { service == .web }
        var going: String { (isWeb ? search : text).trimmingCharacters(in: .whitespacesAndNewlines) }
        var link: Question.Link { Question.link(to: service, going) }
    }

    init(model: Model, asking: Asking) { self.model = model; self.asking = asking; _draft = StateObject(wrappedValue: Draft(asking.subjects)) }

    var body: some View {
        let link = draft.link
        VStack(alignment: .leading, spacing: 12) {
            Text("Is this safe to delete?").font(Theme.display(18)).accessibilityAddTraits(.isHeader)
            Picker("Ask", selection: $draft.service) { ForEach(Question.Service.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Who to ask")
            Text(draft.isWeb ? "This is what will be searched for. You can change it." : "This is what will be sent. You can change it. Sift itself sends nothing.").foregroundStyle(.secondary)
            if draft.isWeb { TextField("Search", text: $draft.search, axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder).accessibilityLabel("Search words") }
            else {
                TextEditor(text: $draft.text).font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden).padding(8)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Question")
            }
            if asking.subjects.prefix(Question.most).contains(where: \.isPersonal) {
                Toggle("Include the names and locations of my own files", isOn: $draft.showsPersonal).toggleStyle(GrainTick())
            }
            if let problem = draft.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Spacer(minLength: 0)
            Text(note(link)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Answers can be wrong. They change nothing in Sift.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.asking = nil }.keyboardShortcut(.cancelAction)
                Button(draft.isWeb ? "Copy and Search" : "Copy and Open \(draft.service.rawValue)") { send(link) }.buttonStyle(.main).disabled(draft.going.isEmpty).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20).frame(width: 620, height: draft.isWeb ? 290 : 500).background(Theme.surface).tint(Theme.control)
    }

    private func note(_ link: Question.Link) -> String {
        let copied = "Copying replaces what is on your clipboard."
        if draft.isWeb { return "Opens DuckDuckGo in your browser. " + copied }
        if !draft.service.takesLink { return "\(draft.service.rawValue) can't be filled in from a link, so paste the question there with ⌘V. " + copied }
        return (link.isFilledIn ? "Opens \(draft.service.rawValue) in your browser with this filled in. If it opens empty, paste it with ⌘V. " : "This is too long to fill in for you, so paste it there with ⌘V. ") + copied
    }

    private func send(_ link: Question.Link) {
        Model.copy(draft.going)
        if NSWorkspace.shared.open(link.url) { model.asking = nil } else { draft.problem = "No browser could be opened. The question is copied, so you can paste it anywhere." }
    }
}

/// The same small button wherever something is chosen.
struct AskButton: View {
    let act: () -> Void
    var body: some View { Button("Is This Safe?") { act() }.help("Ask Claude, Gemini or ChatGPT, or search the web. You see the question first.").accessibilityLabel("Is this safe to delete?") }
}
extension View {
    /// Shows the question. Above the review too, since a second opinion is most useful there.
    func asks(_ model: Model, inReview: Bool) -> some View {
        sheet(item: Binding { (model.request != nil) == inReview ? model.asking : nil } set: { model.asking = $0 }) { AskSheet(model: model, asking: $0) }
    }
}
