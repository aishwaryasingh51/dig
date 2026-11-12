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
        Task { [weak self] in
            self?.cliVersion = try? await client.version()
        }
    }
}
