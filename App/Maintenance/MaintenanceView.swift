import SwiftUI
import DigKit

/// Housekeeping, one section per job, all done in dig.
struct MaintenanceView: View {
    @State private var model: MaintenanceModel
    /// Touch ID change waiting for administrator access: true to turn it on.
    @State private var touchIDRequest: Bool?
    @State private var confirmingSlim = false

    init(model: MaintenanceModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        Form {
            touchIDSection
            updateSection
            slimSection
        }
        .formStyle(.grouped)
        .navigationTitle("Maintenance")
        .toolbar {
            ToolbarItem {
                Button { Task { await model.refresh() } } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .help("Check Touch ID and updates again (⌘R)")
                .disabled(model.isRefreshing)
            }
        }
        .focusedSceneValue(\.sectionActions, [
            SectionAction(title: "Check Again", kind: .refresh, isEnabled: !model.isRefreshing) {
                Task { await model.refresh() }
            },
            SectionAction(title: "Check Apps for Intel Code", isEnabled: !model.isCheckingSlim && model.working == nil) { model.checkSlim() },
        ])
        .task { await model.loadIfNeeded() }
        .sheet(isPresented: Binding(get: { touchIDRequest != nil }, set: { if !$0 { touchIDRequest = nil } })) {
            let enable = touchIDRequest ?? true
            AdminAccessSheet(
                title: enable ? "Turn On Touch ID for sudo" : "Turn Off Touch ID for sudo",
                message: "This changes the system’s sudo settings, so it needs administrator access.",
                actionTitle: enable ? "Turn On" : "Turn Off",
                onCancel: { touchIDRequest = nil },
                onConfirm: { password in
                    touchIDRequest = nil
                    model.setTouchID(enable: enable, password: password)
                }
            )
        }
        .confirmationDialog(
            slimDialogTitle,
            isPresented: $confirmingSlim,
            titleVisibility: .visible
        ) {
            Button("Slim") { model.slimSelected() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Each app is slimmed on a copy, checked, then swapped in. The originals move to the Trash. App updates bring the Intel code back.")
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
                    case .unknown:
                        HStack {
                            Text("Couldn’t read the Touch ID setting").foregroundStyle(.secondary)
                            Button("Check Again") { Task { await model.loadTouchID() } }
                        }
                    }
                }
            }
            if case .failed(let message) = model.touchID {
                Failure(message: message)
            }
            if model.working == .touchID {
                Busy(text: "Changing sudo settings…")
            } else {
                let state = model.touchID.value?.state
                LabeledContent("Change") {
                    HStack {
                        if state != .enabled {
                            Button("Turn On…") { touchIDRequest = true }
                        }
                        if state != .notEnabled {
                            Button("Turn Off…") { touchIDRequest = false }
                        }
                    }
                    .disabled(model.touchID.isLoading || !model.canChange)
                }
            }
            if let notice = model.notice(for: .touchID) { NoticeRow(notice: notice) }
        } header: {
            Text("Touch ID for sudo")
        } footer: {
            Text("Lets administrator prompts accept your fingerprint instead of your password.")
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
                Text("The cleanup engine wasn’t installed with Homebrew\(method.map { " (“\($0)”)" } ?? ""), so dig can’t update it.")
                    .foregroundStyle(.secondary)
            case .loaded(.brewMissing):
                Text("Homebrew installed the cleanup engine, but dig can’t find the brew command.")
                    .foregroundStyle(.secondary)
            case .loaded(.available(let update)):
                if update.pinned {
                    Notice(kind: .warning, title: "Pinned in Homebrew",
                           message: "Homebrew won’t upgrade it until it’s unpinned.")
                }
                if model.working == .updating {
                    Busy(text: "Updating… This can take a minute.")
                } else {
                    HStack {
                        Spacer()
                        Button("Update") { model.installUpdate() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canChange || update.pinned)
                    }
                }
            default:
                EmptyView()
            }
            if let notice = model.notice(for: .updating) { NoticeRow(notice: notice) }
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
                        .help("Looks without changing anything")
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
            case .loaded(let apps):
                slimList(apps)
            }
            if let notice = model.notice(for: .slimming) { NoticeRow(notice: notice) }
        } header: {
            Text("Slim Apps")
        } footer: {
            Text("Removes the Intel code from universal apps, which Apple silicon never runs.")
        }
    }

    @ViewBuilder
    private func slimList(_ apps: [MoleMaintenance.SlimCandidate]) -> some View {
        if apps.isEmpty {
            LabeledContent("Apps with Intel code") {
                StatusText(text: "None", symbol: "checkmark.circle.fill", color: .green)
            }
        } else {
            ForEach(apps) { app in
                Toggle(isOn: Binding(
                    get: { model.slimSelection.contains(app.path) },
                    set: { on in
                        if on { model.slimSelection.insert(app.path) } else { model.slimSelection.remove(app.path) }
                    }
                )) {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                            .resizable()
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name)
                            if app.isRunning {
                                Text("Open — quit it first").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(ByteString.format(app.bytes))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(model.working != nil)
            }
        }

        if model.working == .slimming {
            Busy(text: "Slimming… Each app is checked before it’s swapped in.")
        } else {
            HStack {
                if !apps.isEmpty {
                    Text("\(apps.count) apps · \(ByteString.format(apps.reduce(0) { $0 + $1.bytes })) of Intel code")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Again") { model.checkSlim() }
                if !apps.isEmpty {
                    Button("Slim…") { confirmingSlim = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.selectedSlimApps.isEmpty || !model.canChange)
                }
            }
        }
    }

    private var slimDialogTitle: String {
        let apps = model.selectedSlimApps
        let bytes = ByteString.format(apps.reduce(0) { $0 + $1.bytes })
        return apps.count == 1 ? "Slim “\(apps[0].name)”, \(bytes)?" : "Slim \(apps.count) apps, \(bytes)?"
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

private struct NoticeRow: View {
    let notice: MaintenanceModel.Notice

    var body: some View {
        Label {
            Text(notice.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: notice.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.failed ? .orange : .green)
        }
    }
}
