import Foundation

/// The one place raw CLI text becomes something a person may read.
///
/// Invariant 11: the interface never names Mole. stderr and failure reasons
/// come straight from the CLI, so they pass through here on their way to the
/// UI. A standalone "Mole" (any case) or a bare `mo ` command becomes "the
/// cleanup engine". Paths (`/…/mole/…`, `mole-bridge.sh`) and the install
/// instructions (`brew install mole`) are left alone — the latter is the one
/// place the name is allowed.
public extension String {
    var userFacing: String { UserFacingText.sanitise(self) }

    /// Ends with one full stop, so text joined after it reads correctly.
    var asSentence: String {
        guard let last, !".!?…".contains(last) else { return self }
        return self + "."
    }
}

public enum UserFacingText {
    static let replacement = "the cleanup engine"

    private static let installCommands = ["brew install ", "brew reinstall ", "brew upgrade ", "brew uninstall "]

    /// The name itself, any case. Not part of a path, file name or longer word.
    private static let name = try! NSRegularExpression(
        pattern: #"(?<![/\w.~-])mole(?![/\w-]|\.\w)"#,
        options: [.caseInsensitive]
    )

    /// The command, lowercase only (so "Mo Salah" and "Mo, come here" survive),
    /// and only as a command token: at the start of a line or after whitespace,
    /// a quote, a backtick or "(", and then either `mo:`, `mo` followed by a
    /// known subcommand, or a quoted/parenthesised bare `mo`.
    private static let command = try! NSRegularExpression(
        pattern: #"(?:(?<=^)|(?<=[\s"'`(“‘]))mo(?=: |:$|\s+(?:clean|purge|installer|uninstall|optimize|analyze|status|update|remove|touchid|slim|completion|whitelist|history|version)\b)|(?<=[("'`“‘])mo(?=[)"'`”’])|(?<=not found: )mo\b"#,
        options: [.anchorsMatchLines]
    )

    /// Mole's environment variable names.
    private static let variable = try! NSRegularExpression(
        pattern: #"(?<![/\w.~-])MOLE_[A-Z0-9_]+"#
    )

    public static func sanitise(_ text: String) -> String {
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)
        var found: [(range: NSRange, word: String, capital: String)] = []
        for match in name.matches(in: text, range: whole) + command.matches(in: text, range: whole) {
            found.append((match.range, replacement, "The cleanup engine"))
        }
        for match in variable.matches(in: text, range: whole) {
            found.append((match.range, "an internal setting", "An internal setting"))
        }
        guard !found.isEmpty else { return text }
        var result = text
        for item in found.sorted(by: { $0.range.location > $1.range.location }) {
            let before = ns.substring(to: item.range.location)
            if installCommands.contains(where: { before.hasSuffix($0) }) { continue }
            let trimmed = before.trimmingCharacters(in: .whitespaces)
            let atSentenceStart = trimmed.isEmpty || trimmed.hasSuffix(".")
            guard let range = Range(item.range, in: result) else { continue }
            result.replaceSubrange(range, with: atSentenceStart ? item.capital : item.word)
        }
        return result
    }
}
