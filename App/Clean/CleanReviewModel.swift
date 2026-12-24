import Foundation
import Observation
import DigKit

/// Drives the Clean review screen.
///
/// The selection model is inverted relative to what the UI shows. Mole cleans
/// everything it finds; dig cannot ask it to clean a subset. What dig *can* do
/// is protect paths via the whitelist. So the screen presents "what will be
/// removed" with everything ticked, and the set this model actually tracks is
/// the **deselected** paths — the ones to protect for the duration of the run.
///
/// That asymmetry is deliberate and load-bearing: if dig loses track of a
/// deselection, an item the user saw in the preview gets cleaned. If it were the
/// other way round — tracking an allow-list and passing it to a delete command —
/// a lost entry could mean deleting something the user never saw.
///
/// Neither failure is recoverable: `mo clean` deletes permanently, never via the
/// Trash. The view confirms before cleaning and says so.
@Observable
@MainActor
final class CleanReviewModel {

    enum Phase: Equatable {
        case idle
        case scanning
        case reviewing
        case cleaning
        case finished(CleanResult)
        /// The user stopped the run. Mole may have removed some items first.
        case stopped
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var list: CleanList?
    /// `mo clean --external`: an external drive's OS metadata instead of this
    /// Mac. Nil for a normal clean.
    private(set) var externalVolume: URL?
    /// When the preview on screen was taken.
    private(set) var scannedAt: Date?
    /// `mo clean`'s own output, streamed while it runs.
    private(set) var log: [String] = []
    /// One-line note shown above the review list, e.g. after an automatic rescan.
    private(set) var notice: String?

    /// `mo clean` rescans when it runs; it does not replay this preview. The
    /// older the preview, the more likely Mole finds things the user never
    /// saw, so past this age dig rescans before letting a clean start.
    static let maximumPreviewAge: TimeInterval = 10 * 60

    var isPreviewStale: Bool {
        guard let scannedAt else { return true }
        return Date().timeIntervalSince(scannedAt) > Self.maximumPreviewAge
    }

    /// Paths the user unticked. These get whitelisted for the run.
    private(set) var protectedPaths: Set<String> = []

    /// Set at launch when an interrupted clean left the protected list in an
    /// unknown state; cleared once the person has read the warning. Without it
    /// a clean could run against protections the person did not choose.
    var isBlockedByRecovery = false

    /// A clean ran but dig could not put the protected list back. The leftover
    /// session is repaired at next launch; until then Clean stays locked.
    private(set) var protectedListNeedsRepair = false

    /// Asks the list's owner to finish an interrupted restore. Unlocks Clean
    /// only when nothing unrestored remains on disk; returns whether it did.
    /// Lets the window's launch banner drop once a repair has worked.
    var onRepaired: (() -> Void)?

    @discardableResult
    func tryRepair() -> Bool {
        do { try whitelist.recover() } catch { /* judged by what remains on disk */ }
        guard !whitelist.hasUnrestoredSession else { return false }
        protectedListNeedsRepair = false
        isBlockedByRecovery = false
        onRepaired?()
        return true
    }

    static let repairWarningTitle = "Your protected list wasn’t put back"
    static let repairWarningMessage = "dig could not put your list of protected caches back as it was, so items you chose to keep may not be protected. Cleaning stays locked until it is repaired. Choose Try Repair Again; if that keeps failing, check that your disk isn’t full and that you can save files in your home folder, or restart dig."

    private func noteRestoreFailure() {
        protectedListNeedsRepair = true
        isBlockedByRecovery = true
    }

    private let client: MoleClient
    private let whitelist: WhitelistManager
    let gate: OperationGate

    init(client: MoleClient, gate: OperationGate, whitelist: WhitelistManager = WhitelistManager()) {
        self.client = client
        self.gate = gate
        self.whitelist = whitelist
    }

    // MARK: - Selection
    //
    // What a row shows is what Mole will *actually* do, not just what was
    // clicked. Mole's matcher keeps everything under a kept directory, and
    // keeps every ancestor of a kept path — so unticking one row can keep
    // others. `WhitelistMatch` mirrors those rules and is tested against
    // Mole's own function.

    /// True when Mole will remove this row.
    func isSelected(_ candidate: CleanCandidate) -> Bool { keeper(of: candidate) == nil }

    /// The unticked path that keeps this row, or nil if it will be removed.
    func keeper(of candidate: CleanCandidate) -> String? {
        if protectedPaths.contains(candidate.path) { return candidate.path }
        return protectedPaths.first { WhitelistMatch.protects($0, candidate.path) }
    }

    /// Kept only because of *another* row the user unticked; ticking it alone
    /// cannot change that, so the UI shows the reason instead of a live box.
    func isKeptIndirectly(_ candidate: CleanCandidate) -> Bool {
        guard let keeper = keeper(of: candidate) else { return false }
        return keeper != candidate.path
    }

    /// Why this row cannot be kept, if Mole would ignore its path in a
    /// whitelist. Unticking it would silently do nothing.
    func cannotKeepReason(_ candidate: CleanCandidate) -> String? {
        WhitelistMatch.rejectionReason(candidate.path)
    }

    func toggle(_ candidate: CleanCandidate) {
        if protectedPaths.contains(candidate.path) {
            protectedPaths.remove(candidate.path)
        } else if !isKeptIndirectly(candidate), cannotKeepReason(candidate) == nil {
            protectedPaths.insert(candidate.path)
        }
    }

    func setCategory(_ category: CleanList.Category, selected: Bool) {
        for candidate in category.candidates {
            if selected {
                protectedPaths.remove(candidate.path)
            } else if cannotKeepReason(candidate) == nil {
                protectedPaths.insert(candidate.path)
            }
        }
    }

    func selectionState(of category: CleanList.Category) -> SelectionState {
        let selected = category.candidates.count { isSelected($0) }
        if selected == 0 { return .none }
        if selected == category.candidates.count { return .all }
        return .some
    }

    enum SelectionState { case none, some, all }

    // MARK: - Browsing

    var search = ""
    /// Show only rows Mole will keep, to review the unticks before cleaning.
    var showingKeptOnly = false

    var isFiltering: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty || showingKeptOnly }

    /// Categories biggest first, each holding only the rows that pass the
    /// current filter; empty categories are dropped while filtering.
    var displayedCategories: [CleanList.Category] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return (list?.categories ?? [])
            .sorted { $0.bytes > $1.bytes }
            .compactMap { category in
                guard isFiltering else { return category }
                let rows = category.candidates.filter { candidate in
                    (query.isEmpty || candidate.path.lowercased().contains(query))
                        && (!showingKeptOnly || !isSelected(candidate))
                }
                return rows.isEmpty ? nil : CleanList.Category(name: category.name, candidates: rows)
            }
    }

    // MARK: - Totals

    var selectedCandidates: [CleanCandidate] {
        (list?.allCandidates ?? []).filter(isSelected)
    }

    var selectedCount: Int { selectedCandidates.count }
    /// Rows counted under an ancestor add nothing: their bytes are already in it.
    var selectedBytes: Int { selectedCandidates.reduce(0) { $0 + $1.countedBytes } }
    /// Rows Mole will leave alone, including ones kept by another row.
    var protectedCount: Int { (list?.count ?? 0) - selectedCount }

    /// Items Mole listed that dig could not offer as rows. Named rather than
    /// hidden — an incomplete preview the user believes is complete is worse
    /// than an honest gap.
    private(set) var unkeepable: [UnkeepableItem] = []
    /// Those that would be deleted as things are ticked now.
    var unkeepableAtRisk: [UnkeepableItem] { UnkeepableText.atRisk(unkeepable, kept: protectedPaths) }

    var canClean: Bool {
        if case .reviewing = phase { return !isBlockedByRecovery && selectedCount > 0 && gate.isAvailable(to: .clean) }
        return false
    }

    // MARK: - Actions

    /// Starts a review of an external drive (nil returns to this Mac).
    func scan(externalVolume: URL?) async {
        self.externalVolume = externalVolume
        await scan()
    }

    func scan() async {
        // Two dry runs at once would write the same clean-list.txt.
        if case .scanning = phase { return }
        phase = .scanning
        // Unticks are protection the person chose (invariant 3a): keep the ones
        // that are still listed rather than silently undoing a careful review.
        let kept = protectedPaths
        protectedPaths = []
        notice = nil
        showingKeptOnly = false
        do {
            let preview = try await client.cleanPreview(externalVolume: externalVolume)
            list = preview
            let home = client.home.path(percentEncoded: false)
            unkeepable = preview.droppedItems.map { UnkeepableItem($0, home: home) }
            protectedPaths = kept.intersection(Set(preview.allCandidates.map(\.path)))
            scannedAt = Date()
            phase = .reviewing
        } catch {
            phase = .failed(ErrorText.describe(error))
        }
    }

    /// Starts the clean under the operation gate, so it can be stopped from
    /// here or by quitting, and nothing else destructive runs alongside it.
    func clean() {
        guard case .reviewing = phase, !isBlockedByRecovery else { return }
        // Checked again here, not only when the dialog opened: a confirmation
        // left open past the limit must not run against the old preview.
        if isPreviewStale {
            Task { await refreshStalePreview() }
            return
        }
        gate.start(.clean) { [self] in await performClean() }
    }

    /// Replaces a stale preview, keeping the user's unticks for paths that are
    /// still listed, so a rescan does not silently undo their choices.
    func refreshStalePreview() async {
        await scan()
        guard case .reviewing = phase else { return }
        notice = "The preview was more than 10 minutes old, so dig looked again. Check the list before cleaning."
    }

    func stop() async {
        guard gate.active == .clean else { return }
        await gate.cancelActive()
    }

    private func performClean() async {
        let estimate = CleanResult(estimatedBytes: selectedBytes, items: selectedCount)
        let startedAt = Date()
        log = []
        phase = .cleaning

        do {
            // Mole's effective protections, defaults included. Read before the
            // block goes in, and fail closed: cleaning without them would
            // switch off every default the preview was computed with.
            let baseline = protectedPaths.isEmpty
                ? []
                : try await MoleWhitelist(executable: client.executable, home: client.home)
                    .saved(.clean)
            do {
                try await whitelist.withProtectedPaths(Array(protectedPaths), baseline: baseline) {
                    try await streamClean()
                }
            } catch WhitelistManager.WhitelistError.restoreFailed {
                // The clean itself finished; only the put-back failed. Show the
                // result, with the warning, rather than a generic failure.
                noteRestoreFailure()
            }
            if Task.isCancelled {
                phase = .stopped
            } else {
                phase = .finished(await actualResult(since: startedAt) ?? estimate)
            }
        } catch {
            // The body failed (or was stopped); if the restore also failed the
            // sentinel is still on disk.
            if whitelist.hasUnrestoredSession { noteRestoreFailure() }
            // Cancellation terminates `mo clean`, which then exits non-zero;
            // that is a stop the user asked for, not a failure.
            // A protected-list error already says what happened and what to do.
            phase = Task.isCancelled
                ? .stopped
                : error is WhitelistManager.WhitelistError
                ? .failed(ErrorText.describe(error))
                : .failed("\(ErrorText.describe(error))\n\ndig puts your list of protected caches back after every clean. If that could not finish, dig repairs it the next time it opens.\(protectedListNeedsRepair ? "\n\n" + Self.repairWarningMessage : "")")
        }
    }

    func reset() {
        externalVolume = nil
        phase = .idle
        list = nil
        unkeepable = []
        protectedPaths = []
    }

    /// Runs `mo clean`, appending its output to ``log`` as it arrives.
    private func streamClean() async throws {
        let watch = MoleStream.lines(cleanInvocation())
        try await withTaskCancellationHandler {
            for try await line in watch.stream {
                let text = line.strippingANSI().trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                log.append(text)
                if log.count > 500 { log.removeFirst(log.count - 500) }
            }
        } onCancel: {
            watch.stop()
        }
    }

    /// What Mole says it actually did, from its own history — not dig's
    /// estimate from the preview. Nil when history has no session from this
    /// run, in which case the estimate is shown and labelled as one.
    private func actualResult(since start: Date) async -> CleanResult? {
        guard let history = try? await client.history(limit: 3) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let session = history.sessions.first { session in
            guard session.command == "clean",
                  let began = formatter.date(from: session.startedAt) else { return false }
            return began >= start.addingTimeInterval(-5)
        }
        return session.map(CleanResult.init(session:))
    }

    private func cleanInvocation() -> MoleInvocation {
        MoleInvocation(
            executable: client.executable,
            arguments: MoleClient.cleanArguments(externalVolume: externalVolume) + MoleOptions.debugArguments,
            environmentOverrides: ["HOME": client.home.path(percentEncoded: false)]
        )
    }
}

/// The outcome shown when a clean finishes.
struct CleanResult: Equatable {
    /// Human size string.
    let size: String
    let items: Int
    let removed: Int?
    let skipped: Int?
    let failed: Int?
    /// True when the numbers came from Mole's history rather than the preview.
    let isActual: Bool

    init(estimatedBytes: Int, items: Int) {
        size = ByteString.format(estimatedBytes)
        self.items = items
        removed = nil; skipped = nil; failed = nil
        isActual = false
    }

    init(session: HistoryLog.Session) {
        size = session.size.isEmpty ? "—" : session.size
        items = session.items
        removed = session.actions.removed + session.actions.trashed
        skipped = session.actions.skipped
        failed = session.actions.failed
        isActual = true
    }
}
