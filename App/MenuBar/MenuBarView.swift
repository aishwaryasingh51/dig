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

/// The popover behind the menu bar item.
struct MenuBarPanel: View {
    let status: SystemStatus?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let status {
                HStack(spacing: 12) {
                    HealthRing(score: status.healthScore, caption: status.healthScoreMsg)
                        .scaleEffect(0.62)
                        .frame(width: 84, height: 84)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(status.hardware.model)
                            .font(.headline)
                            .foregroundStyle(Color.digText)
                        Text("up \(status.uptime)")
                            .font(.caption)
                            .foregroundStyle(Color.digTextSecondary)
                    }
                    Spacer(minLength: 0)
                }

                Divider().overlay(Color.digFur)

                readout(
                    "Processor", systemImage: "cpu",
                    value: "\(status.cpu.usage.formatted(.number.precision(.fractionLength(1))))%",
                    tint: .digLoad(status.cpu.usage / 100)
                )
                readout(
                    "Memory", systemImage: "memorychip",
                    value: ByteString.format(status.memory.used),
                    tint: .digLoad(status.memory.usedPercent / 100)
                )
                if let disk = status.primaryDisk {
                    readout(
                        "Free space", systemImage: "internaldrive",
                        value: ByteString.format(disk.free),
                        tint: .digLoad(disk.usedPercent / 100)
                    )
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Starting…").foregroundStyle(Color.digTextSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider().overlay(Color.digFur)

            HStack {
                Button("Open dig") {
                    openWindow(id: DigApp.mainWindowID)
                    NSApp.activate()
                }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.defaultAction)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.glass)
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 290)
        .background(Color.digBackground)
    }

    private func readout(
        _ title: String, systemImage: String, value: String, tint: Color
    ) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
                .foregroundStyle(Color.digTextSecondary)
                .font(.callout)
            Spacer()
            Text(value)
                .font(.callout.monospacedDigit())
                .foregroundStyle(tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
