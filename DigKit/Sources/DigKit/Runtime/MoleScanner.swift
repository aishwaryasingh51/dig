import Foundation

/// Enumerates and removes Purge and Installer candidates **using Mole's own
/// code**.
///
/// ## Why this exists in this shape
///
/// Neither command can be driven through the `mo` CLI non-interactively:
/// `mo purge --dry-run` lists nothing without a terminal, and
/// `mo installer --dry-run` renders a paginated TUI. The obvious workaround —
/// reimplementing the scan in Swift — is what dig did first, and it diverged
/// immediately:
///
/// | | dig's own version | Mole |
/// |---|---|---|
/// | purge targets | 13 | 34 |
/// | `vendor`, `Pods` | excluded | included |
/// | project-indicator requirement | none | `package.json`, `.git`, … |
/// | age threshold | invented 7 days | classified separately, not a scan filter |
/// | installer paths | 3 | 9 |
/// | installer extensions | 4 | 6, incl. content-inspected `.zip` |
///
/// dig would have shown a different set of files from the ones Mole cleans,
/// which is the one thing a front end must never do.
///
/// The logic is all in sourceable shell libraries, so `mole-bridge.sh` sources
/// them and calls Mole's own `scan_purge_targets`, `filter_nested_artifacts`,
/// `filter_protected_artifacts`, `scan_all_installers` and `safe_remove`.
/// **No policy lives in dig**: every target list, search path, exclusion rule
/// and deletion routine belongs to Mole, and dig inherits whatever the installed
/// version says — including after the CLI updates itself.
public struct MoleScanner: Sendable {

    public enum Kind: Sendable {
        case artifacts
        case installers

        var bridgeCommand: String {
            switch self {
            case .artifacts: "purge-scan"
            case .installers: "installer-scan"
            }
        }

        var removalKind: String {
            switch self {
            case .artifacts: "purge"
            case .installers: "installer"
            }
        }
    }

    /// How Mole should remove things. Trash is recoverable and is what dig uses.
    public enum RemovalMode: String, Sendable {
        case trash
        case permanent
    }

    public let executable: URL
    public let home: URL
    /// Extra environment for the bridge. Tests use it for Mole's own
    /// `MOLE_TEST_TRASH_DIR`; the app passes nothing.
    let environment: [String: String]

    public init(executable: URL, home: URL = URL(filePath: NSHomeDirectory())) {
        self.init(executable: executable, home: home, environment: [:])
    }

    init(executable: URL, home: URL = URL(filePath: NSHomeDirectory()), environment: [String: String]) {
        self.executable = executable
        self.home = home
        self.environment = environment
    }

    // MARK: - Locating Mole's libraries

    /// Mole's `libexec`, which holds the shell libraries.
    ///
    /// The Homebrew build writes an absolute `SCRIPT_DIR` into the dispatcher,
    /// so reading it back is authoritative regardless of install layout. Falls
    /// back to the conventional `../libexec` beside the resolved binary.
    public func locateLibexec() -> URL? {
        let resolved = executable.resolvingSymlinksInPath()

        if let script = try? String(contentsOf: resolved, encoding: .utf8) {
            for line in script.split(separator: "\n").prefix(40) {
                guard line.hasPrefix("SCRIPT_DIR=") else { continue }
                let value = line
                    .dropFirst("SCRIPT_DIR=".count)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
                if !value.isEmpty, !value.contains("$") {
                    let url = URL(filePath: value)
                    if FileManager.default.fileExists(
                        atPath: url.appending(path: "lib/clean").path(percentEncoded: false)
                    ) { return url }
                }
            }
        }

        let fallback = resolved
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "libexec")
        return FileManager.default.fileExists(
            atPath: fallback.appending(path: "lib/clean").path(percentEncoded: false)
        ) ? fallback : nil
    }

    /// The bridge script, shipped as a package resource.
    static var bridgeURL: URL? {
        Bundle.module.url(forResource: "mole-bridge", withExtension: "sh")
    }

    // MARK: - Scanning

    public enum ScannerError: Error, CustomStringConvertible {
        case libexecNotFound
        case bridgeMissing
        case failed(String)

        /// A scan that failed, with the reason it gave (if any).
        public static func scanFailedText(detail: String?) -> String {
            "The scan didn’t finish" + (detail.map { ": \($0.userFacing.asSentence)" } ?? ".") + " Try again."
        }

        public var description: String {
            switch self {
            case .libexecNotFound:
                "dig could not find its cleanup engine’s support files."
            case .bridgeMissing:
                "Part of dig is missing from the app. Reinstall dig."
            case .failed(let message):
                "The scan did not complete: \(message.userFacing)"
            }
        }
    }

    /// Mole's purge target list, for display and for tests that check dig has
    /// not started keeping its own copy.
    public func purgeTargets() async throws -> [String] {
        try await run("targets").split(separator: "\n").map(String.init)
    }

    /// Where Mole will look, in Mole's portable `~/…` form, for display. Purge
    /// follows the user's `purge_paths`; installers use Mole's fixed list.
    public func searchLocations(_ kind: Kind) async throws -> [String] {
        try await run("scan-paths", kind == .artifacts ? "purge" : "installers")
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    // MARK: - Purge folders (`mo purge --paths`)

    /// The folders Purge searches, as `~/.config/mole/purge_paths` holds them.
    public struct PurgeFolderConfig: Sendable, Equatable {
        /// True when the user has chosen folders; false means Mole's defaults.
        public let isCustom: Bool
        public let folders: [String]
        /// Mole's own default list, used when `folders` is empty.
        public let defaults: [String]
    }

    public func purgeFolders() async throws -> PurgeFolderConfig {
        let lines = try await run("purge-folders-load").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let split = lines.firstIndex(of: "--defaults--") ?? lines.endIndex
        let configured = lines.dropFirst().prefix(upTo: split).filter { !$0.isEmpty }
        let defaults = lines[min(split + 1, lines.endIndex)...].filter { !$0.isEmpty }
        return PurgeFolderConfig(isCustom: lines.first == "custom", folders: Array(configured), defaults: Array(defaults))
    }

    /// Replaces the folder list through Mole's `write_purge_config`. An empty
    /// list returns Purge to Mole's defaults.
    public func savePurgeFolders(_ folders: [String]) async throws {
        try await run("purge-folders-save", stdin: folders.isEmpty ? "" : folders.joined(separator: "\0") + "\0")
    }

    public func scan(_ kind: Kind) async throws -> [ScanCandidate] {
        let output = try await records(kind.bridgeCommand)
        // NUL-separated records, because a path can contain a newline.
        return output.compactMap { line in
            // "<size-kb>\t<path>"
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            let kb = Int(parts[0]) ?? 0
            let path = String(parts[1])
            guard !path.isEmpty else { return nil }

            let url = URL(filePath: path)
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            return ScanCandidate(
                path: path,
                name: url.lastPathComponent,
                container: url.deletingLastPathComponent().lastPathComponent,
                kind: kind == .artifacts ? "build artifact" : "installer",
                bytes: kb * 1_024,
                modified: attributes?[.modificationDate] as? Date ?? .distantPast
            )
        }
        .sorted { $0.bytes > $1.bytes }
    }

    // MARK: - Removal

    public struct RemovalOutcome: Sendable {
        public let removed: [ScanCandidate]
        public let failed: [ScanCandidate]
        /// Items left alone on purpose, by path, with a plain-language reason
        /// (a subset of `failed`). Absent for an item that simply failed.
        public let refusals: [String: String]

        /// Why each item in `failed` was not removed, by path.
        public let problems: [String: Problem]

        public struct Problem: Sendable, Equatable {
            public enum Kind: Sendable, Equatable {
                /// Left alone on purpose.
                case skipped
                case gone
                case failed
                case interrupted
            }
            public let kind: Kind
            public let reason: String
            public init(kind: Kind, reason: String) {
                self.kind = kind
                self.reason = reason
            }
        }

        public init(removed: [ScanCandidate], failed: [ScanCandidate], refusals: [String: String] = [:],
                    problems: [String: Problem] = [:]) {
            self.problems = problems
            self.removed = removed
            self.failed = failed
            self.refusals = refusals
        }

        public var removedBytes: Int { removed.reduce(0) { $0 + $1.bytes } }
        public var allSucceeded: Bool { failed.isEmpty }
    }

    /// Removes via Mole's `mole_delete`, which validates the path, logs to
    /// Mole's deletions log and, in trash mode, moves to the Trash — refusing
    /// a permanent delete if the Trash is unavailable. Not `safe_remove`: that
    /// ends in `rm -rf` and ignores `MOLE_DELETE_MODE` entirely.
    ///
    /// `kind` is explicit because the checks differ: build folders (`.artifacts`)
    /// get Mole's pre-delete protection (in use, LaunchAgent, authored content)
    /// and are refused with a reason when Mole would refuse; installer files do
    /// not, as Mole applies none to them.
    public func remove(
        _ candidates: [ScanCandidate],
        mode: RemovalMode = .trash,
        kind: Kind
    ) async throws -> RemovalOutcome {
        guard !candidates.isEmpty else { return RemovalOutcome(removed: [], failed: []) }

        let stdin = candidates.map(\.path).joined(separator: "\0") + "\0"
        // allowFailure: an interrupted run (exit 130) has already trashed some
        // items, and throwing here would report those as failed.
        let raw = try await invoke(["remove", mode.rawValue, kind.removalKind], stdin: stdin, allowFailure: true)
        return try Self.removalOutcome(Self.records(in: raw), candidates: candidates, output: raw)
    }

    static func removalOutcome(
        _ records: [String], candidates: [ScanCandidate], output raw: MoleOutput
    ) throws -> RemovalOutcome {
        var succeeded: Set<String> = []
        var refusals: [String: String] = [:]
        var problems: [String: RemovalOutcome.Problem] = [:]
        for line in records {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = String(parts[1])
            switch parts[0] {
            case "ok":
                succeeded.insert(value)
            case "gone":
                problems[value] = .init(kind: .gone, reason: "Already gone.")
            case "fail":
                problems[value] = .init(kind: .failed, reason: "Couldn’t be moved to the Trash. Try moving it in Finder.")
            case "protected":
                let text = "It’s on your protected list. To remove it, take it off in Clean › Protected Paths, then scan again."
                refusals[value] = text
                problems[value] = .init(kind: .skipped, reason: text)
            case "refused":
                let detail = parts[1].split(separator: "\t", maxSplits: 1)
                guard detail.count == 2 else { continue }
                let text = Self.refusalText(code: String(detail[0]))
                refusals[String(detail[1])] = text
                problems[String(detail[1])] = .init(kind: .skipped, reason: text)
            default:
                continue
            }
        }
        if !raw.succeeded {
            // Nothing was done at all (a refusal to run): that is an error.
            guard !succeeded.isEmpty || raw.exitCode == 130 else { throw ScannerError.failed(raw.stderr) }
        }
        // Anything left over has no record: an interrupted run, or a bridge
        // that said nothing about it. Say which.
        for candidate in candidates where !succeeded.contains(candidate.path) && problems[candidate.path] == nil {
            if raw.succeeded {
                problems[candidate.path] = .init(kind: .failed, reason: "No result was reported. Scan again to check.")
            } else {
                // Interrupted partway: keep what already went, and say plainly
                // why the rest did not.
                let text = "Not removed — the removal was interrupted. Scan again to review it."
                refusals[candidate.path] = text
                problems[candidate.path] = .init(kind: .interrupted, reason: text)
            }
        }
        return RemovalOutcome(
            removed: candidates.filter { succeeded.contains($0.path) },
            failed: candidates.filter { !succeeded.contains($0.path) },
            refusals: refusals,
            problems: problems
        )
    }

    /// Plain wording for the bridge's refusal codes (no mention of the CLI).
    static func refusalText(code: String) -> String {
        switch code {
        case "in_use": "In use — stop whatever has it open, then scan again."
        case "launch_agent": "A background item still points at it — unload it, then scan again."
        case "unverified": "Couldn't be checked safely — scan again to review it."
        default: "Protected — it looks like it holds work that isn't a build product."
        }
    }

    // MARK: - Bridge

    /// Calls the bridge directly. Used by `MoleWhitelist` and anything else that
    /// needs a Mole shell function with no `mo` subcommand behind it.
    @discardableResult
    func bridge(_ arguments: String..., stdin: String? = nil) async throws -> String {
        try await run(arguments, stdin: stdin)
    }

    @discardableResult
    private func run(_ arguments: String..., stdin: String? = nil) async throws -> String {
        try await run(arguments, stdin: stdin)
    }

    @discardableResult
    private func run(_ arguments: [String], stdin: String? = nil) async throws -> String {
        try await invoke(arguments, stdin: stdin).stdoutText
    }

    /// - Parameter adminPassword: non-nil runs the bridge under
    ///   ``AdminAccess`` (empty lets macOS ask with Touch ID).
    func invoke(_ arguments: [String], stdin: String?, allowFailure: Bool = false, adminPassword: String? = nil) async throws -> MoleOutput {
        guard let libexec = locateLibexec() else { throw ScannerError.libexecNotFound }
        guard let bridge = Self.bridgeURL else { throw ScannerError.bridgeMissing }
        var invocation = MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: [bridge.path(percentEncoded: false), libexec.path(percentEncoded: false)] + arguments,
            environmentOverrides: environment.merging(["HOME": home.path(percentEncoded: false)]) { _, home in home },
            standardInput: stdin
        )
        if let adminPassword {
            invocation = try AdminAccess.wrap(invocation, password: adminPassword)
        }
        let output = try await MoleProcess.run(invocation)
        if adminPassword != nil, output.exitCode == AdminAccess.deniedExitCode {
            throw AdminAccess.AdminError.denied
        }
        guard output.succeeded || allowFailure else { throw ScannerError.failed(output.stderr) }
        return output
    }

    /// NUL-separated records, each decoded as strict UTF-8. A record that is
    /// not valid UTF-8 is dropped rather than decoded lossily: a lossy decode
    /// turns a real filename into a path that does not exist, which could
    /// then be reported as removed while the file stays on disk. Dropping it
    /// fails toward leaving things alone.
    private func records(_ arguments: String..., stdin: String? = nil) async throws -> [String] {
        Self.records(in: try await invoke(arguments, stdin: stdin))
    }

    static func records(in output: MoleOutput) -> [String] {
        output.stdout.split(separator: 0).compactMap { String(data: Data($0), encoding: .utf8) }
    }
}
