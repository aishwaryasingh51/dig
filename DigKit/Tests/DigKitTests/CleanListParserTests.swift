import Foundation
import Testing
@testable import DigKit

@Suite("CleanListParser")
struct CleanListParserTests {

    private func realPreview() throws -> CleanList {
        CleanListParser.parse(try Fixture.text("clean-list-1.48.txt"))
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
        // The CLI counted the newline-split path as one item; dig drops both halves.
        #expect(list.count == 131)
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

        // The only unannotated line in this preview is the head of a
        // newline-split path, which is dropped with its tail.
        #expect(noSize.isEmpty)
        #expect(!list.allCandidates.contains { $0.path.hasSuffix("/Logs/mole") })
    }

    /// Mole can split one logical entry across two lines when a path contains a
    /// newline; the orphaned tail (`,  # 0B`) is not a path and must not become
    /// a candidate.
    @Test("drops both halves of a multi-line path")
    func malformedTail() throws {
        let list = try realPreview()

        #expect(list.malformedLines == ["/Users/testuser/Library/Logs/mole", ",  # 0B"])
        #expect(list.droppedItemCount == 1)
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
        #expect(list.droppedItemCount == 3)
    }

    // MARK: - Mole 1.71 annotations

    /// Built from Mole's own grammar (`clean.sh`, `render_clean_preview_from_ledger`):
    /// `echo "$path  # $(bytes_to_human …)$item_note"`, where `item_note` is
    /// `, N items` and/or `, counted under <ancestor>`, and an unmeasured row
    /// reads `size unknown` in place of the size.
    private let annotated = """
    === Developer tools ===
    /Users/me/.npm/_cacache  # 1.2GB, 4 items
    /Users/me/.npm/_cacache/index-v5  # 300MB, counted under /Users/me/.npm/_cacache
    /Users/me/Library/Caches/Odd, Name  # 2MB, 2 items, counted under /Users/me/Library/Caches/Odd, Parent
    /Users/me/Library/Caches/Unmeasured  # size unknown
    /Users/me/Library/Caches/Unmeasured/kid  # size unknown, 3 items, counted under /Users/me/Library/Caches/Unmeasured
    """

    @Test("a size followed by an item count still parses as that size")
    func sizeWithItemCount() throws {
        let c = CleanListParser.parse(annotated).allCandidates
        #expect(c[0].sizeText == "1.2GB")
        #expect(c[0].bytes == 1_200_000_000)
        #expect(c[0].itemCount == 4)
        #expect(c[0].coveredBy == nil)
    }

    @Test("a row counted under an ancestor names it and is left out of totals")
    func coveredRows() throws {
        let list = CleanListParser.parse(annotated)
        let c = list.allCandidates
        #expect(c[1].coveredBy == "/Users/me/.npm/_cacache")
        #expect(c[1].sizeText == "300MB")
        // Commas in either path must not confuse the note parser.
        #expect(c[2].path == "/Users/me/Library/Caches/Odd, Name")
        #expect(c[2].coveredBy == "/Users/me/Library/Caches/Odd, Parent")
        #expect(c[2].itemCount == 2)
        // 1.2GB counted once; the covered 300MB and 2MB are already inside it
        // or inside their own ancestors.
        #expect(list.totalBytes == 1_200_000_000)
    }

    @Test("'size unknown' is no size, not a parse failure")
    func unknownSize() throws {
        let c = CleanListParser.parse(annotated).allCandidates
        #expect(c[3].sizeText == nil)
        #expect(c[3].bytes == 0)
        #expect(c[4].sizeText == nil)
        #expect(c[4].itemCount == 3)
        #expect(c[4].coveredBy == "/Users/me/Library/Caches/Unmeasured")
        #expect(CleanListParser.parse(annotated).malformedLines.isEmpty)
    }

    @Test("a real 1.71 preview parses with every candidate counted")
    func parses171Fixture() throws {
        let text = try Fixture.text("clean-list-1.71.txt")
        let list = CleanListParser.parse(text)
        let rows = text.split(separator: "\n").filter { $0.hasPrefix("/") }.count
        // This real preview contains a path with a newline in it; both of its
        // lines are dropped, by design, so one fewer row than lines.
        #expect(list.count == rows - 1)
        #expect(list.malformedLines == ["/Users/testuser/Library/Logs/mole", ",  # 0B"])
        #expect(list.categories.map(\.name) == ["User essentials", "App caches", "Developer tools"])
        #expect(list.totalBytes > 0)
        #expect(list.allCandidates.allSatisfy { $0.sizeText == nil || $0.bytes > 0 || $0.sizeText == "0B" })
    }

    @Test("a path containing '  # ' with no annotation stays whole")
    func hashInsidePathWithoutAnnotation() {
        let text = "=== A ===\n/Users/me/Library/Caches/My  # Notes\n/Users/me/Library/Caches/Other  # 12KB\n"
        let c = CleanListParser.parse(text).allCandidates
        #expect(c.count == 2)
        #expect(c[0].path == "/Users/me/Library/Caches/My  # Notes")
        #expect(c[0].sizeText == nil)
        #expect(c[1].path == "/Users/me/Library/Caches/Other")
        #expect(c[1].sizeText == "12KB")
    }

    @Test("a path containing '  # ' keeps its text when a real annotation follows")
    func hashInsidePathWithAnnotation() {
        let text = "=== A ===\n/Users/me/Caches/A  # B  # 1.5GB, 3 items\n"
        let list = CleanListParser.parse(text)
        #expect(list.allCandidates.first?.path == "/Users/me/Caches/A  # B")
        #expect(list.allCandidates.first?.itemCount == 3)
    }

    @Test("an ambiguous line is dropped, not guessed")
    func ambiguousLineDropped() {
        let text = "=== A ===\n/Users/me/X  # 5MB, counted under /Users/me/Y  # 3MB\n"
        let list = CleanListParser.parse(text)
        #expect(list.allCandidates.isEmpty)
        #expect(list.malformedLines.count == 1)
    }

    @Test("a newline-split path drops both halves, and only those")
    func newlineSplitPathDropsBothHalves() {
        let list = CleanListParser.parse(
            "=== A ===\n/Users/x/Library/Caches/before  # 1MB\n"
            + "/Users/x/Library/Logs/mole\n,  # 0B\n"
            + "/Users/x/Library/Caches/after  # 2MB\n"
        )
        #expect(list.allCandidates.map(\.path) == [
            "/Users/x/Library/Caches/before", "/Users/x/Library/Caches/after",
        ])
        #expect(list.malformedLines == ["/Users/x/Library/Logs/mole", ",  # 0B"])
        #expect(list.droppedItemCount == 1)
    }

    @Test("one ordinary malformed line plus one split pair is two items")
    func mixedDroppedItemCount() {
        let list = CleanListParser.parse(
            "=== A ===\n/Users/x/a  # 1MB\n/Users/x/Logs/mole\n,  # 0B\n"
            + "garbage line\n/Users/x/b  # 2MB\n"
        )
        #expect(list.malformedLines.count == 3)
        #expect(list.droppedItemCount == 2)
    }

    @Test("a stray non-path line after a blank or comment does not drop the candidate above")
    func strayLineAfterGapKeepsCandidate() {
        let list = CleanListParser.parse("/Users/x/a  # 1MB\n\n,  # 0B\n/Users/x/b  # 1MB\n")
        #expect(list.allCandidates.count == 2)
        #expect(list.malformedLines == [",  # 0B"])
    }
}
