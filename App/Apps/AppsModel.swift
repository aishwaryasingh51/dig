import Foundation
import Observation
import AppKit
import DigKit

/// Drives the app inventory and uninstall flow.
///
/// Uninstalling is always preceded by a dry run the user has to confirm. Mole
/// removes an app *plus* its scattered leftovers, so the preview is the only
/// place the user finds out what else is going.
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
        case previewing
        /// Dry-run output, shown verbatim for confirmation.
        case preview(String)
        case removing
        case removed(String)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var apps: [AppInventoryItem] = []
    private(set) var removal: Removal = .none
    var selected: AppInventoryItem?
    var search = ""

    private let client: MoleClient
    let gate: OperationGate

    init(client: MoleClient, gate: OperationGate) {
        self.client = client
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
            phase = .failed(String(describing: error))
        }
    }

    func icon(for app: AppInventoryItem) -> NSImage? {
        guard !app.path.isEmpty,
              FileManager.default.fileExists(atPath: app.path) else { return nil }
        return NSWorkspace.shared.icon(forFile: app.path)
    }

    // MARK: - Uninstall

    /// Step one: always a dry run. Nothing is removed here.
    func preview(_ app: AppInventoryItem) async {
        selected = app
        removal = .previewing
        do {
            let output = try await client.uninstall(app, dryRun: true)
            removal = .preview(output.stdoutText.strippingANSI())
        } catch {
            removal = .failed(String(describing: error))
        }
    }

    /// Step two, only reachable from a preview the user has seen.
    func confirmRemoval() {
        guard case .preview = removal, let app = selected else { return }
        gate.start(.apps) { [self] in await performRemoval(of: app) }
    }

    private func performRemoval(of app: AppInventoryItem) async {
        removal = .removing
        do {
            _ = try await client.uninstall(app, dryRun: false)
            removal = .removed(app.name)
            apps.removeAll { $0.id == app.id }
            selected = nil
        } catch {
            removal = .failed(String(describing: error))
        }
    }

    func cancelRemoval() {
        removal = .none
        selected = nil
    }
}

private extension String {
    /// Mole colourises even with NO_COLOR set in some code paths; the preview is
    /// shown verbatim, so escape sequences would otherwise appear as literals.
    ///
    /// Built from a string rather than a regex literal — `\u{1B}` inside a
    /// literal is parsed as Swift source, not as part of the pattern.
    func strippingANSI() -> String {
        guard let pattern = try? Regex("\u{1B}\\[[0-9;]*[A-Za-z]") else { return self }
        return replacing(pattern, with: "")
    }
}
