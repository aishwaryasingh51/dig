import Foundation

/// Mole's persistent whitelist — the paths and optimize tasks it will skip.
///
/// This is `mo clean --whitelist` and `mo optimize --whitelist`, which both
/// route to the same manager in `lib/manage/whitelist.sh`. dig drives those
/// functions rather than writing the file itself, so the header, de-duplication
/// and legacy-file fallback all behave as the CLI's own editor does.
///
/// `mo uninstall --whitelist` is **not** a thing: it prints an error pointing at
/// clean and optimize. Two modes, not three.
///
/// ## Pattern form
///
/// Mole's picker emits patterns containing a literal `$HOME`, but that form
/// never matches anything — its interactive UI expands `$HOME`, then contracts
/// the result back to `~/…` before saving, and that portable form is what lands
/// in the file. `clean.sh` expands `~`, `$HOME` and `${HOME}` when it reads the
/// file back, so all three work on load; `~` is simply the one Mole writes.
/// The bridge applies the same normalisation.
public struct MoleWhitelist: Sendable {

    public enum Mode: String, Sendable, CaseIterable {
        /// `~/.config/mole/whitelist` — paths that will not be deleted.
        case clean
        /// `~/.config/mole/whitelist_optimize` — maintenance tasks to skip.
        case optimize

        public var title: String {
            switch self {
            case .clean: "Protected Paths"
            case .optimize: "Skipped Steps"
            }
        }

        public var explanation: String {
            switch self {
            case .clean:
                "Caches Mole will leave alone during a clean. Useful for anything expensive to rebuild — model downloads, dependency caches, build outputs you rely on."
            case .optimize:
                "Maintenance steps Mole will skip when you run Optimize."
            }
        }
    }

    /// One protectable thing, as Mole describes it.
    public struct Item: Sendable, Identifiable, Hashable {
        public var id: String { pattern }
        public let name: String
        /// Portable form (`~/…` for paths, a task id for optimize).
        public let pattern: String
        /// Mole's own grouping: `ide_cache`, `compiler_cache`, `optimize_task`…
        public let category: String

        /// "IDE cache" from `ide_cache`, "AI/ML cache" from `ai_ml_cache`.
        public var categoryTitle: String {
            let words = category.split(separator: "_").map(String.init)
            guard !words.isEmpty else { return category }

            let acronyms: Set<String> = ["ide", "ai", "ml"]
            // Title-style capitalisation, as Apple asks of section headers:
            // every word capitalised except short connecting words mid-title.
            let minor: Set<String> = ["a", "an", "and", "as", "at", "by", "for", "in", "of", "on", "or", "the", "to"]
            let rendered = words.enumerated().map { index, word in
                if acronyms.contains(word) { return word.uppercased() }
                if index > 0, minor.contains(word) { return word }
                return word.prefix(1).uppercased() + word.dropFirst()
            }

            // Adjacent acronyms read better slashed: ai_ml_cache -> "AI/ML cache".
            var parts: [String] = []
            for word in rendered {
                if let last = parts.last, last == last.uppercased(), word == word.uppercased(),
                   last.count <= 3, word.count <= 3 {
                    parts[parts.count - 1] = last + "/" + word
                } else {
                    parts.append(word)
                }
            }
            let joined = parts.joined(separator: " ")
            return joined.prefix(1).uppercased() + joined.dropFirst()
        }
    }

    private let scanner: MoleScanner
    private let home: URL

    public init(executable: URL, home: URL = URL(filePath: NSHomeDirectory())) {
        self.scanner = MoleScanner(executable: executable, home: home)
        self.home = home
    }

    /// Everything Mole offers to protect, in its own order.
    public func availableItems(_ mode: Mode) async throws -> [Item] {
        try await scanner.bridge("whitelist-items", mode.rawValue)
            .split(separator: "\n")
            .compactMap { line in
                let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
                return Item(
                    name: String(parts[0]),
                    pattern: String(parts[1]),
                    category: String(parts[2])
                )
            }
    }

    /// Patterns in force that the user can change, read through Mole's own
    /// `load_whitelist`: the saved file, or Mole's replaceable defaults when
    /// there is no file. Mole's mandatory set (``alwaysProtected(_:)``) is left
    /// out — it applies regardless and no save can remove it.
    public func saved(_ mode: Mode) async throws -> [String] {
        let mandatory = Set(try await alwaysProtected(mode))
        return try await lines("whitelist-load", mode).filter { !mandatory.contains($0) }
    }

    /// Mole's `SAFETY_WHITELIST_PATTERNS`: merged into every clean whitelist.
    public func alwaysProtected(_ mode: Mode) async throws -> [String] {
        try await lines("whitelist-safety", mode)
    }

    /// True when the user has a saved file for `mode`. Without one, Mole's
    /// defaults apply — and saving any change replaces them with the saved set.
    public func hasSavedFile(_ mode: Mode) -> Bool {
        let name = mode == .clean ? "whitelist" : "whitelist_optimize"
        return FileManager.default.fileExists(
            atPath: home.appending(path: ".config/mole/\(name)").path(percentEncoded: false)
        )
    }

    private func lines(_ command: String, _ mode: Mode) async throws -> [String] {
        try await scanner.bridge(command, mode.rawValue)
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    /// Replaces the saved set. Mole rewrites the whole file, so this is not a
    /// merge — pass everything that should remain protected.
    public func save(_ patterns: [String], mode: Mode) async throws {
        try await scanner.bridge(
            "whitelist-save", mode.rawValue,
            stdin: patterns.isEmpty ? "" : patterns.joined(separator: "\0") + "\0"
        )
    }

    /// True while dig has a temporary managed block applied to the clean
    /// whitelist during a `mo clean` run.
    ///
    /// Editing then would be destructive in both directions: Mole's save
    /// rewrites the file and would drop dig's block mid-clean, and the editor
    /// would show dig's temporary protections as if the user had chosen them,
    /// making them permanent on save. The UI refuses while this is true.
    public static func isCleanSessionActive(
        stateDirectory: URL? = nil
    ) -> Bool {
        let directory = stateDirectory
            ?? URL.applicationSupportDirectory.appending(path: "dig", directoryHint: .isDirectory)
        return FileManager.default.fileExists(
            atPath: directory.appending(path: "whitelist.inprogress")
                .path(percentEncoded: false)
        )
    }
}
