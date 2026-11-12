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
        case finished(reclaimed: String, items: Int)
        /// The user stopped the run. Mole may have removed some items first.
        case stopped
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var list: CleanList?

    /// Paths the user unticked. These get whitelisted for the run.
    private(set) var protectedPaths: Set<String> = []

    private let client: MoleClient
    private let whitelist: WhitelistManager
    let gate: OperationGate

    init(client: MoleClient, gate: OperationGate, whitelist: WhitelistManager = WhitelistManager()) {
        self.client = client
        self.gate = gate
        self.whitelist = whitelist
    }

    // MARK: - Selection

    func isSelected(_ candidate: CleanCandidate) -> Bool {
        !protectedPaths.contains(candidate.path)
    }

    func toggle(_ candidate: CleanCandidate) {
        if protectedPaths.contains(candidate.path) {
            protectedPaths.remove(candidate.path)
        } else {
            protectedPaths.insert(candidate.path)
        }
    }

    func setCategory(_ category: CleanList.Category, selected: Bool) {
        for candidate in category.candidates {
            if selected {
                protectedPaths.remove(candidate.path)
            } else {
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

    // MARK: - Totals

    var selectedCandidates: [CleanCandidate] {
        (list?.allCandidates ?? []).filter(isSelected)
    }

    var selectedCount: Int { selectedCandidates.count }
    var selectedBytes: Int { selectedCandidates.reduce(0) { $0 + $1.bytes } }
    var protectedCount: Int { protectedPaths.count }

    /// Candidates Mole listed that dig could not parse. Surfaced rather than
    /// hidden — an incomplete preview the user believes is complete is worse
    /// than an honest gap.
    var unreadableLineCount: Int { list?.malformedLines.count ?? 0 }

    var canClean: Bool {
        if case .reviewing = phase { return selectedCount > 0 && gate.isAvailable(to: .clean) }
        return false
    }

    // MARK: - Actions

    func scan() async {
        phase = .scanning
        protectedPaths = []
        do {
            let preview = try await client.cleanPreview()
            list = preview
            phase = .reviewing
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    /// Starts the clean under the operation gate, so it can be stopped from
    /// here or by quitting, and nothing else destructive runs alongside it.
    func clean() {
        guard case .reviewing = phase else { return }
        gate.start(.clean) { [self] in await performClean() }
    }

    func stop() async {
        guard gate.active == .clean else { return }
        await gate.cancelActive()
    }

    private func performClean() async {
        let reclaiming = ByteString.format(selectedBytes)
        let count = selectedCount
        phase = .cleaning

        do {
            // Mole's effective protections, defaults included. Read before the
            // block goes in, and fail closed: cleaning without them would
            // switch off every default the preview was computed with.
            let baseline = protectedPaths.isEmpty
                ? []
                : try await MoleWhitelist(executable: client.executable, home: client.home)
                    .saved(.clean)
            try await whitelist.withProtectedPaths(Array(protectedPaths), baseline: baseline) {
                try await MoleProcess.runChecked(cleanInvocation())
            }
            phase = Task.isCancelled ? .stopped : .finished(reclaimed: reclaiming, items: count)
        } catch {
            // Cancellation terminates `mo clean`, which then exits non-zero;
            // that is a stop the user asked for, not a failure.
            phase = Task.isCancelled ? .stopped : .failed(String(describing: error))
        }
    }

    func reset() {
        phase = .idle
        list = nil
        protectedPaths = []
    }

    private func cleanInvocation() -> MoleInvocation {
        MoleInvocation(
            executable: client.executable,
            arguments: ["clean"],
            environmentOverrides: ["HOME": client.home.path(percentEncoded: false)]
        )
    }
}
