import Foundation
import Observation
import DigKit

/// Shared model for the two screens where dig removes things itself: Purge
/// (build artifacts) and Installers (leftover disk images and packages).
///
/// Both scan natively rather than through the CLI. `mo purge --dry-run` lists
/// nothing without a terminal, and `mo installer --dry-run` renders a paginated
/// TUI — either would mean showing the user a subset while implying it was
/// everything. See `DiskScanner` for the full reasoning.
///
/// Selection is direct here, not inverted as in Clean: dig performs the removal,
/// so the ticked set is what gets trashed. Everything starts **unticked** —
/// the opposite of Clean, because these are the user's own project directories
/// and downloads rather than caches, and nothing should be staged for removal
/// until they say so.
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

    init(kind: Kind) {
        self.kind = kind
    }

    var selectedCandidates: [ScanCandidate] {
        candidates.filter { selected.contains($0.path) }
    }
    var selectedBytes: Int { selectedCandidates.reduce(0) { $0 + $1.bytes } }
    var totalBytes: Int { candidates.reduce(0) { $0 + $1.bytes } }
    var canRemove: Bool { phase == .ready && !selected.isEmpty }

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
        switch kind {
        case .artifacts:
            candidates = await DiskScanner.scanArtifacts(roots: DiskScanner.purgeRoots())
        case .installers:
            candidates = await DiskScanner.scanInstallers(roots: DiskScanner.installerRoots())
        }
        phase = .ready
    }

    func removeSelected() async {
        guard canRemove else { return }
        let batch = selectedCandidates
        phase = .removing

        let outcome = await TrashRemover.trash(batch)
        candidates.removeAll { candidate in outcome.trashed.contains { $0.path == candidate.path } }
        selected = Set(outcome.failed.map(\.candidate.path))

        phase = .done(
            trashed: outcome.trashed.count,
            bytes: outcome.trashedBytes,
            failed: outcome.failed.count
        )
    }

    func acknowledge() { phase = .ready }
}
