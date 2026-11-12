import SwiftUI
import DigKit

/// The dashboard. Named for where a mole actually lives.
struct BurrowView: View {
    let status: MenuBarMonitor
    private var monitor: SystemMonitor { status.monitor }

    private let columns = [GridItem(.adaptive(minimum: 210), spacing: 16)]

    var body: some View {
        ScrollView {
            switch monitor.state {
            case .idle, .connecting:
                ConnectingView()
                    .frame(maxWidth: .infinity, minHeight: 420)
            case .failed(let message):
                MonitorFailureView(message: message) { status.setInterval(DeviceCapability.current.statusInterval, force: true) }
                    .frame(maxWidth: .infinity, minHeight: 420)
            case .running:
                if let status = monitor.status {
                    content(status)
                }
            }
        }
        .background(Color.digBackground)
        .navigationTitle("Burrow")
        // Faster while visible, scaled to the machine; back to the menu bar's
        // pace when the dashboard is not on screen.
        .task { status.setInterval(DeviceCapability.current.statusInterval) }
        .onDisappear { status.setInterval(MenuBarMonitor.idleInterval) }
    }

    @ViewBuilder
    private func content(_ status: SystemStatus) -> some View {
        VStack(spacing: 20) {
            header(status)

            let alerts = status.processAlerts.filter(\.isActive)
            if !alerts.isEmpty {
                ProcessAlertBanner(alerts: alerts)
            }

            DigGlassGroup(spacing: 16) {
                LazyVGrid(columns: columns, spacing: 16) {
                    MetricTile(
                        title: "Processor",
                        symbol: "cpu",
                        value: status.cpu.usage.formatted(.number.precision(.fractionLength(1))) + "%",
                        detail: "\(status.cpu.coreCount) cores · load \(status.cpu.load1.formatted(.number.precision(.fractionLength(2))))",
                        series: monitor.cpuHistory,
                        tint: .digAmber
                    )

                    MetricTile(
                        title: "Memory",
                        symbol: "memorychip",
                        value: ByteString.format(status.memory.used),
                        // `pressure` is empty on this hardware, which would
                        // otherwise render a bare "· pressure" with nothing
                        // in front of it.
                        detail: [
                            "of \(ByteString.format(status.memory.total))",
                            status.memory.pressure.isEmpty
                                ? nil : "\(status.memory.pressure) pressure",
                            status.memory.swapUsed > 0
                                ? "swap \(ByteString.format(status.memory.swapUsed))" : nil,
                        ].compactMap(\.self).joined(separator: " · "),
                        series: monitor.memoryHistory,
                        tint: .digCopper
                    )

                    if let disk = status.primaryDisk {
                        DiskTile(disk: disk)
                    }

                    if let interface = status.activeInterfaces.first {
                        MetricTile(
                            title: "Network",
                            symbol: "network",
                            value: interface.rxRateMBs.formatted(.number.precision(.fractionLength(1))) + " MB/s",
                            detail: "\(interface.name) · up \(interface.txRateMBs.formatted(.number.precision(.fractionLength(1)))) MB/s",
                            series: status.networkHistory.rxHistory.normalised(),
                            tint: .digMoss
                        )
                    }

                    if let battery = status.mainBattery {
                        MetricTile(
                            title: "Battery",
                            symbol: "battery.100",
                            value: "\(battery.percent)%",
                            detail: "\(battery.status) · \(battery.health) · \(battery.cycleCount) cycles",
                            tint: .digMoss
                        )
                    }

                    if status.trashSize > 0 {
                        MetricTile(
                            title: "Trash",
                            symbol: "trash",
                            value: ByteString.format(status.trashSize),
                            detail: status.trashApprox ? "approximate" : nil,
                            tint: .digRust
                        )
                    }

                    // Cores belongs in the grid rather than a separate row
                    // below: a second container with its own widths breaks the
                    // column rhythm and leaves a gap beside whichever tile
                    // happens to land last.
                    coreCard(status)
                }
            }

            // Full width. The process list needs the room, and spanning it
            // avoids an orphaned half-row when the tile count is odd.
            DigGlassGroup(spacing: 16) {
                ProcessTable(processes: status.topProcesses)
            }
        }
        .padding(20)
    }

    private func header(_ status: SystemStatus) -> some View {
        HStack(alignment: .center, spacing: 22) {
            HealthRing(score: status.healthScore, caption: status.healthScoreMsg)

            VStack(alignment: .leading, spacing: 6) {
                Text(status.hardware.model)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.digText)
                    .accessibilityAddTraits(.isHeader)
                Text("\(status.hardware.cpuModel) · \(status.hardware.totalRAM)")
                    .foregroundStyle(Color.digTextSecondary)
                Text("\(status.hardware.osVersion) · up \(status.uptime) · \(status.procs) processes")
                    .font(.callout)
                    .foregroundStyle(Color.digTextSecondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .digCard(cornerRadius: 20)
    }

    private func coreCard(_ status: SystemStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Cores", systemImage: "square.grid.3x3")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.digTextSecondary)
            CoreBars(perCore: status.cpu.perCore)
            // Topology comes from sysctl, not the CLI: Mole misses the M5's
            // high-power cores because it matches on the name "Performance"
            // and the M5 calls that tier "Super".
            Text(HardwareTopology.current.summary)
                .font(.caption)
                .foregroundStyle(Color.digTextSecondary)
            if status.cpu.perCoreEstimated {
                Text("estimated")
                    .font(.caption2)
                    .foregroundStyle(Color.digTextSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .digCard()
    }
}

// MARK: - States

private struct ConnectingView: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
                .accessibilityHidden(true)
            Text("Listening to the burrow…")
                .foregroundStyle(Color.digTextSecondary)
        }
    }
}

private struct MonitorFailureView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(Color.digAmber)
                .accessibilityHidden(true)
            Text("dig lost the tunnel")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(Color.digText)
            Text(message)
                .font(.callout)
                .foregroundStyle(Color.digTextSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Try again", action: retry)
                .buttonStyle(.glassProminent)
                .tint(.digClay)
                .keyboardShortcut(.defaultAction)
        }
        .padding(28)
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
private struct ProcessAlertBanner: View {
    let alerts: [SystemStatus.ProcessAlert]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("High CPU", systemImage: "flame")
                .font(.headline)
                .foregroundStyle(Color.digAmber)
                .accessibilityAddTraits(.isHeader)
            ForEach(alerts) { alert in
                HStack(alignment: .firstTextBaseline) {
                    Text(alert.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.digText)
                    Text("\(Int(alert.cpu.rounded()))% for over \(Self.readable(alert.window)) (alert above \(Int(alert.threshold))%)")
                        .font(.callout)
                        .foregroundStyle(Color.digTextSecondary)
                    Spacer()
                    Text("pid \(alert.pid)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.digTextSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .digCard(cornerRadius: 14)
    }

    /// "5m0s" → "5m"; Go's duration strings carry zero units.
    static func readable(_ window: String) -> String {
        var w = window
        if w.hasSuffix("m0s") { w.removeLast(2) }
        if w.hasSuffix("h0m") { w.removeLast(2) }
        return w.isEmpty ? "a while" : w
    }
}
