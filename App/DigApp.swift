import SwiftUI
import DigKit

@main
struct DigApp: App {
    @State private var runtime = RuntimeState()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    static let mainWindowID = "main"

    var body: some Scene {
        // A single `Window`, not a `WindowGroup`: the menu bar's "Open dig"
        // must bring back *this* window after it was closed, and front it when
        // open — `openWindow(id:)` on a group would stack up duplicates, and
        // `arrangeInFront` cannot recreate a closed window at all.
        Window("dig", id: DigApp.mainWindowID) {
            Group {
                if let models = runtime.models {
                    RootView(models: models)
                } else {
                    MissingCLIView(runtime: runtime)
                }
            }
            .frame(minWidth: 900, minHeight: 620)
            .task {
                delegate.runtime = runtime
                runtime.resolve()
                #if DEBUG
                if let directory = SnapshotRunner.directory, let models = runtime.models {
                    await SnapshotRunner.run(models: models, into: directory)
                }
                #endif
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About dig") { AboutPanel.show() }
            }
            CommandMenu("Go") {
                ForEach(Array(DigSection.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.title) { runtime.models?.selection = section }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                        .disabled(runtime.models == nil)
                }
                Divider()
                Button("Rescan") { runtime.models?.rescan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!(runtime.models?.canRescan ?? false))
            }
        }

        Settings {
            SettingsView(runtime: runtime)
        }

        MenuBarExtra {
            MenuBarPanel(status: runtime.menuBar.current)
        } label: {
            MenuBarLabel(status: runtime.menuBar.current)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Resolves which `mo` dig should drive, and owns the menu bar's monitor.
///
/// For now this only *finds* an existing CLI. Downloading and updating a
/// dig-managed copy is `MoleRuntime`, still to be built.
@Observable
@MainActor
final class RuntimeState {
    private(set) var client: MoleClient?
    /// Every section's model, created once the CLI is found.
    private(set) var models: AppModels?
    private(set) var source: MoleLocator.Source?
    /// Set when a previous run died mid-clean and dig put the whitelist back.
    private(set) var recoveryNotice: String?
    let menuBar = MenuBarMonitor()

    func resolve() {
        guard client == nil else { return }

        // Before anything can read or write the whitelist: if a previous run
        // was interrupted while its managed block was applied, put the user's
        // file back now. Doing this late would mean a clean could run against
        // a stale set of protections.
        recoverWhitelist()

        guard let located = MoleLocator().locate() else { return }
        source = located
        let client = MoleClient(executable: located.executable)
        self.client = client
        self.models = AppModels(client: client, status: menuBar)
        menuBar.start(client: client)
    }

    private func recoverWhitelist() {
        do {
            switch try WhitelistManager().recover() {
            case .nothingToDo:
                break
            case .restored:
                recoveryNotice = "dig restored your Mole whitelist after an interrupted cleanup."
            case .strippedManagedBlock:
                recoveryNotice = "dig removed leftover entries from your Mole whitelist after an interrupted cleanup."
            }
        } catch {
            recoveryNotice = "dig could not fully restore your Mole whitelist: \(error)"
        }
    }
}

/// First-run state when no CLI is present.
private struct MissingCLIView: View {
    let runtime: RuntimeState

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "mountain.2")
                .font(.system(size: 48))
                .foregroundStyle(Color.digNose)
            Text("dig needs the Mole CLI")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text("dig drives Mole, the open-source cleanup tool it is built on.\ndig will be able to install and update this itself; for now, use Homebrew.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)

            Text("brew install mole")
                .font(.system(.body, design: .monospaced))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .digCard(cornerRadius: 10)
                .textSelection(.enabled)

            HStack(spacing: 10) {
                Button("Copy command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("brew install mole", forType: .string)
                }
                .buttonStyle(.glass)

                Button("Check again") { runtime.resolve() }
                    .buttonStyle(.glassProminent)
                    .tint(.digClay)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
    }
}

/// Stops a quit from orphaning a running operation.
///
/// `mo clean` and friends are child processes; they outlive dig if it simply
/// exits, and a clean left running would keep deleting with nobody to restore
/// the whitelist afterwards until the next launch. So a quit while the
/// operation gate is held asks first, then cancels the operation and waits for
/// it to wind down — whitelist restore included — before letting the app go.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var runtime: RuntimeState?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let gate = runtime?.models?.gate, let section = gate.active else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(section.title) is still running"
        alert.informativeText = section == .clean
            ? "Quitting stops the clean partway through. Mole may already have removed some items; dig will put your whitelist back before it quits."
            : "Quitting stops it partway through. Anything already done stays done."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Stop and Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }

        Task { @MainActor in
            await gate.cancelActive()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
