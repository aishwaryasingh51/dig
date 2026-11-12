import Foundation
import Testing
@testable import DigKit

/// `mo clean --external` against a real mounted volume: a throwaway APFS disk
/// image, which diskutil reports as non-internal with bus protocol
/// "Disk Image", exactly the evidence Mole requires of a drive.
///
/// Unlike the HOME-scoped suites this one really deletes, but only on the disk
/// image, and HOME is a sandbox so neither the user's whitelist nor their
/// History is touched. Opt-in with the other live clean suites:
///
/// ```
/// DIG_LIVE_CLEAN_TESTS=1 swift test --filter ExternalCleanLiveTests
/// ```
@Suite(
    "External clean against the real CLI",
    .serialized,
    .enabled(if: MoleLocator().locate() != nil
             && ProcessInfo.processInfo.environment["DIG_LIVE_CLEAN_TESTS"] == "1")
)
struct ExternalCleanLiveTests {

    final class Drive: @unchecked Sendable {
        let scratch: URL
        let home: URL
        let volume: URL
        let client: MoleClient
        let manager: WhitelistManager

        var staging: URL { volume.appending(path: ".TemporaryItems") }
        var photo: URL { volume.appending(path: "photos/a.jpg") }

        init(executable: URL) throws {
            scratch = FileManager.default.temporaryDirectory
                .appending(path: "dig-ext-\(UUID().uuidString)")
            home = scratch.appending(path: "home")
            try FileManager.default.createDirectory(
                at: home.appending(path: ".config/mole"), withIntermediateDirectories: true
            )
            let name = "DigExt\(UInt32.random(in: 0...UInt32.max))"
            let image = scratch.appending(path: "drive.dmg").path(percentEncoded: false)
            try Self.hdiutil(["create", "-size", "20m", "-fs", "APFS", "-volname", name, "-quiet", image])
            // -nobrowse keeps Finder from opening a window mid-test.
            try Self.hdiutil(["attach", "-nobrowse", "-quiet", "-mountpoint", "/Volumes/\(name)", image])
            volume = URL(filePath: "/Volumes/\(name)", directoryHint: .isDirectory)
            client = MoleClient(executable: executable, home: home)
            manager = WhitelistManager(home: home, stateDirectory: home.appending(path: "dig-state"))

            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try Data("staged".utf8).write(to: staging.appending(path: "partial.download"))
            try FileManager.default.createDirectory(
                at: photo.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data("keep me".utf8).write(to: photo)

        }

        /// The exact invocation `CleanReviewModel` streams for a real run.
        func clean() async throws {
            _ = try await MoleProcess.runChecked(MoleInvocation(
                executable: client.executable,
                arguments: MoleClient.cleanArguments(externalVolume: volume),
                environmentOverrides: ["HOME": home.path(percentEncoded: false)]
            ))
        }

        static func hdiutil(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/hdiutil")
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSDebugDescriptionErrorKey: "hdiutil \(arguments.first ?? "") failed"])
            }
        }

        deinit {
            try? Self.hdiutil(["detach", "-force", "-quiet", volume.path(percentEncoded: false)])
            try? FileManager.default.removeItem(at: scratch)
        }
    }

    private func makeDrive() throws -> Drive {
        try Drive(executable: try #require(MoleLocator().locate()).executable)
    }

    @Test("the preview lists only the drive's metadata, and the run removes it")
    func previewThenClean() async throws {
        let drive = try makeDrive()
        let preview = try await drive.client.cleanPreview(externalVolume: drive.volume)
        let paths = preview.allCandidates.map(\.path)
        let root = MoleClient.cleanArguments(externalVolume: drive.volume)[2]

        #expect(paths.contains(drive.staging.path(percentEncoded: false)))
        #expect(paths.allSatisfy { $0.hasPrefix(root + "/") }, "an external preview listed paths off the drive: \(paths)")
        #expect(preview.malformedLines.isEmpty)

        try await drive.clean()
        #expect(!FileManager.default.fileExists(atPath: drive.staging.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: drive.photo.path(percentEncoded: false)), "a user file was removed")

        let session = try #require(try await drive.client.history(limit: 1).sessions.first)
        #expect(session.command == "clean")
        #expect(session.items >= 1)
    }

    /// Unticking a row on an external review goes through the same temporary
    /// whitelist block as a review of this Mac.
    @Test("an unticked external item survives the run")
    func protectedItemSurvives() async throws {
        let drive = try makeDrive()
        let staging = drive.staging.path(percentEncoded: false)
        let baseline = try await MoleWhitelist(executable: drive.client.executable, home: drive.home).saved(.clean)

        try await drive.manager.withProtectedPaths([staging], baseline: baseline) {
            try await drive.clean()
        }
        #expect(FileManager.default.fileExists(atPath: staging), "Mole removed a path dig protected")
    }
}
