import SwiftUI
import DigKit

/// What dig is driving, and on what. Read-only on purpose: every setting that
/// changes cleaning behaviour lives in Mole's own config, edited through the
/// sections that own it.
struct SettingsView: View {
    let runtime: RuntimeState
    @AppStorage(MoleOptions.debugKey) private var debugLogging = false

    var body: some View {
        Form {
            Section("Mole") {
                LabeledContent("Command") {
                    Text(runtime.source?.executable.path(percentEncoded: false) ?? "Not found")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                LabeledContent("Installed by") {
                    Text(runtime.source.map { $0.isManaged ? "dig" : "Homebrew or another installer" } ?? "—")
                }
                LabeledContent("Version") {
                    let version = runtime.models?.cliVersion ?? "—"
                    let tested = runtime.models.map { !$0.isUntestedVersion } ?? true
                    Text(tested ? version : "\(version) — not yet tested with dig")
                        .foregroundStyle(tested ? Color.digText : Color.digAmber)
                }
                LabeledContent("Tested with") {
                    Text(MoleCompatibility.testedSeries.map { $0 + ".x" }.joined(separator: ", "))
                }
                Toggle("Detailed logs during Clean and Optimize", isOn: $debugLogging)
                    .help("Passes Mole’s --debug, so the live log shows each step in detail")
                Text("Update Mole with “brew upgrade mole”. dig never runs “mo update”, which would fight Homebrew.")
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)
            }
            Section("High-CPU alerts") {
                let menuBar = runtime.menuBar
                Toggle("Alert when a process stays busy", isOn: Binding(
                    get: { menuBar.alerts.enabled },
                    set: { menuBar.alerts.enabled = $0 }
                ))
                Stepper(value: Binding(get: { menuBar.alerts.threshold }, set: { menuBar.alerts.threshold = $0 }),
                        in: 25...800, step: 25) {
                    LabeledContent("Above", value: "\(menuBar.alerts.threshold)% CPU")
                }
                .disabled(!menuBar.alerts.enabled)
                Stepper(value: Binding(get: { menuBar.alerts.windowMinutes }, set: { menuBar.alerts.windowMinutes = $0 }),
                        in: 1...60) {
                    LabeledContent("For at least", value: "\(menuBar.alerts.windowMinutes) min")
                }
                .disabled(!menuBar.alerts.enabled)
                Text("Mole watches for these (mo status --proc-cpu-*). 100% is one full core. Burrow shows any it raises.")
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)
            }
            Section("This Mac") {
                LabeledContent("Hardware") { Text(DeviceCapability.current.summary) }
                LabeledContent("Dashboard refresh") {
                    Text("every \(DeviceCapability.current.statusInterval.components.seconds)s while open, 5s in the menu bar")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(.vertical, 8)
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
