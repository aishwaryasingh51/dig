import Testing
@testable import DigKit

@Suite("MoleCompatibility")
struct MoleCompatibilityTests {
    @Test("patch releases of a tested series count as tested")
    func series() {
        #expect(MoleCompatibility.isTested("1.78.0"))
        #expect(MoleCompatibility.isTested("1.78.4"))
        #expect(!MoleCompatibility.isTested("1.48.1"))
        #expect(!MoleCompatibility.isTested("1.79.0"))
        #expect(!MoleCompatibility.isTested("1.71.0"))
        #expect(!MoleCompatibility.isTested("1.780.0"))
        #expect(!MoleCompatibility.isTested(""))
    }

    /// Fails when the installed CLI moves to an untested series — the cue to
    /// re-run the live suites and re-audit before widening `testedSeries`.
    @Test("the installed Mole is a tested release", .enabled(if: MoleLocator().locate() != nil))
    func installed() async throws {
        let version = try await MoleClient(executable: try #require(MoleLocator().locate()).executable).version()
        #expect(MoleCompatibility.isTested(version), "Mole \(version) is not in \(MoleCompatibility.testedSeries)")
    }
}
