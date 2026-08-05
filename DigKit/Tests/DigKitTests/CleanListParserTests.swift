import Foundation
import Testing
@testable import DigKit

@Suite("CleanListParser")
struct CleanListParserTests {

    private func realPreview() throws -> CleanList {
        CleanListParser.parse(try Fixture.text("clean-list.txt"))
    }

    @Test("parses a real dry-run preview")
    func parsesFixture() throws {
        let list = try realPreview()

        #expect(list.categories.count == 6)
        #expect(list.categories.map(\.name) == [
            "User essentials", "App caches", "Browsers",
            "Developer tools", "Applications", "App leftovers",
        ])
    }

    /// The CLI printed "Items: 132" for this same run. Matching that number is
    /// an independent check that the parser is neither dropping real candidates
    /// nor inventing them.
    @Test("candidate count matches the CLI's own reported item count")
    func matchesCLIItemCount() throws {
        let list = try realPreview()
        #expect(list.count == 132)
    }

    @Test("extracts the preview timestamp")
    func timestamp() throws {
        let list = try realPreview()
        #expect(list.generatedAt == "2026-08-05 00:56:27")
    }

    @Test("sizes parse into a total")
    func totals() throws {
        let list = try realPreview()
        // The CLI reported "Potential space: 4.64GB" — allow slack, since it
        // sums exact bytes while dig re-parses rounded display strings.
        let gb = Double(list.totalBytes) / 1_000_000_000
        #expect(gb > 4.0 && gb < 5.5)
    }

    // MARK: - The edge cases in real output

    @Test("keeps a path that carries no size annotation")
    func pathWithoutSize() throws {
        let list = try realPreview()
        let noSize = list.allCandidates.filter { $0.sizeText == nil }

        #expect(noSize.count == 1)
        #expect(noSize.first?.path == "/Users/testuser/Library/Logs/mole")
        #expect(noSize.first?.bytes == 0)
    }

    /// Mole can split one logical entry across two lines when a path contains a
    /// newline; the orphaned tail (`,  # 0B`) is not a path and must not become
    /// a candidate.
    @Test("drops the orphaned tail of a multi-line path")
    func malformedTail() throws {
        let list = try realPreview()

        #expect(list.malformedLines == [",  # 0B"])
        #expect(list.allCandidates.allSatisfy { $0.path.hasPrefix("/") })
    }

    @Test("every candidate has an absolute path")
    func absolutePathsOnly() throws {
        let list = try realPreview()
        #expect(list.allCandidates.allSatisfy { $0.path.hasPrefix("/") })
        #expect(list.allCandidates.allSatisfy { !$0.path.isEmpty })
    }

    // MARK: - Grammar details

    @Test("a '#' inside a path is not mistaken for the size separator")
    func hashInsidePath() {
        let list = CleanListParser.parse("""
        === Test ===
        /Users/me/Library/Caches/weird#name  # 12KB
        """)
        let candidate = try? #require(list.allCandidates.first)
        #expect(candidate?.path == "/Users/me/Library/Caches/weird#name")
        #expect(candidate?.sizeText == "12KB")
    }

    @Test("paths with spaces survive intact")
    func spacesInPath() {
        let list = CleanListParser.parse("""
        === Test ===
        /Applications/Some App.app/Contents  # 1.5GB
        """)
        #expect(list.allCandidates.first?.path == "/Applications/Some App.app/Contents")
        #expect(list.allCandidates.first?.sizeText == "1.5GB")
    }

    @Test("comments and blank lines are ignored")
    func ignoresNoise() {
        let list = CleanListParser.parse("""
        # Mole Cleanup Preview - 2026-01-01 00:00:00
        #
        # 1. Copy any path below to ~/.config/mole/whitelist

        === Only ===

        /tmp/a  # 1KB
        """)
        #expect(list.count == 1)
        #expect(list.malformedLines.isEmpty)
    }

    @Test("a candidate before any header lands in a fallback category")
    func uncategorised() {
        let list = CleanListParser.parse("/tmp/orphan  # 1KB")
        #expect(list.categories.first?.name == "Uncategorised")
        #expect(list.count == 1)
    }

    @Test("empty input yields an empty list rather than failing")
    func emptyInput() {
        let list = CleanListParser.parse("")
        #expect(list.count == 0)
        #expect(list.categories.isEmpty)
        #expect(list.totalBytes == 0)
    }

    /// Parsing only ever feeds *protective* whitelist entries, so anything the
    /// parser drops is cleaned exactly as plain `mo clean` would clean it. This
    /// pins the invariant that a dropped line can never become a candidate — and
    /// so can never be silently deleted on the user's behalf.
    @Test("unparseable lines never become candidates")
    func failureDirectionIsSafe() {
        let list = CleanListParser.parse("""
        === Test ===
        /valid/path  # 1KB
        ,  # 0B
        garbage line
        relative/path  # 2KB
        """)
        #expect(list.count == 1)
        #expect(list.allCandidates.first?.path == "/valid/path")
        #expect(list.malformedLines.count == 3)
    }
}
