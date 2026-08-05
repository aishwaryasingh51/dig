import Foundation

/// Something dig found on disk and could remove.
public struct ScanCandidate: Sendable, Identifiable, Hashable {
    public var id: String { path }

    /// Absolute path, never with a trailing slash.
    ///
    /// Normalised in the initialiser because `URL.path(percentEncoded:)` appends
    /// a separator for directory URLs — which `contentsOfDirectory` returns and
    /// `contentsOfDirectory` on files does not. Left alone, directory candidates
    /// would carry a trailing slash and file candidates would not, so `id`,
    /// deduplication and any path comparison would quietly disagree with itself.
    public let path: String
    public let name: String
    /// Project folder or containing directory, for context in the list.
    public let container: String
    /// What kind of thing this is — "npm", "Swift", "disk image"…
    public let kind: String
    public let bytes: Int
    public let modified: Date

    public init(
        path: String, name: String, container: String,
        kind: String, bytes: Int, modified: Date
    ) {
        self.path = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        self.name = name
        self.container = container
        self.kind = kind
        self.bytes = bytes
        self.modified = modified
    }

    public var url: URL { URL(filePath: path) }

    public var age: TimeInterval { Date().timeIntervalSince(modified) }
    public var ageInDays: Int { max(0, Int(age / 86_400)) }
}
