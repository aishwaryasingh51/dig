import SwiftUI
import DigKit

/// The dashboard. Named for where a mole actually lives.
///
/// One grid of identical tiles. Every reading gets the same footprint, so the
/// grid stays a grid at any window width, and nothing is more prominent than
/// anything else just because it had more to say.
struct BurrowView: View {
    let status: MenuBarMonitor
    private var monitor: SystemMonitor { status.monitor }

    private let columns = [GridItem(.adaptive(minimum: DigMetrics.tileMinWidth), spacing: DigMetrics.spacing)]

    var body: some View {
        Group {
            switch monitor.state {
            case .idle, .connecting:
                LoadingState(title: "Reading This Mac")
            case .failed(let message):
                FailureState(title: "Can’t Read This Mac", message: message) {
                    status.setInterval(DeviceCapability.current.statusInterval, force: true)
                }
            case .running:
                if let status = monitor.status {
                    ScrollView { content(status) }
                } else {
                    LoadingState(title: "Reading This Mac")
                }
            }
        }
        .navigationTitle("Burrow")
        .navigationSubtitle(monitor.status.map(Self.subtitle) ?? "")
        // Faster while visible, scaled to the machine; back to the menu bar's
        // pace when the dashboard is not on screen.
        .task { status.setInterval(DeviceCapability.current.statusInterval) }
        .onDisappear { status.setInterval(MenuBarMonitor.idleInterval) }
    }

    private static func subtitle(_ status: SystemStatus) -> String {
        [status.hardware.model, status.hardware.osVersion, "up \(status.uptime)"]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func content(_ status: SystemStatus) -> some View {
        VStack(spacing: DigMetrics.spacing) {
            let alerts = status.processAlerts.filter(\.isActive)
            if !alerts.isEmpty {
                ProcessAlertNotice(alerts: alerts)
            }

            LazyVGrid(columns: columns, spacing: DigMetrics.spacing) {
                HealthTile(score: status.healthScore, caption: status.healthScoreMsg)

                MetricTile(
                    title: "Processor",
                    symbol: "cpu",
                    value: status.cpu.usage.formatted(.number.precision(.fractionLength(1))) + "%",
                    detail: "load \(status.cpu.load1.formatted(.number.precision(.fractionLength(2)))) · \(status.procs) processes",
                    series: monitor.cpuHistory
                )

                MetricTile(
                    title: "Memory",
                    symbol: "memorychip",
                    value: ByteString.format(status.memory.used),
                    // `pressure` is empty on some hardware, which would
                    // otherwise render a bare "· pressure".
                    detail: [
                        "of \(ByteString.format(status.memory.total))",
                        status.memory.pressure.isEmpty ? nil : "\(status.memory.pressure) pressure",
                    ].compactMap(\.self).joined(separator: " · "),
                    series: monitor.memoryHistory
                )

                CoresTile(perCore: status.cpu.perCore, estimated: status.cpu.perCoreEstimated)

                if let disk = status.primaryDisk {
                    StorageTile(disk: disk)
                }

                if let interface = status.activeInterfaces.first {
                    MetricTile(
                        title: "Network",
                        symbol: "network",
                        value: interface.rxRateMBs.formatted(.number.precision(.fractionLength(1))) + " MB/s",
                        detail: "down · up \(interface.txRateMBs.formatted(.number.precision(.fractionLength(1)))) MB/s on \(interface.name)",
                        series: status.networkHistory.rxHistory.normalised()
                    )
                }

                if let battery = status.mainBattery {
                    BatteryTile(battery: battery, symbol: Self.batterySymbol(battery))
                }

                MetricTile(
                    title: "Trash",
                    symbol: status.trashSize > 0 ? "trash.fill" : "trash",
                    value: status.trashSize > 0 ? ByteString.format(status.trashSize) : "Empty",
                    detail: status.trashSize > 0
                        ? (status.trashApprox ? "approximate · empty it in Finder" : "empty it in Finder")
                        : nil
                )

                ProcessesTile(processes: status.topProcesses)
            }
        }
        .padding(DigMetrics.pagePadding)
    }

    private static func batterySymbol(_ battery: SystemStatus.Battery) -> String {
        let level = switch battery.percent {
        case 88...: "100"
        case 63..<88: "75"
        case 38..<63: "50"
        case 13..<38: "25"
        default: "0"
        }
        return battery.status.localizedCaseInsensitiveContains("charg") && !battery.status.localizedCaseInsensitiveContains("dis")
            ? "battery.\(level)percent.bolt" : "battery.\(level)percent"
    }
}

private extension Array where Element == Double {
    /// Scales a series into 0...1 so it can share the sparkline renderer.
    /// Mole reports network history in MB/s with no fixed ceiling.
    func normalised() -> [Double] {
        guard let peak = self.max(), peak > 0 else { return map { _ in 0 } }
        return map { $0 / peak }
    }
}

/// Processes Mole has seen above its CPU threshold for the whole alert window.
private struct ProcessAlertNotice: View {
    let alerts: [SystemStatus.ProcessAlert]

    var body: some View {
        Notice(
            kind: .warning,
            title: alerts.count == 1 ? "\(alerts[0].name) has been busy for a while" : "\(alerts.count) processes have been busy for a while",
            message: alerts.map { alert in
                "\(alert.name) (pid \(alert.pid)): \(Int(alert.cpu.rounded()))% for over \(Self.readable(alert.window)), alert above \(Int(alert.threshold))%"
            }.joined(separator: "\n")
        )
    }

    /// "5m0s" → "5m"; Go's duration strings carry zero units.
    static func readable(_ window: String) -> String {
        var w = window
        if w.hasSuffix("m0s") { w.removeLast(2) }
        if w.hasSuffix("h0m") { w.removeLast(2) }
        return w.isEmpty ? "a while" : w
    }
}
