import Foundation
import Testing
@testable import DigKit

@Suite("Process robustness")
struct ProcessRobustnessTests {

    /// A remove batch of ~1,500 paths is well past the 64 KB pipe buffer. With
    /// stdin written before output was drained, `cat` blocked on a full stdout
    /// while dig blocked writing, and neither ever finished.
    @Test("a large stdin payload through cat finishes and comes back intact")
    func largeStdinDoesNotDeadlock() async throws {
        let line = String(repeating: "x", count: 99) + "\n"
        let payload = String(repeating: line, count: 20_000) // ~2 MB
        let output = try await withThrowingTaskGroup(of: MoleOutput?.self) { group in
            group.addTask {
                try await MoleProcess.run(MoleInvocation(
                    executable: URL(filePath: "/bin/cat"), arguments: [], standardInput: payload))
            }
            group.addTask {
                try await Task.sleep(for: .seconds(30))
                return nil
            }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
        let result = try #require(output, "cat did not finish: stdin write deadlocked")
        #expect(result.stdout.count == payload.utf8.count)
    }

    /// Cancelling the consumer must not return until the child is really gone,
    /// or the whitelist could be restored while `mo clean` is still deleting.
    @Test("cancelling a stream's consumer waits for the process to exit")
    func cancelWaitsForExit() async throws {
        let pidFile = FileManager.default.temporaryDirectory.appending(path: "dig-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let watch = MoleStream.lines(MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: ["-c", "echo $$ > '\(pidFile.path(percentEncoded: false))'; echo started; sleep 60"]
        ))
        let consumer = Task {
            for try await _ in watch.stream {}
        }
        var pid: Int32 = 0
        for _ in 0..<100 {
            if let text = try? String(contentsOf: pidFile, encoding: .utf8),
               let value = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) { pid = value; break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(pid != 0, "child never started")
        consumer.cancel()
        _ = try? await consumer.value
        // The moment the consumer returns, the child must already be gone.
        #expect(kill(pid, 0) != 0, "process \(pid) still alive after the consumer returned")
    }

    @Test("stopAndWait escalates to SIGKILL when SIGTERM is ignored")
    func stopAndWaitEscalates() async throws {
        let watch = MoleStream.lines(MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: ["-c", "trap '' TERM; echo ready; while true; do sleep 1; done"]
        ))
        var iterator = watch.stream.makeAsyncIterator()
        #expect(try await iterator.next() == "ready")
        let started = ContinuousClock.now
        await watch.stopAndWait()
        #expect(ContinuousClock.now - started < .seconds(10))
    }
}
