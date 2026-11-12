import Foundation
import Observation
import DigKit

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

    init(client: MoleClient, status: MenuBarMonitor) {
        self.client = client
        self.status = status
        clean = CleanReviewModel(client: client, gate: gate)
        purge = SweepModel(kind: .artifacts, client: client, gate: gate)
        installers = SweepModel(kind: .installers, client: client, gate: gate)
        apps = AppsModel(client: client, gate: gate)
        analyze = AnalyzeModel(client: client)
        optimize = OptimizeModel(client: client, gate: gate)
        history = HistoryModel(client: client)
        maintenance = MaintenanceModel(client: client)
        Task { [weak self] in
            self?.cliVersion = try? await client.version()
        }
    }

    // MARK: - Commands

    /// What ⌘R does in the visible section; nil where it means nothing.
    var canRescan: Bool {
        switch selection {
        case .clean:
            switch clean.phase {
            case .cleaning, .scanning: false
            default: true
            }
        case .purge: purge.phase != .removing && purge.phase != .scanning
        case .installers: installers.phase != .removing && installers.phase != .scanning
        case .apps, .analyze, .history: true
        // Re-reads Touch ID, version, update and removal preview.
        case .mole: !maintenance.isRefreshing
        case .burrow, .optimize: false
        }
    }

    func rescan() {
        guard canRescan else { return }
        switch selection {
        case .clean: Task { await clean.scan() }
        case .purge: Task { await purge.scan() }
        case .installers: Task { await installers.scan() }
        case .apps: Task { await apps.load() }
        case .analyze: analyze.rescan()
        case .history: Task { await history.load() }
        case .mole: Task { await maintenance.refresh() }
        case .burrow, .optimize: break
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

