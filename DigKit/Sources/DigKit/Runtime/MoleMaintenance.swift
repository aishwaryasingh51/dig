import Foundation

/// Mole's housekeeping commands: Touch ID for `sudo`, `slim`, and updating a
/// Homebrew install — all run inside dig.
///
/// Touch ID edits `/etc/pam.d` through `sudo`, so it runs under
/// ``AdminAccess``. Slim's menu needs a terminal, so dig lists and slims
/// through the bridge with Mole's own functions. dig never runs `mo update`:
/// it defers to `brew`, which fights dig's managed copy. `mo remove` and
/// `mo completion` are not offered: one takes its confirmation only from a
/// terminal, the other is a shell feature.
public struct MoleMaintenance: Sendable {
    public let executable: URL
    /// Passed to every invocation as `HOME`, like ``MoleClient``.
    public let home: URL

    public init(executable: URL, home: URL = URL(filePath: NSHomeDirectory())) {
        self.executable = executable
        self.home = home
    }

    private func invocation(_ arguments: [String]) -> MoleInvocation {
        MoleInvocation(
            executable: executable,
            arguments: arguments,
            environmentOverrides: ["HOME": home.path(percentEncoded: false)]
        )
    }

    // MARK: - Shared text handling

    /// Mole's text as it should be shown: escape sequences removed (Mole
    /// colours some lines even with `NO_COLOR`), outer blank lines trimmed.
    public static func displayText(_ text: String) -> String {
        strippingEscapes(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func strippingEscapes(_ text: String) -> String {
        guard let pattern = try? Regex("\u{1B}\\[[0-9;?]*[A-Za-z]") else { return text }
        return text.replacing(pattern, with: "")
    }

    // MARK: - Touch ID

    public enum TouchIDState: Sendable, Equatable {
        case enabled
        case notEnabled
        /// Mole said something dig does not recognise; the text is kept so it
        /// can be shown as written rather than guessed at.
        case unknown(String)
    }

    public struct TouchIDStatus: Sendable, Equatable {
        public let state: TouchIDState
        public let text: String
    }

    public static func touchIDState(from text: String) -> TouchIDState {
        let shown = displayText(text)
        if shown.contains("Touch ID is enabled for sudo") { return .enabled }
        if shown.contains("Touch ID is not configured for sudo") { return .notEnabled }
        return .unknown(shown)
    }

    /// `mo touchid status` — needs neither a terminal nor `sudo`, exits 0.
    public func touchIDStatus() async throws -> TouchIDStatus {
        let output = try await MoleProcess.runChecked(invocation(["touchid", "status"]))
        return TouchIDStatus(state: Self.touchIDState(from: output.stdoutText), text: Self.displayText(output.stdoutText))
    }

    /// What enabling or disabling would change, as Mole describes it.
    public func touchIDPreview(enable: Bool) async throws -> String {
        let output = try await MoleProcess.runChecked(
            invocation(Self.touchIDArguments(enable: enable) + ["--dry-run"])
        )
        return Self.displayText(output.stdoutText)
    }

    public static func touchIDArguments(enable: Bool) -> [String] {
        ["touchid", enable ? "enable" : "disable"]
    }

    /// Turns Touch ID for sudo on or off with `mo touchid enable|disable`,
    /// which edits `/etc/pam.d` through `sudo` — run under ``AdminAccess``.
    /// An empty `password` lets macOS ask with Touch ID.
    public func setTouchID(enable: Bool, password: String) async throws {
        let output = try await MoleProcess.run(
            AdminAccess.wrap(invocation(Self.touchIDArguments(enable: enable)), password: password)
        )
        if output.exitCode == AdminAccess.deniedExitCode { throw AdminAccess.AdminError.denied }
        guard output.succeeded else {
            throw MoleError.commandFailed(exitCode: output.exitCode, stderr: output.stderr)
        }
    }

    // MARK: - Slim

    /// One universal app Mole offers to slim.
    public struct SlimCandidate: Sendable, Equatable, Identifiable, Hashable {
        public let path: String
        public let name: String
        /// Intel code that slimming removes.
        public let bytes: Int
        /// Mole skips a running app; quit it first.
        public let isRunning: Bool
        public var id: String { path }
    }

    public struct SlimOutcome: Sendable, Equatable {
        public var slimmed: [(name: String, bytes: Int)] = []
        public var failed: [(name: String, reason: String)] = []
        public var bytes: Int { slimmed.reduce(0) { $0 + $1.bytes } }

        public static func == (a: Self, b: Self) -> Bool {
            a.slimmed.map(\.name) == b.slimmed.map(\.name) && a.failed.map(\.name) == b.failed.map(\.name)
        }
    }

    /// The apps Mole would offer in its slim menu, largest first — from Mole's
    /// own `collect_slim_candidates`. Takes about half a minute; cancel the
    /// task to stop it.
    public func slimCandidates() async throws -> [SlimCandidate] {
        let output = try await bridge.invoke(["slim-scan"], stdin: nil)
        return MoleScanner.records(in: output).compactMap(Self.slimCandidate)
    }

    static func slimCandidate(_ record: String) -> SlimCandidate? {
        let parts = record.split(separator: "\t", omittingEmptySubsequences: false)
        guard parts.count == 4, let bytes = Int(parts[0]), !parts[1].isEmpty else { return nil }
        return SlimCandidate(path: String(parts[1]), name: String(parts[2]), bytes: bytes, isRunning: parts[3] == "1")
    }

    /// Slims the chosen apps with Mole's `slim_one_app`: each is slimmed on a
    /// copy, verified, swapped in, and its original moved to the Trash. Only
    /// apps a fresh scan still offers are touched.
    public func slim(_ apps: [SlimCandidate]) async throws -> SlimOutcome {
        guard !apps.isEmpty else { return SlimOutcome() }
        let stdin = apps.map(\.path).joined(separator: "\0") + "\0"
        let output = try await bridge.invoke(["slim-run"], stdin: stdin, allowFailure: true)
        guard output.succeeded || output.exitCode == 9 else {
            throw MoleScanner.ScannerError.failed(output.stderr)
        }
        var outcome = SlimOutcome()
        for record in MoleScanner.records(in: output) {
            let parts = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { continue }
            switch parts[0] {
            case "slimmed": outcome.slimmed.append((parts[2], Int(parts[1]) ?? 0))
            case "failed": outcome.failed.append((parts[2], parts[1].userFacing))
            default: break
            }
        }
        return outcome
    }

    private var bridge: MoleScanner { MoleScanner(executable: executable, home: home) }

    // MARK: - Install and updates

    public struct InstallInfo: Sendable, Equatable {
        public let version: String?
        /// Mole's `Install:` line, e.g. `Homebrew`.
        public let method: String?
    }

    public static func installInfo(from text: String) -> InstallInfo {
        var version: String?
        var method: String?
        for raw in displayText(text).split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if version == nil, let range = line.range(of: "version ") {
                version = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Install:") {
                let value = line.dropFirst("Install:".count).trimmingCharacters(in: .whitespaces)
                method = value.isEmpty ? nil : value
            }
        }
        return InstallInfo(version: version, method: method)
    }

    public func installInfo() async throws -> InstallInfo {
        let output = try await MoleProcess.runChecked(invocation(["--version"]))
        return Self.installInfo(from: output.stdoutText)
    }

    /// Whether `brew` manages this Mole: Mole's own `Install:` line says so, or
    /// the executable resolves into a Homebrew Cellar.
    public static func isHomebrewInstall(executable: URL, installMethod: String?) -> Bool {
        if let installMethod, installMethod.localizedCaseInsensitiveContains("homebrew") { return true }
        let resolved = executable.resolvingSymlinksInPath().path(percentEncoded: false)
        return resolved.contains("/Cellar/mole/")
    }

    /// The `brew` executable, if Homebrew is installed in a standard prefix.
    public static func brewExecutable() -> URL? {
        for path in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return URL(filePath: path)
        }
        return nil
    }

    public struct MoleUpdate: Sendable, Equatable {
        public let installed: String?
        public let available: String
        public let pinned: Bool
    }

    private struct BrewOutdated: Decodable {
        struct Formula: Decodable {
            let name: String
            let installed_versions: [String]?
            let current_version: String
            let pinned: Bool?
        }
        let formulae: [Formula]
    }

    /// Reads `brew outdated --json=v2 mole`. Nil means Homebrew has nothing
    /// newer. Note that brew prints the same empty list for a formula that is
    /// not installed, so check ``isHomebrewInstall(executable:installMethod:)``
    /// first.
    public static func moleUpdate(fromOutdatedJSON data: Data) throws -> MoleUpdate? {
        let decoded = try JSONDecoder().decode(BrewOutdated.self, from: data)
        guard let mole = decoded.formulae.first(where: { $0.name == "mole" }) else { return nil }
        return MoleUpdate(
            installed: mole.installed_versions?.last,
            available: mole.current_version,
            pinned: mole.pinned ?? false
        )
    }

    /// Asks Homebrew whether a newer Mole exists. Homebrew may refresh its
    /// package list first (its normal auto-update), which can take a while.
    public static func checkHomebrewUpdate(brew: URL) async throws -> MoleUpdate? {
        let output = try await MoleProcess.runChecked(MoleInvocation(
            executable: brew,
            arguments: ["outdated", "--json=v2", "mole"],
            environmentOverrides: ["HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_INSTALL_CLEANUP": "1"]
        ))
        do {
            return try moleUpdate(fromOutdatedJSON: output.stdout)
        } catch {
            throw MoleError.malformedJSON(underlying: error, preview: String(output.stdoutText.prefix(400)))
        }
    }

    /// Never `mo update`, which defers to brew and fights dig's copy.
    public static let brewUpgradeArguments = ["upgrade", "mole"]

    /// `brew upgrade mole`, run by dig. Homebrew needs no terminal for it.
    public static func upgradeHomebrew(brew: URL) async throws {
        try await MoleProcess.runChecked(MoleInvocation(
            executable: brew,
            arguments: brewUpgradeArguments,
            environmentOverrides: ["HOMEBREW_NO_ENV_HINTS": "1", "NONINTERACTIVE": "1"]
        ))
    }
}
