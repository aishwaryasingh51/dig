import Foundation

/// Parses `~/.config/mole/clean-list.txt`, written by `mo clean --dry-run`.
///
/// Grammar, as emitted by Mole 1.48 (1.71 extends the annotation — see
/// ``parseAnnotation(_:)``):
/// ```
/// # Mole Cleanup Preview - 2026-08-05 00:56:27
/// #  (further comment lines)
///
/// === User essentials ===
/// /Users/me/Library/Caches/Dia  # 103.4MB
/// /Users/me/Library/Logs/mole\n,  # 0B        <- one path with a newline in it,
///                                             printed as two lines; BOTH are dropped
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
    /// Only splits where a real annotation follows (see ``splitSize(_:)``).
    private static let sizeSeparator = "  # "

    public static func parse(_ text: String) -> CleanList {
        var generatedAt: String?
        var categories: [CleanList.Category] = []
        var malformed: [String] = []
        var dropped: [CleanList.DroppedItem] = []
        // Set while the last dropped item is a split path whose size
        // annotation (which ends it) has not been seen yet.
        var splitIsOpen = false

        var currentName: String?
        var currentCandidates: [CleanCandidate] = []
        // The raw text of the candidate line read immediately before this one,
        // if any. A non-path line right after it is the tail of a path with a
        // newline in it, which makes that candidate a *different* real path.
        var previousCandidateLine: String?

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
            let precedingCandidate = previousCandidateLine
            previousCandidateLine = nil
            let continuesSplit = splitIsOpen
            splitIsOpen = false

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
                // Directly after a candidate, this is the tail of a path split
                // by a newline, so the candidate above is only its head — a
                // different real path. Drop both halves (invariant 4: this only
                // ever drops more, so more is cleaned unprotected, never less).
                if let head = precedingCandidate, !currentCandidates.isEmpty {
                    let headItem = currentCandidates.removeLast()
                    malformed.append(head)
                    malformed.append(line)
                    // A head with its own size is a whole line, so what
                    // follows is not part of its name.
                    if headItem.sizeText == nil {
                        let tail = tailParts(line)
                        dropped.append(.init(
                            displayPath: headItem.path + "\n" + tail.text, rawText: head + "\n" + line,
                            sizeText: tail.size, reason: .lineBreakInName
                        ))
                        splitIsOpen = !tail.isLast
                    } else {
                        dropped.append(.init(
                            displayPath: nil, rawText: head + "\n" + line,
                            sizeText: nil, reason: .unreadableLine
                        ))
                    }
                    continue
                }
                malformed.append(line)
                if continuesSplit, let item = dropped.popLast() {
                    let tail = tailParts(line)
                    dropped.append(.init(
                        displayPath: item.displayPath.map { $0 + "\n" + tail.text },
                        rawText: item.rawText + "\n" + line, sizeText: tail.size, reason: item.reason
                    ))
                    splitIsOpen = !tail.isLast
                    continue
                }
                dropped.append(.init(displayPath: nil, rawText: line, sizeText: nil, reason: .unreadableLine))
                continue
            }

            guard let (path, annotation) = splitSize(line), !path.isEmpty else {
                malformed.append(line)
                dropped.append(.init(displayPath: nil, rawText: line, sizeText: nil, reason: .unreadableLine))
                continue
            }
            let note = parseAnnotation(annotation)
            previousCandidateLine = line
            currentCandidates.append(
                .init(
                    path: path, category: currentName ?? "Uncategorised",
                    sizeText: note.size, itemCount: note.items, coveredBy: note.coveredBy
                )
            )
        }
        closeCategory()

        return CleanList(
            generatedAt: generatedAt,
            categories: categories,
            malformedLines: malformed,
            droppedItems: dropped
        )
    }

    /// The tail of a split path: its text without the size annotation, and
    /// whether that annotation says the path ends here.
    private static func tailParts(_ line: String) -> (text: String, size: String?, isLast: Bool) {
        guard let (text, annotation) = splitSize(line), annotation != nil else { return (line, nil, false) }
        return (text, parseAnnotation(annotation).size, true)
    }

    private static let coveredMarker = ", counted under "
    private static let unknownSize = "size unknown"

    /// Reads the annotation after `  # `. Mole 1.71 writes
    /// `<size>[, N items][, counted under <ancestor>]`, with `size unknown` in
    /// place of an unmeasured size; 1.48 wrote the size alone. The ancestor is
    /// matched first because it is a path and may itself contain ", ".
    static func parseAnnotation(_ annotation: String?) -> (size: String?, items: Int, coveredBy: String?) {
        guard var rest = annotation, !rest.isEmpty else { return (nil, 1, nil) }

        var coveredBy: String?
        if let marker = rest.range(of: coveredMarker) {
            let ancestor = String(rest[marker.upperBound...]).trimmingCharacters(in: .whitespaces)
            coveredBy = ancestor.isEmpty ? nil : ancestor
            rest = String(rest[..<marker.lowerBound])
        }

        let parts = rest.components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }
        let size = parts.first.flatMap { $0.isEmpty || $0 == unknownSize ? nil : $0 }
        var items = 1
        for part in parts.dropFirst() where part.hasSuffix(" items") {
            items = Int(part.dropLast(" items".count)) ?? 1
        }
        return (size, items, coveredBy)
    }

    /// What a genuine annotation looks like: a size (or `size unknown`), then
    /// optionally `, N items` and `, counted under <ancestor>`.
    private static let annotationShape = try! NSRegularExpression(
        pattern: #"^(size unknown|[0-9]+(\.[0-9]+)?\s?[KMGTP]?i?B)(, [0-9]+ items)?(, counted under /.+)?$"#
    )

    private static func looksLikeAnnotation(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return annotationShape.firstMatch(in: text, range: range) != nil
    }

    /// Splits a candidate line into its path and optional size annotation.
    ///
    /// Only a separator followed by a *real* annotation splits the line, so a
    /// path that itself contains `  # ` and has no annotation stays whole.
    /// Returns nil when two separators both look like annotations: the split is
    /// ambiguous, and the line is dropped rather than guessed (invariant 4).
    private static func splitSize(_ line: String) -> (path: String, size: String?)? {
        var valid: [Range<String.Index>] = []
        var from = line.startIndex
        while let sep = line.range(of: sizeSeparator, range: from..<line.endIndex) {
            let tail = line[sep.upperBound...].trimmingCharacters(in: .whitespaces)
            if looksLikeAnnotation(tail) { valid.append(sep) }
            from = line.index(after: sep.lowerBound)
        }
        switch valid.count {
        case 0:
            return (line.trimmingCharacters(in: .whitespaces), nil)
        case 1:
            let sep = valid[0]
            let path = String(line[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
            let size = String(line[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
            return (path, size)
        default:
            return nil
        }
    }
}
