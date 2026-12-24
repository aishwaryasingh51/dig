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
    ///
    /// A port of Mole 1.78's `is_path_whitelisted` (`lib/core/app_protection.sh`):
    /// - ASCII letter case is ignored (APFS is case-insensitive). In an entry with a
    ///   bracket expression only the folders *without* one ignore case;
    /// - a pattern with `?`, `[` or a `*` that is not the last character is matched
    ///   folder by folder (`*` never crosses `/`, `**` spans folders), and a match
    ///   keeps the matched path, everything under it and every ancestor of it;
    /// - a single trailing `*` is a plain prefix match, which does cross `/`;
    /// - anything else is a plain path: itself, its descendants and its ancestors.
    ///
    /// Where this and Mole could disagree, it errs toward keeping.
    public static func protects(_ pattern: String, _ target: String) -> Bool {
        guard !target.isEmpty else { return false }
        var normalisedTarget = collapsed(target)
        if normalisedTarget.hasSuffix("/") { normalisedTarget.removeLast() }
        let isAbsolute = normalisedTarget.hasPrefix("/")
        let hasBracket = pattern.contains("[")
        let pat = hasBracket ? pattern : asciiLowercased(pattern)
        let exactTarget = normalisedTarget
        let tgt = hasBracket ? exactTarget : asciiLowercased(exactTarget)

        // Mole: an empty (root) target is protected by any absolute entry.
        if normalisedTarget.isEmpty { return pat.hasPrefix("/") }
        if pat.isEmpty { return false }
        let targetPrefix = tgt + "/"

        let hasGlobMeta = pat.contains("?") || hasBracket || pat.dropLast().contains("*")
        if hasGlobMeta {
            var check = pat
            if check.contains("\\/") { check = unescapeSlashes(check) }
            check = collapsed(check)
            if check.hasSuffix("/") { check.removeLast() }
            guard isAbsolute else { return false }
            guard check.hasPrefix("/") else { return false }
            if hasBracket {
                // Plain folders before the first wildcard compare folded.
                var lit = literalHead(check)
                if let slash = lit.lastIndex(of: "/") { lit = String(lit[..<slash]) } else { lit = "" }
                if !lit.isEmpty {
                    let foldedLit = asciiLowercased(lit)
                    let foldedTarget = asciiLowercased(exactTarget)
                    let head = String(foldedTarget.prefix(foldedLit.count))
                    if head != foldedLit {
                        return (foldedLit + "/").hasPrefix(foldedTarget + "/")
                    }
                }
                return globPathMatches(exactTarget, check, foldPlain: true)
            }
            if !check.contains("\\") {
                let lit = literalHead(check, stopAtBackslash: false)
                if lit.hasPrefix(targetPrefix) { return true }
                if !tgt.hasPrefix(lit) { return false }
            }
            return globPathMatches(tgt, check, foldPlain: false)
        }

        if pat.hasSuffix("*") {
            if pat.contains("\\") {
                var check = pat
                if check.contains("\\/") { check = unescapeSlashes(check) }
                check = collapsed(check)
                guard isAbsolute, check.hasPrefix("/") else { return false }
                return globPathMatches(tgt, check, foldPlain: false)
            }
            let lit = collapsed(String(pat.dropLast()))
            guard isAbsolute, lit.hasPrefix("/") else { return false }
            return tgt.hasPrefix(lit) || lit.hasPrefix(targetPrefix)
        }

        var check = collapsed(pat)
        if check.hasSuffix("/") { check.removeLast() }
        if check.isEmpty { return isAbsolute }
        return tgt == check || check.hasPrefix(targetPrefix) || tgt.hasPrefix(check + "/")
    }

    // MARK: - Glob matching (Mole's `_mole_glob_*`)

    private static func literalHead(_ s: String, stopAtBackslash: Bool = true) -> String {
        var out = ""
        for ch in s {
            if ch == "*" || ch == "?" || ch == "[" { break }
            if stopAtBackslash, ch == "\\" { break }
            out.append(ch)
        }
        return out
    }

    private static func globPathMatches(_ target: String, _ pattern: String, foldPlain: Bool) -> Bool {
        let beforeMeta = literalHead(pattern)
        var litDir = ""
        if let slash = beforeMeta.lastIndex(of: "/") { litDir = String(beforeMeta[..<slash]) }
        var tRest: Substring
        var pRest: Substring
        if !litDir.isEmpty {
            let cmpDir = foldPlain ? asciiLowercased(litDir) : litDir
            let cmpTarget = foldPlain ? asciiLowercased(target) : target
            if cmpDir == cmpTarget || cmpDir.hasPrefix(cmpTarget + "/") { return true }
            guard cmpTarget.hasPrefix(cmpDir + "/") else { return false }
            tRest = target.dropFirst(litDir.count + 1)
            pRest = pattern.dropFirst(litDir.count + 1)
        } else {
            tRest = target.dropFirst()
            pRest = pattern.dropFirst()
        }
        let tSegs = tRest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let pSegs = pRest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)

        if ("/" + pRest + "/").contains("/**/") {
            return matchFrom(tSegs, 0, pSegs, 0, foldPlain)
        }
        var ti = 0, pi = 0
        while true {
            guard ti < tSegs.count, pi < pSegs.count else { return true }
            if !segmentMatches(tSegs[ti], pSegs[pi], foldPlain) { return false }
            let tDone = ti == tSegs.count - 1
            let pDone = pi == pSegs.count - 1
            if tDone || pDone { return true }
            ti += 1; pi += 1
        }
    }

    private static func matchFrom(_ t: [String], _ ti0: Int, _ p: [String], _ pi0: Int, _ fold: Bool) -> Bool {
        var ti = ti0, pi = pi0
        while ti < t.count, pi < p.count {
            if p[pi] == "**" {
                while pi < p.count, p[pi] == "**" { pi += 1 }
                if pi >= p.count { return true }
                for k in ti..<t.count where matchFrom(t, k, p, pi, fold) { return true }
                return false
            }
            if !segmentMatches(t[ti], p[pi], fold) { return false }
            ti += 1; pi += 1
        }
        return true
    }

    private static func segmentMatches(_ t: String, _ p: String, _ foldPlain: Bool) -> Bool {
        var t = t, p = p
        if foldPlain, !p.contains("[") { t = asciiLowercased(t); p = asciiLowercased(p) }
        if !p.contains(where: { "*?[\\".contains($0) }) { return t == p }
        if !p.contains("\\"), t == p { return true }
        return fnmatch(p, t, 0) == 0
    }

    /// `_mole_glob_unescape_slashes`: an odd backslash before `/` becomes `/`.
    private static func unescapeSlashes(_ raw: String) -> String {
        let chars = Array(raw)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                if chars[i + 1] == "/" { out.append("/") } else { out.append(chars[i]); out.append(chars[i + 1]) }
                i += 2
                continue
            }
            out.append(chars[i]); i += 1
        }
        out = collapsed(out)
        if out != "/", out.hasSuffix("/") { out.removeLast() }
        return out
    }

    private static func collapsed(_ s: String) -> String {
        var p = s
        while p.contains("//") { p = p.replacingOccurrences(of: "//", with: "/") }
        return p
    }

    /// Lowercases ASCII letters only, as Mole's `mole_ascii_lowercase` does.
    static func asciiLowercased(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map {
            ($0.value >= 65 && $0.value <= 90) ? Unicode.Scalar($0.value + 32)! : $0
        }))
    }

    /// Why Mole would drop `pattern` when loading the whitelist, or nil if it
    /// accepts it. A rejected entry protects nothing, so dig must not offer to
    /// "keep" a row whose path would be rejected. Mirrors the checks in
    /// `load_mole_whitelist` (`lib/core/base.sh`).
    public static func rejectionReason(_ pattern: String) -> String? {
        // Mole trims each line, so a leading or trailing space is lost on load
        // and the entry would protect a different path.
        if pattern != pattern.trimmingCharacters(in: .whitespaces) {
            return "Entries with leading or trailing spaces can’t be protected."
        }
        // Mole substitutes a literal $HOME or ${HOME} anywhere in a line.
        if pattern.contains("$HOME") || pattern.contains("${HOME}") {
            return "Entries containing “$HOME” can’t be protected."
        }
        if pattern.contains("..") { return "Entries containing “..” can’t be protected." }
        if pattern.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "Names with hidden characters, such as tabs, can’t be protected. Rename it in Finder and scan again."
        }
        guard pattern.hasPrefix("/") else { return "Only absolute paths can be protected." }
        if pattern.contains("//") { return "Entries with consecutive slashes can’t be protected." }
        let system = ["/System", "/bin", "/sbin", "/usr/bin", "/usr/sbin", "/etc", "/var/db"]
        if pattern == "/" || system.contains(where: { pattern == $0 || pattern.hasPrefix($0 + "/") }) {
            return "Protected system paths can’t be added."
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
