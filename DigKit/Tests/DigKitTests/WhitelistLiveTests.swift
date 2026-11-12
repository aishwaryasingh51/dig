import Foundation
import Testing
@testable import DigKit

/// Proves the assumption the entire Clean review feature rests on: that Mole
/// actually honours `~/.config/mole/whitelist`, so writing deselected paths
/// there really does exclude them from a clean.
///
/// Everything runs against a synthetic `HOME` containing planted cache
/// directories, and only ever invokes `clean --dry-run`. The real home
/// directory is never scanned and nothing is ever deleted.
/// Opt-in: each `clean --dry-run` takes ~35s because Mole scans system paths as
/// well as the injected HOME, so the suite runs ~150s and is too slow for the
/// edit loop. Run it before touching anything in the clean path:
///
/// ```
/// DIG_LIVE_CLEAN_TESTS=1 swift test --filter WhitelistLiveTests
/// ```
@Suite(
    "Whitelist against the real CLI",
    .serialized,
    .enabled(if: MoleLocator().locate() != nil
             && ProcessInfo.processInfo.environment["DIG_LIVE_CLEAN_TESTS"] == "1")
)
struct WhitelistLiveTests {

    /// A fake home with two equivalent caches: one to protect, one as a control
    /// that must remain cleanable.
    final class FakeHome: @unchecked Sendable {
        let root: URL
        let manager: WhitelistManager
        let client: MoleClient

        static let protectedName = "DigProtectedFixture"
        static let controlName = "DigControlFixture"
        /// Matches Mole's *default* pattern `~/Library/Caches/ms-playwright*`, so it
        /// is protected only while no whitelist file exists.
        static let defaultProtectedName = "ms-playwrightDigFixture"

        init(executable: URL) throws {
            root = FileManager.default.temporaryDirectory
                .appending(path: "dig-live-\(UUID().uuidString)")

            for name in [Self.protectedName, Self.controlName, Self.defaultProtectedName] {
                let dir = root.appending(path: "Library/Caches/\(name)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try Data(repeating: 0x5A, count: 600_000)
                    .write(to: dir.appending(path: "blob.bin"))
            }
            try FileManager.default.createDirectory(
                at: root.appending(path: ".config/mole"), withIntermediateDirectories: true
            )

            manager = WhitelistManager(
                home: root, stateDirectory: root.appending(path: "dig-state")
            )
            client = MoleClient(executable: executable, home: root)
        }

        var protectedPath: String {
            root.appending(path: "Library/Caches/\(Self.protectedName)")
                .path(percentEncoded: false)
        }

        deinit { try? FileManager.default.removeItem(at: root) }
    }

    private func makeHome() throws -> FakeHome {
        let source = try #require(MoleLocator().locate())
        return try FakeHome(executable: source.executable)
    }

    @Test("the CLI finds planted caches in an injected HOME")
    func findsPlantedCaches() async throws {
        let home = try makeHome()
        let preview = try await home.client.cleanPreview()
        let paths = preview.allCandidates.map(\.path)

        #expect(paths.contains { $0.contains(FakeHome.protectedName) })
        #expect(paths.contains { $0.contains(FakeHome.controlName) })
    }

    /// The load-bearing test. If this ever fails, selective cleaning is broken
    /// and the Clean review screen must not ship in its current form.
    @Test("a whitelisted path is excluded from the next preview")
    func whitelistExcludesPath() async throws {
        let home = try makeHome()

        let before = try await home.client.cleanPreview().allCandidates.map(\.path)
        #expect(before.contains { $0.contains(FakeHome.protectedName) }, "precondition")

        let during = try await home.manager.withProtectedPaths([home.protectedPath]) {
            try await home.client.cleanPreview().allCandidates.map(\.path)
        }

        #expect(
            !during.contains { $0.contains(FakeHome.protectedName) },
            "Mole ignored the whitelist — selective cleaning does not work"
        )
        #expect(
            during.contains { $0.contains(FakeHome.controlName) },
            "the control vanished too, so the whitelist matched more than asked"
        )
    }

    @Test("protection lifts once the run finishes")
    func protectionIsTemporary() async throws {
        let home = try makeHome()

        try await home.manager.withProtectedPaths([home.protectedPath]) { }
        let after = try await home.client.cleanPreview().allCandidates.map(\.path)

        #expect(
            after.contains { $0.contains(FakeHome.protectedName) },
            "the path should be cleanable again once dig restores the whitelist"
        )
    }

    /// Mole treats an existing whitelist file as the *complete* set, replacing
    /// its built-in defaults. dig's temporary block must therefore carry the
    /// effective set with it, or a selective clean silently strips Ollama
    /// models, Gradle and JetBrains caches of the protection they had a moment
    /// earlier in the preview.
    @Test("Mole's default protections survive dig's temporary block")
    func defaultsSurviveManagedBlock() async throws {
        let home = try makeHome()
        let before = try await home.client.cleanPreview().allCandidates.map(\.path)
        #expect(!before.contains { $0.contains(FakeHome.defaultProtectedName) },
                "precondition: Mole's default pattern protects it")

        let baseline = try await MoleWhitelist(
            executable: home.client.executable, home: home.root
        ).saved(.clean)
        let during = try await home.manager.withProtectedPaths(
            [home.protectedPath], baseline: baseline
        ) {
            try await home.client.cleanPreview().allCandidates.map(\.path)
        }

        #expect(!during.contains { $0.contains(FakeHome.protectedName) })
        #expect(
            !during.contains { $0.contains(FakeHome.defaultProtectedName) },
            "dig's block replaced Mole's defaults — a default-protected cache became cleanable"
        )
        #expect(!FileManager.default.fileExists(
            atPath: home.root.appending(path: ".config/mole/whitelist").path(percentEncoded: false)
        ), "no whitelist existed before, so none may remain after")
    }
}
