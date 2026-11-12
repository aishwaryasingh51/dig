import SwiftUI
import DigKit

/// Installed applications, with Mole's uninstaller behind a mandatory preview.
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
                    .help(selectedApp.map { "Preview what removing \($0.name) would delete" } ?? "Select an app to uninstall")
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
            // Mole reports only "Homebrew" or a generic "App".
            TableColumn("Source", value: \.source) { app in
                Text(app.isHomebrew ? "Homebrew" : "Other")
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 120, max: 180)
            TableColumn("Size", value: \.approximateBytes) { app in
                // Formatted like every other size in dig ("4.25 GB", not
                // Mole's "4.25GB"); the value is Mole's own.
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
            }
        } primaryAction: { ids in
            if let id = ids.first, let app = model.apps.first(where: { $0.id == id }), !app.path.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: app.path)])
            }
        }
    }
}

/// The uninstall flow. A preview is not skippable: Mole removes leftovers
/// scattered well outside the bundle, and this is the only place the person
/// sees what those are before agreeing.
private struct RemovalSheet: View {
    let model: AppsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.removal {
            case .previewing:
                title("Uninstall \(model.selected?.name ?? "App")")
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Asking Mole what it would remove…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                buttons { Button("Cancel") { model.cancelRemoval() }.keyboardShortcut(.cancelAction) }

            case .preview(let output):
                title("Uninstall \(model.selected?.name ?? "App")")
                Text("Mole would remove these files. Nothing has changed yet.")
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(output.isEmpty ? "Mole reported nothing to remove." : output)
                        .font(.callout.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(height: 240)
                .background(.background, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Delete permanently instead of moving to the Trash", isOn: Binding(
                        get: { model.permanentDelete }, set: { model.permanentDelete = $0 }
                    ))
                    if model.preview.contains("Personal data kept") {
                        Toggle("Also remove the personal data listed as kept", isOn: Binding(
                            get: { model.includePersonalData }, set: { model.includePersonalData = $0 }
                        ))
                        .help("You can still keep any of it at Mole’s prompt in Terminal.")
                    }
                }
                .toggleStyle(.checkbox)

                Label {
                    Text(model.permanentDelete
                         ? "Mole will delete these outright. They can’t be put back."
                         : "Mole moves the app and these files to the Trash, so you can put them back until you empty it.")
                } icon: {
                    Image(systemName: model.permanentDelete ? "exclamationmark.triangle.fill" : "trash")
                        .foregroundStyle(model.permanentDelete ? .red : .secondary)
                }
                .font(.callout)

                Text("Mole only accepts the final confirmation in Terminal. dig opens Terminal running:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let line = model.handoffLine {
                    Text(line)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }

                buttons {
                    Button("Cancel") { model.cancelRemoval() }
                        .keyboardShortcut(.cancelAction)
                    Button("Continue in Terminal…") { model.confirmRemoval() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }

            case .handedOff(let name):
                title("Finish in Terminal")
                Text("Terminal is showing Mole’s confirmation for \(name). Press Return there to remove it, or Escape to cancel. When you’re done, come back and dig refreshes the list.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                buttons {
                    Button("Done") { Task { await model.returnedFromTerminal() } }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }

            case .failed(let message):
                title("Can’t Uninstall")
                Text(message)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                buttons {
                    Button("OK") { model.cancelRemoval() }
                        .keyboardShortcut(.defaultAction)
                }

            case .none:
                EmptyView()
            }
        }
        .padding(20)
        .frame(width: 560)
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
