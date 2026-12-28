import SiftCore
import SwiftUI

/// Somewhere the search box can lead. Opening one only shows it. It never runs, changes or removes anything.
struct Destination: Identifiable {
    enum Unfold { case nothing, group(String), tool(String), brew(String), settings(String), select(String), deck, ask }
    let title: String
    let page: Page
    var detail = ""
    /// Other words people might type.
    var words = ""
    var spot: String?
    var unfold = Unfold.nothing
    var id: String { "\(page.rawValue)/\(detail)/\(title)" }

    static let all: [Destination] = {
        var all = [Destination(title: "Overview", page: .overview, detail: "Home", words: "home disk space free storage")]
        let words: [Page: String] = [
            .cleanup: "cache junk logs clear", .apps: "uninstall remove bloat protect lock", .leftovers: "orphan removed apps", .duplicates: "copies identical same files",
            .languages: "localisation localization translations", .background: "launch agents daemons startup login items",
            .similar: "pictures images bursts retakes alike photo duplicates", .cloud: "icloud drive offload optimise optimize download evict local copy", .system: "other storage macos update installer snapshot swap logs preboot", .grew: "growth compare days bigger larger new shrank timeline", .explorer: "disk usage biggest largest tree", .find: "search file text inside", .hidden: "library invisible dotfiles",
            .monitor: "cpu processor memory ram network battery temperature bluetooth activity", .info: "hardware model serial firmware security",
            .maintenance: "repair fix rebuild onyx", .settings: "tweaks preferences defaults", .brew: "packages update cask formula",
            .tools: "checksum manual schedule", .history: "put back undo restore trash recover",
        ]
        for page in Page.allCases where page != .overview { all.append(Destination(title: page.rawValue, page: page, detail: page.area?.rawValue ?? "Put things back", words: words[page] ?? "")) }
        all += [
            Destination(title: "Scan This Mac", page: .overview, detail: "Home", words: "rescan again refresh", spot: "scan"),
            Destination(title: "Quick Sweep", page: .overview, detail: "Home", words: "clean one go", spot: "quick"),
            Destination(title: "Full Sweep", page: .overview, detail: "Home", words: "clean one go deep", spot: "full"),
            Destination(title: "Free Up Space", page: .overview, detail: "Home", words: "need amount gb target goal level make room low storage", spot: "aim"),
            Destination(title: "Low space warning", page: .overview, detail: "Home", words: "notify notification alert full disk remind bell", spot: "warn"),
            Destination(title: "Choose What Goes", page: .overview, detail: "Home", words: "mesh sieve filter size age old large", spot: "mesh"),
            Destination(title: "Open Trash", page: .history, detail: "History", words: "bin"),
            Destination(title: "Clean Up, one at a time", page: .cleanup, detail: "Clean Up", words: "keep let go decide cards", unfold: .deck),
            Destination(title: "Leftovers, one at a time", page: .leftovers, detail: "Leftovers", words: "keep let go decide cards", unfold: .deck),
            Destination(title: "Duplicates, one at a time", page: .duplicates, detail: "Duplicates", words: "keep let go decide cards", unfold: .deck),
            Destination(title: "Is this safe to delete?", page: .overview, detail: "What you have selected", words: "ask claude gemini chatgpt web search ai", unfold: .ask),
            Destination(title: "Clear saved results", page: .history, detail: "This Mac only", words: "forget last scan privacy", spot: "saved"),
            Destination(title: "Protect an app", page: .apps, detail: "Apps", words: "lock keep safe"),
        ]
        for kind in CleanCategory.allCases { all.append(Destination(title: kind.rawValue, page: .cleanup, detail: "Clean Up", words: kind.note, spot: kind.rawValue, unfold: .group(kind.group.rawValue))) }
        for job in MaintenanceTask.allCases where job.isAvailable { all.append(Destination(title: job.title, page: .maintenance, detail: "Maintenance", words: job.detail, spot: job.rawValue, unfold: .select(job.rawValue))) }
        for setting in MacSettings.all { all.append(Destination(title: setting.title, page: .settings, detail: "Mac Settings, " + setting.page, words: setting.section, spot: setting.id, unfold: .settings(setting.page))) }
        for item in Protection.allCases { all.append(Destination(title: item.title, page: .settings, detail: "Mac Settings, Security", words: item.detail, spot: item.rawValue, unfold: .settings("Security"))) }
        all.append(Destination(title: "Login screen picture", page: .settings, detail: "Mac Settings, Login", words: "wallpaper", spot: "loginPicture", unfold: .settings("Login")))
        all.append(Destination(title: "Hide a whole disk from Finder", page: .settings, detail: "Mac Settings, Finder", words: "drive volume", spot: "hideDisk", unfold: .settings("Finder")))
        for tool in FileToolsPage.names { all.append(Destination(title: tool.title, page: .tools, detail: "File Tools", words: tool.words, spot: tool.title, unfold: .tool(tool.title))) }
        for part in BrewPage.parts { all.append(Destination(title: part.title, page: .brew, detail: "Homebrew", words: part.words, spot: part.title, unfold: .brew(part.title))) }
        return all
    }()

    /// Titles first, then the other words. Every word typed has to match somewhere.
    static func matching(_ text: String) -> [Destination] {
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return all.filter { $0.spot == nil && !$0.title.hasSuffix("one at a time") && $0.title != "Open Trash" && $0.title != "Protect an app" } }
        return all.enumerated().compactMap { order, item -> (Int, Int, Destination)? in
            let title = item.title.lowercased(), rest = (item.detail + " " + item.words).lowercased()
            guard words.allSatisfy({ title.contains($0) || rest.contains($0) }) else { return nil }
            let rank = title.hasPrefix(words[0]) ? 0 : words.allSatisfy(title.contains) ? 1 : words.contains(where: title.contains) ? 2 : 3
            return (rank, order, item)
        }
        .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    @MainActor func open(in model: Model) {
        // This one is about what is on screen, so it stays there.
        if case .ask = unfold { model.isFinding = false; model.askAboutChoice(); return }
        switch unfold {
        case .nothing: break
        case .group(let name): model.openGroups.insert(name)
        case .tool(let name): model.tools.openTools.insert(name)
        case .brew(let name): model.brew.open.insert(name)
        case .settings(let name): model.tools.settingsPage = name
        case .select, .deck, .ask: break
        }
        model.open(page, spot: spot)
        // Picking the job shows what it does. Running it stays a separate click.
        if case .select(let id) = unfold { model.selected = [id] }
        // Choosing one at a time removes nothing either. It shows the list if there is nothing to go through.
        if case .deck = unfold { model.startDeck() }
    }
}

struct FindBox: View {
    @ObservedObject var model: Model
    @FocusState private var isFocused: Bool

    var body: some View {
        let results = Array(Destination.matching(model.findText).prefix(60))
        ZStack(alignment: .top) {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { model.isFinding = false }.accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find", text: $model.findText, prompt: Text("Find any page, setting or job")).labelsHidden().textFieldStyle(.plain).font(.title2).focused($isFocused)
                        .onSubmit { if results.indices.contains(model.findCursor) { results[model.findCursor].open(in: model) } }
                        .onKeyPress(.downArrow) { model.findCursor = min(model.findCursor + 1, max(results.count - 1, 0)); return .handled }
                        .onKeyPress(.upArrow) { model.findCursor = max(model.findCursor - 1, 0); return .handled }
                }
                .padding(18)
                Theme.line.frame(height: 1)
                if results.isEmpty { Text("Nothing in Sift has that name. To look for a file, open Find.").foregroundStyle(.secondary).padding(24) } else {
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { spot, item in
                                    Button { item.open(in: model) } label: {
                                        HStack {
                                            Text(item.title).lineLimit(1)
                                            Spacer(minLength: 16)
                                            Text(item.detail).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(spot == model.findCursor ? Theme.picked : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).id(item.id).accessibilityLabel("Open \(item.title), \(item.detail)").accessibilityAddTraits(spot == model.findCursor ? .isSelected : [])
                                }
                            }
                            .padding(8)
                        }
                        .onChange(of: model.findCursor) { _, spot in if results.indices.contains(spot) { reader.scrollTo(results[spot].id) } }
                    }
                    .frame(height: min(CGFloat(results.count) * 32 + 16, 340))
                }
            }
            .frame(width: 560).background(Theme.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line)).shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .padding(.top, 84)
        }
        .onAppear { isFocused = true }
        .onExitCommand { model.isFinding = false }
        .accessibilityElement(children: .contain).accessibilityLabel("Find anything").accessibilityAddTraits(.isModal)
    }
}
