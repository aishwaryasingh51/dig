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
        /// Terminal is open on `mo uninstall`; the user confirms there.
        case handedOff(String)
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
            phase = .failed(ErrorText.describe(error))
        }
    }

    func icon(for app: AppInventoryItem) -> NSImage? {
        guard !app.path.isEmpty,
              FileManager.default.fileExists(atPath: app.path) else { return nil }
        return NSWorkspace.shared.icon(forFile: app.path)
    }

    // MARK: - Uninstall

    /// Opt-in: Mole deletes instead of moving to the Trash (`--permanent`).
    var permanentDelete = false
    /// Opt-in: `--with-data`, preselecting the app's personal data.
    var includePersonalData = false

    /// Step one: always a dry run. Nothing is removed here.
    func preview(_ app: AppInventoryItem) async {
        selected = app
        permanentDelete = false
        includePersonalData = false
        removal = .previewing
        do {
            let output = try await client.uninstallPreview(app)
            removal = .preview(output.strippingANSI())
        } catch {
            removal = .failed(ErrorText.describe(error))
        }
    }

    /// The dry-run text being reviewed, or "".
    var preview: String {
        if case .preview(let text) = removal { return text }
        return ""
    }

    /// The command Terminal will run, shown to the user before it opens.
    var handoffLine: String? {
        guard let app = selected else { return nil }
        return TerminalHandoff.displayLine(
            executable: client.executable,
            arguments: MoleClient.uninstallArguments(app, permanent: permanentDelete, withData: includePersonalData)
        )
    }

    /// Step two, only reachable from a preview the user has seen. Mole asks for
    /// the final confirmation in a real terminal and will not accept it from
    /// dig, so this opens Terminal with exactly the previewed command.
    func confirmRemoval() {
        guard case .preview = removal, let app = selected else { return }
        Task {
            do {
                try await TerminalHandoff.open(
                    executable: client.executable,
                    arguments: MoleClient.uninstallArguments(app, permanent: permanentDelete, withData: includePersonalData),
                    title: "Uninstall \(app.name)"
                )
                removal = .handedOff(app.name)
            } catch {
                removal = .failed(ErrorText.describe(error))
            }
        }
    }

    /// The user is back from Terminal: the app list may have changed.
    func returnedFromTerminal() async {
        removal = .none
        selected = nil
        await load()
    }

    func cancelRemoval() {
        removal = .none
        selected = nil
    }
}

