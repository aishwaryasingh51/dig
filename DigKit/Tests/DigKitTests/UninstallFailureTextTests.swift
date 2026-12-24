import Foundation
import Testing
@testable import DigKit

/// Invariant 11 for a failed uninstall: the reason and advice on screen never
/// send anyone to a command line.
@Suite("Uninstall failure text")
struct UninstallFailureTextTests {

    private func failure(_ reason: String, _ suggestion: String = "") throws -> AppUninstaller.Failure {
        let outcome = AppUninstaller.parseOutcome(["failed\t0\tProbe:\(reason):\(suggestion)"])
        return try #require(outcome.failures.first)
    }

    @Test(arguments: [
        ("brew uninstall failed, package still installed", "Run brew uninstall --cask probe",
         "Homebrew couldn’t uninstall it, so it’s still installed",
         "Quit the app if it’s open, then try again."),
        ("brew uninstall failed, package state unknown", "Run brew uninstall --cask probe",
         "Homebrew couldn’t finish uninstalling it, so it may still be installed",
         "Refresh the app list to check, then try again if it’s still there."),
        ("brew cleanup incomplete, manual removal failed", "",
         "Homebrew no longer lists it, but the app itself couldn’t be removed",
         "Move the app to the Trash in Finder."),
        ("authentication failed", "Check your credentials or restart Terminal",
         "authentication failed", "Check your password or Touch ID, then try again."),
        ("authentication failed", "Try 'mole touchid' to enable fingerprint auth",
         "authentication failed", "Check your password or Touch ID, then try again."),
        ("permission denied", "Try 'mole touchid' or check with 'ls -l'",
         "permission denied", "Try again, or move the app to the Trash in Finder."),
        ("permission denied", "Try running again or check file ownership",
         "permission denied", "Try running again or check file ownership"),
        ("macOS denied Trash access", "Try moving the item to Trash in Finder. Run with --debug for details",
         "macOS denied Trash access", "Try moving the item to Trash in Finder."),
        ("Mole cannot safely use elevated deletion below a user-writable parent",
         "Move the app to Trash in Finder; Mole will leave protected containers and app data untouched",
         "The cleanup engine cannot safely use elevated deletion below a user-writable parent",
         "Move the app to Trash in Finder."),
        ("selected app changed after preview", "Select the app again and review the new removal plan",
         "selected app changed after preview", "Select the app again and review the new removal plan"),
        ("something new", "Run brew foo", "something new", ""),
        ("something new; try sudo", "Quit it first. Then run `probe fix`.", "something new", "Quit it first."),
    ])
    func wording(reason: String, suggestion: String, shownReason: String, shownSuggestion: String) throws {
        let shown = try failure(reason, suggestion)
        #expect(shown.reason == shownReason)
        #expect(shown.suggestion == shownSuggestion)
    }

    @Test("a quoted name with a dash in it is not mistaken for a command")
    func quotedNameIsNotACommand() throws {
        let advice = "Quit 'App - Helper' first, then try again."
        #expect(try failure("something new", advice).suggestion == advice)
        #expect(try failure("something new", "Check with 'ls -l'").suggestion == "")
        #expect(try failure("something new", "Remove it with 'rm -rf x'").suggestion == "")
    }

    static let libexec: URL? = MoleLocator().locate().flatMap {
        try? MoleScanner(executable: $0.executable).locateLibexec()
    }

    /// Drift guard: every piece of advice the installed Mole can attach to a
    /// failed uninstall, read from its own source.
    @Test("no advice in the installed Mole reaches the screen as a command", .enabled(if: libexec != nil))
    func installedAdvice() throws {
        let libexec = try #require(Self.libexec)
        func source(_ path: String) throws -> String {
            try String(contentsOf: libexec.appending(path: path), encoding: .utf8)
        }
        let batch = try source("lib/uninstall/batch.sh")
        let fileOps = try source("lib/core/file_ops.sh")
        let start = try #require(fileOps.range(of: "diagnose_removal_failure() {"))
        let diagnose = fileOps[start.lowerBound...].prefix(upTo:
            try #require(fileOps.range(of: "\n}", range: start.upperBound..<fileOps.endIndex)).lowerBound)

        let literals = (batch + diagnose).matches(of: /suggestion="([^"]+)"/).map { String($0.1) }
        #expect(literals.count >= 5, "found too few suggestions to mean anything")

        for literal in literals {
            let shown = try failure("something new", literal).suggestion
            #expect(shown.firstMatch(of: /(?i)\b(brew|mole|mo|sudo|terminal)\b|--\w/) == nil,
                    "\(literal) → \(shown)")
        }
    }
}
