import Foundation

/// One path Mole proposes to delete, from a `mo clean --dry-run` preview.
public struct CleanCandidate: Sendable, Identifiable, Hashable {
    public var id: String { path }
    public let path: String
    public let category: String
    /// The CLI's own size string ("103.4MB"), or nil when the line carried no
    /// size or said `size unknown`. Show this rather than a reformatted `bytes`.
    public let sizeText: String?
    /// Approximate bytes parsed from `sizeText`, for totals and sorting.
    public let bytes: Int
    /// How many items Mole grouped into this row (`, 3 items`); 1 otherwise.
    public let itemCount: Int
    /// The ancestor candidate whose size already includes this one
    /// (`, counted under <path>`). Such a row stays listed so the user can see
    /// and keep it, but its bytes are never added to a total a second time.
    public let coveredBy: String?

    public init(
        path: String, category: String, sizeText: String?,
        itemCount: Int = 1, coveredBy: String? = nil
    ) {
        self.path = path
        self.category = category
        self.sizeText = sizeText
        self.bytes = sizeText.flatMap(ByteString.parse) ?? 0
        self.itemCount = max(1, itemCount)
        self.coveredBy = coveredBy
    }

    /// Bytes this row adds to a total: zero when an ancestor already counts them.
    public var countedBytes: Int { coveredBy == nil ? bytes : 0 }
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
    /// How many *items* were not shown: a newline-split path is two raw lines
    /// but one item. This, not `malformedLines.count`, is what the UI reports.
    public let droppedItemCount: Int

    public init(
        generatedAt: String?, categories: [Category], malformedLines: [String],
        droppedItemCount: Int? = nil
    ) {
        self.generatedAt = generatedAt
        self.categories = categories
        self.malformedLines = malformedLines
        self.droppedItemCount = droppedItemCount ?? malformedLines.count
    }

    public struct Category: Sendable, Identifiable, Hashable {
        public var id: String { name }
        public let name: String
        public let candidates: [CleanCandidate]

        public init(name: String, candidates: [CleanCandidate]) {
            self.name = name
            self.candidates = candidates
        }

        public var bytes: Int { candidates.reduce(0) { $0 + $1.countedBytes } }
    }

    public var allCandidates: [CleanCandidate] { categories.flatMap(\.candidates) }
    public var totalBytes: Int { categories.reduce(0) { $0 + $1.bytes } }
    public var count: Int { categories.reduce(0) { $0 + $1.candidates.count } }
}
