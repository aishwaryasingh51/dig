import Foundation
import Testing
@testable import DigKit

/// `mo status` process alerts, as Mole 1.71's Go struct defines them:
/// pid, name, command, cpu, threshold, window, triggered_at, status.
/// (1.48's model expected a `message` that no longer exists.)
@Suite("Process alerts")
struct ProcessAlertTests {
    @Test("a 1.71 alert decodes every field")
    func decodes() throws {
        let json = #"{"pid":42,"name":"node","command":"node server.js","cpu":187.5,"threshold":100,"window":"5m0s","triggered_at":"2026-11-12T03:00:00Z","status":"active"}"#
        let alert = try JSONDecoder().decode(SystemStatus.ProcessAlert.self, from: Data(json.utf8))
        #expect(alert.pid == 42)
        #expect(alert.command == "node server.js")
        #expect(alert.cpu == 187.5)
        #expect(alert.threshold == 100)
        #expect(alert.window == "5m0s")
        #expect(alert.isActive)
    }

    @Test("alert settings become Mole's flags, and defaults add none")
    func flags() {
        #expect(ProcessAlertSettings().arguments == [])
        #expect(ProcessAlertSettings(enabled: false).arguments == ["--proc-cpu-alerts=false"])
        #expect(ProcessAlertSettings(threshold: 80, windowMinutes: 2).arguments
                == ["--proc-cpu-threshold", "80", "--proc-cpu-window", "2m"])
    }

    @Test("the flags are accepted by the installed Mole", .enabled(if: MoleLocator().locate() != nil))
    func acceptedByMole() async throws {
        let mo = try #require(MoleLocator().locate()).executable
        let out = try await MoleProcess.run(MoleInvocation(
            executable: mo,
            arguments: ["status"] + ProcessAlertSettings(threshold: 80, windowMinutes: 2).arguments
        ))
        #expect(out.exitCode == 0, "\(out.stderr)")
        _ = try out.decode(SystemStatus.self)
    }
}
