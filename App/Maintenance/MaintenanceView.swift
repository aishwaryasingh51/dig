import SwiftUI
import DigKit

/// Mole's own housekeeping, one card per command.
///
/// Nothing on this screen changes anything by itself. dig shows Mole's status
/// and dry-run previews; every real change opens in Terminal, where Mole asks
/// for a password or for a person to choose.
struct MaintenanceView: View {
    @State private var model: MaintenanceModel
    @State private var confirmingRemove = false

    init(model: MaintenanceModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = model.handoffError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.digRust)
                        .font(.callout)
                }
                DigGlassGroup(spacing: 16) {
                    VStack(spacing: 16) {
                        touchIDCard
                        slimCard
                        updateCard
                        removeCard
                        completionCard
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(Color.digBackground)
        .navigationTitle("Mole")
        .toolbar {
            ToolbarItem {
                Button { Task { await model.refresh() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Check Touch ID, updates and the removal preview again")
                .disabled(model.isRefreshing)
            }
        }
        .task { await model.loadIfNeeded() }
        .confirmationDialog(
            "Remove Mole from this Mac?",
            isPresented: $confirmingRemove,
            titleVisibility: .visible
        ) {
            Button("Remove in Terminal…", role: .destructive) { model.open(.remove) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("dig is a front end for Mole and stops working without it. Terminal opens and runs “\(model.commandLine(for: .remove))”; Mole shows what it will delete and asks you to confirm there.")
        }
    }

    // MARK: - Touch ID

    private var touchIDCard: some View {
        Card(title: "Touch ID for sudo", symbol: "touchid") {
            switch model.touchID {
            case .idle, .loading:
                Busy(text: "Checking…")
            case .failed(let message):
                Failure(message: message)
            case .loaded(let status):
                switch status.state {
                case .enabled:
                    StatusLine(text: "On — sudo in Terminal accepts your fingerprint.", symbol: "checkmark.circle.fill", color: .digMoss)
                case .notEnabled:
                    StatusLine(text: "Off — sudo in Terminal asks for your password.", symbol: "circle", color: .digTextSecondary)
                case .unknown(let text):
                    Text("Mole replied with something dig doesn’t recognise:")
                        .font(.callout).foregroundStyle(Color.digTextSecondary)
                    MonoBlock(text: text.isEmpty ? "(no output)" : text)
                }
            }

            Text("Changing this edits the system’s sudo settings, which needs your administrator password, so dig runs it in Terminal after showing Mole’s preview.")
                .font(.caption).foregroundStyle(Color.digTextSecondary)

            touchIDActions
        }
    }

    @ViewBuilder
    private var touchIDActions: some View {
        let state = model.touchID.value?.state
        switch model.touchIDPreview {
        case .idle:
            HStack {
                if state != .enabled {
                    Button("Turn On…") { Task { await model.previewTouchID(enable: true) } }
                        .buttonStyle(.glass)
                        .help("Preview what turning on Touch ID for sudo changes")
                }
                if state != .notEnabled {
                    Button("Turn Off…") { Task { await model.previewTouchID(enable: false) } }
                        .buttonStyle(.glass)
                        .help("Preview what turning off Touch ID for sudo changes")
                }
            }
            .disabled(model.touchID.isLoading)
        case .loading:
            Busy(text: "Asking Mole for a preview…")
        case .failed(let message):
            Failure(message: message)
            Button("Close") { model.dismissTouchIDPreview() }.buttonStyle(.glass)
        case .loaded(let preview):
            Text("Mole’s preview — nothing has changed yet:")
                .font(.callout).foregroundStyle(Color.digTextSecondary)
            MonoBlock(text: preview.text)
            let handoff = MaintenanceModel.Handoff.touchID(enable: preview.enable)
            if model.awaiting == handoff {
                Returning { await model.returnedFromTerminal() }
            } else {
                HStack {
                    Button("Cancel") { model.dismissTouchIDPreview() }
                        .buttonStyle(.glass)
                    Button(preview.enable ? "Turn On in Terminal…" : "Turn Off in Terminal…") { model.open(handoff) }
                        .buttonStyle(.glassProminent)
                        .tint(.digClay)
                        .help("Opens Terminal running “\(model.commandLine(for: handoff))”")
                }
            }
        }
    }

    // MARK: - Slim

    private var slimCard: some View {
        Card(title: "Slim apps", symbol: "scissors") {
            Text("Removes the Intel code from universal apps, which Apple silicon never runs. Mole slims a copy, checks its code signature and Gatekeeper approval, then moves the original to the Trash. App updates bring the Intel code back.")
                .font(.callout).foregroundStyle(Color.digTextSecondary)

            switch model.slim {
            case .idle:
                Button("Check Apps") { model.checkSlim() }
                    .buttonStyle(.glass)
                    .help("Runs “mo slim --dry-run”, which changes nothing")
            case .loading:
                HStack {
                    Busy(text: "Checking your apps — this takes about half a minute…")
                    Spacer()
                    Button("Stop") { model.stopSlimCheck() }.buttonStyle(.glass)
                }
            case .failed(let message):
                Failure(message: message)
                Button("Try Again") { model.checkSlim() }.buttonStyle(.glass)
            case .loaded(let report):
                slimResult(report)
            }
        }
    }

    @ViewBuilder
    private func slimResult(_ report: MoleMaintenance.SlimReport) -> some View {
        if report.nothingToSlim {
            StatusLine(text: "No apps with Intel code to remove.", symbol: "checkmark.circle.fill", color: .digMoss)
        } else if report.rows.isEmpty {
            Text("Mole’s report, as written:")
                .font(.callout).foregroundStyle(Color.digTextSecondary)
            MonoBlock(text: report.raw)
        } else {
            VStack(spacing: 4) {
                ForEach(Array(report.rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.name).foregroundStyle(Color.digText)
                        Spacer(minLength: 8)
                        Text(row.size)
                            .monospacedDigit()
                            .foregroundStyle(Color.digTextSecondary)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
            if let summary = report.summary {
                Text(summary)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.digText)
            }
        }

        if model.awaiting == .slim {
            Returning { await model.returnedFromTerminal() }
        } else {
            HStack {
                Button("Check Again") { model.checkSlim() }.buttonStyle(.glass)
                if !report.nothingToSlim {
                    Button("Slim in Terminal…") { model.open(.slim) }
                        .buttonStyle(.glassProminent)
                        .tint(.digClay)
                        .help("Opens Terminal running “\(model.commandLine(for: .slim))”")
                }
            }
            if !report.nothingToSlim {
                Text("You choose which apps to slim in Mole’s own list in Terminal; dig can’t pass a selection to it.")
                    .font(.caption).foregroundStyle(Color.digTextSecondary)
            }
        }
    }

    // MARK: - Updates

    private var updateCard: some View {
        Card(title: "Updates", symbol: "arrow.down.circle") {
            switch model.install {
            case .idle, .loading:
                Busy(text: "Reading Mole’s version…")
            case .failed(let message):
                Failure(message: message)
            case .loaded(let info):
                Text("Mole \(info.version ?? "(version unknown)")" + (info.method.map { ", installed with \($0)" } ?? ""))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.digText)
            }

            switch model.update {
            case .idle, .loading:
                if model.install.value != nil { Busy(text: "Asking Homebrew for a newer release…") }
            case .failed(let message):
                Failure(message: message)
            case .loaded(.upToDate):
                StatusLine(text: "Homebrew has no newer release.", symbol: "checkmark.circle.fill", color: .digMoss)
            case .loaded(.notHomebrew(let method)):
                Text("This Mole wasn’t installed with Homebrew\(method.map { " (Mole reports “\($0)”)" } ?? ""), so dig can’t check for updates. Update it the same way you installed it.")
                    .font(.callout).foregroundStyle(Color.digTextSecondary)
            case .loaded(.brewMissing):
                Text("Mole says Homebrew installed it, but dig can’t find the brew command. Update it from Terminal with “brew upgrade mole”.")
                    .font(.callout).foregroundStyle(Color.digTextSecondary)
            case .loaded(.available(let update)):
                StatusLine(
                    text: "Mole \(update.available) is available" + (update.installed.map { " (you have \($0))" } ?? "") + ".",
                    symbol: "arrow.down.circle.fill", color: .digAmber
                )
                if update.pinned {
                    Text("Mole is pinned in Homebrew, so brew won’t upgrade it until you unpin it.")
                        .font(.caption).foregroundStyle(Color.digAmber)
                }
                if model.awaiting == .update {
                    Returning { await model.returnedFromTerminal() }
                } else {
                    Button("Update in Terminal…") { model.open(.update) }
                        .buttonStyle(.glassProminent)
                        .tint(.digClay)
                        .help("Opens Terminal running “\(model.commandLine(for: .update))”")
                }
            }

            Text("dig has been tested with Mole \(MoleCompatibility.testedSeries.map { $0 + ".x" }.joined(separator: ", ")). A newer Mole can change how its commands behave, so an update may also need a dig update. dig never runs “mo update” itself.")
                .font(.caption).foregroundStyle(Color.digTextSecondary)
        }
    }

    // MARK: - Remove

    private var removeCard: some View {
        Card(title: "Remove Mole", symbol: "trash") {
            Text("Uninstalls Mole and its caches. dig can’t work without Mole.")
                .font(.callout).foregroundStyle(Color.digTextSecondary)

            switch model.removePreview {
            case .idle, .loading:
                Busy(text: "Asking Mole what it would remove…")
            case .failed(let message):
                Failure(message: message)
            case .loaded(let text):
                DisclosureGroup("What Mole would remove") {
                    MonoBlock(text: text)
                }
                .foregroundStyle(Color.digText)
            }

            if model.awaiting == .remove {
                Returning { await model.returnedFromTerminal() }
            } else {
                Button(role: .destructive) { confirmingRemove = true } label: {
                    Label("Remove Mole…", systemImage: "trash")
                }
                .buttonStyle(.glass)
                .tint(.digRust)
                .help("Asks first, then opens Terminal running “\(model.commandLine(for: .remove))”")
                Text("Mole only removes itself from a real terminal, where it asks you to confirm.")
                    .font(.caption).foregroundStyle(Color.digTextSecondary)
            }
        }
    }

    // MARK: - Completion

    private var completionCard: some View {
        Card(title: "Shell completion", symbol: "terminal") {
            Text("Tab completion for mo commands in your shell. It’s a Terminal feature and does nothing for dig.")
                .font(.callout).foregroundStyle(Color.digTextSecondary)
            if model.awaiting == .completion {
                Returning { await model.returnedFromTerminal() }
            } else {
                Button("Set Up in Terminal…") { model.open(.completion) }
                    .buttonStyle(.glass)
                    .help("Opens Terminal running “\(model.commandLine(for: .completion))”, which edits your shell’s config file")
            }
        }
    }
}

// MARK: - Pieces

private struct Card<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title).font(.headline).foregroundStyle(Color.digText)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(Color.digCopper)
                    .accessibilityHidden(true)
            }
            .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .digCard()
    }
}

private struct StatusLine: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(text).foregroundStyle(Color.digText)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

private struct Busy: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(Color.digTextSecondary)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

private struct Failure: View {
    let message: String

    var body: some View {
        Label {
            Text(message).foregroundStyle(Color.digTextSecondary).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.digAmber)
        }
        .font(.callout)
    }
}

private struct MonoBlock: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.monospaced())
            .foregroundStyle(Color.digText)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.digSurface, in: .rect(cornerRadius: 8))
    }
}

/// Shown while a command runs in Terminal.
private struct Returning: View {
    let done: () async -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal").foregroundStyle(Color.digAmber).accessibilityHidden(true)
            Text("Running in Terminal. Come back here when it finishes.")
                .font(.callout).foregroundStyle(Color.digText)
            Spacer(minLength: 8)
            Button("Done") { Task { await done() } }
                .buttonStyle(.glassProminent)
                .tint(.digClay)
                .accessibilityHint("Checks again what the Terminal command changed")
        }
    }
}
