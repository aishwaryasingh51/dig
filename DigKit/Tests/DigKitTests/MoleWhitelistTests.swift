import Foundation
import Testing
@testable import DigKit

/// Whitelist management is `mo clean --whitelist` / `mo optimize --whitelist`
/// driven through Mole's own functions. The round trip has to end in a pattern
/// the CLI actually honours, which is not the form its picker hands over — so
/// these check against real behaviour rather than against dig's own idea of a
/// correct pattern.
@Suite("MoleWhitelist", .serialized, .enabled(if: MoleLocator().locate() != nil))
struct MoleWhitelistTests {

    /// Isolated HOME so nothing here touches the real `~/.config/mole`.
    final class Sandbox: @unchecked Sendable {
        let home: URL
        let whitelist: MoleWhitelist
        let executable: URL

        init() throws {
            let source = try #require(MoleLocator().locate())
            executable = source.executable
            home = FileManager.default.temporaryDirectory
                .appending(path: "dig-wl-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: home.appending(path: ".config/mole"), withIntermediateDirectories: true
            )
            whitelist = MoleWhitelist(executable: executable, home: home)
        }

        var cleanConfig: URL { home.appending(path: ".config/mole/whitelist") }
        var optimizeConfig: URL { home.appending(path: ".config/mole/whitelist_optimize") }

        func contents(_ url: URL) -> String {
            (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }

        deinit { try? FileManager.default.removeItem(at: home) }
    }

    // MARK: - Items come from Mole

    @Test("offers the caches Mole offers, not a list dig keeps")
    func itemsComeFromMole() async throws {
        let sandbox = try Sandbox()
        let items = try await sandbox.whitelist.availableItems(.clean)

        #expect(items.count > 50, "Mole ships ~79 protectable caches")
        #expect(items.allSatisfy { !$0.name.isEmpty && !$0.pattern.isEmpty })
        #expect(items.contains { $0.name.contains("Xcode DerivedData") })
        // Mole 1.71 dropped Maven from this list; asserting on what it offers
        // now, not on a list dig remembers, is the point of this test.
        #expect(items.contains { $0.name.contains("Gradle") })
    }

    @Test("optimize mode offers maintenance tasks, not paths")
    func optimizeItems() async throws {
        let sandbox = try Sandbox()
        let items = try await sandbox.whitelist.availableItems(.optimize)

        #expect(!items.isEmpty)
        #expect(items.allSatisfy { $0.category == "optimize_task" })
        // Task ids, not filesystem paths.
        #expect(items.allSatisfy { !$0.pattern.hasPrefix("/") && !$0.pattern.hasPrefix("~") })
    }

    /// Mole's picker emits a literal `$HOME`, which matches nothing. Its own UI
    /// converts to `~` before saving, and dig must do the same.
    @Test("patterns are offered in portable ~ form, never as a literal $HOME")
    func patternsArePortable() async throws {
        let sandbox = try Sandbox()
        let items = try await sandbox.whitelist.availableItems(.clean)

        #expect(!items.contains { $0.pattern.contains("$HOME") })
        #expect(items.contains { $0.pattern.hasPrefix("~/") })
        // Backslash-tilde is the specific failure this guards: a "\\~/..."
        // pattern looks right in a terminal and matches nothing.
        #expect(!items.contains { $0.pattern.contains("\\") })
    }

    // MARK: - Round trip

    @Test("saving then loading returns the same patterns")
    func roundTrip() async throws {
        let sandbox = try Sandbox()
        let items = try await sandbox.whitelist.availableItems(.clean)
        let chosen = Array(items.prefix(3).map(\.pattern))

        try await sandbox.whitelist.save(chosen, mode: .clean)
        let loaded = try await sandbox.whitelist.saved(.clean)

        #expect(Set(loaded) == Set(chosen))
    }

    @Test("Mole's own header is written, so its editor still recognises the file")
    func writesMoleHeader() async throws {
        let sandbox = try Sandbox()
        try await sandbox.whitelist.save(["~/Library/Caches/Example/*"], mode: .clean)

        let text = sandbox.contents(sandbox.cleanConfig)
        #expect(text.hasPrefix("# Mole Whitelist"))
        #expect(text.contains("~/Library/Caches/Example/*"))
    }

    @Test("clean and optimize write to separate files")
    func modesAreSeparate() async throws {
        let sandbox = try Sandbox()
        try await sandbox.whitelist.save(["~/Library/Caches/OnlyClean/*"], mode: .clean)
        let optimizeItems = try await sandbox.whitelist.availableItems(.optimize)
        try await sandbox.whitelist.save([optimizeItems[0].pattern], mode: .optimize)

        #expect(sandbox.contents(sandbox.cleanConfig).contains("OnlyClean"))
        #expect(!sandbox.contents(sandbox.optimizeConfig).contains("OnlyClean"))
        #expect(try await sandbox.whitelist.saved(.clean) == ["~/Library/Caches/OnlyClean/*"])
    }

    @Test("a save that cannot be written is an error, not \"saved\"")
    func failedSaveThrows() async throws {
        let sandbox = try Sandbox()
        try await sandbox.whitelist.save(["~/Library/Caches/Before"], mode: .clean)
        let dir = sandbox.home.appending(path: ".config/mole").path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir) }

        await #expect(throws: (any Error).self) {
            try await sandbox.whitelist.save(["~/Library/Caches/After"], mode: .clean)
        }
        #expect(sandbox.contents(sandbox.cleanConfig).contains("Before"), "the old list is untouched")
        #expect(!sandbox.contents(sandbox.cleanConfig).contains("After"))
    }

    @Test("saving an empty set clears the list rather than failing")
    func clearing() async throws {
        let sandbox = try Sandbox()
        try await sandbox.whitelist.save(["~/Library/Caches/Example/*"], mode: .clean)
        #expect(try await sandbox.whitelist.saved(.clean).count == 1)

        try await sandbox.whitelist.save([], mode: .clean)
        #expect(try await sandbox.whitelist.saved(.clean).isEmpty)
    }

    @Test("hand-edited entries survive a load, so a save cannot silently drop them")
    func preservesCustomEntries() async throws {
        let sandbox = try Sandbox()
        // Format 2 header: a file without one is read as pre-split and gets the
        // Finder-metadata and .DS_Store rows added back (Mole >= 1.78).
        try "# Mole Whitelist\n# mole_whitelist_format=2\n~/some/hand/edited/path\n"
            .write(to: sandbox.cleanConfig, atomically: true, encoding: .utf8)

        let loaded = try await sandbox.whitelist.saved(.clean)
        #expect(loaded == ["~/some/hand/edited/path"])
    }

    // MARK: - The part that has to actually work

    /// A saved pattern is worthless unless `mo clean` honours it. This plants a
    /// cache, protects it through dig, and checks it leaves the CLI's own
    /// candidate list.
    @Test(
        "a pattern saved through dig actually protects the path",
        .enabled(if: ProcessInfo.processInfo.environment["DIG_LIVE_CLEAN_TESTS"] == "1")
    )
    func savedPatternProtects() async throws {
        let sandbox = try Sandbox()
        let cache = sandbox.home.appending(path: "Library/Caches/DigWhitelistProbe")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 0x33, count: 500_000).write(to: cache.appending(path: "blob.bin"))

        let client = MoleClient(executable: sandbox.executable, home: sandbox.home)

        let before = try await client.cleanPreview().allCandidates.map(\.path)
        #expect(before.contains { $0.contains("DigWhitelistProbe") }, "precondition")

        try await sandbox.whitelist.save(["~/Library/Caches/DigWhitelistProbe"], mode: .clean)
        let after = try await client.cleanPreview().allCandidates.map(\.path)

        #expect(
            !after.contains { $0.contains("DigWhitelistProbe") },
            "dig saved a pattern the CLI does not honour"
        )
    }

    // MARK: - Coexistence with the temporary clean block

    /// dig writes a temporary managed block into this same file while cleaning.
    /// Mole's save rewrites the file wholesale, so editing mid-clean would drop
    /// that block — and the editor would show dig's temporary protections as if
    /// the user had picked them.
    @Test("editing is refused while a clean session holds the file")
    func blockedDuringCleanSession() throws {
        let state = FileManager.default.temporaryDirectory
            .appending(path: "dig-wl-state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: state) }

        #expect(!MoleWhitelist.isCleanSessionActive(stateDirectory: state))

        try Data("session".utf8).write(to: state.appending(path: "whitelist.inprogress"))
        #expect(MoleWhitelist.isCleanSessionActive(stateDirectory: state))
    }

    // MARK: - Presentation

    /// Section headers take title-style capitalisation (Apple, Lists and
    /// tables): Mole's snake_case keys become "Compiler Cache", not
    /// "Compiler cache", with short connecting words left lowercase.
    @Test("category titles read as title-case words", arguments: [
        ("ide_cache", "IDE Cache"),
        ("compiler_cache", "Compiler Cache"),
        ("system_cache", "System Cache"),
        ("optimize_task", "Optimize Task"),
        ("ai_ml_cache", "AI/ML Cache"),
        ("tools_for_the_build", "Tools for the Build"),
    ])
    func categoryTitles(raw: String, expected: String) {
        let item = MoleWhitelist.Item(name: "x", pattern: "y", category: raw)
        #expect(item.categoryTitle == expected)
    }

    @Test("Mole's mandatory protections are reported apart from the user's own")
    func mandatorySetIsSeparate() async throws {
        let sandbox = try Sandbox()
        try await sandbox.whitelist.save(["~/Library/Caches/Mine/*"], mode: .clean)

        let mandatory = try await sandbox.whitelist.alwaysProtected(.clean)
        #expect(!mandatory.contains("FINDER_METADATA"), "optional since format 2, so it is not locked")
        #expect(mandatory.contains { $0.hasPrefix("~/Library/Caches/") }, "contracted to ~ form")
        #expect(try await sandbox.whitelist.saved(.clean) == ["~/Library/Caches/Mine/*"])
        #expect(try await sandbox.whitelist.alwaysProtected(.optimize).isEmpty)
    }

    @Test("with no saved file, Mole's defaults are what is in force")
    func defaultsWhenNoFile() async throws {
        let sandbox = try Sandbox()
        #expect(!sandbox.whitelist.hasSavedFile(.clean))
        let saved = try await sandbox.whitelist.saved(.clean)
        #expect(saved.contains("~/Library/Caches/ms-playwright"), "exact root since Mole 1.78")
        #expect(!saved.contains("~/Library/Caches/ms-playwright*"))
        #expect(saved.allSatisfy { !$0.hasPrefix(sandbox.home.path(percentEncoded: false)) },
                "absolute home paths must be contracted, or items show unticked")
    }
}

