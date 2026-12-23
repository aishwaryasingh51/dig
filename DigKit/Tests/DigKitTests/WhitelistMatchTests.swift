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
        ("/u/Caches/F?o", "/u/Caches/Fxo/sub"),      // glob: keeps what is under a match (1.78)
        ("/u/Caches/F?o", "/u/Caches/Fxoo"),         // glob: ? is one character
        ("/u/Caches/F?o", "/u/Caches"),              // glob: ancestor kept
        ("/u/Caches/foo", "/u/Caches/FOO"),          // case-insensitive, plain
        ("/u/Caches/Foo*", "/u/caches/fooBar"),      // case-insensitive, trailing *
        ("/u/Caches/F?o", "/U/CACHES/fxo/sub"),      // case-insensitive, glob
        ("/u/Caches/[A]x", "/u/caches/Ax"),          // brackets: plain folders fold
        ("/u/Caches/[A]x", "/u/Caches/ax"),          // brackets: bracketed folder is exact
        ("/u/*/Foo", "/u/a/Foo/x"),                  // mid-path *
        ("/u/*/Foo", "/u/a/b/Foo"),                  // * never crosses /
        ("/u/*/Foo", "/u/a"),                        // ancestor of a glob
        ("/u/**/Foo", "/u/a/b/c/Foo/x"),             // ** spans folders
        ("/u/**/Foo", "/u/Foo"),                     // ** spans zero folders
        ("/u/**/Foo", "/u/a/b/Bar"),                 // ** with no match
        ("/u/Caches/Foo\\*", "/u/Caches/Foo*/x"),     // escaped star
        ("/u/Caches/Foo\\*", "/u/Caches/FooBar"),     // escaped star is literal
        ("/u/Caches/Foo*", "/u/Caches"),             // ancestor of a trailing-* entry
        ("/u/Caches/Foo*", "/u/Caches/Fo"),          // shorter than the prefix: not kept
        ("/u/Caches/Foo/", "/u/Caches/Foo/"),        // trailing slash on both
        ("/u/Caches//Foo", "/u/Caches/Foo"),         // consecutive slashes collapse
        ("/u/Caches/A (1)*", "/u/Caches/A (1) x"),   // parentheses are literal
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

    /// Every pattern against every target in one Mole process. Any disagreement
    /// is reported with the pair, so a drift in Mole's matcher shows up here
    /// even for a combination no hand-written case covers.
    @Test("agrees with Mole across a pattern × target grid")
    func agreesAcrossGrid() async throws {
        let patterns = [
            "/u/Caches/Foo", "/u/Caches/Foo/", "/u/Caches/foo*", "/u/Caches/F?o", "/u/Caches/F?o/sub",
            "/u/Caches/[Ff]oo", "/u/Caches/[Ff]oo/Bar", "/u/*/Foo", "/u/**/Foo", "/u/**", "/u/Caches/Foo*/x",
            "/u/Caches/Foo\\*", "/u/Caches/*", "/u/*", "/u/Caches/(a)*", "/u/Caches/Foo/*/z",
        ]
        let targets = [
            "/", "/u", "/u/Caches", "/u/caches", "/u/Caches/Foo", "/u/Caches/FOO", "/u/Caches/Foo/sub",
            "/u/Caches/FooBar", "/u/Caches/Fxo", "/u/Caches/fxo/sub", "/u/Caches/Foo/Bar", "/u/Caches/foo/bar/baz",
            "/u/a/Foo", "/u/a/b/Foo", "/u/Foo", "/u/Caches/Foo*", "/u/Caches/(a)x", "/u/Caches/Foo/q/z",
        ]
        let scanner = MoleScanner(executable: try #require(MoleLocator().locate()).executable)
        let libexec = try #require(scanner.locateLibexec())
        let script = """
        source "$1/lib/core/common.sh" >/dev/null 2>&1
        shift
        n=$1; shift
        pats=("${@:1:$n}"); tgts=("${@:$((n+1))}")
        for p in "${pats[@]}"; do
          WHITELIST_PATTERNS=("$p")
          for t in "${tgts[@]}"; do
            is_path_whitelisted "$t" && echo "yes|$p|$t" || echo "no|$p|$t"
          done
        done
        """
        let out = try await MoleProcess.run(MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: ["-c", script, "bash", libexec.path(percentEncoded: false), String(patterns.count)]
                + patterns + targets
        ))
        let lines = out.stdoutText.split(separator: "\n").map(String.init)
        #expect(lines.count == patterns.count * targets.count)
        var mismatches: [String] = []
        for line in lines {
            let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { continue }
            let mole = parts[0] == "yes"
            if WhitelistMatch.protects(parts[1], parts[2]) != mole {
                mismatches.append("\(parts[1]) vs \(parts[2]): Mole says \(mole)")
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.joined(separator: "\n"))")
    }

    @Test("patterns Mole would ignore are recognised")
    func rejected() {
        #expect(WhitelistMatch.rejectionReason("/u/a..b") != nil)
        #expect(WhitelistMatch.rejectionReason("/u//a") != nil)
        #expect(WhitelistMatch.rejectionReason("/u/a\tb") != nil)
        #expect(WhitelistMatch.rejectionReason("relative") != nil)
        #expect(WhitelistMatch.rejectionReason("/System/x") != nil)
        #expect(WhitelistMatch.rejectionReason("/u/a ") != nil, "trailing space is trimmed on load")
        #expect(WhitelistMatch.rejectionReason(" /u/a") != nil, "leading space is trimmed on load")
        #expect(WhitelistMatch.rejectionReason("/u/$HOME/a") != nil, "$HOME is substituted anywhere")
        #expect(WhitelistMatch.rejectionReason("/u/${HOME}/a") != nil)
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
