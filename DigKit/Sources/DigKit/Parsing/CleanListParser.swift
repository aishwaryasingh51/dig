import Foundation

/// Parses `~/.config/mole/clean-list.txt`, written by `mo clean --dry-run`.
///
/// Grammar, as emitted by Mole 1.48:
/// ```
/// # Mole Cleanup Preview - 2026-08-05 00:56:27
/// #  (further comment lines)
///
/// === User essentials ===
/// /Users/me/Library/Caches/Dia  # 103.4MB
/// /Users/me/Library/Logs/mole                 <- size annotation may be absent
/// ,  # 0B                                     <- tail of a path with a newline
/// ```
///
/// ## Why unparseable lines are dropped rather than repaired
///
/// dig never deletes anything from this list. It parses the preview so the user
/// can *deselect* entries, and deselected paths are written to Mole's whitelist,
/// which only ever **protects** paths from the subsequent `mo clean`.
///
/// So the failure direction is safe by construction: a candidate dig fails to
/// parse simply never reaches the UI, never gets deselected, and is cleaned
/// exactly as plain `mo clean` would have cleaned it. A mangled path can cause
/// under-protection of something the user never saw, never over-deletion of
/// something they meant to keep. Reassembling a guessed path would be strictly
/// worse — a wrong guess written into the whitelist could protect an unrelated
/// subtree.
///
/// `malformedLines` is surfaced so the UI can tell the user their preview was
/// incomplete rather than silently under-reporting.
public enum CleanListParser {
    /// Separator between a path and its size annotation: two spaces, then `#`.
    /// Matched from the end, because paths may themselves contain `#`.
    private static let sizeSeparator = "  # "

    public static func parse(_ text: String) -> CleanList {
        var generatedAt: String?
        var categories: [CleanList.Category] = []
        var malformed: [String] = []

        var currentName: String?
        var currentCandidates: [CleanCandidate] = []

        func closeCategory() {
            // Candidates can appear before any `=== header ===` — the CLI has no
            // guarantee it emits one first. Keep them under a fallback name
            // rather than discarding them, so they still reach the review UI and
            // remain deselectable.
            guard currentName != nil || !currentCandidates.isEmpty else { return }
            categories.append(
                .init(name: currentName ?? "Uncategorised", candidates: currentCandidates)
            )
            currentName = nil
            currentCandidates = []
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("#") {
                if generatedAt == nil, let r = trimmed.range(of: "Preview - ") {
                    generatedAt = String(trimmed[r.upperBound...])
                }
                continue
            }

            if trimmed.hasPrefix("===") && trimmed.hasSuffix("===") {
                closeCategory()
                currentName = trimmed
                    .trimmingCharacters(in: CharacterSet(charactersIn: "= "))
                continue
            }

            // Only absolute paths are candidates. Anything else is the tail of a
            // multi-line path, or output dig does not understand.
            guard line.hasPrefix("/") else {
                malformed.append(line)
                continue
            }

            let (path, sizeText) = splitSize(line)
            guard !path.isEmpty else {
                malformed.append(line)
                continue
            }
            currentCandidates.append(
                .init(path: path, category: currentName ?? "Uncategorised", sizeText: sizeText)
            )
        }
        closeCategory()

        return CleanList(
            generatedAt: generatedAt,
            categories: categories,
            malformedLines: malformed
        )
    }

    /// Splits a candidate line into its path and optional size annotation,
    /// searching backwards so a `#` inside the path itself is preserved.
    private static func splitSize(_ line: String) -> (path: String, size: String?) {
        guard let sep = line.range(of: sizeSeparator, options: .backwards) else {
            return (line.trimmingCharacters(in: .whitespaces), nil)
        }
        let path = String(line[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
        let size = String(line[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
        return (path, size.isEmpty ? nil : size)
    }
}
