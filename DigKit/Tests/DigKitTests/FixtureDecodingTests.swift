import Foundation
import Testing
@testable import DigKit

/// Fixtures are real output captured from Mole 1.48.1 (paths and identities
/// scrubbed). They are the contract: if a future CLI release changes shape,
/// recapture them and these tests show exactly what moved.
enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil),
            "missing fixture \(name)"
        )
        return try Data(contentsOf: url)
    }

    static func text(_ name: String) throws -> String {
        String(decoding: try data(name), as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: try data(name))
    }
}

@Suite("SystemStatus decoding")
struct SystemStatusTests {

    @Test("decodes a full status sample")
    func decodesFixture() throws {
        let status = try Fixture.decode(SystemStatus.self, "status.json")

        #expect(status.host == "digtest.local")
        #expect(status.healthScore == 100)
        // uptime and process count move between captures; assert they decoded as
        // plausible numbers rather than pinning values that churn on every
        // fixture refresh.
        #expect(status.uptimeSeconds > 0)
        #expect(status.procs > 0)
        #expect(!status.collectedAt.isEmpty)
        #expect(status.hardware.model == "MacBook Air")
        #expect(status.hardware.cpuModel == "Apple M5")
        #expect(status.cpu.coreCount == 10)
        #expect(status.cpu.perCore.count == 10)
        #expect(status.memory.total == 34_359_738_368)
        #expect(status.disks.count == 2)
        #expect(status.topProcesses.count == 5)
    }

    @Test("tolerates the null and empty fields the CLI really emits")
    func handlesNullAndEmpty() throws {
        let status = try Fixture.decode(SystemStatus.self, "status.json")
        // `sensors` is null on this hardware and `process_alerts` an empty array.
        // Both must decode rather than throw.
        #expect(status.sensors == nil)
        #expect(status.processAlerts.isEmpty)
    }

    @Test("reports -1 GPU utilisation as unavailable rather than a value")
    func gpuUsageSentinel() throws {
        let status = try Fixture.decode(SystemStatus.self, "status.json")
        let gpu = try #require(status.gpu.first)
        #expect(gpu.name == "Apple M5")
        #expect(gpu.usage == -1)
        #expect(gpu.hasUsage == false)
    }

    @Test("a fanless Mac reports no fans")
    func fanlessHardware() throws {
        let status = try Fixture.decode(SystemStatus.self, "status.json")
        #expect(status.thermal.fanCount == 0)
        #expect(status.thermal.hasFans == false)
    }

    /// The drift guarantee that makes auto-updating the CLI safe.
    @Test("survives missing, null and wrong-typed fields")
    func survivesSchemaDrift() throws {
        let drifted = """
        {"host":"x","health_score":"not-a-number","cpu":{"core_count":8},"disks":null}
        """
        let status = try JSONDecoder().decode(SystemStatus.self, from: Data(drifted.utf8))

        #expect(status.host == "x")
        #expect(status.healthScore == 0)      // wrong type -> default
        #expect(status.cpu.coreCount == 8)    // sibling still decodes
        #expect(status.disks.isEmpty)         // null -> empty
        #expect(status.uptime == "")          // absent -> default
    }

    @Test("an empty object still decodes")
    func emptyObject() throws {
        let status = try JSONDecoder().decode(SystemStatus.self, from: Data("{}".utf8))
        #expect(status.host == "")
        #expect(status.gpu.isEmpty)
    }
}

@Suite("AnalyzeResult decoding")
struct AnalyzeResultTests {

    /// Mole 1.71's machine-wide overview (`mo analyze --json` with no path).
    /// Its entries overlap — Home contains Downloads — so they are not a
    /// partition and must not be drawn as one treemap.
    @Test("the overview decodes, with insights flagged and partial scans reported")
    func overview() throws {
        let result = try Fixture.decode(AnalyzeResult.self, "analyze-overview.json")
        #expect(result.overview)
        #expect(result.isPartial, "scan_status 'partial' must surface, not vanish")
        #expect(result.entries.count == 10)
        let downloads = try #require(result.entries.first { $0.path.hasSuffix("/Downloads") })
        // 1.71 sends `insight: true`; 1.48 sent a string. Either way it counts.
        #expect(downloads.isInsight)
        #expect(result.entries.first?.isInsight == false)
    }

    @Test("decodes one directory level")
    func decodesFixture() throws {
        let result = try Fixture.decode(AnalyzeResult.self, "analyze.json")

        #expect(result.path == "/Users/testuser/Documents")
        #expect(result.overview == false)
        #expect(result.entries.count == 17)
        #expect(result.largeFiles.count == 20)
        #expect(result.totalSize == 886_414_041)
        #expect(result.totalFiles == 973)
    }

    @Test("entries carry size and directory flags, sorted largest first")
    func entryShape() throws {
        let result = try Fixture.decode(AnalyzeResult.self, "analyze.json")
        let first = try #require(result.entries.first)

        #expect(first.isDir)
        #expect(first.size > 0)
        #expect(first.path.hasPrefix("/Users/testuser/Documents/"))

        let sizes = result.entries.map(\.size)
        #expect(sizes == sizes.sorted(by: >), "CLI already orders entries by size")
    }

    @Test("optional per-entry fields stay optional")
    func optionalFields() throws {
        let result = try Fixture.decode(AnalyzeResult.self, "analyze.json")
        // `insight` and `cleanable` are absent for ordinary directories; only
        // `last_access` appears in this sample.
        #expect(result.entries.allSatisfy { $0.insight == nil })
        #expect(result.entries.contains { $0.lastAccess != nil })
    }
}

@Suite("App inventory decoding")
struct AppInventoryTests {

    @Test("decodes the piped JSON array")
    func decodesFixture() throws {
        let apps = try Fixture.decode([AppInventoryItem].self, "uninstall-list.json")
        #expect(apps.count == 52)
    }

    @Test("distinguishes Homebrew casks from ordinary apps")
    func sourceSplit() throws {
        let apps = try Fixture.decode([AppInventoryItem].self, "uninstall-list.json")
        let homebrew = apps.filter(\.isHomebrew)
        #expect(homebrew.count == 24)
        #expect(apps.count - homebrew.count == 28)
    }

    @Test("uninstall token is what gets passed back to the CLI")
    func uninstallToken() throws {
        let apps = try Fixture.decode([AppInventoryItem].self, "uninstall-list.json")
        // Never assume it equals `name` — Homebrew casks use their own token.
        #expect(apps.allSatisfy { !$0.uninstallName.isEmpty })
    }

    @Test("human size strings parse for sorting")
    func sizeParsing() throws {
        let apps = try Fixture.decode([AppInventoryItem].self, "uninstall-list.json")
        #expect(apps.allSatisfy { $0.size.isEmpty || $0.approximateBytes > 0 })
    }
}

@Suite("History decoding")
struct HistoryTests {

    @Test("decodes sessions and deletions")
    func decodesFixture() throws {
        let history = try Fixture.decode(HistoryLog.self, "history.json")
        #expect(history.sessions.count == 6)
        #expect(history.logs.operations.hasSuffix("operations.log"))
        #expect(!history.deletions.isEmpty)
    }

    @Test("an unfinished session is marked incomplete")
    func incompleteSession() throws {
        let history = try Fixture.decode(HistoryLog.self, "history.json")
        // The capture ran while a session was open, so one has no end timestamp.
        #expect(history.sessions.contains { !$0.isComplete })
    }

    @Test("trashed deletions are flagged recoverable")
    func recoverability() throws {
        let history = try Fixture.decode(HistoryLog.self, "history.json")
        let deletion = try #require(history.deletions.first)
        #expect(deletion.mode == "trash")
        #expect(deletion.isRecoverable)
        #expect(deletion.bytes == deletion.sizeKB * 1_024, "Mole sizes with du -k: kibibytes, as everywhere else in dig")
    }
}

@Suite("ByteString")
struct ByteStringTests {

    @Test("parses the size strings Mole emits", arguments: [
        ("103.4MB", 103_400_000), ("16KB", 16_000), ("0B", 0),
        ("798.1MB", 798_100_000), ("4.64GB", 4_640_000_000), ("1.2 GB", 1_200_000_000),
    ])
    func parses(input: String, expected: Int) {
        #expect(ByteString.parse(input) == expected)
    }

    @Test("returns nil rather than zero for unparseable input", arguments: [
        "", "  ", "unknown", "MB", "--",
    ])
    func rejectsGarbage(input: String) {
        #expect(ByteString.parse(input) == nil)
    }
}
