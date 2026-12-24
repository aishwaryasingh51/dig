import Foundation

/// A single `mo` invocation.
public struct MoleInvocation: Sendable {
    public var executable: URL
    public var arguments: [String]
    /// Merged over the inherited environment.
    public var environmentOverrides: [String: String]
    /// Written to stdin then closed. Mole's `[y/N]` confirmations use a plain
    /// `read -r` on stdin, so `"y\n"` drives them; they do not open /dev/tty.
    public var standardInput: String?

    public init(
        executable: URL,
        arguments: [String],
        environmentOverrides: [String: String] = [:],
        standardInput: String? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environmentOverrides = environmentOverrides
        self.standardInput = standardInput
    }
}

public struct MoleOutput: Sendable {
    public let stdout: Data
    public let stderr: String
    public let exitCode: Int32

    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
    public var succeeded: Bool { exitCode == 0 }

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: stdout)
        } catch {
            throw MoleError.malformedJSON(underlying: error, preview: String(stdoutText.prefix(400)))
        }
    }
}

public enum MoleError: Error, CustomStringConvertible {
    case launchFailed(String)
    case commandFailed(exitCode: Int32, stderr: String)
    case malformedJSON(underlying: any Error, preview: String)
    case cliNotFound

    /// A failed command, from the last line it gave as its reason (if any).
    public static func commandFailedText(code: Int32, detail: String?) -> String {
        guard let detail else {
            return "That didn’t finish, and no reason was given (error \(code)). Try again; if it keeps happening, restart dig."
        }
        return "That didn’t finish (error \(code)): \(detail.userFacing.asSentence)"
    }

    public var description: String {
        switch self {
        case .launchFailed(let m): "Could not launch the cleanup engine: \(m.userFacing)"
        case .commandFailed(let code, let err):
            "The cleanup engine exited with code \(code)" + (err.isEmpty ? "" : ": \(err.userFacing)")
        case .malformedJSON(_, let preview):
            "The cleanup engine returned output dig could not read. First bytes: \(preview)"
        case .cliNotFound: "The cleanup engine could not be found."
        }
    }
}

/// Runs the Mole CLI.
///
/// ## Why stdout is always a pipe
///
/// Mole decides its output format by inspecting stdout: `status` emits JSON
/// whenever `(info.Mode() & os.ModeCharDevice) == 0`, and `uninstall --list`
/// does the same. Attaching a `Pipe` is therefore not just plumbing — it is how
/// dig selects machine-readable output, without passing any flag. Never hand a
/// terminal or `FileHandle.standardOutput` to these processes.
public enum MoleProcess {

    /// Runs to completion and returns the captured output.
    public static func run(_ invocation: MoleInvocation) async throws -> MoleOutput {
        let handle = ProcessHandle()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let output = try execute(invocation, handle: handle)
                        continuation.resume(returning: output)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            handle.terminate()
        }
    }

    /// Runs and throws unless the command exits 0.
    @discardableResult
    public static func runChecked(_ invocation: MoleInvocation) async throws -> MoleOutput {
        let output = try await run(invocation)
        guard output.succeeded else {
            throw MoleError.commandFailed(exitCode: output.exitCode, stderr: output.stderr)
        }
        return output
    }

    // MARK: - Blocking core

    private static func execute(_ invocation: MoleInvocation, handle: ProcessHandle) throws -> MoleOutput {
        let process = Foundation.Process()
        process.executableURL = invocation.executable
        process.arguments = invocation.arguments
        process.environment = environment(overriding: invocation.environmentOverrides)

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let inPipe: Pipe?
        if invocation.standardInput != nil {
            inPipe = Pipe()
            process.standardInput = inPipe
        } else {
            // Not a TTY, and immediately EOF: Mole's interactive prompts and
            // sudo TTY probes fall through instead of blocking forever.
            inPipe = nil
            process.standardInput = FileHandle.nullDevice
        }

        do {
            try process.run()
        } catch {
            throw MoleError.launchFailed(error.localizedDescription)
        }
        handle.adopt(process)

        // Both pipes must drain concurrently. `analyze --json` on a large tree
        // overruns the 64K pipe buffer, and reading them in sequence would
        // deadlock the child on a full stderr while we wait on stdout.
        // Draining starts *before* stdin is written: a child that echoes its
        // input (or logs while reading it) would otherwise block on a full
        // stdout while we block writing a large payload.
        let collector = OutputCollector()
        let group = DispatchGroup()
        for (pipe, isStdout) in [(outPipe, true), (errPipe, false)] {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                collector.append(data, isStdout: isStdout)
            }
        }

        if let stdin = invocation.standardInput, let inPipe {
            // A child that exits without reading its stdin (a refusal to run)
            // must not kill dig with SIGPIPE when the write meets the closed
            // pipe; the write then just fails, which `try?` below tolerates.
            signal(SIGPIPE, SIG_IGN)
            let payload = Data(stdin.utf8)
            let writer = inPipe.fileHandleForWriting
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                try? writer.write(contentsOf: payload)
                try? writer.close()
            }
        }

        process.waitUntilExit()
        group.wait()

        return MoleOutput(
            stdout: collector.stdout,
            stderr: String(decoding: collector.stderr, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines),
            exitCode: process.terminationStatus
        )
    }

    /// The environment Mole's shell scripts run under.
    ///
    /// Mole is Bash calling out to system tools, so it needs a usable `PATH`
    /// even when dig is launched from Finder, where the inherited environment is
    /// minimal. `HOME` matters too: it decides where `clean-list.txt` and the
    /// whitelist live.
    static func environment(overriding overrides: [String: String]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let required = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let homebrew = ["/opt/homebrew/bin", "/usr/local/bin"]
        var pathComponents = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        for candidate in homebrew + required where !pathComponents.contains(candidate) {
            pathComponents.append(candidate)
        }
        env["PATH"] = pathComponents.joined(separator: ":")
        // Mole colourises against $TERM; unset keeps ANSI out of parsed text.
        env.removeValue(forKey: "TERM")
        env["NO_COLOR"] = "1"
        for (k, v) in overrides { env[k] = v }
        return env
    }
}

// MARK: - Supporting types

/// Lets a cancellation handler reach a process that may not exist yet.
private final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Foundation.Process?
    private var cancelled = false

    func adopt(_ process: Foundation.Process) {
        lock.lock()
        defer { lock.unlock() }
        if cancelled {
            process.terminate()
        } else {
            self.process = process
        }
    }

    func terminate() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        if let process, process.isRunning { process.terminate() }
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func append(_ data: Data, isStdout: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if isStdout { out.append(data) } else { err.append(data) }
    }

    var stdout: Data { lock.withLock { out } }
    var stderr: Data { lock.withLock { err } }
}
