import SwiftUI
import DigKit

@main
struct DigApp: App {
    @State private var runtime = RuntimeState()

    var body: some Scene {
        WindowGroup {
            Group {
                if let client = runtime.client {
                    RootView(client: client)
                } else {
                    MissingCLIView(runtime: runtime)
                }
            }
            .frame(minWidth: 900, minHeight: 620)
            .task { runtime.resolve() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)

        MenuBarExtra {
            MenuBarPanel(status: runtime.menuBar.current) {
                NSApp.activate(ignoringOtherApps: true)
                // Reopening asks the existing WindowGroup scene to front itself.
                NSApp.sendAction(#selector(NSApplication.arrangeInFront(_:)), to: nil, from: nil)
            }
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
    private(set) var source: MoleLocator.Source?
    let menuBar = MenuBarMonitor()

    func resolve() {
        guard client == nil else { return }
        guard let located = MoleLocator().locate() else { return }
        source = located
        let client = MoleClient(executable: located.executable)
        self.client = client
        menuBar.start(client: client)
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
