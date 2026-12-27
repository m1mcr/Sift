import Foundation

public struct BrewPackage: Identifiable, Sendable, Hashable {
    public let name: String
    public let title: String
    public let summary: String
    public let version: String
    public let isApp: Bool
    /// False when Homebrew added it only because something else needs it.
    public let onRequest: Bool
    public var newVersion: String?
    public let isPinned: Bool
    public let neededBy: [String]
    public let size: Int64
    public var id: String { (isApp ? "app:" : "tool:") + name }
}

public struct BrewReport: Sendable {
    public var packages: [BrewPackage] = []
    public var taps: [String] = []
    public var unused: [String] = []
    public var cleanup: String?
}

/// Works through the `brew` command, so Homebrew's own records stay right.
public enum Homebrew {
    public static var tool: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) } }

    public static func isName(_ name: String) -> Bool { name.range(of: "^[A-Za-z0-9][A-Za-z0-9@._+/-]*$", options: .regularExpression) != nil }

    public static func run(_ arguments: [String]) async -> CommandResult {
        guard let tool else { return CommandResult(status: -1, output: "", errors: "Homebrew isn't installed.") }
        let folder = (tool as NSString).deletingLastPathComponent
        return await Command.run(tool, arguments, environment: ["PATH": "\(folder):/usr/bin:/bin:/usr/sbin:/sbin", "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1",
                                                               "HOMEBREW_NO_COLOR": "1", "HOMEBREW_NO_EMOJI": "1", "NONINTERACTIVE": "1"], limit: 100_000_000)
    }

    public static func read() async -> (report: BrewReport?, problem: String?) {
        async let info = run(["info", "--json=v2", "--installed"])
        async let old = run(["outdated", "--json=v2"])
        async let taps = run(["tap"])
        async let unused = run(["autoremove", "--dry-run"])
        async let cleanup = run(["cleanup", "--dry-run"])
        let installed = await info
        if let problem = installed.problem { return (nil, problem) }
        guard let packages = parse(Data(installed.output.utf8), outdated: Data(await old.output.utf8), size: { path in DiskWalker.size(of: path, access: ScanAccess(fullDiskAccess: true)) }) else {
            return (nil, "Homebrew's answer couldn't be read.")
        }
        var report = BrewReport(packages: packages)
        report.taps = await taps.output.split(separator: "\n").map(String.init)
        report.unused = await unused.output.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("==>") && isName($0) }
        report.cleanup = freed(await cleanup.output)
        return (report, nil)
    }

    static func freed(_ output: String) -> String? {
        guard let range = output.range(of: "approximately ", options: .backwards) else { return nil }
        return output[range.upperBound...].components(separatedBy: " of disk").first
    }

    static func parse(_ installed: Data, outdated: Data, size: (String) -> Int64) -> [BrewPackage]? {
        guard let all = (try? JSONSerialization.jsonObject(with: installed)) as? [String: [[String: Any]]] else { return nil }
        let old = (try? JSONSerialization.jsonObject(with: outdated)) as? [String: [[String: Any]]] ?? [:]
        func newer(_ kind: String) -> [String: String] {
            Dictionary((old[kind] ?? []).compactMap { item in (item["name"] as? String).map { ($0, item["current_version"] as? String ?? "") } }, uniquingKeysWith: { a, _ in a })
        }
        let newTools = newer("formulae"), newApps = newer("casks")
        let prefix = (tool.map { (($0 as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent }) ?? "/opt/homebrew"
        var parents: [String: [String]] = [:]
        for item in all["formulae"] ?? [] {
            let needs = ((item["installed"] as? [[String: Any]])?.last?["runtime_dependencies"] as? [[String: Any]] ?? []).compactMap { $0["full_name"] as? String }
            for need in needs { parents[need, default: []].append(item["name"] as? String ?? "") }
        }
        for item in all["casks"] ?? [] { for need in (item["depends_on"] as? [String: Any])?["formula"] as? [String] ?? [] { parents[need, default: []].append(item["token"] as? String ?? "") } }
        let tools = (all["formulae"] ?? []).compactMap { item -> BrewPackage? in
            guard let name = item["name"] as? String, let copy = (item["installed"] as? [[String: Any]])?.last else { return nil }
            let full = item["full_name"] as? String ?? name
            return BrewPackage(name: full, title: name, summary: item["desc"] as? String ?? "", version: copy["version"] as? String ?? "", isApp: false, onRequest: copy["installed_on_request"] as? Bool ?? true,
                               newVersion: newTools[name] ?? newTools[full], isPinned: item["pinned"] as? Bool ?? false, neededBy: (parents[full] ?? []).sorted(), size: size(prefix + "/Cellar/" + name))
        }
        let apps = (all["casks"] ?? []).compactMap { item -> BrewPackage? in
            guard let name = item["token"] as? String else { return nil }
            return BrewPackage(name: name, title: (item["name"] as? [String])?.first ?? name, summary: item["desc"] as? String ?? "", version: item["installed"] as? String ?? "", isApp: true, onRequest: true,
                               newVersion: newApps[name], isPinned: false, neededBy: [], size: size(prefix + "/Caskroom/" + name))
        }
        return (apps + tools).sorted { $0.size > $1.size }
    }

    public static func search(_ text: String) async -> (tools: [String], apps: [String]) {
        guard isName(text) else { return ([], []) }
        async let tools = run(["search", "--formula", text])
        async let apps = run(["search", "--cask", text])
        func names(_ result: CommandResult) -> [String] { Array(result.output.split(whereSeparator: \.isWhitespace).map(String.init).filter(isName).prefix(40)) }
        return (names(await tools), names(await apps))
    }

    /// Sift doesn't handle passwords, so anything that needs one is handed to Terminal.
    public static func explain(_ result: CommandResult, _ arguments: [String]) -> String? {
        guard let problem = result.problem else { return nil }
        if problem.contains("sudo") || problem.localizedCaseInsensitiveContains("password") {
            return "This one needs your password. Run it in Terminal instead:\nbrew " + arguments.joined(separator: " ")
        }
        return String(problem.suffix(700))
    }
}
