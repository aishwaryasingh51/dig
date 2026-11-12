import Foundation
import Testing
@testable import DigKit

/// Mole is Bash that spawns children (`find`, `du`, Go helpers). If cancelling
/// reached only the `mo` process, those would keep running, reparented to
/// launchd — and a "cancelled" clean could keep deleting.
///
/// Verified: Foundation's `Process` starts each child as the leader of its own
/// process group, and `terminate()` signals that group, so this already holds.
/// These pin it, so a switch to a hand-rolled spawn cannot silently lose it.
@Suite("Process tree", .serialized)
struct ProcessTreeTests {

    /// A shell that records its grandchild's pid, then waits on it.
    private func invocation(pidFile: URL) -> MoleInvocation {
        MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: ["-c", "sleep 60 & echo $! > '\(pidFile.path(percentEncoded: false))'; echo started; wait"]
        )
    }

    private func pidFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "dig-tree-\(UUID().uuidString)")
    }

    private func readPid(_ url: URL) async throws -> Int32 {
        for _ in 0..<50 {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return pid }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("grandchild never started"); return 0
    }

    private func isGone(_ pid: Int32, within timeout: Duration = .seconds(3)) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if kill(pid, 0) != 0 { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        kill(pid, SIGKILL) // don't leave it behind if the test fails
        return false
    }

    @Test("cancelling a run kills the grandchild too")
    func cancelKillsGrandchild() async throws {
        let file = pidFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let invocation = invocation(pidFile: file)
        let task = Task { try await MoleProcess.run(invocation) }

        let grandchild = try await readPid(file)
        task.cancel()
        _ = try? await task.value

        #expect(try await isGone(grandchild), "grandchild \(grandchild) survived cancellation")
    }

    @Test("stopping a stream kills the grandchild too")
    func stopKillsGrandchild() async throws {
        let file = pidFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let watch = MoleStream.lines(invocation(pidFile: file))

        let grandchild = try await readPid(file)
        watch.stop()

        #expect(try await isGone(grandchild), "grandchild \(grandchild) survived stop()")
    }

    @Test("output and exit status pass through the group launcher unchanged")
    func launcherIsTransparent() async throws {
        let output = try await MoleProcess.run(MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: ["-c", "echo \"a b\" \"$0\"; echo err >&2; exit 3", "x y"]
        ))
        #expect(output.stdoutText == "a b x y\n")
        #expect(output.stderr == "err")
        #expect(output.exitCode == 3)
    }
}
