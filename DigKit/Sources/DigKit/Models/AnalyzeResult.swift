import Foundation

/// One directory level from `mo analyze --json <path>`.
///
/// The flag must precede the path — `mo analyze --json ~/Documents`, not
/// `mo analyze ~/Documents --json`. The latter silently produces no output,
/// because the Go binary uses stdlib `flag` parsing, which stops at the first
/// non-flag argument.
///
/// Results are one level deep. Drilling into a directory means invoking the
/// CLI again with that directory as the path.
public struct AnalyzeResult: Decodable, Sendable {
    public let path: String
    public let overview: Bool
    public let entries: [Entry]
    public let largeFiles: [LargeFile]
    public let totalSize: Int
    public let totalFiles: Int

    enum CodingKeys: String, CodingKey {
        case path, overview, entries
        case largeFiles = "large_files"
        case totalSize = "total_size", totalFiles = "total_files"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = c.v(.path, "")
        overview = c.v(.overview, false)
        entries = c.v(.entries, [])
        largeFiles = c.v(.largeFiles, [])
        totalSize = c.v(.totalSize, 0)
        totalFiles = c.v(.totalFiles, 0)
    }

    public struct Entry: Decodable, Sendable, Identifiable {
        public var id: String { path }
        public var name = "", path = ""
        public var size = 0
        public var isDir = false
        /// Present only on some entries — absent for most.
        public var insight: String?
        public var cleanable: Bool?
        public var lastAccess: String?

        enum CodingKeys: String, CodingKey {
            case name, path, size, isDir = "is_dir"
            case insight, cleanable, lastAccess = "last_access"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.v(.name, ""); path = c.v(.path, "")
            size = c.v(.size, 0); isDir = c.v(.isDir, false)
            insight = c.v(.insight); cleanable = c.v(.cleanable)
            lastAccess = c.v(.lastAccess)
        }
    }

    public struct LargeFile: Decodable, Sendable, Identifiable {
        public var id: String { path }
        public var name = "", path = ""
        public var size = 0
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.v(.name, ""); path = c.v(.path, ""); size = c.v(.size, 0)
        }
        enum CodingKeys: String, CodingKey { case name, path, size }
    }
}
