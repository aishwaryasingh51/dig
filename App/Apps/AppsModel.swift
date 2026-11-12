import Foundation
import Observation
import AppKit
import DigKit

/// Drives the app inventory and uninstall flow.
///
/// Uninstalling always starts from a plan the person reviews: the uninstaller
/// removes an app *plus* its scattered leftovers, so the plan is the only place
/// they find out what else is going. The removal runs in dig and is bound to
/// that plan — if what would be removed changes, it is refused.
@Observable
@MainActor
final class AppsModel {

    enum Phase: Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    /// Where the uninstall flow has got to for the selected app.
    enum Removal: Equatable {
        case none
        case planning
        case review(AppUninstaller.Plan)
        case removing(AppUninstaller.Plan)
        case done(AppUninstaller.Plan, AppUninstaller.Outcome)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var apps: [AppInventoryItem] = []
    private(set) var removal: Removal = .none
    var selected: AppInventoryItem?
    var search = ""

    private let client: MoleClient
    private let uninstaller: AppUninstaller
    let gate: OperationGate

    init(client: MoleClient, gate: OperationGate) {
        self.client = client
        self.uninstaller = AppUninstaller(executable: client.executable)
        self.gate = gate
    }

    var filtered: [AppInventoryItem] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let matched = query.isEmpty
            ? apps
            : apps.filter {
                $0.name.lowercased().contains(query)
                    || $0.bundleID.lowercased().contains(query)
            }
        return matched.sorted { $0.approximateBytes > $1.approximateBytes }
    }

    var totalBytes: Int { apps.reduce(0) { $0 + $1.approximateBytes } }

    func load() async {
        phase = .loading
        do {
            apps = try await client.appInventory()
            phase = .ready
        } catch {
            phase = .failed(ErrorText.describe(error))
        }
    }

    func icon(for app: AppInventoryItem) -> NSImage? {
        guard !app.path.isEmpty,
              FileManager.default.fileExists(atPath: app.path) else { return nil }
        return NSWorkspace.shared.icon(forFile: app.path)
    }

    // MARK: - Uninstall

    /// Opt-in: delete instead of moving to the Trash. Changing it re-plans,
    /// because what needs administrator access differs between the two.
    var permanentDelete = false {
        didSet {
            guard permanentDelete != oldValue, let app = selected else { return }
            Task { await plan(app, keepingChoices: true) }
        }
    }
    /// Personal-data paths the person chose to remove. Empty by default: the
    /// uninstaller keeps personal data unless asked.
    var chosenData: Set<String> = []
    /// Asked for only when the plan needs administrator access; cleared as
    /// soon as it has been used.
    var adminPassword = ""

    /// Step one: the plan. Nothing is removed here.
    func preview(_ app: AppInventoryItem) async {
        selected = app
        chosenData = []
        adminPassword = ""
        if permanentDelete {
            permanentDelete = false   // re-plans via didSet
        } else {
            await plan(app, keepingChoices: false)
        }
    }

    private func plan(_ app: AppInventoryItem, keepingChoices: Bool) async {
        removal = .planning
        do {
            let plan = try await uninstaller.plan(for: app.path, mode: permanentDelete ? .permanent : .trash)
            guard selected?.path == app.path else { return }
            if keepingChoices {
                chosenData.formIntersection(plan.personalData.map(\.path))
            }
            removal = .review(plan)
        } catch {
            guard selected?.path == app.path else { return }
            removal = .failed(ErrorText.describe(error))
        }
    }

    var reviewedPlan: AppUninstaller.Plan? {
        if case .review(let plan) = removal { return plan }
        return nil
    }

    var canConfirm: Bool {
        guard let plan = reviewedPlan, plan.canUninstall, gate.isAvailable(to: .apps) else { return false }
        return !plan.needsAdmin || AdminPasswordField.isSufficient(adminPassword)
    }

    /// Step two, only reachable from a plan the person has seen.
    func confirmRemoval() {
        guard canConfirm, let plan = reviewedPlan else { return }
        let data = chosenData
        let password = adminPassword
        adminPassword = ""
        gate.start(.apps) { [self] in
            removal = .removing(plan)
            do {
                let outcome = try await uninstaller.uninstall(plan, removingData: data, password: password)
                removal = .done(plan, outcome)
                await load()
            } catch {
                removal = .failed(ErrorText.describe(error))
            }
        }
    }

    func cancelRemoval() {
        if case .removing = removal { return }
        removal = .none
        selected = nil
        adminPassword = ""
    }
}
