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
                return "dig’s cleanup engine isn’t installed. Install it with “brew install mole”, then try again."
            case .launchFailed(let detail):
                return "dig couldn’t start its cleanup engine (\(detail)). Reinstalling it with “brew reinstall mole” usually fixes this."
            case .commandFailed(let code, let stderr):
                return MoleError.commandFailedText(code: code, detail: lastMeaningfulLine(stderr))
            case .malformedJSON:
                return "dig’s cleanup engine replied in a form dig doesn’t understand — usually because it’s newer than this dig. Check for a dig update."
            }
        case let error as MoleScanner.ScannerError:
            switch error {
            case .libexecNotFound:
                return "Part of dig’s cleanup engine is missing. Reinstalling it with “brew reinstall mole” restores it."
            case .bridgeMissing:
                return "Part of dig is missing from the app. Reinstall dig."
            case .failed(let stderr):
                return MoleScanner.ScannerError.scanFailedText(detail: lastMeaningfulLine(stderr))
            }
        case let error as WhitelistManager.WhitelistError:
            return error.description
        case let error as AppUninstaller.UninstallError:
            return error.description
        case let error as AdminAccess.AdminError:
            return error.description
        case is CancellationError:
            return "Stopped."
        default:
            return error.localizedDescription.userFacing
        }
    }

    /// The last non-empty stderr line, which is where the CLI puts the reason.
    private static func lastMeaningfulLine(_ text: String) -> String? {
        text.strippingANSI()
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
    }
}
