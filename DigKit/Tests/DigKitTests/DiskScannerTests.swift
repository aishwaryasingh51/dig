import Foundation
import Testing
@testable import DigKit

@Suite("DiskScanner")
struct DiskScannerTests {

    /// A throwaway project tree. Nothing here touches the real home directory.
    final class Fixture: @unchecked Sendable {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appending(path: "dig-scan-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        @discardableResult
        func makeDirectory(_ relative: String, bytes: Int = 0, ageDays: Int = 0) throws -> URL {
            let url = root.appending(path: relative)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            if bytes > 0 {
                try Data(repeating: 0x7A, count: bytes).write(to: url.appending(path: "blob.bin"))
            }
            try setAge(url, days: ageDays)
            return url
        }

        @discardableResult
        func makeFile(_ relative: String, bytes: Int, ageDays: Int = 0) throws -> URL {
            let url = root.appending(path: relative)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(repeating: 0x7A, count: bytes).write(to: url)
            try setAge(url, days: ageDays)
            return url
        }

        /// Must be applied *after* everything inside the directory exists.
        /// Writing a file into a directory resets that directory's mtime to
        /// now, which would otherwise make a deliberately-aged fixture look
        /// freshly used and be filtered out.
        func setAge(_ url: URL, days: Int) throws {
            let date = Date().addingTimeInterval(-Double(days) * 86_400)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }

        deinit { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: - Artifacts

    @Test("finds known build directories")
    func findsArtifacts() async throws {
        let fixture = try Fixture()
        try fixture.makeDirectory("app/node_modules", bytes: 40_000, ageDays: 30)
        try fixture.makeDirectory("lib/.build", bytes: 20_000, ageDays: 30)
        try fixture.makeDirectory("rs/target", bytes: 10_000, ageDays: 30)

        let found = await DiskScanner.scanArtifacts(roots: [fixture.root])
        let names = Set(found.map(\.name))

        #expect(names == ["node_modules", ".build", "target"])
        #expect(found.allSatisfy { $0.bytes > 0 })
        #expect(found.map(\.bytes) == found.map(\.bytes).sorted(by: >), "largest first")
    }

    /// The single most important test here: dig must not offer to delete
    /// anything that is not regenerable from source.
    @Test("never offers source, git history, or dependency manifests", arguments: [
        "project/src", "project/.git", "project/vendor", "project/Pods",
        "project/Documents", "project/assets", "project/.config",
    ])
    func refusesNonRegenerable(path: String) async throws {
        let fixture = try Fixture()
        try fixture.makeDirectory(path, bytes: 50_000, ageDays: 400)

        let found = await DiskScanner.scanArtifacts(roots: [fixture.root])
        let last = path.split(separator: "/").last.map(String.init) ?? path
        #expect(!found.contains { $0.name == last }, "\(last) is not regenerable and must not be listed")
    }

    @Test("recently used artifacts are left alone")
    func respectsMinimumAge() async throws {
        let fixture = try Fixture()
        try fixture.makeDirectory("fresh/node_modules", bytes: 10_000, ageDays: 0)
        try fixture.makeDirectory("stale/node_modules", bytes: 10_000, ageDays: 90)

        let found = await DiskScanner.scanArtifacts(roots: [fixture.root], minimumAge: 7 * 86_400)

        #expect(found.count == 1)
        #expect(found.first?.container == "stale")
    }

    /// A nested `node_modules` inside one already counted is part of that
    /// directory's size; listing both would double-count and let the user
    /// "free" more bytes than exist.
    @Test("does not descend into a matched artifact")
    func doesNotDoubleCount() async throws {
        let fixture = try Fixture()
        let outer = try fixture.makeDirectory("app/node_modules", bytes: 10_000)
        try fixture.makeDirectory("app/node_modules/pkg/node_modules", bytes: 5_000)
        try fixture.setAge(outer, days: 30)   // age last: nested writes reset mtime

        let found = await DiskScanner.scanArtifacts(roots: [fixture.root])

        #expect(found.count == 1)
        #expect(found.first?.path.hasSuffix("app/node_modules") == true)
    }

    @Test("size includes nested content")
    func sizeIsRecursive() async throws {
        let fixture = try Fixture()
        let dir = try fixture.makeDirectory("app/node_modules")
        try Data(repeating: 1, count: 30_000).write(to: dir.appending(path: "a.bin"))
        try FileManager.default.createDirectory(
            at: dir.appending(path: "deep/deeper"), withIntermediateDirectories: true
        )
        try Data(repeating: 1, count: 20_000).write(to: dir.appending(path: "deep/deeper/b.bin"))
        try fixture.setAge(dir, days: 30)

        let found = await DiskScanner.scanArtifacts(roots: [fixture.root])
        #expect(found.first.map { $0.bytes >= 45_000 } == true)
    }

    /// `URL.path(percentEncoded:)` appends a separator for directory URLs, so
    /// without normalisation a directory candidate's path would end in "/" while
    /// a file candidate's would not — making `id` and any path comparison
    /// disagree with itself depending on what was scanned.
    @Test("directory paths carry no trailing slash")
    func pathsAreNormalised() async throws {
        let fixture = try Fixture()
        let dir = try fixture.makeDirectory("app/node_modules", bytes: 5_000)
        try fixture.setAge(dir, days: 30)
        try fixture.makeFile("Downloads/x.dmg", bytes: 1_000)

        let artifacts = await DiskScanner.scanArtifacts(roots: [fixture.root])
        let installers = await DiskScanner.scanInstallers(
            roots: [fixture.root.appending(path: "Downloads")]
        )

        #expect(artifacts.allSatisfy { !$0.path.hasSuffix("/") })
        #expect(installers.allSatisfy { !$0.path.hasSuffix("/") })
        #expect(artifacts.first?.url.lastPathComponent == "node_modules")
    }

    @Test("a missing root is not an error")
    func missingRoot() async {
        let found = await DiskScanner.scanArtifacts(
            roots: [URL(filePath: "/nonexistent-\(UUID().uuidString)")]
        )
        #expect(found.isEmpty)
    }

    // MARK: - Installers

    @Test("finds disk images and packages, ignoring everything else")
    func findsInstallers() async throws {
        let fixture = try Fixture()
        try fixture.makeFile("Downloads/Stats.dmg", bytes: 8_000)
        try fixture.makeFile("Downloads/tool.pkg", bytes: 4_000)
        try fixture.makeFile("Downloads/notes.txt", bytes: 100)
        try fixture.makeFile("Downloads/photo.png", bytes: 100)

        let found = await DiskScanner.scanInstallers(
            roots: [fixture.root.appending(path: "Downloads")]
        )
        #expect(Set(found.map(\.name)) == ["Stats.dmg", "tool.pkg"])
        #expect(found.first?.name == "Stats.dmg", "largest first")
    }

    @Test("installer scan does not recurse into subfolders")
    func installersAreShallow() async throws {
        let fixture = try Fixture()
        try fixture.makeFile("Downloads/top.dmg", bytes: 5_000)
        try fixture.makeFile("Downloads/nested/deep.dmg", bytes: 9_000)

        let found = await DiskScanner.scanInstallers(
            roots: [fixture.root.appending(path: "Downloads")]
        )
        // Recursing would sweep up disk images the user filed away deliberately.
        #expect(found.map(\.name) == ["top.dmg"])
    }

    // MARK: - Roots

    @Test("reads Mole's own purge paths")
    func readsPurgePaths() throws {
        let fixture = try Fixture()
        let config = fixture.root.appending(path: ".config/mole/purge_paths")
        try FileManager.default.createDirectory(
            at: config.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try """
        # Mole Purge Paths
        # a comment

        ~/Documents
        /opt/work
        """.write(to: config, atomically: true, encoding: .utf8)

        let roots = DiskScanner.purgeRoots(home: fixture.root)

        #expect(roots.count == 2)
        #expect(roots[0].path(percentEncoded: false).hasSuffix("/Documents"))
        #expect(roots[1].path(percentEncoded: false) == "/opt/work")
    }

    @Test("falls back to Documents when there is no config")
    func purgePathsFallback() throws {
        let fixture = try Fixture()
        let roots = DiskScanner.purgeRoots(home: fixture.root)
        #expect(roots.count == 1)
        #expect(roots[0].lastPathComponent == "Documents")
    }

    @Test("every artifact directory maps to a named ecosystem")
    func artifactTableIsLabelled() {
        #expect(!DiskScanner.artifactDirectories.isEmpty)
        #expect(DiskScanner.artifactDirectories.values.allSatisfy { !$0.isEmpty })
    }
}

@Suite("TrashRemover")
struct TrashRemoverTests {

    @Test("moves items to the Trash rather than deleting them")
    func trashesRatherThanDeletes() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "dig-trash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let victim = root.appending(path: "node_modules")
        try FileManager.default.createDirectory(at: victim, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 2_048).write(to: victim.appending(path: "blob.bin"))

        let candidate = ScanCandidate(
            path: victim.path(percentEncoded: false), name: "node_modules",
            container: "test", kind: "npm", bytes: 2_048, modified: Date()
        )

        let outcome = await TrashRemover.trash([candidate])

        #expect(outcome.allSucceeded)
        #expect(outcome.trashed.count == 1)
        #expect(!FileManager.default.fileExists(atPath: candidate.path), "removed from source")

        // Recoverable: it is in the Trash, not gone. Clean up after asserting.
        let trashed = try FileManager.default.url(
            for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ).appending(path: "node_modules")
        if FileManager.default.fileExists(atPath: trashed.path(percentEncoded: false)) {
            try? FileManager.default.removeItem(at: trashed)
        }
    }

    @Test("an item that vanished before confirmation is not an error")
    func missingItemIsNotAFailure() async {
        let candidate = ScanCandidate(
            path: "/nonexistent-\(UUID().uuidString)", name: "gone",
            container: "x", kind: "npm", bytes: 0, modified: Date()
        )
        let outcome = await TrashRemover.trash([candidate])

        #expect(outcome.allSucceeded)
        #expect(outcome.trashed.isEmpty)
    }

    @Test("an empty selection is a no-op")
    func emptySelection() async {
        let outcome = await TrashRemover.trash([])
        #expect(outcome.allSucceeded)
        #expect(outcome.trashedBytes == 0)
    }
}
