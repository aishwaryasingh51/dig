import Foundation
import Observation
import DigKit

/// Drives the Burrow dashboard from a live `mo status --watch` stream.
///
/// Owns the `MoleWatch` for as long as it is running. That ownership is the
/// point: `AsyncThrowingStream` alone does not kill the child process when a
/// consumer stops reading, so a model that only held the stream would leak a
/// `status-go` process on every restart.
@Observable
@MainActor
final class SystemMonitor {

    enum State: Equatable {
        case idle
        /// Launched, no sample has arrived yet.
        case connecting
        case running
        case failed(String)
    }

    private(set) var status: SystemStatus?
    private(set) var state: State = .idle

    /// Rolling window for sparklines. The CLI carries its own network history,
    /// but nothing comparable for CPU or memory.
    private(set) var cpuHistory: [Double] = []
    private(set) var memoryHistory: [Double] = []

    private static let historyLength = 60

    private var watch: MoleWatch<SystemStatus>?
    private var pump: Task<Void, Never>?

    // MARK: - Lifecycle

    private(set) var interval: Duration?

    func start(client: MoleClient, interval: Duration = .seconds(2), alerts: ProcessAlertSettings = .moleDefaults) {
        stop()
        self.interval = interval
        // A restart to change interval keeps showing the last sample rather
        // than flashing "connecting"; histories carry on across it.
        state = status == nil ? .connecting : .running

        let watch = client.statusWatch(interval: interval, alerts: alerts)
        self.watch = watch

        pump = Task { [weak self] in
            do {
                for try await sample in watch.stream {
                    guard !Task.isCancelled else { break }
                    self?.ingest(sample)
                }
                // The stream ending on its own is only unexpected while running.
                if self?.state == .connecting {
                    self?.state = .failed("The status stream ended before sending anything.")
                }
            } catch is CancellationError {
                // Ordinary stop.
            } catch {
                self?.state = .failed(ErrorText.describe(error))
            }
        }
    }

    func stop() {
        pump?.cancel()
        pump = nil
        watch?.stop()
        watch = nil
        if case .failed = state {} else { state = .idle }
    }

    // No deinit needed, and Swift 6 would not allow a useful one anyway: `pump`
    // and `watch` are main-actor isolated. Releasing the model releases the
    // `MoleWatch`, whose own deinit terminates the child process, and the pump
    // task then ends when the stream closes.

    // MARK: - Ingest

    private func ingest(_ sample: SystemStatus) {
        status = sample
        state = .running

        append(&cpuHistory, sample.cpu.usage / 100)
        append(&memoryHistory, sample.memory.usedPercent / 100)
    }

    private func append(_ series: inout [Double], _ value: Double) {
        series.append(value.isFinite ? min(max(value, 0), 1) : 0)
        if series.count > Self.historyLength {
            series.removeFirst(series.count - Self.historyLength)
        }
    }
}

// MARK: - Presentation helpers

extension SystemStatus {
    /// Boot volume, which is what the dashboard headlines.
    var primaryDisk: Disk? {
        disks.first { $0.mount == "/" } ?? disks.first
    }

    var mainBattery: Battery? { batteries.first }

    /// Interfaces actually carrying traffic, busiest first.
    var activeInterfaces: [Network] {
        network
            .filter { !$0.ip.isEmpty }
            .sorted { ($0.rxRateMBs + $0.txRateMBs) > ($1.rxRateMBs + $1.txRateMBs) }
    }
}
