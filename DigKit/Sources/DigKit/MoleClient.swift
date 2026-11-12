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
    public func statusWatch(
        interval: Duration = .seconds(2), alerts: ProcessAlertSettings = .moleDefaults
    ) -> MoleWatch<SystemStatus> {
        MoleStream.decoded(
            SystemStatus.self,
            from: invocation(["status", "--watch", "--interval", interval.moleFormatted] + alerts.arguments)
        )
    }

    /// One directory level, or with no path Mole's machine-wide overview.
    /// The flag must precede the path.
    public func analyze(_ path: URL?) async throws -> AnalyzeResult {
        var args = ["analyze", "--json"]
        if let path { args.append(path.path(percentEncoded: false)) }
        return try await MoleProcess.runChecked(invocation(args)).decode(AnalyzeResult.self)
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
    public func cleanPreview(externalVolume: URL? = nil) async throws -> CleanList {
        try await MoleProcess.runChecked(invocation(Self.cleanArguments(externalVolume: externalVolume) + ["--dry-run"]))
        let listURL = home.appending(path: ".config/mole/clean-list.txt")
        let text = (try? String(contentsOf: listURL, encoding: .utf8)) ?? ""
        return CleanListParser.parse(text)
    }

    /// `mo clean`, or `mo clean --external <volume>` — which removes only OS
    /// metadata (`.DS_Store`, `._*`, `.TemporaryItems`) from a mounted external
    /// drive, needs no privileges, and writes the same preview ledger.
    public static func cleanArguments(externalVolume: URL? = nil) -> [String] {
        guard let externalVolume else { return ["clean"] }
        var path = externalVolume.path(percentEncoded: false)
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return ["clean", "--external", path]
    }

    // MARK: - Uninstall

    /// What removing one app would delete, as Mole describes it. Nothing is
    /// removed.
    ///
    /// Passing the app name skips Mole's interactive selector. Mole 1.71 ends a
    /// non-interactive dry run with exit 4 — "the list above is the plan" — so
    /// that counts as success here.
    public func uninstallPreview(_ item: AppInventoryItem) async throws -> String {
        let output = try await MoleProcess.run(
            invocation(Self.uninstallArguments(item) + ["--dry-run"])
        )
        guard output.exitCode == 0 || output.exitCode == 4 else {
            throw MoleError.commandFailed(exitCode: output.exitCode, stderr: output.stderr)
        }
        return output.stdoutText
    }

    /// The real uninstall, to run in Terminal via ``TerminalHandoff``.
    ///
    /// dig cannot run this itself: since 1.71 Mole refuses to confirm an
    /// uninstall without a real terminal ("Only a real terminal may answer"),
    /// so that nobody's script confirms a removal nobody reviewed. Piping
    /// `"y\n"`, which worked on 1.48, now removes nothing. The user confirms in
    /// Terminal, against the same list dig previewed.
    /// - Parameter withData: `--with-data` preselects the app's personal data
    ///   (Mole keeps it by default); the user can still keep any of it at the
    ///   Terminal prompt.
    public static func uninstallArguments(
        _ item: AppInventoryItem, permanent: Bool = false, withData: Bool = false
    ) -> [String] {
        let name = item.uninstallName.isEmpty ? item.name : item.uninstallName
        return ["uninstall", name] + (permanent ? ["--permanent"] : []) + (withData ? ["--with-data"] : [])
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
