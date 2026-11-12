import Foundation
import Testing
@testable import DigKit

/// Some Mole commands insist on a person at a real terminal — `uninstall`
/// refuses to confirm without one, by design, and `sudo` steps need a TTY for
/// the password. dig hands those off as a `.command` script Terminal runs. The
/// script must run *exactly* the command shown, whatever the arguments hold.
@Suite("TerminalHandoff")
struct TerminalHandoffTests {

    @Test("arguments survive quoting intact, whatever they contain")
    func quotingIsExact() async throws {
        let nasty = ["it's", "a b", "$HOME", "`x`", "\"q\"", "semi;colon", "new\nline", ""]
        let script = TerminalHandoff.script(
            executable: URL(filePath: "/usr/bin/printf"),
            arguments: ["%s|"] + nasty,
            title: "test",
            pauseAtEnd: false
        )
        let url = FileManager.default.temporaryDirectory.appending(path: "dig-handoff-\(UUID().uuidString).command")
        try Data(script.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let out = try await MoleProcess.run(MoleInvocation(
            executable: URL(filePath: "/bin/bash"), arguments: [url.path(percentEncoded: false)]
        ))
        #expect(out.stdoutText.hasSuffix(nasty.map { $0 + "|" }.joined()))
    }

    @Test("the shown command line matches what runs")
    func displayLine() {
        let line = TerminalHandoff.displayLine(
            executable: URL(filePath: "/opt/homebrew/bin/mo"), arguments: ["uninstall", "My App"]
        )
        #expect(line == "mo uninstall 'My App'")
    }
}
