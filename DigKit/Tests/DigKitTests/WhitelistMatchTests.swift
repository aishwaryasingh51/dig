import Foundation
import Testing
@testable import DigKit

/// dig shows which rows a deselection actually keeps. That must be what Mole's
/// `is_path_whitelisted` does — including the two rules that surprise: a kept
/// directory keeps everything under it, and a kept path keeps every ancestor
/// of it. Each case is checked against Mole's own function, not just asserted.
@Suite("WhitelistMatch", .enabled(if: MoleLocator().locate() != nil))
struct WhitelistMatchTests {

    static let cases: [(pattern: String, target: String)] = [
        ("/u/Caches/Foo", "/u/Caches/Foo"),          // exact
        ("/u/Caches/Foo/", "/u/Caches/Foo"),         // trailing slash
        ("/u/Caches/Foo", "/u/Caches/Foo/sub"),      // descendant of a plain path
        ("/u/Caches/Foo/sub", "/u/Caches/Foo"),      // ancestor of a kept path
        ("/u/Caches/Foo", "/u/Caches/FooBar"),       // sibling prefix — not kept
        ("/u/Caches/Foo*", "/u/Caches/FooBar"),      // glob
        ("/u/Caches/Foo*", "/u/Caches/Foo/sub"),     // glob, '*' crosses '/'
        ("/u/Caches/F?o", "/u/Caches/Fxo/sub"),      // glob: no descendant rule
        ("/u/Caches/[ab]x", "/u/Caches/[ab]x"),      // brackets: exact still wins
        ("/u/Caches/[ab]x", "/u/Caches/ax"),         // …and also match as a glob
        ("/u/Caches/A", "/u/Caches/B"),
    ]

    @Test("matches Mole's own is_path_whitelisted", arguments: cases)
    func agreesWithMole(_ c: (pattern: String, target: String)) async throws {
        let mole = try await moleSays(pattern: c.pattern, target: c.target)
        #expect(WhitelistMatch.protects(c.pattern, c.target) == mole,
                "\(c.pattern) vs \(c.target): Mole says \(mole)")
    }

    @Test("patterns Mole would ignore are recognised")
    func rejected() {
        #expect(WhitelistMatch.rejectionReason("/u/a..b") != nil)
        #expect(WhitelistMatch.rejectionReason("/u//a") != nil)
        #expect(WhitelistMatch.rejectionReason("/u/a\tb") != nil)
        #expect(WhitelistMatch.rejectionReason("relative") != nil)
        #expect(WhitelistMatch.rejectionReason("/System/x") != nil)
        #expect(WhitelistMatch.rejectionReason("/u/Library/Caches/ok") == nil)
    }

    private func moleSays(pattern: String, target: String) async throws -> Bool {
        let scanner = MoleScanner(executable: try #require(MoleLocator().locate()).executable)
        let libexec = try #require(scanner.locateLibexec())
        let script = """
        source "$1/lib/core/common.sh" >/dev/null 2>&1
        WHITELIST_PATTERNS=("$2")
        is_path_whitelisted "$3" && echo yes || echo no
        """
        let out = try await MoleProcess.run(MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: ["-c", script, "bash", libexec.path(percentEncoded: false), pattern, target]
        ))
        return out.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines) == "yes"
    }
}
