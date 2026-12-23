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
}

public enum UserFacingText {
    static let replacement = "the cleanup engine"

    private static let installCommands = ["brew install ", "brew reinstall ", "brew upgrade ", "brew uninstall "]

    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![/\w.~-])(?:mole|mo(?= ))(?![/\w-]|\.\w)"#,
        options: [.caseInsensitive]
    )

    public static func sanitise(_ text: String) -> String {
        let ns = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            let before = ns.substring(to: match.range.location)
            if installCommands.contains(where: { before.hasSuffix($0) }) { continue }
            let atSentenceStart = before.trimmingCharacters(in: .whitespaces).isEmpty
                || before.trimmingCharacters(in: .whitespaces).hasSuffix(".")
               
            let word = atSentenceStart ? "The cleanup engine" : replacement
            guard let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: word)
        }
        return result
    }
}
