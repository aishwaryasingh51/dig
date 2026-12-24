import Foundation
import Observation
import DigKit

/// Housekeeping: Touch ID for `sudo`, slimming universal apps, and keeping the
/// cleanup engine up to date — all run inside dig.
///
/// Touch ID edits `/etc/pam.d`, so it runs with administrator access granted in
/// dig (`AdminAccess`). Slim lists and slims with the engine's own functions
/// through the bridge, with the apps chosen in dig. Updates go through
/// Homebrew; dig never runs `mo update`.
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

    enum UpdateCheck: Equatable {
        case upToDate
        case available(MoleMaintenance.MoleUpdate)
        /// Not installed by Homebrew; `method` is the engine's own word for
        /// how it was, when it says.
        case notHomebrew(method: String?)
        /// Homebrew installed it, but no `brew` was found.
        case brewMissing
    }

    /// Something changing the system right now; at most one at a time.
    enum Work: Equatable {
        case touchID
        case slimming
        case updating
    }

    struct Notice: Equatable {
        let work: Work
        let failed: Bool
        let text: String
    }

    private let client: MoleClient
    private let maintenance: MoleMaintenance
    let gate: OperationGate

    private(set) var install: Load<MoleMaintenance.InstallInfo> = .idle
    private(set) var touchID: Load<MoleMaintenance.TouchIDStatus> = .idle
    private(set) var slim: Load<[MoleMaintenance.SlimCandidate]> = .idle
    private(set) var update: Load<UpdateCheck> = .idle

    private(set) var working: Work?
    /// The result of the last change, shown in the section that made it.
    private(set) var notice: Notice?

    /// Apps ticked for slimming. Nothing is ticked by default.
    var slimSelection: Set<String> = []

    private var slimTask: Task<Void, Never>?
    private var hasLoaded = false

    init(client: MoleClient, gate: OperationGate) {
        self.client = client
        self.gate = gate
        self.maintenance = MoleMaintenance(executable: client.executable, home: client.home)
    }

    var updateAvailable: MoleMaintenance.MoleUpdate? {
        if case .loaded(.available(let update)) = update { update } else { nil }
    }

    var isRefreshing: Bool {
        install.isLoading || touchID.isLoading || update.isLoading
    }

    func notice(for work: Work) -> Notice? {
        notice?.work == work ? notice : nil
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
        _ = await (a, b)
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

    // MARK: - Touch ID

    func setTouchID(enable: Bool, password: String) {
        perform(.touchID) { [self] in
            try await maintenance.setTouchID(enable: enable, password: password)
            await loadTouchID()
            return enable ? "Touch ID for sudo is on." : "Touch ID for sudo is off."
        }
    }

    // MARK: - Slim

    var isCheckingSlim: Bool { slim.isLoading }

    /// Whether a change may start. Checked before anyone is asked for
    /// administrator access, so nobody authenticates for a task that cannot run.
    var canChange: Bool { working == nil && gate.isAvailable(to: .mole) }

    func checkSlim() {
        slimTask?.cancel()
        slim = .loading
        slimSelection = []
        slimTask = Task { [weak self, maintenance] in
            do {
                let found = try await maintenance.slimCandidates()
                guard !Task.isCancelled else { return }
                self?.slim = .loaded(found)
            } catch {
                guard !Task.isCancelled else { return }
                self?.slim = .failed(ErrorText.describe(error))
            }
        }
    }

    /// Cancelling the task terminates the scan's process.
    func stopSlimCheck() {
        slimTask?.cancel()
        slimTask = nil
        slim = .idle
    }

    var selectedSlimApps: [MoleMaintenance.SlimCandidate] {
        (slim.value ?? []).filter { slimSelection.contains($0.path) }
    }

    func slimSelected() {
        let apps = selectedSlimApps
        guard !apps.isEmpty else { return }
        perform(.slimming) { [self] in
            let outcome = try await maintenance.slim(apps)
            let done = Set(outcome.slimmed.map(\.name))
            let slimmedPaths = Set(apps.filter { done.contains($0.name) }.map(\.path))
            if case .loaded(let found) = slim {
                slim = .loaded(found.filter { !slimmedPaths.contains($0.path) })
            }
            slimSelection.subtract(slimmedPaths)
            var parts: [String] = []
            if !outcome.slimmed.isEmpty {
                let count = outcome.slimmed.count
                parts.append("Slimmed \(count) \(count == 1 ? "app" : "apps"), \(ByteString.format(outcome.bytes)) of Intel code removed. The originals are in the Trash.")
            }
            for failure in outcome.failed {
                parts.append("\(failure.name) wasn’t slimmed: \(failure.reason.asSentence)")
            }
            if parts.isEmpty { parts.append("Nothing was slimmed.") }
            if !outcome.failed.isEmpty { throw Incomplete(text: parts.joined(separator: " ")) }
            return parts.joined(separator: " ")
        }
    }

    private struct Incomplete: Error { let text: String }

    // MARK: - Update

    func installUpdate() {
        guard let brew = MoleMaintenance.brewExecutable() else { return }
        perform(.updating) { [self] in
            try await MoleMaintenance.upgradeHomebrew(brew: brew)
            await loadInstallAndUpdate()
            return "Updated to \(install.value?.version ?? "the latest version")."
        }
    }

    // MARK: - Running

    /// Runs one change at a time, holding the app-wide gate.
    private func perform(_ work: Work, _ body: @escaping @MainActor () async throws -> String) {
        guard working == nil else { return }
        notice = nil
        let started = gate.start(.mole) { [self] in
            working = work
            do {
                notice = Notice(work: work, failed: false, text: try await body())
            } catch let incomplete as Incomplete {
                notice = Notice(work: work, failed: true, text: incomplete.text)
            } catch {
                notice = Notice(work: work, failed: true, text: ErrorText.describe(error))
            }
            working = nil
        }
        if !started {
            notice = Notice(work: work, failed: true, text: "\(gate.active?.title ?? "Another task") is still running. Try again when it finishes.")
        }
    }
}
