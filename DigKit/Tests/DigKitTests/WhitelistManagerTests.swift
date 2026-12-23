import Foundation
import Testing
@testable import DigKit

/// The most safety-critical tests in dig. `WhitelistManager` is the only code
/// that writes a file the user owns, so the bar is that their file comes back
/// **byte-identical** from every path: success, failure, cancellation, and a
/// crash simulated by abandoning a run mid-flight.
@Suite("WhitelistManager", .serialized)
struct WhitelistManagerTests {

    /// Isolated home + state directory per test — nothing touches the real
    /// `~/.config/mole/whitelist`.
    /// `@unchecked Sendable` because the only shared state is the filesystem,
    /// and each sandbox owns a private temporary directory no other test touches.
    final class Sandbox: @unchecked Sendable {
        let home: URL
        let state: URL
        let manager: WhitelistManager

        init() throws {
            let root = FileManager.default.temporaryDirectory
                .appending(path: "dig-whitelist-\(UUID().uuidString)")
            home = root.appending(path: "home")
            state = root.appending(path: "state")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
            manager = WhitelistManager(home: home, stateDirectory: state)
        }

        var whitelist: URL { manager.whitelistURL }

        func writeWhitelist(_ contents: String) throws {
            try FileManager.default.createDirectory(
                at: whitelist.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(contents.utf8).write(to: whitelist)
        }

        func readWhitelist() -> String? {
            try? String(contentsOf: whitelist, encoding: .utf8)
        }

        var whitelistExists: Bool {
            FileManager.default.fileExists(atPath: whitelist.path(percentEncoded: false))
        }

        deinit {
            try? FileManager.default.removeItem(at: home.deletingLastPathComponent())
        }
    }

    // MARK: - The core guarantee

    @Test("an existing whitelist is byte-identical after a successful run")
    func restoresExistingFileExactly() async throws {
        let sandbox = try Sandbox()
        let original = """
        # my own protections
        /Users/me/Library/Caches/Precious

        /Users/me/Library/Caches/AlsoPrecious
        """
        try sandbox.writeWhitelist(original)

        try await sandbox.manager.withProtectedPaths(["/tmp/a", "/tmp/b"]) { }

        #expect(sandbox.readWhitelist() == original)
    }

    @Test("the file's permission mode survives the round trip")
    func preservesMode() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("# mine\n/keep/this\n")
        let path = sandbox.whitelist.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)

        var during: NSNumber?
        try await sandbox.manager.withProtectedPaths(["/tmp/a"]) {
            during = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        }
        let after = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        #expect(during?.intValue == 0o600, "while dig's block is in force")
        #expect(after?.intValue == 0o600, "after the restore")
    }

    @Test("paths really are protected while the body runs")
    func protectsDuringBody() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("# mine\n/keep/this\n")

        var during = ""
        try await sandbox.manager.withProtectedPaths(["/tmp/a", "/tmp/b"]) {
            during = sandbox.readWhitelist() ?? ""
        }

        #expect(during.contains("/tmp/a"))
        #expect(during.contains("/tmp/b"))
        #expect(during.contains("/keep/this"), "user's own entries stay active too")
        #expect(sandbox.readWhitelist() == "# mine\n/keep/this\n")
    }

    @Test("a file that did not exist does not exist afterwards")
    func doesNotInventAFile() async throws {
        let sandbox = try Sandbox()
        #expect(!sandbox.whitelistExists)

        try await sandbox.manager.withProtectedPaths(["/tmp/a"]) {
            #expect(sandbox.whitelistExists, "must exist while protecting")
        }

        #expect(!sandbox.whitelistExists, "dig must not leave config the user never had")
    }

    @Test("the file is restored when the body throws")
    func restoresOnThrow() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/keep/this\n")

        struct Boom: Error {}
        await #expect(throws: Boom.self) {
            try await sandbox.manager.withProtectedPaths(["/tmp/a"]) { throw Boom() }
        }

        #expect(sandbox.readWhitelist() == "/keep/this\n")
    }

    @Test("a failed restore after a successful body throws restoreFailed and keeps the sentinel")
    func restoreFailureIsReported() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/keep/this\n")
        let dir = sandbox.whitelist.deletingLastPathComponent().path(percentEncoded: false)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir) }

        var ran = false
        do {
            try await sandbox.manager.withProtectedPaths(["/tmp/a"]) {
                ran = true
                try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)
            }
            Issue.record("expected restoreFailed")
        } catch WhitelistManager.WhitelistError.restoreFailed {
            // expected
        }
        #expect(ran)
        #expect(sandbox.manager.hasUnrestoredSession)

        // Next launch repairs it.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
        try sandbox.manager.recover()
        #expect(sandbox.readWhitelist() == "/keep/this\n")
        #expect(!sandbox.manager.hasUnrestoredSession)
    }

    @Test("when the body throws and the restore also fails, the body's error wins and the sentinel stays")
    func bodyErrorWinsOverRestoreFailure() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/keep/this\n")
        let dir = sandbox.whitelist.deletingLastPathComponent().path(percentEncoded: false)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir) }

        struct Boom: Error {}
        await #expect(throws: Boom.self) {
            try await sandbox.manager.withProtectedPaths(["/tmp/a"]) {
                try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)
                throw Boom()
            }
        }
        #expect(sandbox.manager.hasUnrestoredSession)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
        try sandbox.manager.recover()
        #expect(sandbox.readWhitelist() == "/keep/this\n")
    }

    @Test("a new session refuses to start over an unrestored one and leaves the backup alone")
    func unrestoredSessionBlocksNewSession() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/keep/this\n")
        try simulateCrash(in: sandbox, protecting: ["/old/block"])
        let dir = sandbox.whitelist.deletingLastPathComponent().path(percentEncoded: false)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir) }
        let backupURL = sandbox.state.appending(path: "whitelist.backup")
        let backupBefore = try Data(contentsOf: backupURL)
        #expect(String(decoding: backupBefore, as: UTF8.self) == "/keep/this\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)

        var ran = false
        do {
            try await sandbox.manager.withProtectedPaths(["/tmp/a"]) { ran = true }
            Issue.record("expected unrestoredSession")
        } catch WhitelistManager.WhitelistError.unrestoredSession {
            // expected
        }
        #expect(!ran)
        #expect(try Data(contentsOf: backupURL) == backupBefore)
        #expect(sandbox.manager.hasUnrestoredSession)

        // Once repair can succeed, the next session recovers first and proceeds.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
        try await sandbox.manager.withProtectedPaths(["/tmp/a"]) {}
        #expect(sandbox.readWhitelist() == "/keep/this\n")
        #expect(!sandbox.manager.hasUnrestoredSession)
    }

    @Test("a failed removal of a file dig created is reported, not swallowed")
    func failedRemovalOfCreatedFileIsReported() async throws {
        let sandbox = try Sandbox()
        let dir = sandbox.whitelist.deletingLastPathComponent().path(percentEncoded: false)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir) }

        await #expect(throws: WhitelistManager.WhitelistError.self) {
            try await sandbox.manager.withProtectedPaths(["/tmp/a"]) {
                try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)
            }
        }
        #expect(sandbox.manager.hasUnrestoredSession)
    }

    @Test("the file is restored when the task is cancelled")
    func restoresOnCancellation() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/keep/this\n")

        let task = Task {
            try await sandbox.manager.withProtectedPaths(["/tmp/a"]) {
                try await Task.sleep(for: .seconds(30))
            }
        }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        _ = try? await task.value

        #expect(sandbox.readWhitelist() == "/keep/this\n")
    }

    // MARK: - Crash recovery

    /// Simulates dig dying mid-clean: the managed block and sentinel are on
    /// disk, and nothing ran the restore.
    @Test("a crashed run is repaired on the next launch")
    func recoversAfterCrash() async throws {
        let sandbox = try Sandbox()
        let original = "# mine\n/keep/this\n"
        try sandbox.writeWhitelist(original)

        try simulateCrash(in: sandbox, protecting: ["/tmp/a", "/tmp/b"])
        #expect(sandbox.readWhitelist() != original, "precondition: block was applied")

        let outcome = try sandbox.manager.recover()

        #expect(sandbox.readWhitelist() == original)
        if case .restored = outcome {} else {
            Issue.record("expected .restored, got \(outcome)")
        }
    }

    @Test("a crash with no prior file leaves no file behind")
    func recoversWhenFileNeverExisted() async throws {
        let sandbox = try Sandbox()
        try simulateCrash(in: sandbox, protecting: ["/tmp/a"])
        #expect(sandbox.whitelistExists)

        try sandbox.manager.recover()

        #expect(!sandbox.whitelistExists)
    }

    /// Belt and braces: even with the backup gone, the delimited markers let
    /// recovery remove dig's additions without touching the user's lines.
    @Test("recovery falls back to stripping the block when the backup is lost")
    func recoversWithoutBackup() async throws {
        let sandbox = try Sandbox()
        let original = "# mine\n/keep/this\n"
        try sandbox.writeWhitelist(original)

        try simulateCrash(in: sandbox, protecting: ["/tmp/a"])
        try FileManager.default.removeItem(at: sandbox.state.appending(path: "whitelist.backup"))

        let outcome = try sandbox.manager.recover()

        #expect(sandbox.readWhitelist() == original)
        if case .strippedManagedBlock = outcome {} else {
            Issue.record("expected .strippedManagedBlock, got \(outcome)")
        }
    }

    @Test("recovery is a no-op when nothing was interrupted")
    func recoveryNoOp() throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/keep/this\n")

        #expect(try sandbox.manager.recover() == .nothingToDo)
        #expect(sandbox.readWhitelist() == "/keep/this\n")
    }

    @Test("repeated crash-and-recover cycles do not accumulate changes")
    func repeatedCyclesAreStable() async throws {
        let sandbox = try Sandbox()
        let original = "# mine\n/keep/this\n"
        try sandbox.writeWhitelist(original)

        for _ in 0..<5 {
            try simulateCrash(in: sandbox, protecting: ["/tmp/a"])
            try sandbox.manager.recover()
            #expect(sandbox.readWhitelist() == original)
        }
    }

    // MARK: - Text composition

    @Test("composition preserves the original and de-duplicates additions")
    func composition() {
        let composed = WhitelistManager.compose(
            original: "# mine\n/keep\n",
            protecting: ["/a", "/b", "/a"]
        )

        #expect(composed.hasPrefix("# mine\n/keep\n"))
        #expect(composed.components(separatedBy: "/a\n").count - 1 == 1, "de-duplicated")
        #expect(composed.contains("/b"))
    }

    @Test("composition adds a separator when the original lacks a trailing newline")
    func compositionHandlesMissingNewline() {
        let composed = WhitelistManager.compose(original: "/keep", protecting: ["/a"])
        #expect(composed.contains("/keep\n"))
        #expect(!composed.contains("/keep#"))
    }

    @Test("stripping is the exact inverse of composing", arguments: [
        "", "/single\n", "# comment only\n", "/a\n/b\n/c\n", "no trailing newline",
    ])
    func stripInvertsCompose(original: String) {
        let composed = WhitelistManager.compose(original: original, protecting: ["/x", "/y"])
        let stripped = WhitelistManager.removingManagedBlock(from: composed)

        let normalised = original.isEmpty || original.hasSuffix("\n") ? original : original + "\n"
        #expect(stripped == normalised)
    }

    // MARK: - Helper

    /// Applies the managed block and sentinel and then walks away, which is
    /// exactly the on-disk state a crash leaves behind.
    ///
    /// Deliberately calls `begin` rather than throwing inside
    /// `withProtectedPaths`: that path restores by design, so it would prove
    /// nothing about recovery.
    private func simulateCrash(
        in sandbox: Sandbox, protecting paths: [String]
    ) throws {
        let manager = sandbox.manager
        let session = WhitelistManager.Session(
            id: UUID().uuidString,
            whitelistPath: manager.whitelistURL.path(percentEncoded: false),
            backupPath: sandbox.state.appending(path: "whitelist.backup")
                .path(percentEncoded: false),
            originalExisted: sandbox.whitelistExists,
            startedAt: Date()
        )
        try manager.begin(session: session, protecting: paths)
    }

    // MARK: - Replacement semantics

    @Test("protecting nothing leaves the whitelist untouched, and creates none")
    func emptyProtectionIsANoOp() async throws {
        let sandbox = try Sandbox()
        var sawFile = true
        try await sandbox.manager.withProtectedPaths([], baseline: ["/x"]) {
            sawFile = sandbox.whitelistExists
        }
        #expect(!sawFile, "creating a file would switch off Mole's defaults")
        #expect(!sandbox.whitelistExists)
    }

    @Test("with no file, the baseline is carried above dig's block, then removed")
    func baselineWrittenWhenNoFileExisted() async throws {
        let sandbox = try Sandbox()
        var during = ""
        try await sandbox.manager.withProtectedPaths(
            ["/p/Keep"], baseline: ["~/Library/Caches/ms-playwright*", "FINDER_METADATA"]
        ) {
            during = sandbox.readWhitelist() ?? ""
        }
        #expect(during.contains("~/Library/Caches/ms-playwright*\nFINDER_METADATA\n"))
        #expect(during.contains("/p/Keep"))
        #expect(!sandbox.whitelistExists)
    }

    @Test("an existing file is the effective set, so the baseline is ignored")
    func baselineIgnoredWhenFileExists() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/mine\n")
        var during = ""
        try await sandbox.manager.withProtectedPaths(["/p/Keep"], baseline: ["/defaults"]) {
            during = sandbox.readWhitelist() ?? ""
        }
        #expect(!during.contains("/defaults"))
        #expect(sandbox.readWhitelist() == "/mine\n")
    }

    @Test("a missing backup never becomes an empty file over the user's own")
    func missingBackupStripsInsteadOfBlanking() throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/mine\n")
        let session = WhitelistManager.Session(
            id: "s", whitelistPath: sandbox.whitelist.path(percentEncoded: false),
            backupPath: "", originalExisted: true, startedAt: Date()
        )
        try sandbox.manager.begin(session: session, protecting: ["/p/Keep"])
        try FileManager.default.removeItem(at: sandbox.state.appending(path: "whitelist.backup"))

        try sandbox.manager.recover()
        #expect(sandbox.readWhitelist() == "/mine\n")
    }

    // MARK: - Files dig cannot read as text

    @Test("a whitelist that isn't UTF-8 keeps every byte, during and after")
    func nonUTF8IsPreserved() async throws {
        let sandbox = try Sandbox()
        var bytes = Data("~/Library/Caches/Keep\n/Users/x/Caf".utf8)
        bytes.append(0xE9)
        bytes.append(contentsOf: Array("\n".utf8))
        try FileManager.default.createDirectory(at: sandbox.whitelist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: sandbox.whitelist)

        var during = Data()
        try await sandbox.manager.withProtectedPaths(["/p/Keep"]) {
            during = (try? Data(contentsOf: sandbox.whitelist)) ?? Data()
        }
        #expect(during.starts(with: bytes), "the user's own protections must stay in force while Mole cleans")
        #expect(try Data(contentsOf: sandbox.whitelist) == bytes)
    }

    @Test("an existing whitelist dig cannot read stops the clean and is left alone")
    func unreadableRefuses() async throws {
        let sandbox = try Sandbox()
        try sandbox.writeWhitelist("/mine\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sandbox.whitelist.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sandbox.whitelist.path(percentEncoded: false)) }

        var ran = false
        await #expect(throws: (any Error).self) {
            try await sandbox.manager.withProtectedPaths(["/p/Keep"]) { ran = true }
        }
        #expect(!ran, "cleaning without the user's protections must not start")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sandbox.whitelist.path(percentEncoded: false))
        #expect(sandbox.readWhitelist() == "/mine\n")
    }

    @Test("a symlinked whitelist stays a symlink, and its target comes back intact")
    func symlinkSurvives() async throws {
        let sandbox = try Sandbox()
        let target = sandbox.home.appending(path: "dotfiles-whitelist")
        try "/mine\n".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: sandbox.whitelist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: sandbox.whitelist, withDestinationURL: target)

        var during = ""
        try await sandbox.manager.withProtectedPaths(["/p/Keep"]) {
            during = sandbox.readWhitelist() ?? ""
        }
        #expect(during.contains("/p/Keep"), "Mole reads through the link, so the block must land in the target")
        let type = try FileManager.default.attributesOfItem(atPath: sandbox.whitelist.path(percentEncoded: false))[.type] as? FileAttributeType
        #expect(type == .typeSymbolicLink)
        #expect(try String(contentsOf: target, encoding: .utf8) == "/mine\n")
    }
}

