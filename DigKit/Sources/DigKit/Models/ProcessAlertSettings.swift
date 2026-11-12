import Foundation

/// `mo status`'s high-CPU process alerts: `--proc-cpu-alerts`,
/// `--proc-cpu-threshold`, `--proc-cpu-window`. Mole's defaults are on, 100%,
/// 5 minutes; values equal to those add no flags, so Mole stays in charge of
/// what its defaults are.
public struct ProcessAlertSettings: Sendable, Equatable, Codable {
    public var enabled: Bool
    public var threshold: Int
    public var windowMinutes: Int

    public static let moleDefaults = ProcessAlertSettings()

    public init(enabled: Bool = true, threshold: Int = 100, windowMinutes: Int = 5) {
        self.enabled = enabled
        self.threshold = threshold
        self.windowMinutes = windowMinutes
    }

    public var arguments: [String] {
        guard enabled else { return ["--proc-cpu-alerts=false"] }
        var args: [String] = []
        if threshold != Self.moleDefaults.threshold { args += ["--proc-cpu-threshold", String(threshold)] }
        if windowMinutes != Self.moleDefaults.windowMinutes { args += ["--proc-cpu-window", "\(windowMinutes)m"] }
        return args
    }
}
