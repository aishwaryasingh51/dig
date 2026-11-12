import Foundation
import Observation
import DigKit

/// Mole's own housekeeping: Touch ID for `sudo`, slimming universal apps,
/// updates, removing Mole and shell completion.
///
/// dig runs only the read-only forms here — `touchid status` and the
/// `--dry-run` previews. Every real command goes to Terminal: Touch ID edits
/// `/etc/pam.d` through `sudo`, `slim` needs Mole's own picker, `remove`
/// refuses to run without a person at a terminal, and updates go through
/// Homebrew because dig never runs `mo update`.
@Observable
@MainActor
final class MaintenanceModel {

    /// A read that may be in flight.
    enum Load<Value: Equatable>: Equatable {
        case idle
        case loading
        case loaded(Value)
        case failed(String)

        var value: Value? { if case .loaded(let v) = self { v } else { nil } }
        var isLoading: Bool { self == .loading }
    }

    /// The commands dig hands to Terminal; at most one is awaited at a time.
    enum Handoff: Equatable {
        case touchID(enable: Bool)
        case slim
        case update
        case remove
        case completion

        var title: String {
            switch self {
            case .touchID(let enable): enable ? "Turn on Touch ID for sudo" : "Turn off Touch ID for sudo"
            case .slim: "Slim apps"
            case .update: "Update cleanup engine"
            case .remove: "Remove cleanup engine"
            case .completion: "Set up shell completion"
            }
        }
    }

    enum UpdateCheck: Equatable {
        case upToDate
        case available(MoleMaintenance.MoleUpdate)
        /// Mole was not installed by Homebrew; `method` is Mole's own word for
        /// how it was, when it says.
        case notHomebrew(method: String?)
        /// Mole says Homebrew installed it, but no `brew` was found.
        case brewMissing
    }

    struct TouchIDPreview: Equatable {
        let enable: Bool
        let text: String
    }

    private let client: MoleClient
    private let maintenance: MoleMaintenance

    private(set) var install: Load<MoleMaintenance.InstallInfo> = .idle
    private(set) var touchID: Load<MoleMaintenance.TouchIDStatus> = .idle
    private(set) var touchIDPreview: Load<TouchIDPreview> = .idle
    private(set) var slim: Load<MoleMaintenance.SlimReport> = .idle
    private(set) var update: Load<UpdateCheck> = .idle
    private(set) var removePreview: Load<String> = .idle

    /// A command open in Terminal that the user has not come back from.
    private(set) var awaiting: Handoff?
    private(set) var handoffError: String?

    private var slimTask: Task<Void, Never>?
    private var hasLoaded = false

    init(client: MoleClient) {
        self.client = client
        self.maintenance = MoleMaintenance(executable: client.executable, home: client.home)
    }

    var updateAvailable: MoleMaintenance.MoleUpdate? {
        if case .loaded(.available(let update)) = update { update } else { nil }
    }

    var isRefreshing: Bool {
        install.isLoading || touchID.isLoading || update.isLoading || removePreview.isLoading
    }

    // MARK: - Loading

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    /// Everything quick. Slim is not included: it takes half a minute and runs
    /// only when asked.
    func refresh() async {
        hasLoaded = true
        async let a: Void = loadTouchID()
        async let b: Void = loadInstallAndUpdate()
        async let c: Void = loadRemovePreview()
        _ = await (a, b, c)
    }

    func loadTouchID() async {
        touchID = .loading
        do {
            touchID = .loaded(try await maintenance.touchIDStatus())
        } catch {
            touchID = .failed(ErrorText.describe(error))
        }
    }

    func loadInstallAndUpdate() async {
        install = .loading
        update = .loading
        let info: MoleMaintenance.InstallInfo
        do {
            info = try await maintenance.installInfo()
            install = .loaded(info)
        } catch {
            install = .failed(ErrorText.describe(error))
            update = .failed(ErrorText.describe(error))
            return
        }
        guard MoleMaintenance.isHomebrewInstall(executable: client.executable, installMethod: info.method) else {
            update = .loaded(.notHomebrew(method: info.method))
            return
        }
        guard let brew = MoleMaintenance.brewExecutable() else {
            update = .loaded(.brewMissing)
            return
        }
        do {
            let found = try await MoleMaintenance.checkHomebrewUpdate(brew: brew)
            update = .loaded(found.map(UpdateCheck.available) ?? .upToDate)
        } catch {
            update = .failed(ErrorText.describe(error))
        }
    }

    func loadRemovePreview() async {
        removePreview = .loading
        do {
            removePreview = .loaded(try await maintenance.removePreview())
        } catch {
            removePreview = .failed(ErrorText.describe(error))
        }
    }

    // MARK: - Touch ID

    func previewTouchID(enable: Bool) async {
        touchIDPreview = .loading
        do {
            let text = try await maintenance.touchIDPreview(enable: enable)
            touchIDPreview = .loaded(TouchIDPreview(enable: enable, text: text))
        } catch {
            touchIDPreview = .failed(ErrorText.describe(error))
        }
    }

    func dismissTouchIDPreview() { touchIDPreview = .idle }

    // MARK: - Slim

    var isCheckingSlim: Bool { slim.isLoading }

    func checkSlim() {
        slimTask?.cancel()
        slim = .loading
        slimTask = Task { [weak self, maintenance] in
            do {
                let report = try await maintenance.slimPreview()
                guard !Task.isCancelled else { return }
                self?.slim = .loaded(report)
            } catch {
                guard !Task.isCancelled else { return }
                self?.slim = .failed(ErrorText.describe(error))
            }
        }
    }

    /// Cancelling the task terminates the dry run's process.
    func stopSlimCheck() {
        slimTask?.cancel()
        slimTask = nil
        slim = .idle
    }

    // MARK: - Terminal

    /// The command line Terminal will show, so the user sees it before it opens.
    func commandLine(for handoff: Handoff) -> String {
        let (executable, arguments) = command(for: handoff)
        return TerminalHandoff.displayLine(executable: executable, arguments: arguments)
    }

    private func command(for handoff: Handoff) -> (URL, [String]) {
        switch handoff {
        case .touchID(let enable): (client.executable, MoleMaintenance.touchIDArguments(enable: enable))
        case .slim: (client.executable, MoleMaintenance.slimArguments)
        case .remove: (client.executable, MoleMaintenance.removeArguments)
        case .completion: (client.executable, MoleMaintenance.completionArguments)
        case .update:
            (MoleMaintenance.brewExecutable() ?? URL(filePath: "/opt/homebrew/bin/brew"),
             MoleMaintenance.brewUpgradeArguments)
        }
    }

    func open(_ handoff: Handoff) {
        handoffError = nil
        let (executable, arguments) = command(for: handoff)
        Task {
            do {
                try await TerminalHandoff.open(executable: executable, arguments: arguments, title: handoff.title)
                awaiting = handoff
            } catch {
                handoffError = ErrorText.describe(error)
            }
        }
    }

    /// The user is back from Terminal; re-read whatever that command changes.
    func returnedFromTerminal() async {
        guard let handoff = awaiting else { return }
        awaiting = nil
        switch handoff {
        case .touchID:
            touchIDPreview = .idle
            await loadTouchID()
        case .slim:
            slim = .idle
        case .update:
            await loadInstallAndUpdate()
        case .remove:
            await refresh()
        case .completion:
            break
        }
    }
}
