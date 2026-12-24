import Foundation

/// Runs a command with administrator access, entirely inside dig.
///
/// The person authenticates once per run: with Touch ID through macOS's own
/// dialog when Touch ID for sudo is on, otherwise with the password they type
/// into dig. `dig-admin.sh` does that with `sudo -v` and then runs the command
/// with a private controlling terminal so the approval covers every `sudo`
/// inside it — while stdin and stdout stay pipes, so no prompt or menu can
/// appear. See the script for why.
///
/// The password is written once to the wrapper's stdin and never stored,
/// logged or passed as an argument or environment variable.
public enum AdminAccess {

    /// The wrapper's exit status when access was not granted.
    public static let deniedExitCode: Int32 = 77

    public enum AdminError: Error, CustomStringConvertible {
        case denied
        case wrapperMissing

        public var description: String {
            switch self {
            case .denied: "Administrator access wasn’t granted, so nothing was changed."
            case .wrapperMissing: "Part of dig is missing from the app. Reinstall dig."
            }
        }
    }

    static var wrapperURL: URL? {
        Bundle.module.url(forResource: "dig-admin", withExtension: "sh")
    }

    /// `invocation`, run with administrator access. An empty `password` lets
    /// macOS ask (Touch ID); any `standardInput` follows the password line.
    public static func wrap(_ invocation: MoleInvocation, password: String) throws -> MoleInvocation {
        guard let wrapper = wrapperURL else { throw AdminError.wrapperMissing }
        // A newline would end the password line early and feed the rest to
        // the command; a password cannot contain one anyway.
        let line = password.replacingOccurrences(of: "\n", with: "")
        return MoleInvocation(
            executable: URL(filePath: "/bin/bash"),
            arguments: [wrapper.path(percentEncoded: false), invocation.executable.path(percentEncoded: false)]
                + invocation.arguments,
            environmentOverrides: invocation.environmentOverrides,
            standardInput: line + "\n" + (invocation.standardInput ?? "")
        )
    }

    /// Whether macOS will offer Touch ID for sudo — so dig can let the system
    /// dialog ask instead of asking for a password itself. Reads the same PAM
    /// files Mole's `touchid status` reads; both are world-readable.
    public static func touchIDForSudo() -> Bool {
        for file in ["/etc/pam.d/sudo_local", "/etc/pam.d/sudo"] {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            let active = text.split(separator: "\n").contains { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("#") && trimmed.contains("pam_tid.so")
            }
            if active { return true }
        }
        return false
    }
}
