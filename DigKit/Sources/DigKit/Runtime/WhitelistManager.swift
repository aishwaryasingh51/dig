import Foundation

/// Temporarily protects paths from `mo clean` by writing them into Mole's own
/// whitelist, then puts the user's file back exactly as it was.
///
/// ## Why this exists
///
/// Mole's `clean` has no "clean everything except these" flag. What it does
/// have is `~/.config/mole/whitelist`, which `is_path_whitelisted` consults
/// before removing anything. So dig implements selective cleaning by inverting
/// the user's choice: whatever they *deselect* in the review screen is written
/// to the whitelist for the duration of one `mo clean` run.
///
/// ## Why it is written so defensively
///
/// This is the only place dig mutates a file the user owns and may have edited
/// by hand. Losing their whitelist would be a data-loss bug caused by a tool
/// whose whole job is not to lose data. So every run:
///
/// 1. backs the file up, recording whether it existed at all;
/// 2. writes a sentinel naming the session;
/// 3. writes the file as the original contents plus a delimited managed block;
/// 4. runs the caller's work;
/// 5. restores the original and clears the sentinel.
///
/// If dig dies between 3 and 5, the sentinel outlives it and ``recover()`` puts
/// the file back on next launch. If the backup is somehow gone too, recovery
/// falls back to stripping the delimited block, which is why the markers are
/// written even though the backup alone would normally suffice.
///
/// All writes are atomic, so a crash during a write cannot leave a half-file.
public struct WhitelistManager: Sendable {

    public enum WhitelistError: Error, Sendable, CustomStringConvertible {
        /// The work finished, but the user's whitelist could not be put back.
        /// The sentinel remains, so ``WhitelistManager/recover()`` repairs it at
        /// next launch.
        case restoreFailed(underlying: any Error)
        /// An earlier session is still unrestored and repair failed. Nothing was
        /// changed: the backup of the user's real file is left exactly as it was.
        case unrestoredSession(underlying: (any Error)?)

        public var description: String {
            func why(_ error: (any Error)?) -> String {
                guard let error else { return "" }
                var text = error.localizedDescription.userFacing
                if !text.hasSuffix(".") { text += "." }
                return " The reason: \(text)"
            }
            return switch self {
            case .restoreFailed(let error):
                "Your protected list couldn’t be put back as it was, so items you chose to keep may not be protected.\(why(error)) Choose Try Repair Again."
            case .unrestoredSession(let error):
                "Your protected list is still unrepaired from an earlier clean, so nothing was cleaned.\(why(error)) Choose Try Repair Again."
            }
        }
    }

    /// `~/.config/mole/whitelist` under the given home.
    public let whitelistURL: URL
    /// Where dig keeps the backup and sentinel.
    public let stateDirectory: URL

    private static let beginMarker = "# >>> dig managed block — do not edit by hand"
    private static let endMarker = "# <<< dig managed block"

    public init(home: URL = URL(filePath: NSHomeDirectory()), stateDirectory: URL? = nil) {
        self.whitelistURL = home.appending(path: ".config/mole/whitelist")
        self.stateDirectory = stateDirectory
            ?? URL.applicationSupportDirectory.appending(path: "dig", directoryHint: .isDirectory)
    }

    /// Where the whitelist's bytes actually live. Users who keep dotfiles in a
    /// repo (Stow and similar) have `~/.config/mole/whitelist` as a symlink; an
    /// atomic write to the link path would replace the link with a plain file,
    /// silently detaching it from their repo. Mole reads through the link, so
    /// dig reads and writes the target.
    private var fileURL: URL { whitelistURL.resolvingSymlinksInPath() }

    private var backupURL: URL { stateDirectory.appending(path: "whitelist.backup") }
    private var sentinelURL: URL { stateDirectory.appending(path: "whitelist.inprogress") }

    // MARK: - Scoped protection

    /// Runs `body` with `paths` protected, restoring the user's file afterwards
    /// whether `body` succeeds, throws, or is cancelled.
    ///
    /// Scoped rather than begin/end on purpose: there is no way for a caller to
    /// forget the restore.
    /// `isolation` makes the body run in the caller's actor context rather than
    /// hopping out of it, so a `@MainActor` model can pass a closure that
    /// touches its own state without it having to be `Sendable`.
    ///
    /// - Parameter baseline: Mole's *effective* whitelist, from
    ///   ``MoleWhitelist/saved(_:)``. Written above the managed block when the
    ///   user has no whitelist file. This is not optional in spirit: Mole treats
    ///   an existing file as the complete set and drops its built-in defaults
    ///   (Ollama models, Gradle and JetBrains caches…), so creating the file
    ///   with only dig's block would expose everything those defaults protect.
    ///   When the file already exists it *is* the effective set, and the
    ///   baseline is ignored.
    ///
    /// With no paths to protect, the whitelist is not touched at all.
    public func withProtectedPaths<T>(
        _ paths: [String],
        baseline: [String] = [],
        isolation: isolated (any Actor)? = #isolation,
        _ body: () async throws -> T
    ) async throws -> T {
        guard !paths.isEmpty else { return try await body() }

        let session = Session(
            id: UUID().uuidString,
            whitelistPath: whitelistURL.path(percentEncoded: false),
            backupPath: backupURL.path(percentEncoded: false),
            originalExisted: FileManager.default.fileExists(
                atPath: whitelistURL.path(percentEncoded: false)
            ),
            startedAt: Date()
        )

        do {
            try begin(session: session, protecting: paths, baseline: baseline)
        } catch let error as WhitelistError {
            // An unrestored earlier session: its backup is the only good copy
            // of the user's file. Leave everything alone.
            if case .unrestoredSession = error { throw error }
            try? end(session: session)
            throw error
        } catch {
            // A begin that failed partway may have left a sentinel or a half
            // state behind; undo it now rather than at next launch, or the
            // whitelist editor stays locked until then.
            try? end(session: session)
            throw error
        }
        let result: T
        do {
            result = try await body()
        } catch {
            // Restore even on cancellation; a half-applied whitelist is worse
            // than the operation not having happened. The body's error wins; if
            // the restore also fails, the sentinel stays on disk, which
            // ``hasUnrestoredSession`` reports and ``recover()`` repairs.
            try? end(session: session)
            throw error
        }
        do {
            try end(session: session)
        } catch {
            // The work ran but the user's file was not put back. Say so rather
            // than swallow it; the sentinel and backup are still on disk.
            throw WhitelistError.restoreFailed(underlying: error)
        }
        return result
    }

    /// True while a session's sentinel is on disk, i.e. a restore did not
    /// finish. ``recover()`` clears it at next launch.
    public var hasUnrestoredSession: Bool {
        FileManager.default.fileExists(atPath: sentinelURL.path(percentEncoded: false))
    }

    // MARK: - Recovery

    public enum RecoveryOutcome: Sendable, Equatable {
        case nothingToDo
        /// A previous run died; the user's file has been put back.
        case restored(sessionID: String)
        /// A previous run died and the backup was missing, so the managed block
        /// was stripped instead.
        case strippedManagedBlock(sessionID: String)
    }

    /// Call once at launch, before anything reads or writes the whitelist.
    @discardableResult
    public func recover() throws -> RecoveryOutcome {
        guard let data = try? Data(contentsOf: sentinelURL),
              let session = try? JSONDecoder().decode(Session.self, from: data)
        else { return .nothingToDo }

        if FileManager.default.fileExists(atPath: backupURL.path(percentEncoded: false)) {
            try restoreFromBackup(session: session)
            try clearState()
            return .restored(sessionID: session.id)
        }

        try stripManagedBlock()
        try clearState()
        return .strippedManagedBlock(sessionID: session.id)
    }

    // MARK: - Phases

    /// Internal rather than private so tests can stage a genuine interrupted
    /// session — applying the block and sentinel with no restore, which is the
    /// on-disk state a crash leaves. Throwing inside `withProtectedPaths` would
    /// not reproduce it, because that path restores by design.
    func begin(session: Session, protecting paths: [String], baseline: [String] = []) throws {
        // An earlier session that never restored leaves dig's block in the
        // file. Starting over would read that polluted file as "the original"
        // and overwrite the one good backup. Repair first; if that fails,
        // refuse and touch nothing.
        if hasUnrestoredSession {
            var failure: (any Error)?
            do { try recover() } catch { failure = error }
            if hasUnrestoredSession { throw WhitelistError.unrestoredSession(underlying: failure) }
        }
        try FileManager.default.createDirectory(
            at: stateDirectory, withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: whitelistURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )

        // Raw bytes, and a hard failure if an existing file cannot be read.
        // Treating "could not read" as "empty" once meant a non-UTF-8 or
        // unreadable whitelist was replaced by dig's block alone — Mole then
        // cleaned without the user's protections — and "restored" as empty.
        let original: Data = session.originalExisted ? try Data(contentsOf: fileURL) : Data()

        // Backup first: if anything below fails, the user's file is already safe.
        try original.write(to: backupURL, options: .atomic)
        try JSONEncoder().encode(session).write(to: sentinelURL, options: .atomic)

        // No file means Mole's defaults are in force. Carry them into the
        // file being created, or creating it would switch them off.
        let base = session.originalExisted ? original : Data(Self.baselineText(baseline).utf8)

        try writePreservingMode(Self.compose(original: base, protecting: paths), to: fileURL)
    }

    /// Atomic write that keeps the file's permission mode. A replace-by-rename
    /// gives the new file default permissions, which would silently loosen a
    /// whitelist the user had set to 0600. The mode is read from the real file
    /// behind any symlink, and applied before anything else can read it.
    private func writePreservingMode(_ data: Data, to url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        let mode = (try? FileManager.default.attributesOfItem(atPath: target.path(percentEncoded: false)))?[.posixPermissions]
        try data.write(to: url, options: .atomic)
        if let mode {
            try FileManager.default.setAttributes(
                [.posixPermissions: mode], ofItemAtPath: url.resolvingSymlinksInPath().path(percentEncoded: false)
            )
        }
    }

    private func end(session: Session) throws {
        try restoreFromBackup(session: session)
        try clearState()
    }

    private func restoreFromBackup(session: Session) throws {
        if session.originalExisted {
            // A missing backup must never become an empty file written over
            // the user's own: that is exactly the loss this type exists to
            // prevent. Strip dig's block instead and keep everything else.
            guard let backup = try? Data(contentsOf: backupURL) else {
                try stripManagedBlock()
                return
            }
            try writePreservingMode(backup, to: fileURL)
        } else {
            // The user had no whitelist before dig ran. Leaving an empty file
            // behind would be a visible, if harmless, change to their config.
            try removeIfPresent(fileURL)
        }
    }

    /// Unlike `try?`, a failed removal must stop the restore: otherwise the
    /// sentinel is cleared while dig's block is still in the file.
    private func removeIfPresent(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: url)
    }

    /// Last-resort restore: remove dig's block and keep everything else.
    private func stripManagedBlock() throws {
        guard let current = try? Data(contentsOf: fileURL) else { return }
        let cleaned = Self.removingManagedBlock(from: current)
        guard cleaned != current else { return }   // no block: nothing of dig's to remove

        if cleaned.allSatisfy({ $0 == 0x0A || $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) {
            try removeIfPresent(fileURL)
        } else {
            try writePreservingMode(cleaned, to: fileURL)
        }
    }

    private func clearState() throws {
        try? FileManager.default.removeItem(at: sentinelURL)
        try? FileManager.default.removeItem(at: backupURL)
    }

    // MARK: - Text handling

    /// The user's bytes untouched, then dig's block. Bytes, not text, so a
    /// file that is not valid UTF-8 survives exactly.
    static func compose(original: Data, protecting paths: [String]) -> Data {
        var out = original
        if let last = out.last, last != 0x0A { out.append(0x0A) }
        out.append(contentsOf: Array(compose(original: "", protecting: paths).utf8))
        return out
    }

    static func compose(original: String, protecting paths: [String]) -> String {
        var out = original
        if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
        out += beginMarker + "\n"
        // De-duplicate but keep the review screen's ordering, which the user
        // chose and may recognise.
        var seen = Set<String>()
        for path in paths where seen.insert(path).inserted {
            out += path + "\n"
        }
        out += endMarker + "\n"
        return out
    }

    static func baselineText(_ patterns: [String]) -> String {
        guard !patterns.isEmpty else { return "" }
        return "# Mole's effective protections, carried by dig while it cleans\n"
            + patterns.joined(separator: "\n") + "\n"
    }

    /// Byte-level version: lines outside dig's markers are kept verbatim,
    /// whatever their encoding.
    static func removingManagedBlock(from data: Data) -> Data {
        var kept: [Data] = []
        var inside = false
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: false) {
            let trimmed = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(beginMarker) { inside = true; continue }
            if trimmed.hasPrefix(endMarker) { inside = false; continue }
            if !inside { kept.append(Data(line)) }
        }
        if kept.last?.isEmpty == true { kept.removeLast() }
        guard !kept.isEmpty else { return Data() }
        var out = Data(kept.joined(separator: [0x0A]))
        out.append(0x0A)
        return out
    }

    static func removingManagedBlock(from text: String) -> String {
        var kept: [String] = []
        var inside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(beginMarker) { inside = true; continue }
            if trimmed.hasPrefix(endMarker) { inside = false; continue }
            if !inside { kept.append(String(line)) }
        }
        // split(omittingEmptySubsequences: false) leaves a trailing "" for a
        // text ending in a newline; drop it so the file does not grow a blank
        // line each time through.
        if kept.last?.isEmpty == true { kept.removeLast() }
        return kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n"
    }

    struct Session: Codable, Sendable {
        let id: String
        let whitelistPath: String
        let backupPath: String
        let originalExisted: Bool
        let startedAt: Date
    }
}
