import Testing
@testable import DigKit

/// The bridge's `admin` record says why a plan needs administrator access.
/// For a Homebrew cask it also means the app bundle is deleted outright
/// (`brew uninstall --cask`) even in Trash mode, so the interface must know.
@Suite("Uninstall plan parsing")
struct UninstallPlanTests {

    private func plan(_ records: [String]) -> AppUninstaller.Plan {
        AppUninstaller.parsePlan(records, appPath: "/Applications/Probe.app", mode: .trash)
    }

    @Test func homebrewCaskIsFlagged() {
        let plan = plan(["admin\t0\thomebrew"])
        #expect(plan.removedByHomebrew)
        #expect(plan.needsAdmin)
    }

    @Test func systemOwnedAppNeedsAdminOnly() {
        let plan = plan(["admin\t0\tsystem"])
        #expect(!plan.removedByHomebrew)
        #expect(plan.needsAdmin)
    }

    @Test func noAdminRecord() {
        let plan = plan(["name\t0\tProbe"])
        #expect(!plan.removedByHomebrew)
        #expect(!plan.needsAdmin)
    }
}
