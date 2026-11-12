import Foundation
import Testing
@testable import DigKit

/// Mole's own maintenance commands — `touchid`, `slim` and the Homebrew update
/// check. These fixtures are real output from Mole 1.71.0 (piped, so plain
/// text), with the home directory scrubbed.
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

    @Test("slim records from the bridge become candidates; malformed ones are dropped")
    func slimCandidates() {
        #expect(MoleMaintenance.slimCandidate("291167120\t/Applications/Google Chrome.app\tGoogle Chrome\t0")
                == .init(path: "/Applications/Google Chrome.app", name: "Google Chrome", bytes: 291_167_120, isRunning: false))
        #expect(MoleMaintenance.slimCandidate("5\t/Applications/A.app\tA\t1")?.isRunning == true)
        #expect(MoleMaintenance.slimCandidate("x\t/Applications/A.app\tA\t0") == nil)
        #expect(MoleMaintenance.slimCandidate("5\t\tA\t0") == nil)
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

    @Test("slim refuses an app the scan did not offer, and changes nothing")
    func slimOnlyOffered() async throws {
        let bystander = FileManager.default.temporaryDirectory.appending(path: "dig-slim-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: bystander, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bystander) }
        let fake = MoleMaintenance.SlimCandidate(path: bystander.path(percentEncoded: false), name: "Fake", bytes: 1, isRunning: false)
        await #expect(throws: (any Error).self) { try await maintenance.slim([fake]) }
        #expect(FileManager.default.fileExists(atPath: bystander.path(percentEncoded: false)))
    }

    @Test("version output carries an Install line")
    func installInfo() async throws {
        let info = try await maintenance.installInfo()
        #expect(info.version?.isEmpty == false)
        #expect(info.method != nil)
    }
}
