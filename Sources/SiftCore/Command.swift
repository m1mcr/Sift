import Foundation

public struct CommandResult: Sendable {
    public let status: Int32
    public let output: String
    public let errors: String
    public var problem: String? {
        if status == 0 { return nil }
        let text = errors.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "It ended with error \(status)." : text
    }
}

/// Runs macOS command-line tools. Arguments are passed as they are, never through a shell.
public enum Command {
    public static func run(_ tool: String, _ arguments: [String], environment: [String: String] = [:], limit: Int = 4_000_000) async -> CommandResult {
        await withCheckedContinuation { done in
            // Its own threads, because Process.waitUntilExit can wait forever on Swift's shared ones.
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: runNow(tool, arguments, environment, limit)) }
        }
    }

    /// What a tool has written so far.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock(); private var data = Data()
        func add(_ more: Data) { lock.lock(); data.append(more); lock.unlock() }
        var all: Data { lock.lock(); defer { lock.unlock() }; return data }
        /// FileHandle would wait for a full block, which a helper left running never fills.
        func fill(from file: FileHandle) {
            var block = [UInt8](repeating: 0, count: 65_536)
            while true {
                let got = Darwin.read(file.fileDescriptor, &block, block.count)
                if got > 0 { add(Data(block[0..<got])) } else if got == 0 || errno != EINTR { return }
            }
        }
    }

    private static func runNow(_ tool: String, _ arguments: [String], _ environment: [String: String], _ limit: Int) -> CommandResult {
        let process = Process(), out = Pipe(), err = Pipe(), ended = DispatchSemaphore(value: 0), read = DispatchGroup(), output = Box(), errors = Box()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if !environment.isEmpty { process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return CommandResult(status: -1, output: "", errors: error.localizedDescription) }
        // Errors are read alongside, or a tool that fills one pipe would wait forever.
        DispatchQueue.global(qos: .userInitiated).async(group: read) { errors.fill(from: err.fileHandleForReading) }
        DispatchQueue.global(qos: .userInitiated).async(group: read) { output.fill(from: out.fileHandleForReading) }
        ended.wait()
        // A helper that a tool leaves running keeps the pipes open, so don't wait for it once the tool itself is done.
        _ = read.wait(timeout: .now() + 3)
        return CommandResult(status: process.terminationStatus, output: String(decoding: output.all.prefix(limit), as: UTF8.self), errors: String(decoding: errors.all, as: UTF8.self))
    }

    /// Shows macOS's own password window, then runs the script as an administrator. Sift never sees the password.
    static let adminScript = """
    on run argv
    do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges
    end run
    """
    public static func admin(_ script: String, reason: String) async -> CommandResult {
        let result = await run("/usr/bin/osascript", ["-e", adminScript, script, "Sift wants to \(reason)."])
        return result.errors.contains("(-128)") ? CommandResult(status: -128, output: "", errors: "You cancelled, so nothing changed.") : result
    }

    /// Makes any text safe as one word in a shell script.
    public static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
