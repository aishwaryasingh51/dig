import Foundation
import DigKit

/// Plain sentences for failures, each saying what would fix it.
///
/// The models used to show `ErrorText.describe(error)`, which for a
/// `commandFailed` reads as a bare exit code and a wall of stderr. The honesty
/// rule (N2) is to say what went wrong *and* what would put it right.
enum ErrorText {
    static func describe(_ error: any Error) -> String {
        switch error {
        case let error as MoleError:
            switch error {
            case .cliNotFound:
                return "dig can’t find the Mole command. Install it with “brew install mole”, then try again."
            case .launchFailed(let detail):
                return "dig couldn’t start Mole (\(detail)). Check that “mo --version” works in Terminal; reinstalling with “brew reinstall mole” usually fixes it."
            case .commandFailed(let code, let stderr):
                let detail = lastMeaningfulLine(stderr)
                return "Mole stopped with an error (exit \(code))"
                    + (detail.map { ": \($0)" } ?? ".")
                    + " Running the same command in Terminal shows the full message."
            case .malformedJSON:
                return "Mole replied in a form dig doesn’t understand — usually a Mole release newer than this dig. Check for a dig update."
            }
        case let error as MoleScanner.ScannerError:
            switch error {
            case .libexecNotFound:
                return "dig can’t find Mole’s support files next to the “mo” command. Reinstalling with “brew reinstall mole” restores them."
            case .bridgeMissing:
                return "Part of dig is missing from the app (its Mole bridge script). Reinstall dig."
            case .failed(let stderr):
                return "Mole’s scan didn’t finish" + (lastMeaningfulLine(stderr).map { ": \($0)" } ?? ".") + " Try again; if it keeps failing, run the matching mo command in Terminal to see why."
            }
        case let error as TerminalHandoff.HandoffError:
            return error.description
        case is CancellationError:
            return "Stopped."
        default:
            return error.localizedDescription
        }
    }

    /// The last non-empty stderr line, which is where Mole puts the reason.
    private static func lastMeaningfulLine(_ text: String) -> String? {
        text.strippingANSI()
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
    }
}
