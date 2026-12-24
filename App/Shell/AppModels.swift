import Foundation
import Observation
import DigKit

/// What launch-time recovery of the protected list found, for the person to read.
struct RecoveryNotice: Equatable {
    /// True when the list could not be fully put back; Clean stays locked until
    /// the person has seen the notice.
    let isFailure: Bool
    let text: String
}

/// Every section's model, created once for the life of the window.
///
/// `RootView` swaps its detail view whenever the sidebar selection changes, so
/// a model held in a view's `@State` died with it: scan results vanished on
/// every navigation, an Optimize run was killed by `onDisappear`, and a clean
/// left running in the background could be started a second time on return.
/// Owning them here keeps state across navigation; the shared ``OperationGate``
/// keeps destructive work to one at a time.
@Observable
@MainActor
final class AppModels {
    let client: MoleClient
    let gate = OperationGate()
    /// Shared with the menu bar: one `mo status --watch` for the whole app.
    let status: MenuBarMonitor

    let clean: CleanReviewModel
    let purge: SweepModel
    let installers: SweepModel
    let apps: AppsModel
    let analyze: AnalyzeModel
    let optimize: OptimizeModel
    let history: HistoryModel
    /// Mole's own housekeeping: Touch ID, slim, updates, removal.
    let maintenance: MaintenanceModel

    /// The visible section. Here rather than in `RootView` so the Go menu's
    /// shortcuts can change it.
    var selection: DigSection = .burrow

    /// The CLI's version, once known; drives the untested-version banner.
    private(set) var cliVersion: String?
    var isUntestedVersion: Bool { cliVersion.map { !MoleCompatibility.isTested($0) } ?? false }

    /// Shown at the top of the window until dismissed.
    private(set) var recovery: RecoveryNotice?

    /// A plain dismiss, only once nothing is left to repair. While the
    /// interrupted session is still unrestored the lock and banner stay.
    func dismissRecovery() {
        guard recovery?.isFailure != true else { return }
        recovery = nil
    }

    /// Runs the repair again; Clean unlocks only if it worked.
    func repairRecovery() {
        if clean.tryRepair() {
            recovery = RecoveryNotice(isFailure: false, text: "dig put your list of protected caches back. Cleaning is available again.")
        } else {
            recovery = RecoveryNotice(isFailure: true, text: "dig still could not put your list of protected caches back. Items you chose to keep may not be protected, so cleaning stays locked. Check that your disk isn’t full and that you can save files in your home folder, then try again, or restart dig.")
        }
    }

    init(client: MoleClient, status: MenuBarMonitor, recovery: RecoveryNotice? = nil) {
        self.recovery = recovery
        self.client = client
        self.status = status
        clean = CleanReviewModel(client: client, gate: gate)
        purge = SweepModel(kind: .artifacts, client: client, gate: gate)
        installers = SweepModel(kind: .installers, client: client, gate: gate)
        apps = AppsModel(client: client, gate: gate)
        analyze = AnalyzeModel(client: client)
        optimize = OptimizeModel(client: client, gate: gate)
        history = HistoryModel(client: client)
        maintenance = MaintenanceModel(client: client, gate: gate)
        clean.isBlockedByRecovery = recovery?.isFailure == true
        clean.onRepaired = { [weak self] in
            self?.recovery = RecoveryNotice(isFailure: false, text: "dig put your list of protected caches back. Cleaning is available again.")
        }
        Task { [weak self] in
            self?.cliVersion = try? await client.version()
        }
    }

    /// Reclaimable space a section has found, for its sidebar badge.
    func badge(for section: DigSection) -> String? {
        let bytes: Int
        switch section {
        case .clean:
            guard case .reviewing = clean.phase else { return nil }
            bytes = clean.selectedBytes
        case .purge:
            guard purge.phase == .ready else { return nil }
            bytes = purge.totalBytes
        case .installers:
            guard installers.phase == .ready else { return nil }
            bytes = installers.totalBytes
        case .mole:
            return maintenance.updateAvailable == nil ? nil : "Update"
        case .burrow, .analyze, .apps, .optimize, .history:
            return nil
        }
        return bytes > 0 ? ByteString.format(bytes) : nil
    }
}

