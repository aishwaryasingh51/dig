import Foundation
import Testing
@testable import DigKit

/// dig uninstalls in-app by running Mole's own `batch_uninstall_applications`
/// through the bridge, with only the terminal prompt replaced. These tests
/// uninstall a throwaway app from a sandboxed `HOME` (`~/Applications`), with
/// Mole's test-only Trash override, so nothing real is touched — Mole still
/// scans the real `/Applications` read-only to build its inventory (~10 s).
///
/// DIG_LIVE_CLEAN_TESTS=1 swift test --filter UninstallLiveTests
@Suite(
    "Uninstall, live",
    .serialized,
    .enabled(if: MoleLocator().locate() != nil
             && ProcessInfo.processInfo.environment["DIG_LIVE_CLEAN_TESTS"] == "1")
)
struct UninstallLiveTests {

    private struct Sandbox {
        let root: URL
        let home: URL
        let trash: URL
        let app: URL
        let cache: URL
        let support: URL
        let preferences: URL
        let uninstaller: AppUninstaller

        var appPath: String { app.path(percentEncoded: false) }

        init() throws {
            let source = try #require(MoleLocator().locate())
            // realpath: Mole reports physical paths (/private/var/…).
            let base = URL(filePath: try #require(realpath(FileManager.default.temporaryDirectory.path, nil)
                .map { String(cString: $0) }))
            root = base.appending(path: "dig-uninstall-\(UUID().uuidString)")
            home = root.appending(path: "home")
            trash = root.appending(path: "Trash")
            let id = "com.dig.probe\(Int.random(in: 1000...9999))"
            app = home.appending(path: "Applications/DigProbe.app")
            cache = home.appending(path: "Library/Caches/\(id)")
            support = home.appending(path: "Library/Application Support/DigProbe")
            preferences = home.appending(path: "Library/Preferences/\(id).plist")

            let fm = FileManager.default
            for dir in [app.appending(path: "Contents/MacOS"), cache, support, preferences.deletingLastPathComponent(), trash] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let info: [String: Any] = [
                "CFBundleIdentifier": id, "CFBundleName": "DigProbe",
                "CFBundleExecutable": "DigProbe", "CFBundlePackageType": "APPL",
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: app.appending(path: "Contents/Info.plist"))
            try Data("#!/bin/sh\n".utf8).write(to: app.appending(path: "Contents/MacOS/DigProbe"))
            try Data(repeating: 1, count: 4_096).write(to: cache.appending(path: "c"))
            try Data(repeating: 2, count: 4_096).write(to: support.appending(path: "d"))
            try Data("<plist/>".utf8).write(to: preferences)

            uninstaller = AppUninstaller(scanner: MoleScanner(
                executable: source.executable,
                home: home,
                environment: ["MOLE_TEST_MODE": "1", "MOLE_TEST_TRASH_DIR": trash.path(percentEncoded: false)]
            ))
        }

        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

        var trashed: [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: trash.path(percentEncoded: false))) ?? []
        }
    }

    @Test("the plan is Mole's: app, disposable leftovers, personal data kept by default")
    func planMatchesMole() async throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }

        let plan = try await box.uninstaller.plan(for: box.appPath)

        #expect(plan.canUninstall)
        #expect(plan.appName == "DigProbe")
        #expect(plan.leftovers.map(\.path).contains(box.cache.path(percentEncoded: false)))
        #expect(Set(plan.personalData.map(\.path)).isSuperset(of: [
            box.support.path(percentEncoded: false), box.preferences.path(percentEncoded: false),
        ]))
        #expect(!plan.needsAdmin)
        // A plan removes nothing.
        #expect(box.exists(box.app) && box.exists(box.cache))
    }

    @Test("uninstalling moves the app, its leftovers and only the chosen data to the Trash")
    func uninstallIsRecoverableAndSelective() async throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }

        let plan = try await box.uninstaller.plan(for: box.appPath)
        let outcome = try await box.uninstaller.uninstall(plan, removingData: [box.support.path(percentEncoded: false)])

        #expect(outcome.succeeded, "Mole reported: \(outcome.failures)")
        #expect(!box.exists(box.app))
        #expect(!box.exists(box.cache))
        #expect(!box.exists(box.support))
        #expect(box.exists(box.preferences), "personal data the person did not choose was removed")
        // Arrived in the Trash, not merely gone — `rm -rf` also satisfies "gone".
        #expect(box.trashed.contains { $0.hasPrefix("DigProbe.app") })
        #expect(box.trashed.contains { $0.hasPrefix("DigProbe") && !$0.hasPrefix("DigProbe.app") })
    }

    /// Exit 10 is "Mole ran and a removal failed". The Trash is made unwritable
    /// after the review, so moving the app there fails inside Mole's own
    /// removal step; dig must report the failure, not "done" and not a bare
    /// error, and the app must still be on disk.
    @Test("a removal step that fails is reported per app, and nothing is claimed removed")
    func partialFailureIsReported() async throws {
        let box = try Sandbox()
        defer {
            // Let the sandbox be deleted again.
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: box.trash.path(percentEncoded: false))
            try? FileManager.default.removeItem(at: box.root)
        }

        let plan = try await box.uninstaller.plan(for: box.appPath)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: box.trash.path(percentEncoded: false))

        let outcome = try await box.uninstaller.uninstall(plan, removingData: [])

        #expect(!outcome.succeeded)
        #expect(!outcome.failures.isEmpty, "exit 10 produced no failure record")
        #expect(!outcome.removed.contains { $0.contains("DigProbe") }, "claimed removed: \(outcome.removed)")
        #expect(box.exists(box.app), "the app disappeared although its removal failed")
    }

    @Test("a plan that no longer matches what is on disk is refused")
    func stalePlanRefused() async throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }

        let plan = try await box.uninstaller.plan(for: box.appPath)
        // A new leftover appears after the review.
        let late = box.home.appending(path: "Library/Logs/DigProbe")
        try FileManager.default.createDirectory(at: late, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: late.appending(path: "log"))

        await #expect(throws: AppUninstaller.UninstallError.self) {
            try await box.uninstaller.uninstall(plan, removingData: [])
        }
        #expect(box.exists(box.app), "removed despite a changed plan")
    }

    @Test("data Mole did not offer cannot be slipped into the removal")
    func onlyOfferedDataRemovable() async throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let bystander = box.home.appending(path: "Documents/keep.txt")
        try FileManager.default.createDirectory(at: bystander.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: bystander)

        var plan = try await box.uninstaller.plan(for: box.appPath)
        plan.personalData.append(.init(path: bystander.path(percentEncoded: false), bytes: 4))
        _ = try await box.uninstaller.uninstall(plan, removingData: [bystander.path(percentEncoded: false)])

        #expect(box.exists(bystander))
    }
}
