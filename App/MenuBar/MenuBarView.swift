import SwiftUI
import DigKit

/// The always-there readout. Its own monitor, on a slower interval than the
/// window's — a menu bar item does not need two-second resolution, and this
/// runs whenever the app does.
@Observable
@MainActor
final class MenuBarMonitor {
    /// The app's single status stream. Burrow borrows it at a faster interval
    /// while it is on screen rather than starting a second `status-go`.
    let monitor = SystemMonitor()
    static let idleInterval: Duration = .seconds(5)
    private var client: MoleClient?

    /// `mo status --proc-cpu-*`, kept per user. Changing it restarts the stream.
    var alerts: ProcessAlertSettings = MenuBarMonitor.storedAlerts {
        didSet {
            guard alerts != oldValue else { return }
            if let data = try? JSONEncoder().encode(alerts) {
                UserDefaults.standard.set(data, forKey: Self.alertsKey)
            }
            setInterval(monitor.interval ?? Self.idleInterval, force: true)
        }
    }
    private static let alertsKey = "processAlertSettings"
    private static var storedAlerts: ProcessAlertSettings {
        UserDefaults.standard.data(forKey: alertsKey)
            .flatMap { try? JSONDecoder().decode(ProcessAlertSettings.self, from: $0) } ?? .moleDefaults
    }

    func start(client: MoleClient) {
        self.client = client
        monitor.start(client: client, interval: Self.idleInterval, alerts: alerts)
    }

    /// Switches the shared stream's cadence; a no-op if it is already there.
    func setInterval(_ interval: Duration, force: Bool = false) {
        guard let client, force || monitor.interval != interval else { return }
        monitor.start(client: client, interval: interval, alerts: alerts)
    }

    func stop() { monitor.stop() }

    var current: SystemStatus? { monitor.status }
    var isRunning: Bool { monitor.state == .running }
}

/// Compact label drawn in the menu bar itself.
struct MenuBarLabel: View {
    let status: SystemStatus?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "mountain.2.fill")
            if let status {
                Text("\(Int(status.cpu.usage.rounded()))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("dig")
        .accessibilityValue(
            status.map { "Processor \(Int($0.cpu.usage.rounded())) percent" } ?? "Starting"
        )
    }
}

/// The panel behind the menu bar item.
struct MenuBarPanel: View {
    let status: SystemStatus?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let status {
                HStack(spacing: 12) {
                    HealthGauge(score: status.healthScore)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.hardware.model)
                            .font(.headline)
                        Text("Health \(status.healthScore)\(status.healthScoreMsg.isEmpty ? "" : " · \(status.healthScoreMsg)")")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)

                Divider()

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    readout("Processor", systemImage: "cpu",
                            value: "\(status.cpu.usage.formatted(.number.precision(.fractionLength(1))))%")
                    readout("Memory", systemImage: "memorychip",
                            value: ByteString.format(status.memory.used))
                    if let disk = status.primaryDisk {
                        readout("Free Space", systemImage: "internaldrive",
                                value: ByteString.format(disk.free))
                    }
                    readout("Up", systemImage: "clock", value: status.uptime)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading this Mac…").foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack {
                Button("Quit dig") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
                Spacer()
                Button("Open dig") {
                    openWindow(id: DigApp.mainWindowID)
                    NSApp.activate()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func readout(_ title: String, systemImage: String, value: String) -> some View {
        GridRow {
            Label(title, systemImage: systemImage)
                .foregroundStyle(.secondary)
            Text(value)
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
