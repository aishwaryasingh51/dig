import Foundation

/// One path Mole proposes to delete, from a `mo clean --dry-run` preview.
public struct CleanCandidate: Sendable, Identifiable, Hashable {
    public var id: String { path }
    public let path: String
    public let category: String
    /// The CLI's own size string ("103.4MB"), or nil when the line carried no
    /// annotation. Show this rather than a reformatted `bytes`.
    public let sizeText: String?
    /// Approximate bytes parsed from `sizeText`, for totals and sorting.
    public let bytes: Int

    public init(path: String, category: String, sizeText: String?) {
        self.path = path
        self.category = category
        self.sizeText = sizeText
        self.bytes = sizeText.flatMap(ByteString.parse) ?? 0
    }
}

/// A parsed `~/.config/mole/clean-list.txt`.
public struct CleanList: Sendable {
    public let generatedAt: String?
    public let categories: [Category]
    /// Lines that looked like data but could not be read as a path.
    ///
    /// Not merely diagnostic: Mole can emit a single logical entry across two
    /// lines when a path contains a newline, and the orphaned tail lands here.
    /// See `CleanListParser` for why dropping them is the safe direction.
    public let malformedLines: [String]

    public struct Category: Sendable, Identifiable, Hashable {
        public var id: String { name }
        public let name: String
        public let candidates: [CleanCandidate]
        public var bytes: Int { candidates.reduce(0) { $0 + $1.bytes } }
    }

    public var allCandidates: [CleanCandidate] { categories.flatMap(\.candidates) }
    public var totalBytes: Int { categories.reduce(0) { $0 + $1.bytes } }
    public var count: Int { categories.reduce(0) { $0 + $1.candidates.count } }
}
