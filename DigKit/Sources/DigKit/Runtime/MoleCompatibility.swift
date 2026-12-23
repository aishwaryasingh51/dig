import Foundation

/// Which Mole releases dig has been verified against.
///
/// Mole updates underneath dig, and the contract moves: between 1.48 and 1.78
/// the whitelist gained replacement semantics, `safe_remove` stopped honouring
/// trash mode, the installer scan went NUL-separated, and `uninstall` began
/// refusing to confirm without a terminal. Each of those broke dig silently.
/// Outside this range dig still runs — decoding degrades gracefully — but it
/// says so, rather than implying the safety checks were made against this CLI.
public enum MoleCompatibility {
    /// Minor series verified by the full and live test suites. 1.71 was dropped
    /// when dig moved to 1.78: the whitelist defaults and mandatory set changed
    /// (see AGENTS.md invariant 3) and nothing re-verifies the older shape.
    public static let testedSeries = ["1.78"]

    public static func isTested(_ version: String) -> Bool {
        let parts = version.split(separator: ".")
        guard parts.count >= 2 else { return false }
        return testedSeries.contains("\(parts[0]).\(parts[1])")
    }
}
