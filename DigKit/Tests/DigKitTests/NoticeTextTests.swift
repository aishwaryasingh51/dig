import Foundation
import Testing
@testable import DigKit

/// Every notice says which item, why, and what to do.
@Suite("Notice wording")
struct NoticeTextTests {

    private func splitList(_ head: String, _ tail: String) -> CleanList {
        CleanListParser.parse("=== A ===\n\(head)\n\(tail)\n/Users/x/b  # 2MB\n")
    }

    @Test("a split path is recorded as one item, and its rebuilt path is display only")
    func droppedSplitItem() throws {
        let list = splitList("/Users/x/Library/Logs/mole", ",  # 0B")
        let item = try #require(list.droppedItems.first)
        #expect(list.droppedItems.count == 1)
        #expect(item.displayPath == "/Users/x/Library/Logs/mole\n,")
        #expect(item.sizeText == "0B")
        #expect(item.reason == .lineBreakInName)
        // The rebuilt path (and the head) must never become a candidate, so it
        // can never reach the whitelist or a command.
        #expect(list.allCandidates.map(\.path) == ["/Users/x/b"])
    }

    @Test("consecutive tail lines belong to one item")
    func severalTails() {
        let list = splitList("/Users/x/Logs/a", "b\nc  # 4KB")
        #expect(list.droppedItemCount == 1)
        #expect(list.droppedItems.first?.displayPath == "/Users/x/Logs/a\nb\nc")
        #expect(list.malformedLines.count == 3)
    }

    @Test("a line with no known path keeps its raw text")
    func unreadableLine() throws {
        let item = try #require(CleanListParser.parse("garbage line\n").droppedItems.first)
        #expect(item.displayPath == nil)
        #expect(item.rawText == "garbage line")
        #expect(item.reason == .unreadableLine)
    }

    private func unkeepable(_ make: (URL) throws -> Void, name: String = "mole\n,", size: String = "0B")
        throws -> (UnkeepableItem, URL) {
        let home = FileManager.default.temporaryDirectory.appending(path: "dig-nt-\(UUID().uuidString)")
        let logs = home.appending(path: "Library/Logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let homePath = home.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let target = logs.appending(path: name)
        try make(target)
        let path = "/\(homePath)/Library/Logs/\(name)"
        let dropped = CleanList.DroppedItem(displayPath: path, rawText: path, sizeText: size, reason: .lineBreakInName)
        return (UnkeepableItem(dropped, home: "/\(homePath)"), home)
    }

    @Test("one empty folder: which, why and what to do")
    func oneEmptyFolder() throws {
        let (item, home) = try unkeepable { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: false) }
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(UnkeepableText.title([item]) == "“mole↵,” can’t be kept")
        #expect(UnkeepableText.message([item]) == "This empty folder in ~/Library/Logs has a line break in its name, so dig can’t protect it. It will be deleted with everything else. To keep it, rename it in Finder and scan again.")
        #expect(item.url != nil)
        #expect(UnkeepableText.confirmation([item]) == "“mole↵,” in ~/Library/Logs can’t be kept because of a line break in its name. It will be deleted too.")
    }

    @Test("a file says its size; something not on disk is only an item")
    func fileAndMissing() throws {
        let (file, home) = try unkeepable({ try Data([1]).write(to: $0) }, size: "12MB")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(UnkeepableText.message([file]).hasPrefix("This file (12 MB) in ~/Library/Logs has"))
        let (gone, other) = try unkeepable { _ in }
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(UnkeepableText.message([gone]).hasPrefix("This item in ~/Library/Logs has"))
        #expect(gone.url == nil)
    }

    @Test("several items are counted, each named; the dialog stops at three")
    func several() {
        let items = (1...5).map {
            UnkeepableItem(.init(displayPath: "/nowhere/d/n\($0)\nx", rawText: "", sizeText: "1KB", reason: .lineBreakInName), home: "/h")
        }
        #expect(UnkeepableText.title(items) == "5 items can’t be kept")
        #expect(UnkeepableText.row(items[0]) == "“n1↵x” — item in /nowhere/d, 1 kB")
        let dialog = UnkeepableText.confirmation(items)
        #expect(dialog.contains("“n3↵x”") && !dialog.contains("“n4↵x”") && dialog.hasSuffix("and 2 more."))
    }

    @Test("an unreadable line is shown as it is")
    func unreadableWording() {
        let item = UnkeepableItem(.init(displayPath: nil, rawText: "??", sizeText: nil, reason: .unreadableLine), home: "/h")
        #expect(UnkeepableText.title([item]) == "1 line of the list couldn’t be read")
        #expect(UnkeepableText.message([item]).contains("“??”"))
        #expect(UnkeepableText.row(item) == "Unreadable line: “??”")
    }

    // MARK: - Kept folders

    private func dropped(_ path: String?) -> UnkeepableItem {
        UnkeepableItem(.init(displayPath: path, rawText: path ?? "??", sizeText: nil,
                             reason: path == nil ? .unreadableLine : .lineBreakInName), home: "/h")
    }

    @Test("an item under a kept folder is no longer warned about; a sibling prefix still is")
    func keptAncestor() {
        let item = dropped("/a/bc/x\ny")
        #expect(UnkeepableText.atRisk([item], kept: []) == [item])
        #expect(UnkeepableText.atRisk([item], kept: ["/a/bc"]).isEmpty)
        #expect(UnkeepableText.atRisk([item], kept: ["/a/bc/"]).isEmpty)
        #expect(UnkeepableText.atRisk([item], kept: ["/a"]).isEmpty)
        #expect(UnkeepableText.atRisk([item], kept: ["/a/b"]) == [item])
        #expect(UnkeepableText.atRisk([item], kept: ["/a/bc/x"]) == [item])
    }

    @Test("when unsure, the warning stays")
    func unsureKeepsWarning() {
        let unread = dropped(nil)
        #expect(UnkeepableText.atRisk([unread], kept: ["/a"]) == [unread])
        // Read as a pattern by the engine, not as a plain folder.
        let odd = dropped("/a/b[1]/x\ny")
        #expect(UnkeepableText.atRisk([odd], kept: ["/a/b[1]"]) == [odd])
    }

    @Test("several items: only the ones outside kept folders remain, and a folder may need renaming")
    func severalKept() throws {
        let items = [dropped("/a/k/n\n1"), dropped("/a/o/n\n2")]
        #expect(UnkeepableText.atRisk(items, kept: ["/a/k"]) == [items[1]])
        let (one, home) = try unkeepable({ try Data([1]).write(to: $0) })
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(UnkeepableText.message([one, items[0]]).hasSuffix(
            "To keep a named one, remove the line break by renaming it or its folder in Finder, then scan again."))
    }

    @Test("something not found on disk is not offered for renaming")
    func missingSaysScanAgain() {
        let one = dropped("/nowhere/x\ny")
        #expect(UnkeepableText.message([one]) == "This item in /nowhere has a line break in its name, so dig can’t protect it. It will be deleted with everything else. Scan again for a fresh list.")
        #expect(UnkeepableText.message([one, dropped("/nowhere/z\n")]).hasSuffix("Scan again for a fresh list."))
        #expect(!UnkeepableText.message([one, dropped("/nowhere/z\n")]).contains("renaming"))
    }

    // MARK: - Removal result

    @Test("already-gone items are not called unmoved")
    func removalResultWording() {
        #expect(RemovalText.title(trashed: 0, gone: 1, notMoved: 0) == "Already Gone")
        #expect(RemovalText.title(trashed: 2, gone: 1, notMoved: 0) == "Moved to the Trash")
        #expect(RemovalText.title(trashed: 2, gone: 0, notMoved: 1) == "Some Items Weren’t Moved")
        #expect(RemovalText.title(trashed: 0, gone: 1, notMoved: 1) == "Item Not Removed")
        #expect(RemovalText.summary(trashed: 0, size: "0 kB", gone: 2, notMoved: 0)
            == "2 items were already gone.")
        #expect(RemovalText.summary(trashed: 1, size: "5 MB", gone: 1, notMoved: 2)
            == "Moved 1 item to the Trash, freeing 5 MB. 1 item was already gone. 2 items weren’t moved.")
        #expect(RemovalText.summary(trashed: 0, size: "0 kB", gone: 0, notMoved: 1)
            == "Nothing was moved to the Trash. 1 item wasn’t moved.")
        #expect(RemovalText.summary(trashed: 2, size: "5 MB", gone: 0, notMoved: 0)
            == "Moved 2 items to the Trash, freeing 5 MB. You can put them back until you empty the Trash.")
    }

    @Test("a reason joined into a sentence ends with one full stop")
    func joinedSentences() {
        #expect(MoleScanner.ScannerError.scanFailedText(detail: "permission denied")
            == "The scan didn’t finish: permission denied. Try again.")
        #expect(MoleScanner.ScannerError.scanFailedText(detail: "Disk full.")
            == "The scan didn’t finish: Disk full. Try again.")
        #expect(MoleScanner.ScannerError.scanFailedText(detail: nil) == "The scan didn’t finish. Try again.")
        #expect(MoleError.commandFailedText(code: 1, detail: "no space") == "That didn’t finish (error 1): no space.")
    }

    // MARK: - Uninstall

    @Test("still running and leftovers name the app")
    func outcomeNotes() {
        let outcome = AppUninstaller.parseOutcome([
            "still-running\t0\tFoo", "still-running\t0\tBar", "extension\t0\tFoo", "background\t0\tBaz",
        ])
        #expect(outcome.notes == [
            "Foo and Bar were still running. Their files have been removed; quit them to finish.",
            "A system extension from Foo may remain. Turn it off in System Settings › General › Login Items & Extensions.",
            "Baz still has a background item running. Turn it off in System Settings › General › Login Items & Extensions.",
        ])
    }

    @Test("a failure with no reason names the app and says what to try")
    func noReason() {
        let text = AppUninstaller.Failure(app: "Foo", reason: "", suggestion: "").lines
        #expect(text == ["Foo couldn’t be removed, and no reason was given.",
                         "Quit it if it’s open and try again, or move it to the Trash in Finder."])
    }

    // MARK: - Sweep removal

    private func candidate(_ path: String) -> ScanCandidate {
        ScanCandidate(path: path, name: path, container: "", kind: "installer", bytes: 1, modified: Date())
    }

    @Test("gone, failed and protected items each carry their reason")
    func removalReasons() throws {
        let outcome = try MoleScanner.removalOutcome(
            ["ok\t/a", "gone\t/b", "fail\t/c", "protected\t/d", "refused\tin_use\t/e"],
            candidates: ["/a", "/b", "/c", "/d", "/e", "/f"].map(candidate),
            output: MoleOutput(stdout: Data(), stderr: "", exitCode: 0))
        #expect(outcome.removed.map(\.path) == ["/a"])
        #expect(outcome.problems["/b"] == .init(kind: .gone, reason: "Already gone."))
        #expect(outcome.problems["/c"] == .init(kind: .failed, reason: "Couldn’t be moved to the Trash. Try moving it in Finder."))
        #expect(outcome.problems["/d"]?.reason == "It’s on your protected list. To remove it, take it off in Clean › Protected Paths, then scan again.")
        #expect(outcome.problems["/d"]?.kind == .skipped)
        #expect(outcome.problems["/e"]?.reason.hasPrefix("In use") == true)
        #expect(outcome.problems["/f"]?.reason == "No result was reported. Scan again to check.")
    }

    @Test("an interrupted removal keeps the reasons already known")
    func interrupted() throws {
        let outcome = try MoleScanner.removalOutcome(
            ["ok\t/a", "gone\t/b"], candidates: ["/a", "/b", "/c"].map(candidate),
            output: MoleOutput(stdout: Data(), stderr: "", exitCode: 130))
        #expect(outcome.problems["/b"]?.kind == .gone)
        #expect(outcome.problems["/c"]?.kind == .interrupted)
    }

    // MARK: - Errors

    @Test("protected-list errors are plain words with a next step")
    func whitelistErrors() {
        struct Why: LocalizedError { var errorDescription: String? { "The disk is full." } }
        #expect(WhitelistManager.WhitelistError.restoreFailed(underlying: Why()).description
            == "Your protected list couldn’t be put back as it was, so items you chose to keep may not be protected. The reason: The disk is full. Choose Try Repair Again.")
        #expect(WhitelistManager.WhitelistError.unrestoredSession(underlying: nil).description
            == "Your protected list is still unrepaired from an earlier clean, so nothing was cleaned. Choose Try Repair Again.")
    }

    @Test("a bare exit code and a missing part each say what to do")
    func otherErrors() {
        #expect(MoleError.commandFailedText(code: 3, detail: nil)
            == "That didn’t finish, and no reason was given (error 3). Try again; if it keeps happening, restart dig.")
        #expect(AdminAccess.AdminError.wrapperMissing.description == "Part of dig is missing from the app. Reinstall dig.")
        #expect(MoleScanner.ScannerError.bridgeMissing.description == "Part of dig is missing from the app. Reinstall dig.")
    }
}
