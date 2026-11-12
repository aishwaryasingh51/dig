import Foundation
import Testing
@testable import DigKit

/// Exercises the real `mo` binary. These prove the things fixtures cannot:
/// that piping stdout really does select JSON, that `--watch` really streams,
/// and that cancelling a task really kills the child process.
///
/// Every test here is read-only. Nothing deletes, uninstalls or escalates.
/// The suite skips itself when no CLI is installed.
@Suite("Live CLI", .enabled(if: MoleLocator().locate() != nil))
struct LiveCLITests {

    private var client: MoleClient {
        get throws {
            let source = try #require(MoleLocator().locate(), "no mo on PATH")
            return MoleClient(executable: source.executable)
        }
    }

    @Test("reports a version")
    func version() async throws {
        let version = try await client.version()
        #expect(!version.isEmpty)
        // Loose on purpose: dig auto-updates the CLI, so pin the shape, not
        // the number.
        #expect(version.first?.isNumber == true)
    }

    /// The central assumption of the whole design.
    @Test("piping stdout selects JSON with no --json flag")
    func statusAutoDetectsJSON() async throws {
        let status = try await client.status()

        #expect(!status.host.isEmpty)
        #expect(status.cpu.coreCount > 0)
        #expect(status.memory.total > 0)
        #expect(!status.disks.isEmpty)
        #expect(status.healthScore >= 0)
    }

    @Test("watch mode streams successive samples as NDJSON")
    func statusStreams() async throws {
        let watch = try client.statusWatch(interval: .seconds(1))
        defer { watch.stop() }
        var samples: [SystemStatus] = []

        for try await sample in watch.stream {
            samples.append(sample)
            if samples.count == 3 { break }
        }

        #expect(samples.count == 3)
        #expect(samples.allSatisfy { $0.cpu.coreCount > 0 })
        // Distinct timestamps prove these are genuinely separate samples rather
        // than one object read three times.
        #expect(Set(samples.map(\.collectedAt)).count == 3)
    }

    /// Tracks the specific child pid rather than counting `status-go` processes
    /// globally — tests run concurrently, so a global count is measuring the
    /// rest of the suite as much as this one.
    @Test("stopping the watch terminates the child process")
    func stoppingWatchKillsChild() async throws {
        let source = try #require(MoleLocator().locate())
        let pidBox = PIDBox()

        let watch = MoleStream.lines(
            MoleInvocation(
                executable: source.executable,
                arguments: ["status", "--watch", "--interval", "1s"]
            ),
            processDidStart: { pidBox.value = $0 }
        )
        for try await _ in watch.stream { break }
        let pid = try #require(pidBox.value, "child never launched")

        watch.stop()
        try await waitForExit(pid)
        #expect(!isAlive(pid), "watch process outlived stop()")
    }

    /// The regression this API exists to prevent: breaking out of the loop while
    /// something still holds the stream leaves `onTermination` unfired, so the
    /// process survives until the watch is released.
    @Test("releasing the watch terminates the child even if the loop just broke")
    func releasingWatchKillsChild() async throws {
        let source = try #require(MoleLocator().locate())
        let pidBox = PIDBox()

        do {
            let watch = MoleStream.lines(
                MoleInvocation(
                    executable: source.executable,
                    arguments: ["status", "--watch", "--interval", "1s"]
                ),
                processDidStart: { pidBox.value = $0 }
            )
            for try await _ in watch.stream { break }
        }   // watch deinits here

        let pid = try #require(pidBox.value, "child never launched")
        try await waitForExit(pid)
        #expect(!isAlive(pid), "watch process outlived its owner")
    }

    @Test("analyze returns one directory level")
    func analyze() async throws {
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "dig-analyze-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let payload = Data(repeating: 0x41, count: 40_000)
        try payload.write(to: temp.appending(path: "block.bin"))
        try FileManager.default.createDirectory(
            at: temp.appending(path: "nested"), withIntermediateDirectories: true
        )

        let result = try await client.analyze(temp as URL?)

        #expect(result.totalSize > 0)
        #expect(result.entries.contains { $0.name == "block.bin" })
        #expect(result.entries.contains { $0.name == "nested" && $0.isDir })
    }

    @Test("app inventory decodes as JSON when piped")
    func appInventory() async throws {
        let apps = try await client.appInventory()
        // A Mac with zero apps is possible in CI; assert shape, not count.
        #expect(apps.allSatisfy { !$0.name.isEmpty })
        #expect(apps.allSatisfy { !$0.uninstallName.isEmpty })
    }

    @Test("history decodes")
    func history() async throws {
        let log = try await client.history()
        #expect(!log.logs.operations.isEmpty)
    }

    /// Mole 1.71 ends a non-interactive dry run with exit 4 ("the list above
    /// is the plan"), which dig used to report as a failure.
    @Test("uninstall preview succeeds and changes nothing")
    func uninstallPreview() async throws {
        // Sandbox HOME: Mole logs every dry run to ~/Library/Logs/mole, and a
        // test must not fill the user's History. Apps still come from
        // /Applications.
        let home = FileManager.default.temporaryDirectory.appending(path: "dig-un-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let client = MoleClient(executable: try #require(MoleLocator().locate()).executable, home: home)
        let apps = try await client.appInventory()
        let app = try #require(apps.first { !$0.isHomebrew } ?? apps.first)

        let preview = try await client.uninstallPreview(app)
        #expect(preview.contains("Files to be removed") || preview.contains("DRY RUN"))
        #expect(FileManager.default.fileExists(atPath: app.path), "a preview removed the app")
    }

    @Test("the uninstall handed to Terminal is exactly Mole's command")
    func uninstallArguments() {
        var app = AppInventoryItem()
        app.name = "Local Send"; app.uninstallName = "localsend"
        #expect(MoleClient.uninstallArguments(app) == ["uninstall", "localsend"])
        #expect(MoleClient.uninstallArguments(app, permanent: true) == ["uninstall", "localsend", "--permanent"])
        #expect(MoleClient.uninstallArguments(app, withData: true) == ["uninstall", "localsend", "--with-data"])
        app.uninstallName = ""
        #expect(MoleClient.uninstallArguments(app) == ["uninstall", "Local Send"])
    }

    @Test("an external clean names the volume without a trailing slash")
    func externalCleanArguments() {
        #expect(MoleClient.cleanArguments() == ["clean"])
        #expect(MoleClient.cleanArguments(externalVolume: URL(filePath: "/Volumes/Drive", directoryHint: .isDirectory))
                == ["clean", "--external", "/Volumes/Drive"])
    }

    // "a cancelled run does not leak a process" lived here and asserted
    // `#expect(Bool(true))`, so it could not fail. ProcessTreeTests replaces it
    // with a grandchild that must actually die.

    /// `kill(pid, 0)` probes for existence without signalling. ESRCH means gone.
    ///
    /// A terminated-but-unreaped child would still answer here, so this is only
    /// meaningful for a process Foundation has already waited on — which it has,
    /// via the stream's termination handler.
    private func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0
    }

    private func waitForExit(_ pid: Int32, timeout: Duration = .seconds(3)) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while isAlive(pid), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

/// Carries the child pid out of the stream's launch callback.
private final class PIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int32?
    var value: Int32? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
