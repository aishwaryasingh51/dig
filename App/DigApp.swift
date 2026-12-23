import SwiftUI
import DigKit

@main
struct DigApp: App {
    @State private var runtime = RuntimeState()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    static let mainWindowID = "main"

    init() {
        Self.sanitizeSavedSplitViewFrames()
    }

    /// Self-heals corrupted macOS 27 `NSSplitView` saved heights.
    /// When a subview height is saved taller than the window (for example
    /// 1590pt inside a 783pt window), the sidebar and detail shift off the top.
    private static func sanitizeSavedSplitViewFrames() {
        let defaults = UserDefaults.standard
        let splitKey = "NSSplitView Subview Frames main, SidebarNavigationSplitView"
        guard let frames = defaults.stringArray(forKey: splitKey), !frames.isEmpty else { return }

        var windowHeight: Double = 0
        if let windowFrame = defaults.string(forKey: "NSWindow Frame main") {
            let tokens = windowFrame.split(whereSeparator: \.isWhitespace)
            if tokens.count >= 4, let h = Double(tokens[3]), h.isFinite, h > 0 {
                windowHeight = h
            }
        }
        let fallbackHeight = NSScreen.screens.map(\.frame.height).max() ?? 1200
        let maxAllowedHeight = windowHeight > 0 ? windowHeight + 80 : max(fallbackHeight + 80, 1400)

        for entry in frames {
            let parts = entry.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 4 else { continue }
            guard let height = Double(parts[3]),
                  height.isFinite,
                  height > 0,
                  height <= maxAllowedHeight else {
                defaults.removeObject(forKey: splitKey)
                return
            }
        }
    }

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
        // A standard title bar with a unified toolbar: each section titles
        // the window and puts its actions in the toolbar's Liquid Glass.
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
            }
            SectionCommands()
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
@Observable
@MainActor
final class RuntimeState {
    private(set) var client: MoleClient?
    /// Every section's model, created once the CLI is found.
    private(set) var models: AppModels?
    private(set) var source: MoleLocator.Source?
    /// Set when a previous run died mid-clean and dig put the whitelist back.
    private(set) var recoveryNotice: RecoveryNotice?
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
        self.models = AppModels(client: client, status: menuBar, recovery: recoveryNotice)
        menuBar.start(client: client)
    }

    private func recoverWhitelist() {
        do {
            switch try WhitelistManager().recover() {
            case .nothingToDo:
                break
            case .restored:
                recoveryNotice = RecoveryNotice(isFailure: false, text: "dig put your list of protected caches back after an interrupted cleanup.")
            case .strippedManagedBlock:
                recoveryNotice = RecoveryNotice(isFailure: false, text: "dig removed leftover entries from your list of protected caches after an interrupted cleanup.")
            }
        } catch {
            recoveryNotice = RecoveryNotice(isFailure: true, text: "A cleanup was interrupted and dig could not fully put your list of protected caches back. Items you had chosen to keep may not be protected. Check your protected list before cleaning.")
        }
    }
}

/// First-run state when no CLI is present.
private struct MissingCLIView: View {
    let runtime: RuntimeState
    private static let command = "brew install mole"

    var body: some View {
        ContentUnavailableView {
            Label("Finish Setting Up dig", systemImage: "shippingbox")
        } description: {
            Text("dig needs its open-source cleanup engine to scan and remove files. Install it with Homebrew:")
            Text(Self.command)
                .font(.body.monospaced())
                .textSelection(.enabled)
        } actions: {
            Button("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Self.command, forType: .string)
            }
            Button("Check Again") { runtime.resolve() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .navigationTitle("Welcome")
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
            ? "Quitting stops the clean partway through. Some items may already be removed; dig will put your protected caches back before it quits."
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
