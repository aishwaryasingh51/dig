import Foundation

/// The typed surface dig's UI talks to.
///
/// Every method here maps to one Mole invocation. Flag order and stdin details
/// that the CLI is fussy about are encoded once, here, rather than at each call
/// site.
public struct MoleClient: Sendable {
    public let executable: URL
    /// Overridden in tests so a run cannot touch the real `~/.config/mole`.
    public let home: URL

    public init(executable: URL, home: URL = URL(filePath: NSHomeDirectory())) {
        self.executable = executable
        self.home = home
    }

    private func invocation(
        _ arguments: [String],
        stdin: String? = nil,
        env: [String: String] = [:]
    ) -> MoleInvocation {
        var environment = env
        environment["HOME"] = home.path(percentEncoded: false)
        return MoleInvocation(
            executable: executable,
            arguments: arguments,
            environmentOverrides: environment,
            standardInput: stdin
        )
    }

    // MARK: - Read-only

    public func version() async throws -> String {
        let output = try await MoleProcess.run(invocation(["--version"]))
        // "Mole version 1.48.1" sits among several other lines.
        for line in output.stdoutText.split(separator: "\n") {
            if let range = line.range(of: "version ") {
                return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    /// One system snapshot. No `--json` flag: piping stdout is what selects JSON.
    public func status() async throws -> SystemStatus {
        try await MoleProcess.runChecked(invocation(["status"])).decode(SystemStatus.self)
    }

    /// A continuous NDJSON stream of samples.
    ///
    /// Hold the returned watch for as long as you want samples; releasing it or
    /// calling `stop()` kills the process. Breaking out of the loop alone is not
    /// enough while something still holds the watch.
    public func statusWatch(interval: Duration = .seconds(2)) -> MoleWatch<SystemStatus> {
        MoleStream.decoded(
            SystemStatus.self,
            from: invocation(["status", "--watch", "--interval", interval.moleFormatted])
        )
    }

    /// One directory level. The flag must precede the path.
    public func analyze(_ path: URL) async throws -> AnalyzeResult {
        try await MoleProcess.runChecked(
            invocation(["analyze", "--json", path.path(percentEncoded: false)])
        ).decode(AnalyzeResult.self)
    }

    public func appInventory() async throws -> [AppInventoryItem] {
        try await MoleProcess.runChecked(invocation(["uninstall", "--list"]))
            .decode([AppInventoryItem].self)
    }

    public func history(limit: Int? = nil) async throws -> HistoryLog {
        var args = ["history", "--json"]
        if let limit { args += ["--limit", String(limit)] }
        return try await MoleProcess.runChecked(invocation(args)).decode(HistoryLog.self)
    }

    // MARK: - Previews

    /// Runs `clean --dry-run` and parses the preview file it leaves behind.
    ///
    /// The dry run's stdout is a human summary; the machine-readable detail goes
    /// to `$HOME/.config/mole/clean-list.txt`, which is why `home` is injectable.
    public func cleanPreview() async throws -> CleanList {
        try await MoleProcess.runChecked(invocation(["clean", "--dry-run"]))
        let listURL = home.appending(path: ".config/mole/clean-list.txt")
        let text = (try? String(contentsOf: listURL, encoding: .utf8)) ?? ""
        return CleanListParser.parse(text)
    }

    // MARK: - Mutating

    /// Uninstalls one app.
    ///
    /// Passing the app name skips Mole's interactive selector, leaving only a
    /// `Proceed with uninstallation? [y/N]` prompt, which reads plain stdin.
    @discardableResult
    public func uninstall(_ item: AppInventoryItem, dryRun: Bool) async throws -> MoleOutput {
        let name = item.uninstallName.isEmpty ? item.name : item.uninstallName
        var args = ["uninstall", name]
        if dryRun { args.append("--dry-run") }
        return try await MoleProcess.runChecked(invocation(args, stdin: "y\n"))
    }
}

extension Duration {
    /// Go's `flag` package parses durations as "2s", "500ms".
    var moleFormatted: String {
        let (seconds, attoseconds) = components
        if seconds > 0 && attoseconds == 0 { return "\(seconds)s" }
        let milliseconds = seconds * 1_000 + attoseconds / 1_000_000_000_000_000
        return "\(milliseconds)ms"
    }
}
