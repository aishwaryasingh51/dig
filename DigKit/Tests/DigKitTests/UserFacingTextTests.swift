import Foundation
import Testing
@testable import DigKit

/// Invariant 11: no "Mole" or `mo` in anything a person reads.
@Suite("UserFacingText")
struct UserFacingTextTests {

    @Test("standalone Mole in any case becomes neutral wording")
    func replacesName() {
        #expect("Mole could not read the list".userFacing == "The cleanup engine could not read the list")
        #expect("error from mole: boom".userFacing == "error from the cleanup engine: boom")
        #expect("MOLE's cache".userFacing == "The cleanup engine's cache")
    }

    @Test("a bare mo command name is replaced")
    func replacesCommand() {
        #expect("run mo clean again".userFacing == "run the cleanup engine clean again")
    }

    @Test("brew install mole stays untouched")
    func keepsInstallInstructions() {
        let text = "Install it with “brew install mole”, then try again."
        #expect(text.userFacing == text)
        #expect("brew reinstall mole".userFacing == "brew reinstall mole")
    }

    @Test("paths and file names are not rewritten")
    func keepsPaths() {
        let text = "failed: /Users/me/.config/mole/whitelist and mole-bridge.sh, also mole.registry.123"
        #expect(text.userFacing == text)
    }

    @Test("words that merely contain the letters are left alone")
    func keepsOtherWords() {
        let text = "the molecule moved, a motion, mojave"
        #expect(text.userFacing == text)
    }

    @Test("DigKit errors are sanitised where they become text")
    func errorsAreSanitised() {
        let described = MoleError.commandFailed(exitCode: 1, stderr: "Mole refused").description
        #expect(!described.localizedCaseInsensitiveContains("mole"))
        let scanner = MoleScanner.ScannerError.failed("mo purge crashed").description
        #expect(!scanner.contains("mo "))
        let uninstall = AppUninstaller.UninstallError.failed("Mole says no").description
        #expect(!uninstall.localizedCaseInsensitiveContains("mole"))
    }
}
