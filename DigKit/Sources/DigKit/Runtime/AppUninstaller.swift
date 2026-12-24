import Foundation

/// Uninstalls an app **with Mole's own uninstaller**, entirely inside dig.
///
/// `mo uninstall` (1.71+) takes its final confirmation only from a real
/// terminal, so a script cannot confirm a removal nobody reviewed. dig is not
/// that script: it shows the person the plan and they confirm in dig's sheet.
/// `mole-bridge.sh` runs Mole's `batch_uninstall_applications` — scan,
/// leftover discovery, personal-data classification, identity checks, removal,
/// logging — and replaces only the terminal prompt.
///
/// Two steps, and the second is bound to the first: ``plan(for:mode:)``
/// returns a fingerprint of everything that would be removed, and
/// ``uninstall(_:keepingData:password:)`` rescans and refuses if the plan has
/// changed since the person saw it.
public struct AppUninstaller: Sendable {

    public enum Mode: String, Sendable {
        /// Mole's default: the app and its files go to the Trash, except a
        /// Homebrew cask's app (``Plan/removedByHomebrew``).
        case trash
        /// `--permanent`.
        case permanent
    }

    public struct Item: Sendable, Equatable, Identifiable, Hashable {
        public let path: String
        public let bytes: Int
        public var id: String { path }
    }

    /// What Mole would do, before anything changes.
    public struct Plan: Sendable, Equatable {
        public let appPath: String
        public let mode: Mode
        public var appName = ""
        public var appBytes = 0
        /// Removed with the app: caches, logs, preferences Mole treats as disposable.
        public var leftovers: [Item] = []
        /// Personal data Mole keeps unless the person chooses to remove it.
        public var personalData: [Item] = []
        /// System-level remnants Mole lists but never removes.
        public var systemKept: [String] = []
        public var notes: [String] = []
        public var isRunning = false
        /// Mole needs administrator access: a system-owned app, or a Homebrew cask.
        public var needsAdmin = false
        /// A Homebrew cask: Homebrew deletes the app itself permanently, whatever
        /// ``mode`` says. Only its other files follow the mode.
        public var removedByHomebrew = false
        /// The app ships its own uninstaller, named by vendor; Mole will not remove it.
        public var officialUninstaller: String?
        /// Mole cannot remove it safely from where it is installed.
        public var cannotRemoveSafely = false
        public var fingerprint = ""

        public init(appPath: String, mode: Mode) {
            self.appPath = appPath
            self.mode = mode
        }

        /// False when Mole refused: only a plan with a fingerprint can be run.
        public var canUninstall: Bool { !fingerprint.isEmpty }

        public func totalBytes(removingData chosen: Set<String>) -> Int {
            appBytes
                + leftovers.reduce(0) { $0 + $1.bytes }
                + personalData.filter { chosen.contains($0.path) }.reduce(0) { $0 + $1.bytes }
        }
    }

    public struct Failure: Sendable, Equatable {
        public let app: String
        public let reason: String
        public let suggestion: String

        public init(app: String, reason: String, suggestion: String) {
            self.app = app
            self.reason = reason
            self.suggestion = suggestion
        }

        /// What happened, then what to try. Never just "it failed".
        public var lines: [String] {
            var lines = [reason.isEmpty
                ? "\(app) couldn’t be removed, and no reason was given."
                : reason.prefix(1).uppercased() + reason.dropFirst() + "."]
            if !suggestion.isEmpty {
                lines.append(suggestion)
            } else if reason.isEmpty {
                lines.append("Quit it if it’s open and try again, or move it to the Trash in Finder.")
            }
            return lines
        }
    }

    public struct Outcome: Sendable, Equatable {
        public var removed: [String] = []
        public var failures: [Failure] = []
        public var bytes = 0
        public var systemPathsKept = 0
        /// Apps whose system extension may remain.
        public var extensionsRemaining: [String] = []
        /// Apps whose background item is still loaded.
        public var backgroundItems: [String] = []
        /// Apps still running after Mole tried to quit them.
        public var stillRunning: [String] = []
        public var succeeded: Bool { failures.isEmpty && !removed.isEmpty }

        /// What is left for the person to do, naming the apps. The bridge's
        /// extension, background and still-running records hold app names.
        public var notes: [String] {
            let settings = "Turn it off in System Settings › General › Login Items & Extensions."
            var notes: [String] = []
            if !stillRunning.isEmpty {
                let one = stillRunning.count == 1
                notes.append("\(Self.joined(stillRunning)) \(one ? "was" : "were") still running. \(one ? "Its" : "Their") files have been removed; quit \(one ? "it" : "them") to finish.")
            }
            notes += extensionsRemaining.map { "A system extension from \($0) may remain. \(settings)" }
            notes += backgroundItems.map { "\($0) still has a background item running. \(settings)" }
            return notes
        }

        private static func joined(_ names: [String]) -> String {
            guard names.count > 1, let last = names.last else { return names.first ?? "" }
            return names.dropLast().joined(separator: ", ") + " and " + last
        }
    }

    public enum UninstallError: Error, CustomStringConvertible {
        case failed(String)
        case changedSinceReview
        case adminDenied

        public var description: String {
            switch self {
            case .failed(let message): message.userFacing
            case .changedSinceReview: "What would be removed has changed since you reviewed it. Review it again."
            case .adminDenied: "Administrator access wasn’t granted, so nothing was removed."
            }
        }
    }

    let scanner: MoleScanner

    public init(executable: URL, home: URL = URL(filePath: NSHomeDirectory())) {
        scanner = MoleScanner(executable: executable, home: home)
    }

    init(scanner: MoleScanner) {
        self.scanner = scanner
    }

    // MARK: - Plan

    public func plan(for appPath: String, mode: Mode = .trash) async throws -> Plan {
        let output = try await scanner.invoke(["uninstall-plan", appPath, mode.rawValue], stdin: nil, allowFailure: true)
        guard output.succeeded else { throw UninstallError.failed(Self.message(output.stderr)) }
        return Self.parsePlan(MoleScanner.records(in: output), appPath: appPath, mode: mode)
    }

    static func parsePlan(_ records: [String], appPath: String, mode: Mode) -> Plan {
        var plan = Plan(appPath: appPath, mode: mode)
        for (kind, kb, value) in records.compactMap(Self.record) {
            switch kind {
            case "app": plan.appBytes = kb * 1_024
            case "name": plan.appName = value
            case "file": plan.leftovers.append(Item(path: value, bytes: kb * 1_024))
            case "data": plan.personalData.append(Item(path: value, bytes: kb * 1_024))
            case "system": plan.systemKept.append(value)
            case "note": plan.notes.append(value)
            case "running": plan.isRunning = true
            case "admin":
                plan.needsAdmin = true
                plan.removedByHomebrew = value == "homebrew"
            case "blocked": plan.officialUninstaller = value
            case "manual": plan.cannotRemoveSafely = true
            case "plan": plan.fingerprint = value
            default: break
            }
        }
        return plan
    }

    // MARK: - Uninstall

    /// Removes exactly the reviewed plan, plus the personal data chosen from
    /// it. When ``Plan/needsAdmin`` is true the run goes through
    /// ``AdminAccess``: `password`, or empty to let macOS ask with Touch ID.
    public func uninstall(_ plan: Plan, removingData chosen: Set<String>, password: String = "") async throws -> Outcome {
        guard plan.canUninstall else { throw UninstallError.failed("Nothing to uninstall.") }
        let data = plan.personalData.map(\.path).filter(chosen.contains)
        let stdin = ([plan.fingerprint] + data).joined(separator: "\0") + "\0"
        let output: MoleOutput
        do {
            output = try await scanner.invoke(
                ["uninstall-run", plan.appPath, plan.mode.rawValue], stdin: stdin, allowFailure: true,
                adminPassword: plan.needsAdmin ? password : nil
            )
        } catch AdminAccess.AdminError.denied {
            throw UninstallError.adminDenied
        }

        let stderr = output.stderr
        // 10: Mole ran, and some removal failed — the outcome says which.
        guard output.succeeded || output.exitCode == 10 else {
            if stderr.contains("has changed since you reviewed it") { throw UninstallError.changedSinceReview }
            if stderr.contains("administrator access was not granted") { throw UninstallError.adminDenied }
            throw UninstallError.failed(Self.message(stderr))
        }
        return Self.parseOutcome(MoleScanner.records(in: output))
    }

    static func parseOutcome(_ records: [String]) -> Outcome {
        var outcome = Outcome()
        for (kind, kb, value) in records.compactMap(Self.record) {
            switch kind {
            case "removed": outcome.removed.append(value)
            case "failed":
                // Mole's "app:reason:suggestion".
                let parts = value.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                let shown = failureText(
                    reason: parts.count > 1 ? parts[1] : "",
                    suggestion: parts.count > 2 ? parts[2] : ""
                )
                outcome.failures.append(Failure(
                    app: parts.first ?? value, reason: shown.reason, suggestion: shown.suggestion
                ))
            case "kept-system": outcome.systemPathsKept += 1
            case "extension": outcome.extensionsRemaining.append(value)
            case "background": outcome.backgroundItems.append(value)
            case "still-running": outcome.stillRunning.append(value)
            case "freed": outcome.bytes = kb * 1_024
            default: break
            }
        }
        return outcome
    }

    // MARK: - Records

    /// "<kind>\t<kb>\t<value>"
    private static func record(_ line: String) -> (String, Int, String)? {
        let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return (String(parts[0]), Int(parts[1]) ?? 0, String(parts[2]))
    }

    // MARK: - Failure text

    /// What the sheet says about a failed removal, from Mole's reason and
    /// advice. Mole writes for someone at a terminal: the cases it is known to
    /// send get dig's own words, and anything else loses whichever sentences
    /// name a command. A reason carries no full stop; the view adds it.
    static func failureText(reason: String, suggestion: String) -> (reason: String, suggestion: String) {
        switch reason {
        case "brew uninstall failed, package still installed":
            return ("Homebrew couldn’t uninstall it, so it’s still installed",
                    "Quit the app if it’s open, then try again.")
        case "brew uninstall failed, package state unknown":
            return ("Homebrew couldn’t finish uninstalling it, so it may still be installed",
                    "Refresh the app list to check, then try again if it’s still there.")
        case "brew cleanup incomplete, manual removal failed":
            return ("Homebrew no longer lists it, but the app itself couldn’t be removed",
                    "Move the app to the Trash in Finder.")
        case "authentication failed":
            return (reason, "Check your password or Touch ID, then try again.")
        case "permission denied" where mentionsCLI(suggestion):
            return (reason, "Try again, or move the app to the Trash in Finder.")
        default:
            var shownReason = withoutSentences(reason, where: givesCommand)
            // A reason may describe Mole ("protected by Mole safety rules");
            // `userFacing` renames it rather than losing the explanation.
            while shownReason.last == "." || shownReason.last == ";" { shownReason.removeLast() }
            var advice = withoutSentences(suggestion, where: mentionsCLI)
            if advice.hasSuffix(";") { advice = advice.dropLast() + "." }
            return (shownReason.userFacing, advice.userFacing)
        }
    }

    /// `text` unchanged, unless some of its sentences match and are dropped.
    private static func withoutSentences(_ text: String, where matches: (String) -> Bool) -> String {
        let sentences = text
            .replacingOccurrences(of: #"(?<=[.;])\s+"#, with: "\n", options: .regularExpression)
            .split(separator: "\n")
            .map(String.init)
        let kept = sentences.filter { !matches($0) }
        return kept.count == sentences.count ? text : kept.joined(separator: " ")
    }

    /// Tells the person to type something: a shell tool, Terminal, a `--flag`,
    /// a Mole command, or a quoted command line.
    private static func givesCommand(_ line: String) -> Bool {
        line.range(of: #"(?i)\b(brew|sudo|terminal)\b|--[a-z]|\b(mo|mole)\s+(touchid|uninstall|clean|purge|remove|update)\b|`[^`]+`|(?<!\w)['"‘“][a-z][\w.-]* -+[a-z][^'"’”]*['"’”]"#,
                   options: .regularExpression) != nil
    }

    /// Advice that means nothing in dig: a command, or one that names Mole.
    static func mentionsCLI(_ line: String) -> Bool {
        givesCommand(line)
            || line.range(of: #"\bmo\b|\b(?i:mole)\b"#, options: .regularExpression) != nil
    }

    /// The last line Mole wrote to stderr that makes sense outside a
    /// terminal, without colour codes.
    private static func message(_ stderr: String) -> String {
        let line = stderr
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty && !mentionsCLI($0) } ?? ""
        guard !line.isEmpty else { return "The uninstall didn’t finish." }
        return line.prefix(1).uppercased() + line.dropFirst() + (line.hasSuffix(".") ? "" : ".")
    }
}
