import Foundation

/// Output of `mo history --json`.
///
/// The CLI already parses its own logs into `deletions`, so dig never needs to
/// read the raw tab-separated `~/Library/Logs/mole/deletions.log` itself.
public struct HistoryLog: Decodable, Sendable {
    public let logs: Logs
    public let limit: Int
    public let sessions: [Session]
    public let deletions: [Deletion]

    enum CodingKeys: String, CodingKey { case logs, limit, sessions, deletions }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        logs = c.v(.logs, Logs())
        limit = c.v(.limit, 0)
        sessions = c.v(.sessions, [])
        deletions = c.v(.deletions, [])
    }

    public struct Logs: Decodable, Sendable {
        public var operations = "", deletions = ""
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            operations = c.v(.operations, ""); deletions = c.v(.deletions, "")
        }
        enum CodingKeys: String, CodingKey { case operations, deletions }
    }

    public struct Session: Decodable, Sendable, Identifiable {
        public var id: String { "\(command)-\(startedAt)" }
        public var command = "", startedAt = "", endedAt = ""
        /// Human string ("4.64GB"), not bytes.
        public var size = ""
        public var items = 0, operationCount = 0
        public var actions = Actions()

        enum CodingKeys: String, CodingKey {
            case command, startedAt = "started_at", endedAt = "ended_at"
            case items, size, operationCount = "operation_count", actions
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            command = c.v(.command, ""); startedAt = c.v(.startedAt, "")
            endedAt = c.v(.endedAt, ""); items = c.v(.items, 0)
            size = c.v(.size, ""); operationCount = c.v(.operationCount, 0)
            actions = c.v(.actions, Actions())
        }
        /// A dry run. Mole 1.71 logs these as sessions too ("clean-dry-run"),
        /// and dig runs one for every preview it shows.
        public var isPreview: Bool { command.lowercased().contains("dry-run") }

        /// Logged, but changed nothing: `mo uninstall --list`, which dig runs
        /// to list apps, records an "uninstall" session with no operations.
        public var isLookup: Bool { !isPreview && operationCount == 0 && items == 0 }

        /// "Clean", "Clean preview" — rather than Mole's raw command token.
        public var displayName: String {
            let base = command.lowercased().replacingOccurrences(of: "-dry-run", with: "")
            let name = base.prefix(1).uppercased() + base.dropFirst()
            return isPreview ? name + " preview" : name
        }

        /// A session with no end timestamp was interrupted or is still running.
        public var isComplete: Bool { !endedAt.isEmpty }
    }

    public struct Actions: Decodable, Sendable {
        public var removed = 0, trashed = 0, skipped = 0
        public var failed = 0, rebuilt = 0, other = 0
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            removed = c.v(.removed, 0); trashed = c.v(.trashed, 0)
            skipped = c.v(.skipped, 0); failed = c.v(.failed, 0)
            rebuilt = c.v(.rebuilt, 0); other = c.v(.other, 0)
        }
        enum CodingKeys: String, CodingKey {
            case removed, trashed, skipped, failed, rebuilt, other
        }
    }

    public struct Deletion: Decodable, Sendable, Identifiable {
        public var id: String { "\(timestamp)-\(path)" }
        public var timestamp = "", mode = "", status = "", path = ""
        /// Kibibytes (Mole measures with `du -k`), despite appearing alongside
    /// byte-valued fields elsewhere.
        public var sizeKB = 0

        enum CodingKeys: String, CodingKey {
            case timestamp, mode, status, sizeKB = "size_kb", path
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            timestamp = c.v(.timestamp, ""); mode = c.v(.mode, "")
            status = c.v(.status, ""); sizeKB = c.v(.sizeKB, 0)
            path = c.v(.path, "")
        }
        public var bytes: Int { sizeKB * 1_024 }
        /// "trash" is recoverable; anything else was a hard delete.
        public var isRecoverable: Bool { mode == "trash" }
    }
}
