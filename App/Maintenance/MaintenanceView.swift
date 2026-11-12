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
        Form {
            if let error = model.handoffError {
                Section {
                    Notice(kind: .warning, title: "Couldn’t open Terminal", message: error)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            touchIDSection
            updateSection
            slimSection
            removeSection
        }
        .formStyle(.grouped)
        .navigationTitle("Maintenance")
        .navigationSubtitle("")
        .toolbar {
            ToolbarItem {
                Button { Task { await model.refresh() } } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .help("Check Touch ID, updates and the removal preview again (⌘R)")
                .disabled(model.isRefreshing)
            }
        }
        .focusedSceneValue(\.sectionActions, [
            SectionAction(title: "Check Again", kind: .refresh, isEnabled: !model.isRefreshing) {
                Task { await model.refresh() }
            },
            SectionAction(title: "Check Apps for Intel Code") { model.checkSlim() },
            SectionAction(title: "Remove Cleanup Engine…") { confirmingRemove = true },
        ])
        .task { await model.loadIfNeeded() }
        .confirmationDialog(
            "Remove dig’s cleanup engine from this Mac?",
            isPresented: $confirmingRemove,
            titleVisibility: .visible
        ) {
            Button("Remove in Terminal…", role: .destructive) { model.open(.remove) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("dig stops working without it. Terminal opens, shows what will be deleted and asks you to confirm.")
        }
    }

    // MARK: - Touch ID

    private var touchIDSection: some View {
        Section {
            LabeledContent("Status") {
                switch model.touchID {
                case .idle, .loading:
                    ProgressView().controlSize(.small)
                case .failed:
                    Text("Unknown").foregroundStyle(.secondary)
                case .loaded(let status):
                    switch status.state {
                    case .enabled: StatusText(text: "On", symbol: "checkmark.circle.fill", color: .green)
                    case .notEnabled: StatusText(text: "Off", symbol: "circle", color: .secondary)
                    case .unknown: Text("Unrecognised reply").foregroundStyle(.secondary)
                    }
                }
            }
            if case .failed(let message) = model.touchID {
                Failure(message: message)
            }
            if case .loaded(let status) = model.touchID, case .unknown(let text) = status.state {
                MonoBlock(text: text.isEmpty ? "(no output)" : text)
            }
            touchIDActions
        } header: {
            Text("Touch ID for sudo")
        } footer: {
            Text("Lets sudo in Terminal accept your fingerprint. Changing it edits the system’s sudo settings and needs your administrator password, so dig runs it in Terminal after showing a preview.")
        }
    }

    @ViewBuilder
    private var touchIDActions: some View {
        let state = model.touchID.value?.state
        switch model.touchIDPreview {
        case .idle:
            LabeledContent("Change") {
                HStack {
                    if state != .enabled {
                        Button("Turn On…") { Task { await model.previewTouchID(enable: true) } }
                            .help("Preview what turning on Touch ID for sudo changes")
                    }
                    if state != .notEnabled {
                        Button("Turn Off…") { Task { await model.previewTouchID(enable: false) } }
                            .help("Preview what turning off Touch ID for sudo changes")
                    }
                }
                .disabled(model.touchID.isLoading)
            }
        case .loading:
            Busy(text: "Preparing a preview…")
        case .failed(let message):
            Failure(message: message)
            Button("Close Preview") { model.dismissTouchIDPreview() }
        case .loaded(let preview):
            VStack(alignment: .leading, spacing: 6) {
                Text("Preview — nothing has changed yet:")
                    .foregroundStyle(.secondary)
                MonoBlock(text: preview.text)
            }
            let handoff = MaintenanceModel.Handoff.touchID(enable: preview.enable)
            if model.awaiting == handoff {
                Returning { await model.returnedFromTerminal() }
            } else {
                HStack {
                    Spacer()
                    Button("Cancel") { model.dismissTouchIDPreview() }
                    Button(preview.enable ? "Turn On in Terminal…" : "Turn Off in Terminal…") { model.open(handoff) }
                        .buttonStyle(.borderedProminent)
                        .help("Opens Terminal to finish, with your password")
                }
            }
        }
    }

    // MARK: - Updates

    private var updateSection: some View {
        Section {
            LabeledContent("Installed") {
                switch model.install {
                case .idle, .loading: ProgressView().controlSize(.small)
                case .failed: Text("Unknown").foregroundStyle(.secondary)
                case .loaded(let info):
                    Text((info.version ?? "Version unknown") + (info.method.map { " · \($0)" } ?? ""))
                }
            }
            if case .failed(let message) = model.install { Failure(message: message) }

            LabeledContent("Latest") {
                switch model.update {
                case .idle, .loading:
                    if model.install.value != nil { ProgressView().controlSize(.small) } else { Text("—") }
                case .failed:
                    Text("Couldn’t check").foregroundStyle(.secondary)
                case .loaded(.upToDate):
                    StatusText(text: "Up to date", symbol: "checkmark.circle.fill", color: .green)
                case .loaded(.notHomebrew), .loaded(.brewMissing):
                    Text("Can’t check").foregroundStyle(.secondary)
                case .loaded(.available(let update)):
                    StatusText(text: "\(update.available) available", symbol: "arrow.down.circle.fill", color: .accentColor)
                }
            }

            switch model.update {
            case .failed(let message):
                Failure(message: message)
            case .loaded(.notHomebrew(let method)):
                Text("The cleanup engine wasn’t installed with Homebrew\(method.map { " (“\($0)”)" } ?? ""), so dig can’t check for updates. Update it the way you installed it.")
                    .foregroundStyle(.secondary)
            case .loaded(.brewMissing):
                Text("Homebrew installed the cleanup engine, but dig can’t find the brew command.")
                    .foregroundStyle(.secondary)
            case .loaded(.available(let update)):
                if update.pinned {
                    Notice(kind: .warning, title: "Pinned in Homebrew",
                           message: "brew won’t upgrade it until you unpin it.")
                }
                if model.awaiting == .update {
                    Returning { await model.returnedFromTerminal() }
                } else {
                    HStack {
                        Spacer()
                        Button("Update in Terminal…") { model.open(.update) }
                            .buttonStyle(.borderedProminent)
                            .help("Opens Terminal to run the Homebrew upgrade")
                    }
                }
            default:
                EmptyView()
            }
        } header: {
            Text("Cleanup Engine")
        } footer: {
            Text("dig is tested with versions \(MoleCompatibility.testedSeries.map { $0 + ".x" }.joined(separator: ", ")). A newer version can change how things behave, so an update may also need a dig update.")
        }
    }

    // MARK: - Slim

    private var slimSection: some View {
        Section {
            switch model.slim {
            case .idle:
                LabeledContent("Apps with Intel code") {
                    Button("Check Apps") { model.checkSlim() }
                        .help("Checks without changing anything")
                }
            case .loading:
                LabeledContent("Apps with Intel code") {
                    HStack {
                        ProgressView().controlSize(.small)
                        Button("Stop") { model.stopSlimCheck() }
                    }
                }
            case .failed(let message):
                Failure(message: message)
                Button("Try Again") { model.checkSlim() }
            case .loaded(let report):
                slimResult(report)
            }
        } header: {
            Text("Slim Apps")
        } footer: {
            Text("Removes the Intel code from universal apps, which Apple silicon never runs. dig slims a copy, checks its signature and Gatekeeper approval, then moves the original to the Trash. App updates bring the Intel code back.")
        }
    }

    @ViewBuilder
    private func slimResult(_ report: MoleMaintenance.SlimReport) -> some View {
        if report.nothingToSlim {
            LabeledContent("Apps with Intel code") {
                StatusText(text: "None", symbol: "checkmark.circle.fill", color: .green)
            }
        } else if report.rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("The report, as written:").foregroundStyle(.secondary)
                MonoBlock(text: report.raw)
            }
        } else {
            ForEach(Array(report.rows.enumerated()), id: \.offset) { _, row in
                LabeledContent(row.name) {
                    Text(row.size).monospacedDigit()
                }
            }
            if let summary = report.summary {
                LabeledContent("Total", value: summary)
                    .fontWeight(.semibold)
            }
        }

        if model.awaiting == .slim {
            Returning { await model.returnedFromTerminal() }
        } else {
            HStack {
                if !report.nothingToSlim {
                    Text("You choose which apps to slim in Terminal.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Again") { model.checkSlim() }
                if !report.nothingToSlim {
                    Button("Slim in Terminal…") { model.open(.slim) }
                        .buttonStyle(.borderedProminent)
                        .help("Opens Terminal, where you choose the apps")
                }
            }
        }
    }

    // MARK: - Remove

    private var removeSection: some View {
        Section {
            switch model.removePreview {
            case .idle, .loading:
                Busy(text: "Checking what would be removed…")
            case .failed(let message):
                Failure(message: message)
            case .loaded(let text):
                DisclosureGroup("What Would Be Removed") {
                    MonoBlock(text: text)
                }
            }
            if model.awaiting == .remove {
                Returning { await model.returnedFromTerminal() }
            } else {
                LabeledContent("Remove the cleanup engine and its caches") {
                    Button("Remove…", role: .destructive) { confirmingRemove = true }
                        .help("Asks first, then opens Terminal")
                }
            }
        } header: {
            Text("Remove Cleanup Engine")
        } footer: {
            Text("dig can’t work without it.")
        }
    }
}

// MARK: - Pieces

private struct StatusText: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Busy: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

private struct Failure: View {
    let message: String

    var body: some View {
        Label {
            Text(message).foregroundStyle(.secondary).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

private struct MonoBlock: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.background, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }
}

/// Shown while a command runs in Terminal.
private struct Returning: View {
    let done: () async -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal").foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Running in Terminal. Come back here when it finishes.")
            Spacer(minLength: 8)
            Button("Done") { Task { await done() } }
                .buttonStyle(.borderedProminent)
                .accessibilityHint("Checks again what the Terminal command changed")
        }
    }
}
