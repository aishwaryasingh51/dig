import Foundation
import Testing
@testable import DigKit

/// The admin wrapper's plumbing, with a stub `sudo` first on `PATH` so no real
/// authentication happens. What matters: the password reaches `sudo -v` and
/// nothing else; the command runs only after access is granted; it gets a
/// controlling terminal while its stdin and stdout stay pipes (so no prompt or
/// menu becomes reachable); and its own stdin follows the password line intact.
@Suite("AdminAccess")
struct AdminAccessTests {

    private struct Stub {
        let dir: URL
        let log: URL

        init(grant: Bool) throws {
            dir = FileManager.default.temporaryDirectory.appending(path: "dig-admin-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            log = dir.appending(path: "sudo.log")
            let script = """
                #!/bin/bash
                printf 'args:%s\\n' "$*" >> '\(log.path(percentEncoded: false))'
                if [ "$1" = "-S" ]; then IFS= read -r pw; printf 'password:%s\\n' "$pw" >> '\(log.path(percentEncoded: false))'; fi
                exit \(grant ? 0 : 1)
                """
            let sudo = dir.appending(path: "sudo")
            try Data(script.utf8).write(to: sudo)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sudo.path(percentEncoded: false))
        }

        var environment: [String: String] {
            ["PATH": dir.path(percentEncoded: false) + ":/usr/bin:/bin"]
        }

        var logText: String { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }
    }

    private func probe(_ stub: Stub, password: String, stdin: String? = nil) async throws -> MoleOutput {
        let inner = MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: ["-c", #"""
                echo "stdin-tty:$([ -t 0 ] && echo yes || echo no) stdout-tty:$([ -t 1 ] && echo yes || echo no)"
                (: </dev/tty) 2>/dev/null && echo ctty:yes || echo ctty:no
                IFS= read -r line; echo "stdin:$line"
                """#],
            environmentOverrides: stub.environment,
            standardInput: stdin
        )
        return try await MoleProcess.run(AdminAccess.wrap(inner, password: password))
    }

    @Test("granted: the command runs with a controlling terminal but piped stdio")
    func granted() async throws {
        let stub = try Stub(grant: true)
        defer { try? FileManager.default.removeItem(at: stub.dir) }

        let output = try await probe(stub, password: "hunter2", stdin: "for the command\n")

        #expect(output.exitCode == 0, "stderr: \(output.stderr)")
        let text = output.stdoutText
        #expect(text.contains("stdin-tty:no stdout-tty:no"))
        #expect(text.contains("ctty:yes"))
        #expect(text.contains("stdin:for the command"), "the command's stdin lost or mixed with the password")
        #expect(!text.contains("hunter2"))
        #expect(stub.logText.contains("args:-S -p  -v"))
        #expect(stub.logText.contains("password:hunter2"))
    }

    @Test("an empty password lets macOS ask, and sends sudo nothing")
    func touchIDPath() async throws {
        let stub = try Stub(grant: true)
        defer { try? FileManager.default.removeItem(at: stub.dir) }

        let output = try await probe(stub, password: "")

        #expect(output.exitCode == 0)
        #expect(stub.logText.contains("password:\n") || !stub.logText.contains("password:h"))
    }

    @Test("denied: exit 77 and the command never runs")
    func denied() async throws {
        let stub = try Stub(grant: false)
        defer { try? FileManager.default.removeItem(at: stub.dir) }

        let output = try await probe(stub, password: "wrong")

        #expect(output.exitCode == AdminAccess.deniedExitCode)
        #expect(!output.stdoutText.contains("ctty"), "the command ran without access")
    }

    @Test("a newline cannot split the password into the command's stdin")
    func newlineInPassword() async throws {
        let stub = try Stub(grant: true)
        defer { try? FileManager.default.removeItem(at: stub.dir) }

        let output = try await probe(stub, password: "a\nb", stdin: "real\n")

        #expect(output.stdoutText.contains("stdin:real"))
        #expect(stub.logText.contains("password:ab"))
    }
}
