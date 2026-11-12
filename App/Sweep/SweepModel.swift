import Foundation
import Observation
import DigKit

/// Shared model for Purge (build artifacts) and Installers.
///
/// Both go through `MoleScanner`, which sources Mole's own shell libraries and
/// calls its scan and removal functions. Neither command can be driven through
/// the `mo` CLI non-interactively, but none of the *policy* lives here: the
/// target list, search paths, exclusion rules and the deletion itself are all
/// Mole's, so dig finds and removes exactly what the CLI would.
///
/// Selection is direct here, not inverted as in Clean: the ticked set is what
/// gets removed. Everything starts **unticked**, because these are the user's
/// own project directories and downloads rather than caches.
@Observable
@MainActor
final class SweepModel {

    enum Kind {
        case artifacts
        case installers

        var title: String {
            switch self {
            case .artifacts: "Purge"
            case .installers: "Installers"
            }
        }

        var emptyMessage: String {
            switch self {
            case .artifacts: "No old build artifacts lying around."
            case .installers: "No leftover installers."
            }
        }

        var explanation: String {
            switch self {
            case .artifacts:
                "Build directories your tools regenerate — node_modules, .build, target.\nOnly ones untouched for a week or more are listed."
            case .installers:
                "Disk images and installer packages left in Downloads, Desktop and Documents\nafter you installed the app."
            }
        }
    }

    enum Phase: Equatable {
        case idle
        case scanning
        case ready
        case removing
        case done(trashed: Int, bytes: Int, failed: Int)
        case failed(String)
    }

    let kind: Kind
    private(set) var phase: Phase = .idle
    private(set) var candidates: [ScanCandidate] = []
    private(set) var selected: Set<String> = []

    private let scanner: MoleScanner
    let gate: OperationGate

    init(kind: Kind, client: MoleClient, gate: OperationGate) {
        self.kind = kind
        self.gate = gate
        self.scanner = MoleScanner(executable: client.executable, home: client.home)
    }

    var section: DigSection { kind == .artifacts ? .purge : .installers }

    var selectedCandidates: [ScanCandidate] {
        candidates.filter { selected.contains($0.path) }
    }
    var selectedBytes: Int { selectedCandidates.reduce(0) { $0 + $1.bytes } }
    var totalBytes: Int { candidates.reduce(0) { $0 + $1.bytes } }
    var canRemove: Bool { phase == .ready && !selected.isEmpty && gate.isAvailable(to: section) }

    func isSelected(_ candidate: ScanCandidate) -> Bool { selected.contains(candidate.path) }

    func toggle(_ candidate: ScanCandidate) {
        if selected.contains(candidate.path) {
            selected.remove(candidate.path)
        } else {
            selected.insert(candidate.path)
        }
    }

    func selectAll() { selected = Set(candidates.map(\.path)) }
    func selectNone() { selected.removeAll() }

    func scan() async {
        phase = .scanning
        selected = []
        do {
            candidates = try await scanner.scan(kind == .artifacts ? .artifacts : .installers)
            phase = .ready
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    func removeSelected() {
        guard canRemove else { return }
        gate.start(section) { [self] in await performRemoval() }
    }

    private func performRemoval() async {
        let batch = selectedCandidates
        phase = .removing

        do {
            // Trash mode: Mole's safe_remove validates the path, honours the
            // whitelist and logs the removal to its own history.
            let outcome = try await scanner.remove(batch, mode: .trash)
            candidates.removeAll { candidate in
                outcome.removed.contains { $0.path == candidate.path }
            }
            selected = Set(outcome.failed.map(\.path))
            phase = .done(
                trashed: outcome.removed.count,
                bytes: outcome.removedBytes,
                failed: outcome.failed.count
            )
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    func acknowledge() { phase = .ready }
}
