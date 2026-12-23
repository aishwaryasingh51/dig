import SwiftUI
import DigKit

/// Installed applications, with the uninstaller behind a mandatory review.
struct AppsView: View {
    let client: MoleClient
    @State private var model: AppsModel
    @State private var selection: AppInventoryItem.ID?
    @State private var sortOrder = [KeyPathComparator(\AppInventoryItem.approximateBytes, order: .reverse)]

    init(model: AppsModel, client: MoleClient) {
        self.client = client
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            switch model.phase {
            case .idle, .loading:
                LoadingState(title: "Finding Apps")
            case .failed(let message):
                FailureState(title: "Can’t List Your Apps", message: message) { Task { await model.load() } }
            case .ready:
                if model.filtered.isEmpty, !model.search.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                } else {
                    table
                }
            }
        }
        .navigationTitle("Apps")
        .navigationSubtitle(model.phase == .ready ? "\(model.apps.count) apps · \(ByteString.format(model.totalBytes))" : "")
        .searchable(text: Binding(get: { model.search }, set: { model.search = $0 }), placement: .toolbar, prompt: "Search Apps")
        .toolbar {
            ToolbarItem {
                Button { Task { await model.load() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("List installed apps again (⌘R)")
                .disabled(model.phase == .loading)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                Button("Uninstall…") { if let app = selectedApp { uninstall(app) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedApp == nil)
                    .help(selectedApp.map { "Review what removing \($0.name) would delete" } ?? "Select an app to uninstall")
            }
        }
        .focusedSceneValue(\.sectionActions, [
            SectionAction(title: selectedApp.map { "Uninstall “\($0.name)”…" } ?? "Uninstall…",
                          kind: .remove, isEnabled: selectedApp != nil) {
                if let app = selectedApp { uninstall(app) }
            },
            SectionAction(title: "Refresh", kind: .refresh, isEnabled: model.phase != .loading) {
                Task { await model.load() }
            },
        ])
        .task { if model.phase == .idle { await model.load() } }
        .sheet(isPresented: showingRemoval) {
            RemovalSheet(model: model)
        }
    }

    private var selectedApp: AppInventoryItem? {
        model.apps.first { $0.id == selection }
    }

    private func uninstall(_ app: AppInventoryItem) {
        Task { await model.preview(app) }
    }

    private var showingRemoval: Binding<Bool> {
        Binding(
            get: { model.removal != .none },
            set: { if !$0 { model.cancelRemoval() } }
        )
    }

    private var table: some View {
        Table(model.filtered.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { app in
                HStack(spacing: 8) {
                    Group {
                        if let icon = model.icon(for: app) {
                            Image(nsImage: icon).resizable()
                        } else {
                            Image(systemName: "app.dashed").resizable().foregroundStyle(.tertiary)
                        }
                    }
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                    Text(app.name)
                        .lineLimit(1)
                }
            }
            .width(min: 180, ideal: 260)
            // The inventory reports only "Homebrew" or a generic "App".
            TableColumn("Source", value: \.source) { app in
                Text(app.isHomebrew ? "Homebrew" : "Other")
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 120, max: 180)
            TableColumn("Size", value: \.approximateBytes) { app in
                // Formatted like every other size in dig ("4.25 GB", not the
                // CLI's "4.25GB"); the value is the CLI's own.
                Text(app.approximateBytes > 0 ? ByteString.format(app.approximateBytes) : app.size)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 84, max: 110)
            // Last and flexible, as in Finder: it takes the spare width and
            // truncates in the middle, so Size never scrolls out of view.
            TableColumn("Location", value: \.path) { app in
                Text(app.path.abbreviatingHome)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(app.path)
            }
            .width(min: 120)
        }
        .contextMenu(forSelectionType: AppInventoryItem.ID.self) { ids in
            if let id = ids.first, let app = model.apps.first(where: { $0.id == id }) {
                Button("Uninstall “\(app.name)”…") { uninstall(app) }
                Divider()
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: app.path)])
                }
                .disabled(app.path.isEmpty)
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(app.path, forType: .string)
                }
                .disabled(app.path.isEmpty)
            }
        } primaryAction: { ids in
            if let id = ids.first, let app = model.apps.first(where: { $0.id == id }), !app.path.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: app.path)])
            }
        }
    }
}

/// The uninstall flow. The plan is not skippable: an app's leftovers are
/// scattered well outside its bundle, and this is the only place the person
/// sees what those are before agreeing.
private struct RemovalSheet: View {
    @Bindable var model: AppsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.removal {
            case .planning:
                header(name: model.selected?.name ?? "App", path: model.selected?.path)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finding everything that belongs to this app…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
                buttons { Button("Cancel") { model.cancelRemoval() }.keyboardShortcut(.cancelAction) }

            case .review(let plan):
                review(plan)

            case .removing(let plan):
                header(name: plan.appName, path: plan.appPath)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(plan.mode == .permanent ? "Deleting…"
                         : plan.removedByHomebrew ? "Uninstalling…" : "Moving to the Trash…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)

            case .done(let plan, let outcome):
                done(plan, outcome)

            case .failed(let message):
                title("Can’t Uninstall")
                Text(message)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                buttons {
                    Button("OK") { model.cancelRemoval() }
                        .keyboardShortcut(.defaultAction)
                }

            case .none:
                EmptyView()
            }
        }
        .padding(20)
        .frame(width: 600)
    }

    // MARK: - Review

    @ViewBuilder
    private func review(_ plan: AppUninstaller.Plan) -> some View {
        header(name: plan.appName, path: plan.appPath)

        if let vendor = plan.officialUninstaller {
            Text("\(plan.appName) has to be removed with \(vendor)’s own uninstaller. dig leaves it alone so that uninstaller can clean up properly.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            buttons { Button("OK") { model.cancelRemoval() }.keyboardShortcut(.defaultAction) }
        } else if !plan.canUninstall {
            Text(plan.cannotRemoveSafely
                 ? "\(plan.appName) can’t be removed safely from where it’s installed. Move it to the Trash in Finder instead; its settings and data are left untouched."
                 : "Nothing was found to remove.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            buttons { Button("OK") { model.cancelRemoval() }.keyboardShortcut(.defaultAction) }
        } else {
            List {
                Section("Removed") {
                    PathRow(path: plan.appPath, bytes: plan.appBytes)
                    ForEach(plan.leftovers) { PathRow(path: $0.path, bytes: $0.bytes) }
                }
                if !plan.personalData.isEmpty {
                    Section {
                        ForEach(plan.personalData) { item in
                            Toggle(isOn: Binding(
                                get: { model.chosenData.contains(item.path) },
                                set: { on in
                                    if on { model.chosenData.insert(item.path) } else { model.chosenData.remove(item.path) }
                                }
                            )) {
                                PathRow(path: item.path, bytes: item.bytes)
                            }
                            .toggleStyle(.checkbox)
                        }
                    } header: {
                        Text("Personal Data")
                    } footer: {
                        Text("Settings and documents the app saved. Kept unless you tick them.")
                    }
                }
                if !plan.systemKept.isEmpty {
                    Section {
                        ForEach(plan.systemKept, id: \.self) { PathRow(path: $0, bytes: 0) }
                    } header: {
                        Text("Kept")
                    } footer: {
                        Text("System-level files are never removed.")
                    }
                }
            }
            .listStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
            .contentMargins(.bottom, 8, for: .scrollContent)
            .frame(minHeight: 180, idealHeight: 280, maxHeight: 340)
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))

            ForEach(plan.notes, id: \.self) { note in
                Label(note, systemImage: "info.circle").font(.callout)
            }
            if plan.isRunning {
                Label("\(plan.appName) is open. It will be quit first.", systemImage: "exclamationmark.circle")
                    .font(.callout)
            }

            Toggle(plan.removedByHomebrew
                   ? "Delete its other files permanently too"
                   : "Delete permanently instead of moving to the Trash",
                   isOn: $model.permanentDelete)
                .toggleStyle(.checkbox)

            Label {
                Text(model.permanentDelete
                     ? "These will be deleted outright. They can’t be put back."
                     : plan.removedByHomebrew
                     ? "Homebrew deletes the app itself, so it can’t be put back. Its other files move to the Trash, so you can put them back until you empty it."
                     : "These move to the Trash, so you can put them back until you empty it.")
            } icon: {
                let warns = model.permanentDelete || plan.removedByHomebrew
                Image(systemName: warns ? "exclamationmark.triangle.fill" : "trash")
                    .foregroundStyle(warns ? .red : .secondary)
            }
            .font(.callout)

            if plan.needsAdmin {
                Text("Removing this app needs administrator access.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                AdminPasswordField(password: $model.adminPassword) { model.confirmRemoval() }
            }

            buttons {
                Text(ByteString.format(plan.totalBytes(removingData: model.chosenData)))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("Cancel") { model.cancelRemoval() }
                    .keyboardShortcut(.cancelAction)
                Button(model.permanentDelete ? "Delete Permanently"
                       : plan.removedByHomebrew ? "Uninstall" : "Move to Trash", role: .destructive) {
                    model.confirmRemoval()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canConfirm)
            }
        }
    }

    // MARK: - Done

    @ViewBuilder
    private func done(_ plan: AppUninstaller.Plan, _ outcome: AppUninstaller.Outcome) -> some View {
        title(outcome.succeeded ? "Uninstalled \(plan.appName)" : "Couldn’t Uninstall \(plan.appName)")
        if outcome.succeeded {
            Text(plan.mode == .permanent
                 ? "\(ByteString.format(outcome.bytes)) deleted."
                 : plan.removedByHomebrew
                 ? "\(ByteString.format(outcome.bytes)) removed. The app was deleted and can’t be put back. Its other files are in the Trash; empty it to free their space."
                 : "\(ByteString.format(outcome.bytes)) moved to the Trash. Empty the Trash to free the space.")
                .foregroundStyle(.secondary)
        }
        ForEach(outcome.failures, id: \.app) { failure in
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.reason.isEmpty ? "It couldn’t be removed." : failure.reason.prefix(1).uppercased() + failure.reason.dropFirst() + ".")
                    if !failure.suggestion.isEmpty {
                        Text(failure.suggestion).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
        if !outcome.stillRunning.isEmpty {
            Label("It was still running. Its files are gone; quit it to finish.", systemImage: "exclamationmark.circle")
        }
        if !outcome.extensionsRemaining.isEmpty || !outcome.backgroundItems.isEmpty {
            Label {
                Text("A system extension or background item may remain. Turn it off in System Settings › General › Login Items & Extensions.")
            } icon: {
                Image(systemName: "puzzlepiece.extension")
            }
        }
        buttons {
            if !outcome.extensionsRemaining.isEmpty || !outcome.backgroundItems.isEmpty {
                Button("Open Login Items…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Button("Done") { model.cancelRemoval() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: - Parts

    private func header(name: String, path: String?) -> some View {
        HStack(spacing: 12) {
            Group {
                if let path, FileManager.default.fileExists(atPath: path) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
                } else {
                    Image(systemName: "app.dashed").resizable().foregroundStyle(.tertiary)
                }
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
            title("Uninstall \(name)")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    /// Sheet buttons sit at the trailing edge, default button last.
    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack {
            Spacer()
            content()
        }
        .padding(.top, 4)
    }
}

/// A file or folder: its name, where it is, and its size.
private struct PathRow: View {
    let path: String
    let bytes: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text((path as NSString).lastPathComponent).lineLimit(1)
                Text((path as NSString).deletingLastPathComponent.abbreviatingHome)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if bytes > 0 {
                Text(ByteString.format(bytes))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .help(path)
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
            }
        }
    }
}
