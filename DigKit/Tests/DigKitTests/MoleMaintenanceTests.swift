import Foundation
import Testing
@testable import DigKit

/// Mole's own maintenance commands — `touchid`, `slim`, `remove`, and the
/// Homebrew update check. dig only ever runs their read-only forms; the real
/// ones go to Terminal. These fixtures are real output from Mole 1.71.0 (piped,
/// so plain text), with the home directory scrubbed.
@Suite("MoleMaintenance parsers")
struct MoleMaintenanceParserTests {

    // MARK: - Captured output

    static let touchIDEnabled = "✓ Touch ID is enabled for sudo\n"
    static let touchIDNotConfigured = "⚠ Touch ID is not configured for sudo\n"

    static let touchIDEnableDryRunAlreadyOn = """
        ◎ DRY RUN MODE, No sudo authentication files will be modified

        ✓ Touch ID is already enabled, no changes needed

        """

    static let touchIDDisableDryRun = """
        ◎ DRY RUN MODE, No sudo authentication files will be modified

        ✓ [DRY RUN] Would disable Touch ID for sudo
        ⊙ Target files: /etc/pam.d/sudo and/or /etc/pam.d/sudo_local

        """

    static let slimDryRun = """
        ◎ DRY RUN MODE, No apps will be changed

          Google Chrome         291.2MB
          Claude                238.8MB
          Zen                   224.0MB
          Discord               211.1MB
          Telegram              190.8MB
          Upscayl               163.8MB
          Focusrite Control 2    92.9MB
          Grammarly Desktop      88.1MB
          OBS                    77.1MB
          LocalSend              74.6MB
          Surfshark              69.3MB
          Dolphin                58.4MB
          Device Manager         31.3MB
          Ghostty                24.5MB
          Keka                   11.7MB
          Jellyfin                9.4MB
          Dia                     9.0MB
          Stats                   6.9MB
          Applite                 6.8MB
          Steam                   4.9MB
          Klevgrand Helper        4.5MB
          Transmission            3.8MB
          ChatGPT                 1.1MB
          MEGAsync                 77KB
          Caffeine                 51KB

        25 apps, 1.89GB of Intel code

        """

    static let slimNothing = """
        ◎ DRY RUN MODE, No apps will be changed

        ✓ No apps with Intel code to remove

        """

    static let removeDryRun = """
        Detecting installations...

        ◎ DRY RUN MODE, no files will be removed

        Remove Mole, would delete the following:
          • Would run: brew uninstall --force mole
          • Would remove: /Users/testuser/.cache/mole
          • Would move to Trash: /Users/testuser/.config/mole
          • /Users/testuser/Library/Logs/mole (kept, operation history)

        ✓ Dry run complete, no changes made

        """

    static let version = """

        Mole version 1.71.0
        macOS: 27.0.1
        Architecture: arm64
        Kernel: 27.0.0
        SIP: Enabled
        Disk Free: 195.10GB
        Install: Homebrew
        Shell: /bin/zsh

        """

    static let brewOutdatedNone = #"{ "formulae": [], "casks": [] }"#

    static let brewOutdatedMole = """
        {
          "formulae": [
            { "name": "little-cms2", "installed_versions": ["2.19.1"], "current_version": "2.20",
              "pinned": false, "pinned_version": null },
            { "name": "mole", "installed_versions": ["1.70.2"], "current_version": "1.71.0",
              "pinned": false, "pinned_version": null }
          ],
          "casks": []
        }
        """

    // MARK: - Touch ID

    @Test("status text maps to a state")
    func touchIDStates() {
        #expect(MoleMaintenance.touchIDState(from: Self.touchIDEnabled) == .enabled)
        #expect(MoleMaintenance.touchIDState(from: Self.touchIDNotConfigured) == .notEnabled)
        #expect(MoleMaintenance.touchIDState(from: "something new\n") == .unknown("something new"))
        #expect(MoleMaintenance.touchIDState(from: "") == .unknown(""))
    }

    @Test("the real commands are the bare subcommands")
    func touchIDArguments() {
        #expect(MoleMaintenance.touchIDArguments(enable: true) == ["touchid", "enable"])
        #expect(MoleMaintenance.touchIDArguments(enable: false) == ["touchid", "disable"])
    }

    @Test("dry-run text is kept as Mole wrote it, trimmed")
    func touchIDPreviewText() {
        let text = MoleMaintenance.displayText(Self.touchIDDisableDryRun)
        #expect(text.hasPrefix("◎ DRY RUN MODE"))
        #expect(text.hasSuffix("/etc/pam.d/sudo_local"))
        #expect(MoleMaintenance.displayText("\u{1B}[0;32m✓ ok\u{1B}[0m\n") == "✓ ok")
    }

    // MARK: - Slim

    @Test("slim rows and summary are read from the dry run")
    func slimRows() {
        let report = MoleMaintenance.slimReport(from: Self.slimDryRun)
        #expect(report.rows.count == 25)
        #expect(report.rows.first == MoleMaintenance.SlimRow(name: "Google Chrome", size: "291.2MB"))
        #expect(report.rows.contains(MoleMaintenance.SlimRow(name: "Focusrite Control 2", size: "92.9MB")))
        #expect(report.rows.last == MoleMaintenance.SlimRow(name: "Caffeine", size: "51KB"))
        #expect(report.summary == "25 apps, 1.89GB of Intel code")
        #expect(report.nothingToSlim == false)
        #expect(MoleMaintenance.slimRows(from: Self.slimDryRun) == report.rows)
    }

    @Test("nothing to slim is recognised, not shown as an empty list")
    func slimNothing() {
        let report = MoleMaintenance.slimReport(from: Self.slimNothing)
        #expect(report.rows.isEmpty)
        #expect(report.summary == nil)
        #expect(report.nothingToSlim)
    }

    @Test("unreadable output is left for verbatim display")
    func slimUnreadable() {
        let report = MoleMaintenance.slimReport(from: "Something Mole added later\n")
        #expect(report.rows.isEmpty)
        #expect(report.summary == nil)
        #expect(report.nothingToSlim == false)
        #expect(report.raw == "Something Mole added later")
    }

    @Test("a name that fills its column still parses")
    func slimTightColumn() {
        let rows = MoleMaintenance.slimRows(from: "  A Very Long Application Name   1.2GB\n  X 9B\n")
        #expect(rows == [
            .init(name: "A Very Long Application Name", size: "1.2GB"),
            .init(name: "X", size: "9B"),
        ])
    }

    @Test("the real slim takes no per-app arguments")
    func slimArguments() {
        #expect(MoleMaintenance.slimArguments == ["slim"])
        #expect(MoleMaintenance.removeArguments == ["remove"])
        #expect(MoleMaintenance.completionArguments == ["completion"])
    }

    // MARK: - Install and updates

    @Test("version output yields the version and how Mole was installed")
    func installInfo() {
        let info = MoleMaintenance.installInfo(from: Self.version)
        #expect(info.version == "1.71.0")
        #expect(info.method == "Homebrew")
    }

    @Test("Homebrew installs are recognised from the Install line or the path")
    func homebrewDetection() {
        let managed = URL(filePath: "/Users/testuser/Library/Application Support/dig/mole/current/bin/mo")
        #expect(MoleMaintenance.isHomebrewInstall(executable: managed, installMethod: "Homebrew"))
        #expect(!MoleMaintenance.isHomebrewInstall(executable: managed, installMethod: "Manual"))
        #expect(!MoleMaintenance.isHomebrewInstall(executable: managed, installMethod: nil))
        #expect(MoleMaintenance.isHomebrewInstall(
            executable: URL(filePath: "/opt/homebrew/Cellar/mole/1.71.0/bin/mo"), installMethod: nil
        ))
    }

    @Test("brew outdated JSON: nothing pending")
    func brewNone() throws {
        #expect(try MoleMaintenance.moleUpdate(fromOutdatedJSON: Data(Self.brewOutdatedNone.utf8)) == nil)
    }

    @Test("brew outdated JSON: Mole has a newer release")
    func brewAvailable() throws {
        let update = try #require(try MoleMaintenance.moleUpdate(fromOutdatedJSON: Data(Self.brewOutdatedMole.utf8)))
        #expect(update.installed == "1.70.2")
        #expect(update.available == "1.71.0")
        #expect(update.pinned == false)
    }

    @Test("brew outdated JSON: garbage throws rather than reporting up to date")
    func brewGarbage() {
        #expect(throws: (any Error).self) {
            try MoleMaintenance.moleUpdate(fromOutdatedJSON: Data("Error: oops".utf8))
        }
    }

    @Test("the upgrade goes through brew, never mo update")
    func upgradeArguments() {
        #expect(MoleMaintenance.brewUpgradeArguments == ["upgrade", "mole"])
    }
}

/// Read-only commands against the installed CLI.
@Suite("MoleMaintenance live", .enabled(if: MoleLocator().locate() != nil))
struct MoleMaintenanceLiveTests {
    private var maintenance: MoleMaintenance {
        MoleMaintenance(executable: MoleLocator().locate()!.executable)
    }

    @Test("touchid status answers without a terminal or sudo")
    func touchIDStatus() async throws {
        let status = try await maintenance.touchIDStatus()
        if case .unknown(let text) = status.state {
            Issue.record("Unrecognised touchid status: \(text)")
        }
    }

    @Test("remove --dry-run describes the removal and changes nothing")
    func removePreview() async throws {
        let text = try await maintenance.removePreview()
        #expect(text.contains("DRY RUN"))
        #expect(text.contains("no changes made"))
    }

    @Test("version output carries an Install line")
    func installInfo() async throws {
        let info = try await maintenance.installInfo()
        #expect(info.version?.isEmpty == false)
        #expect(info.method != nil)
    }
}
