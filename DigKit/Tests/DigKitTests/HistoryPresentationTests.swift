import Foundation
import Testing
@testable import DigKit

@Suite("History presentation")
struct HistoryPresentationTests {
    private func session(_ command: String) -> HistoryLog.Session {
        var s = HistoryLog.Session(); s.command = command; return s
    }

    /// Mole 1.71 logs every dry run as a session. dig previews constantly
    /// (each Clean scan, each uninstall preview), so these must be told apart
    /// from runs that removed something.
    @Test("dry-run sessions are recognised as previews and named plainly")
    func previews() {
        #expect(session("clean-dry-run").isPreview)
        #expect(session("Uninstall-Dry-Run").isPreview)
        #expect(!session("clean").isPreview)
        #expect(session("clean-dry-run").displayName == "Clean preview")
        #expect(session("optimize").displayName == "Optimize")
        #expect(session("uninstall").displayName == "Uninstall")
    }

    @Test("zero bytes reads as a number, not a word")
    func zero() {
        #expect(ByteString.format(0) == "0 kB")
        #expect(ByteString.format(2_000_000).contains("MB"))
    }
}
