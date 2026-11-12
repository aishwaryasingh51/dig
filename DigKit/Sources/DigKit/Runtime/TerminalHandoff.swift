import Foundation
import AppKit

/// Runs a Mole command in Terminal, where a person can answer it.
///
/// ## Why dig does not answer these itself
///
/// Some commands insist on a human at a real terminal, on purpose:
/// - `mo uninstall` (1.71+) refuses to confirm without a TTY — "a script or
///   agent could confirm an uninstall nobody reviewed. Only a real terminal may
///   answer." Faking a terminal to press Enter would defeat that safeguard.
/// - Anything that calls `sudo` needs a TTY for the password; dig has no
///   privileged helper (that needs a Developer ID certificate).
///
/// So dig writes a `.command` script and lets Terminal run it. Opening a
/// `.command` file needs no Automation permission, unlike scripting Terminal
/// through AppleScript. The script shows the exact command line first, so what
/// the user confirms in Terminal is visibly what dig said it would run.
public enum TerminalHandoff {

    /// Single-quotes `value` for Bash; safe for any content, including quotes,
    /// `$`, backticks and newlines.
    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The command as a person would type it, for display. Quotes only the
    /// arguments that need it, so the common case reads naturally.
    public static func displayLine(executable: URL, arguments: [String]) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:@%+,"))
        let words = [executable.lastPathComponent] + arguments.map { arg in
            !arg.isEmpty && arg.unicodeScalars.allSatisfy(safe.contains) ? arg : shellQuote(arg)
        }
        return words.joined(separator: " ")
    }

    /// The script Terminal runs.
    static func script(executable: URL, arguments: [String], title: String, pauseAtEnd: Bool = true) -> String {
        let command = ([executable.path(percentEncoded: false)] + arguments).map(shellQuote).joined(separator: " ")
        let shown = displayLine(executable: executable, arguments: arguments)
        var lines = [
            "#!/bin/bash",
            "# Written by dig: \(title.replacingOccurrences(of: "\n", with: " "))",
            "cd \"$HOME\" 2>/dev/null || cd /",
            "printf '%s\\n' 'dig opened this window to run:' \(shellQuote("  " + shown)) ''",
            command,
            "status=$?",
        ]
        if pauseAtEnd {
            lines += [
                "echo",
                "printf '%s' \"Finished (exit $status). Close this window to return to dig.\"",
                "echo",
            ]
        }
        lines.append("exit $status")
        return lines.joined(separator: "\n") + "\n"
    }

    public enum HandoffError: Error, CustomStringConvertible {
        case terminalMissing
        public var description: String { "dig could not find Terminal to run the command in." }
    }

    /// Writes the script to a private directory and opens it in Terminal.
    @MainActor
    public static func open(executable: URL, arguments: [String], title: String) async throws {
        let directory = URL.applicationSupportDirectory
            .appending(path: "dig/handoff", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Keep the directory from growing, but only remove scripts old enough
        // that Terminal has long since read them: deleting a fresh one would
        // break a handoff made a moment earlier.
        let cutoff = Date().addingTimeInterval(-600)
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for old in entries {
            let modified = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff { try? FileManager.default.removeItem(at: old) }
        }
        let url = directory.appending(path: "\(UUID().uuidString).command")
        try Data(script(executable: executable, arguments: arguments, title: title).utf8)
            .write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path(percentEncoded: false))

        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            throw HandoffError.terminalMissing
        }
        _ = try await NSWorkspace.shared.open(
            [url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()
        )
    }
}
