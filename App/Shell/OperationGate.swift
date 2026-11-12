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

    /// True when `section` may start something — nothing else is running.
    func isAvailable(to section: DigSection) -> Bool { active == nil }

    /// Claims the gate. Returns false, and changes nothing, if it is held.
    /// Pair with ``release(_:)``; prefer ``perform(_:_:)`` where the work is a
    /// single async call.
    func claim(_ section: DigSection) -> Bool {
        guard active == nil else { return false }
        active = section
        return true
    }

    func release(_ section: DigSection) {
        if active == section { active = nil }
    }

    /// Runs `body` holding the gate. Returns false without running it if
    /// another operation holds the gate.
    @discardableResult
    func perform(_ section: DigSection, _ body: () async -> Void) async -> Bool {
        guard claim(section) else { return false }
        defer { release(section) }
        await body()
        return true
    }
}
