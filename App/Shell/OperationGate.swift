import Foundation
import Observation

/// Admits one destructive operation at a time, app-wide.
///
/// Two of them overlapping is not just untidy. Two cleans would interleave
/// `WhitelistManager` sessions on the same file: the second backs up a file
/// that already holds the first's temporary block, then "restores" that — so a
/// temporary protection becomes permanent. A clean racing an uninstall or a
/// purge is less dangerous but just as confusing to read back in History.
///
/// Scans and previews do not need the gate; only things that change the disk
/// or the user's configuration do.
@Observable
@MainActor
final class OperationGate {
    /// The section whose operation is running, if any.
    private(set) var active: DigSection?

    var isBusy: Bool { active != nil }

    /// How to stop whatever holds the gate, and wait until it has.
    @ObservationIgnored private var cancelHandler: (@MainActor () async -> Void)?

    /// True when `section` may start something — nothing else is running.
    func isAvailable(to section: DigSection) -> Bool { active == nil }

    /// Claims the gate for work the caller drives itself (a stream, say).
    /// Returns false, and changes nothing, if it is held. Pair with
    /// ``release(_:)``. Prefer ``start(_:_:)`` for a single async job.
    func claim(_ section: DigSection, onCancel: (@MainActor () async -> Void)? = nil) -> Bool {
        guard active == nil else { return false }
        active = section
        cancelHandler = onCancel
        return true
    }

    func release(_ section: DigSection) {
        guard active == section else { return }
        active = nil
        cancelHandler = nil
    }

    /// Runs `work` in a task that holds the gate until it ends, and that
    /// ``cancelActive()`` can cancel. Returns false without starting if the gate
    /// is held.
    @discardableResult
    func start(_ section: DigSection, _ work: @escaping @MainActor () async -> Void) -> Bool {
        guard active == nil else { return false }
        active = section
        let task = Task { @MainActor in
            await work()
            self.release(section)
        }
        cancelHandler = {
            task.cancel()
            await task.value
        }
        return true
    }

    /// Cancels the running operation and returns once it has wound down —
    /// for a clean, that includes putting the user's whitelist back.
    func cancelActive() async {
        await cancelHandler?()
    }
}
