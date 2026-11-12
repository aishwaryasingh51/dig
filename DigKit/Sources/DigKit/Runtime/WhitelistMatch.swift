import Foundation

/// What a whitelist entry protects, mirroring Mole's `is_path_whitelisted`
/// (`lib/core/app_protection.sh`) so dig can show the user what a deselection
/// will *really* keep. `WhitelistMatchTests` checks every rule here against
/// Mole's own function.
///
/// Two rules are easy to get wrong:
/// - a kept plain directory keeps **everything under it**;
/// - a kept path keeps **every ancestor** of it — unticking one file inside a
///   cache directory keeps the whole directory.
public enum WhitelistMatch {

    /// True when `pattern` (already expanded, as Mole holds it) protects `target`.
    public static func protects(_ pattern: String, _ target: String) -> Bool {
        let target = normalised(target)
        let pattern = normalised(pattern)
        guard !target.isEmpty, !pattern.isEmpty else { return false }

        let hasGlob = pattern.contains { $0 == "*" || $0 == "?" || $0 == "[" }

        if target == pattern { return true }
        if hasGlob, fnmatch(pattern, target, 0) == 0 { return true }
        // Target is an ancestor of the pattern: kept to preserve its child.
        if pattern.hasPrefix(target + "/") { return true }
        // Target is inside a plain (non-glob) pattern.
        if !hasGlob, target.hasPrefix(pattern + "/") { return true }
        return false
    }

    /// Why Mole would drop `pattern` when loading the whitelist, or nil if it
    /// accepts it. A rejected entry protects nothing, so dig must not offer to
    /// "keep" a row whose path would be rejected. Mirrors the checks in
    /// `load_mole_whitelist` (`lib/core/base.sh`).
    public static func rejectionReason(_ pattern: String) -> String? {
        if pattern.contains("..") { return "Mole refuses whitelist entries containing “..”." }
        if pattern.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "Mole refuses whitelist entries containing control characters."
        }
        guard pattern.hasPrefix("/") else { return "Mole only accepts absolute paths." }
        if pattern.contains("//") { return "Mole refuses whitelist entries with consecutive slashes." }
        let system = ["/System", "/bin", "/sbin", "/usr/bin", "/usr/sbin", "/etc", "/var/db"]
        if pattern == "/" || system.contains(where: { pattern == $0 || pattern.hasPrefix($0 + "/") }) {
            return "Mole refuses to whitelist protected system paths."
        }
        return nil
    }

    /// Trailing slash removed and consecutive slashes collapsed, as Mole does.
    static func normalised(_ path: String) -> String {
        var p = path
        while p.contains("//") { p = p.replacingOccurrences(of: "//", with: "/") }
        if p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
