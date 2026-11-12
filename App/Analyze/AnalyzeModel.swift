import Foundation
import Observation
import DigKit

/// Drives the disk treemap.
///
/// `mo analyze --json` returns one directory level per invocation, so drilling
/// down means running the CLI again for the child. Results are cached per path
/// so going back up — the common move — is instant and does not re-scan.
@Observable
@MainActor
final class AnalyzeModel {

    enum Phase: Equatable {
        case idle
        case scanning
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var result: AnalyzeResult?
    /// Path from the starting directory to the current one, for the breadcrumb.
    private(set) var trail: [URL] = []
    private(set) var selection: AnalyzeResult.Entry?

    private var cache: [URL: AnalyzeResult] = [:]
    private var inFlight: Task<Void, Never>?

    private let client: MoleClient
    private let capability: DeviceCapability

    init(client: MoleClient, capability: DeviceCapability = .current) {
        self.client = client
        self.capability = capability
    }

    var current: URL? { trail.last }

    /// Entries to draw, capped so a huge directory cannot bury the machine in
    /// sub-pixel rectangles. The tail is folded into one "other" slice rather
    /// than dropped, so the areas still add up to what is really on disk.
    var drawable: [AnalyzeResult.Entry] {
        guard let entries = result?.entries else { return [] }
        let limit = capability.maxTreemapNodes
        guard entries.count > limit else { return entries }

        let head = Array(entries.prefix(limit - 1))
        let tailSize = entries.dropFirst(limit - 1).reduce(0) { $0 + $1.size }
        var other = AnalyzeResult.Entry()
        other.name = "\(entries.count - limit + 1) smaller items"
        other.path = (current?.path(percentEncoded: false) ?? "") + "/…"
        other.size = tailSize
        other.isDir = true
        return head + [other]
    }

    var canGoUp: Bool { trail.count > 1 }

    // MARK: - Navigation

    func start(at url: URL) {
        trail = [url]
        load(url)
    }

    func drill(into entry: AnalyzeResult.Entry) {
        guard entry.isDir, !entry.path.hasSuffix("/…") else { return }
        let url = URL(filePath: entry.path)
        trail.append(url)
        selection = nil
        load(url)
    }

    func goUp() {
        guard canGoUp else { return }
        trail.removeLast()
        selection = nil
        if let url = trail.last { load(url) }
    }

    func jump(to index: Int) {
        guard index < trail.count else { return }
        trail = Array(trail.prefix(index + 1))
        selection = nil
        if let url = trail.last { load(url) }
    }

    func select(_ entry: AnalyzeResult.Entry?) { selection = entry }

    func rescan() {
        guard let url = current else { return }
        cache[url] = nil
        load(url)
    }

    // MARK: - Loading

    private func load(_ url: URL) {
        inFlight?.cancel()

        if let cached = cache[url] {
            result = cached
            phase = .ready
            return
        }

        phase = .scanning
        inFlight = Task { [weak self] in
            guard let self else { return }
            do {
                let scanned = try await client.analyze(url)
                guard !Task.isCancelled else { return }
                cache[url] = scanned
                result = scanned
                phase = .ready
            } catch is CancellationError {
                // Superseded by a newer navigation.
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(ErrorText.describe(error))
            }
        }
    }
}
