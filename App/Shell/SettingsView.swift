import SwiftUI
import DigKit

/// What dig is driving, and on what. Read-only on purpose: every setting that
/// changes cleaning behaviour lives in Mole's own config, edited through the
/// sections that own it.
struct SettingsView: View {
    let runtime: RuntimeState
    @AppStorage("settingsPane") private var pane = Pane.general

    enum Pane: String {
        case general, alerts
    }

    var body: some View {
        // Toolbar panes, the standard macOS settings layout; reopens on the
        // pane last used.
        TabView(selection: $pane) {
            // Each pane is sized to its content, so the window fits the pane
            // instead of scrolling it (Apple: a settings window
            // "accommodates the size of the current pane").
            Tab("General", systemImage: "gearshape", value: Pane.general) {
                GeneralPane(runtime: runtime)
                    .frame(height: 560)
            }
            Tab("Alerts", systemImage: "bell.badge", value: Pane.alerts) {
                AlertsPane(monitor: runtime.menuBar)
                    .frame(height: 270)
            }
        }
        .scenePadding()
        .frame(width: 520)
    }
}

private struct GeneralPane: View {
    let runtime: RuntimeState
    @AppStorage(MoleOptions.debugKey) private var debugLogging = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Location") {
                    if let source = runtime.source {
                        Text(source.executable.deletingLastPathComponent().path(percentEncoded: false).abbreviatingHome)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    } else {
                        Text("Not found")
                    }
                }
                LabeledContent("Installed by") {
                    Text(runtime.source.map { $0.isManaged ? "dig" : "Homebrew or another installer" } ?? "—")
                }
                LabeledContent("Version") {
                    let version = runtime.models?.cliVersion ?? "—"
                    let tested = runtime.models.map { !$0.isUntestedVersion } ?? true
                    if tested {
                        Text(version)
                    } else {
                        Label("\(version), not yet tested with dig", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                LabeledContent("Tested with") {
                    Text(MoleCompatibility.testedSeries.map { $0 + ".x" }.joined(separator: ", "))
                }
            } header: {
                Text("Cleanup Engine")
            } footer: {
                Text("Update it from the Maintenance section.")
            }

            Section {
                Toggle("Detailed logs during Clean and Optimize", isOn: $debugLogging)
            } footer: {
                Text("The live log shows each step in detail.")
            }

            Section("This Mac") {
                LabeledContent("Hardware", value: hardwareSummary)
                LabeledContent("Dashboard refresh") {
                    Text("Every \(DeviceCapability.current.statusInterval.components.seconds)s in Burrow, \(MenuBarMonitor.idleInterval.components.seconds)s in the menu bar")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var hardwareSummary: String {
        let cap = DeviceCapability.current
        let gb = cap.physicalMemory / 1_073_741_824
        return "\(cap.topology.summary) · \(gb) GB · \(cap.gpuName)"
    }
}

private struct AlertsPane: View {
    let monitor: MenuBarMonitor

    var body: some View {
        Form {
            Section {
                Toggle("Alert when a process stays busy", isOn: Binding(
                    get: { monitor.alerts.enabled },
                    set: { monitor.alerts.enabled = $0 }
                ))
                LabeledContent("Above") {
                    HStack(spacing: 6) {
                        Text("\(monitor.alerts.threshold)% CPU").monospacedDigit()
                        Stepper("Above", value: Binding(get: { monitor.alerts.threshold }, set: { monitor.alerts.threshold = $0 }),
                                in: 25...800, step: 25)
                            .labelsHidden()
                    }
                }
                .disabled(!monitor.alerts.enabled)
                LabeledContent("For at least") {
                    HStack(spacing: 6) {
                        Text("\(monitor.alerts.windowMinutes) min").monospacedDigit()
                        Stepper("For at least", value: Binding(get: { monitor.alerts.windowMinutes }, set: { monitor.alerts.windowMinutes = $0 }),
                                in: 1...60)
                            .labelsHidden()
                    }
                }
                .disabled(!monitor.alerts.enabled)
            } header: {
                Text("High CPU")
            } footer: {
                Text("100% is one full core. Burrow shows any it raises.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Mole's trademark policy asks forks to use their own name and to credit
/// upstream without implying endorsement (requirement N6).
enum AboutPanel {
    @MainActor
    static func show() {
        let credits = NSMutableAttributedString(
            string: "A native front end for Mole by tw93, the open-source Mac cleanup tool that does all of the actual scanning and removing.\n\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]
        )
        credits.append(NSAttributedString(
            string: "github.com/tw93/Mole",
            attributes: [.link: URL(string: "https://github.com/tw93/Mole")!, .font: NSFont.systemFont(ofSize: 11)]
        ))
        credits.append(NSAttributedString(
            string: "\n\ndig is GPL-3.0, like Mole. It is an independent project, not affiliated with or endorsed by tw93, Mole or mole.fit.",
            attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor]
        ))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}
