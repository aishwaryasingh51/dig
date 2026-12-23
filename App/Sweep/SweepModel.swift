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
            case .artifacts: "No Build Artifacts Found"
            case .installers: "No Leftover Installers"
            }
        }

        var explanation: String {
            switch self {
            case .artifacts:
                "Build folders your tools can regenerate — node_modules, .build, target and the rest — found inside project folders."
            case .installers:
                "Disk images, packages and installer archives (.dmg, .pkg, .iso, .xip, .zip) left behind after installing."
            }
        }
    }

    struct Refusal: Identifiable, Equatable, Sendable {
        let path: String
        let reason: String
        var id: String { path }
        var name: String { URL(filePath: path).lastPathComponent }
        /// MoleScanner marks items left behind by an interrupted removal with
        /// a reason that says so; everything else is a protection refusal.
        var wasInterrupted: Bool { reason.localizedCaseInsensitiveContains("interrupted") }
    }

    enum Phase: Equatable {
        case idle
        case scanning
        case ready
        case removing
        case done(trashed: Int, bytes: Int, failed: Int, refused: [Refusal])
        case failed(String)
    }

    let kind: Kind
    private(set) var phase: Phase = .idle
    /// Everything the scan found; ``candidates`` is what is shown.
    private(set) var found: [ScanCandidate] = []
    /// `mo purge --include-empty`: Mole leaves zero-size artifacts out unless
    /// asked, and so does dig.
    var includeEmpty = false {
        // Hidden rows leave the selection, so nothing unseen stays ticked.
        didSet { if !includeEmpty { selected.formIntersection(candidates.map(\.path)) } }
    }

    var candidates: [ScanCandidate] {
        guard kind == .artifacts, !includeEmpty else { return found }
        return found.filter { $0.bytes > 0 }
    }

    var hiddenEmptyCount: Int { kind == .artifacts && !includeEmpty ? found.count { $0.bytes == 0 } : 0 }
    private(set) var selected: Set<String> = []
    /// Where Mole will look, read from Mole — shown so nobody has to guess.
    private(set) var locations: [String] = []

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
    /// Uses what is *shown* as selected: a ticked row hidden by the
    /// include-empty toggle is not part of the batch.
    var canRemove: Bool { phase == .ready && !selectedCandidates.isEmpty && gate.isAvailable(to: section) }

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

    // MARK: - Purge folders

    private(set) var folderConfig: MoleScanner.PurgeFolderConfig?
    private(set) var folderError: String?

    func loadFolders() async {
        folderError = nil
        do { folderConfig = try await scanner.purgeFolders() }
        catch { folderError = ErrorText.describe(error) }
    }

    /// Saves through Mole's own writer; an empty list means Mole's defaults.
    /// A previous scan no longer matches, so it is dropped.
    func saveFolders(_ folders: [String]) async -> Bool {
        folderError = nil
        do {
            try await scanner.savePurgeFolders(folders)
            locations = []
            await loadLocations()
            await loadFolders()
            found = []
            selected = []
            phase = .idle
            return true
        } catch {
            folderError = ErrorText.describe(error)
            return false
        }
    }

    func loadLocations(force: Bool = false) async {
        guard locations.isEmpty || force else { return }
        locations = (try? await scanner.searchLocations(kind == .artifacts ? .artifacts : .installers)) ?? []
    }

    func scan() async {
        phase = .scanning
        selected = []
        do {
            found = try await scanner.scan(kind == .artifacts ? .artifacts : .installers)
            phase = .ready
        } catch {
            phase = .failed(ErrorText.describe(error))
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
            // Trash mode: Mole's mole_delete validates and logs the removal, and
            // the bridge refuses whatever Mole's whitelist protects.
            let outcome = try await scanner.remove(batch, mode: .trash, kind: kind == .artifacts ? .artifacts : .installers)
            found.removeAll { candidate in
                outcome.removed.contains { $0.path == candidate.path }
            }
            let refused = outcome.refusals
                .sorted { $0.key < $1.key }
                .map { Refusal(path: $0.key, reason: $0.value) }
            let failedPaths = outcome.failed.map(\.path).filter { outcome.refusals[$0] == nil }
            selected = Set(failedPaths)
            phase = .done(
                trashed: outcome.removed.count,
                bytes: outcome.removedBytes,
                failed: failedPaths.count,
                refused: refused
            )
        } catch {
            phase = .failed(ErrorText.describe(error))
        }
    }

    func acknowledge() { phase = .ready }
}
