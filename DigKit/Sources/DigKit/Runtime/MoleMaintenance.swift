import Foundation

/// Mole's housekeeping commands: Touch ID for `sudo`, `slim`, removing Mole,
/// shell completion, and checking for a Homebrew update.
///
/// dig runs only their read-only forms — `touchid status` and the `--dry-run`
/// previews, which work without a terminal or `sudo`. The real commands either
/// ask for an administrator password, need Mole's own picker, or deliberately
/// refuse to run without a person at a terminal (`remove`), so callers hand the
/// argument lists here to ``TerminalHandoff``.
///
/// dig never runs `mo update`: it defers to `brew`, which fights dig's managed
/// copy. A Homebrew install is upgraded with `brew upgrade mole` in Terminal.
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

    /// The real command, for Terminal: it edits `/etc/pam.d` through `sudo`.
    public static func touchIDArguments(enable: Bool) -> [String] {
        ["touchid", enable ? "enable" : "disable"]
    }

    // MARK: - Slim

    public struct SlimRow: Sendable, Equatable, Hashable {
        public let name: String
        /// Mole's own size string, e.g. `291.2MB`.
        public let size: String

        public init(name: String, size: String) {
            self.name = name
            self.size = size
        }
    }

    public struct SlimReport: Sendable, Equatable {
        public let rows: [SlimRow]
        /// Mole's total line, e.g. `25 apps, 1.89GB of Intel code`.
        public let summary: String?
        /// Mole found no universal apps to slim.
        public let nothingToSlim: Bool
        /// The whole output, cleaned for display — shown verbatim when no rows
        /// could be read.
        public let raw: String
    }

    // `printf '  %s%*s %9s'` in slim.sh: two-space indent, name, padding, a
    // size from `bytes_to_human` (`B`, `KB`, `MB` with one decimal, `GB` two).
    nonisolated(unsafe) private static let rowPattern = /^  (\S.*?)\s+(\d+(?:\.\d+)?(?:B|KB|MB|GB|TB))$/
    nonisolated(unsafe) private static let summaryPattern = /^\d+ apps?, .+ of Intel code$/

    /// Reads `mo slim --dry-run`. Lines that do not match Mole's row format
    /// are dropped, never guessed at; with no rows, show ``SlimReport/raw``.
    public static func slimReport(from text: String) -> SlimReport {
        let shown = displayText(text)
        var rows: [SlimRow] = []
        var summary: String?
        // Rows are matched before trimming: the two-space indent is part of
        // the format.
        for line in strippingEscapes(text).split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(line)
            if let match = line.wholeMatch(of: rowPattern) {
                rows.append(SlimRow(name: String(match.1), size: String(match.2)))
            } else {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.wholeMatch(of: summaryPattern) != nil { summary = trimmed }
            }
        }
        return SlimReport(
            rows: rows,
            summary: summary,
            nothingToSlim: rows.isEmpty && shown.contains("No apps with Intel code to remove"),
            raw: shown
        )
    }

    public static func slimRows(from text: String) -> [SlimRow] {
        slimReport(from: text).rows
    }

    /// `mo slim --dry-run`: lists universal apps and the Intel code each
    /// carries. Takes about half a minute; cancel the task to stop it. Mole
    /// exits 1 on an Intel Mac, with the reason on stderr.
    public func slimPreview() async throws -> SlimReport {
        let output = try await MoleProcess.runChecked(invocation(["slim", "--dry-run"]))
        return Self.slimReport(from: output.stdoutText)
    }

    /// The real slim, for Terminal. There are no per-app arguments: Mole shows
    /// its own picker, then moves the originals to the Trash.
    public static let slimArguments = ["slim"]

    // MARK: - Remove and completion

    /// `mo remove --dry-run`: what removing Mole would delete. Changes nothing.
    public func removePreview() async throws -> String {
        let output = try await MoleProcess.runChecked(invocation(["remove", "--dry-run"]))
        return Self.displayText(output.stdoutText)
    }

    /// The real removal, for Terminal; Mole refuses it without a terminal.
    public static let removeArguments = ["remove"]

    /// Shell completion setup; a terminal feature that edits shell config.
    public static let completionArguments = ["completion"]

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

    /// The upgrade, for Terminal with the `brew` executable. Never `mo update`.
    public static let brewUpgradeArguments = ["upgrade", "mole"]
}
