import Foundation

/// Moves things to the Trash. Never deletes.
///
/// This is the only code in dig that removes files itself — everything else is
/// Mole's job. `FileManager.trashItem` is used exclusively and `removeItem` is
/// never called, so any mistake dig makes here is undoable by the user from the
/// Finder. That is the whole reason dig is allowed to do this at all.
public enum TrashRemover {

    public struct Outcome: Sendable {
        public let trashed: [ScanCandidate]
        public let failed: [(candidate: ScanCandidate, reason: String)]

        public var trashedBytes: Int { trashed.reduce(0) { $0 + $1.bytes } }
        public var allSucceeded: Bool { failed.isEmpty }
    }

    /// Trashes each candidate, continuing past individual failures.
    ///
    /// A partial result is reported rather than thrown: if 40 of 50 succeed the
    /// user needs to know which 10 did not, not lose the whole outcome to one
    /// permission error.
    public static func trash(_ candidates: [ScanCandidate]) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            var trashed: [ScanCandidate] = []
            var failed: [(ScanCandidate, String)] = []

            for candidate in candidates {
                guard FileManager.default.fileExists(atPath: candidate.path) else {
                    // Vanished between scan and confirm. Not an error worth
                    // showing — the user's goal is already met.
                    continue
                }
                do {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(
                        at: candidate.url, resultingItemURL: &resulting
                    )
                    trashed.append(candidate)
                } catch {
                    failed.append((candidate, error.localizedDescription))
                }
            }
            return Outcome(trashed: trashed, failed: failed)
        }.value
    }
}
