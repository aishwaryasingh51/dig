import SwiftUI
import DigKit

/// Shared screen for Purge and Installers: a sortable table of what Mole
/// found, nothing ticked until the person ticks it, removal to the Trash.
struct SweepView: View {
    @State private var model: SweepModel
    @State private var confirming = false
    @State private var editingFolders = false
    @State private var selection: Set<ScanCandidate.ID> = []
    @State private var sortOrder = [KeyPathComparator(\ScanCandidate.bytes, order: .reverse)]

    init(model: SweepModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                Intro(kind: model.kind, locations: model.locations) { Task { await model.scan() } }
            case .scanning:
                LoadingState(title: "Scanning", detail: "Looking through your folders. Nothing is removed yet.")
            case .removing:
                LoadingState(title: "Moving to the Trash")
            case .failed(let message):
                FailureState(title: "Scan Didn’t Finish", message: message) { Task { await model.scan() } }
            case .ready, .done:
                if model.candidates.isEmpty {
                    ContentUnavailableView {
                        Label(model.kind.emptyMessage, systemImage: "checkmark.circle")
                    } description: {
                        if model.hiddenEmptyCount > 0 {
                            Text("\(model.hiddenEmptyCount) empty \(model.hiddenEmptyCount == 1 ? "folder is" : "folders are") hidden. Turn on Include Empty to list them.")
                        }
                    } actions: {
                        Button("Scan Again") { Task { await model.scan() } }
                    }
                } else {
                    table
                }
            }
        }
        .navigationTitle(model.kind.title)
        .navigationSubtitle(subtitle)
        .task { await model.loadLocations() }
        .toolbar { toolbar }
        .focusedSceneValue(\.sectionActions, actions)
        .sheet(isPresented: $editingFolders) {
            PurgeFoldersSheet(model: model)
        }
        .alert(isPresented: doneAlert) { doneAlertContent }
        .confirmationDialog(
            "Move \(model.selectedCandidates.count) \(model.selectedCandidates.count == 1 ? "item" : "items") (\(ByteString.format(model.selectedBytes))) to the Trash?",
            isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) { model.removeSelected() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You can put them back from the Trash until you empty it. If the Trash isn’t available, nothing is deleted.")
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .ready, .done:
            guard !model.candidates.isEmpty else { return "" }
            var text = "\(model.selectedCandidates.count) of \(model.candidates.count) selected · \(ByteString.format(model.selectedBytes)) of \(ByteString.format(model.totalBytes))"
            if model.hiddenEmptyCount > 0 { text += " · \(model.hiddenEmptyCount) empty hidden" }
            return text
        default:
            return ""
        }
    }

    private var isBusy: Bool { model.phase == .scanning || model.phase == .removing }

    // MARK: - Toolbar

    /// The toolbar's commands, for the Actions menu.
    private var actions: [SectionAction] {
        var list = [
            SectionAction(title: "Move to Trash…", kind: .remove, isEnabled: model.canRemove) { confirming = true },
            SectionAction(title: "Scan Again", kind: .refresh, isEnabled: !isBusy) { Task { await model.scan() } },
            SectionAction(title: "Select All Items", isEnabled: !model.candidates.isEmpty && !isBusy) { model.selectAll() },
            SectionAction(title: "Deselect All Items", isEnabled: !model.selected.isEmpty && !isBusy) { model.selectNone() },
        ]
        if model.kind == .artifacts {
            list.append(SectionAction(title: model.includeEmpty ? "Hide Empty Folders" : "Include Empty Folders",
                                      isEnabled: !isBusy) { model.includeEmpty.toggle() })
            list.append(SectionAction(title: "Search Folders…", isEnabled: !isBusy) { editingFolders = true })
        }
        return list
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { Task { await model.scan() } } label: {
                Label("Scan Again", systemImage: "arrow.clockwise")
            }
            .help("Look again (⌘R)")
            .disabled(isBusy)

            Menu {
                Button("Select All") { model.selectAll() }
                    .disabled(model.candidates.isEmpty)
                Button("Deselect All") { model.selectNone() }
                    .disabled(model.selected.isEmpty)
            } label: {
                Label("Selection", systemImage: "checklist")
            }
            .help("Tick or untick everything")
            .disabled(model.candidates.isEmpty || isBusy)
        }

        if model.kind == .artifacts {
            ToolbarItemGroup {
                Toggle(isOn: Binding(get: { model.includeEmpty }, set: { model.includeEmpty = $0 })) {
                    Label("Include Empty", systemImage: "circle.dashed")
                }
                .help("Also list zero-size build folders")
                .disabled(isBusy)

                Button { editingFolders = true } label: {
                    Label("Search Folders…", systemImage: "folder.badge.gearshape")
                }
                .help("Choose which folders are searched for projects")
                .disabled(isBusy)
            }
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .primaryAction) {
            Button("Move to Trash…") { confirming = true }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canRemove)
                .help("Move the ticked items to the Trash")
        }
    }

    // MARK: - Done

    private var doneAlert: Binding<Bool> {
        Binding(
            get: { if case .done = model.phase { true } else { false } },
            set: { if !$0 { model.acknowledge() } }
        )
    }

    private var doneAlertContent: Alert {
        guard case .done(let trashed, let bytes, let failed, let refused) = model.phase else {
            return Alert(title: Text(""))
        }

        let title: String
        if failed > 0 {
            title = "Some Items Weren’t Moved"
        } else if !refused.isEmpty {
            let allInterrupted = refused.allSatisfy(\.wasInterrupted)
            if trashed > 0 {
                title = "Some Items Were Skipped"
            } else if allInterrupted {
                title = refused.count == 1 ? "Item Not Removed" : "Items Not Removed"
            } else {
                title = refused.count == 1 ? "Item Skipped for Safety" : "Items Skipped for Safety"
            }
        } else {
            title = "Moved to the Trash"
        }

        var sentences: [String] = []
        if trashed > 0 {
            sentences.append("Moved \(trashed) \(trashed == 1 ? "item" : "items") to the Trash, freeing \(ByteString.format(bytes)).")
        } else {
            sentences.append("Nothing was moved to the Trash.")
        }

        if failed > 0 {
            sentences.append("\(failed) couldn’t be moved and \(failed == 1 ? "is" : "are") still selected.")
        }

        if !refused.isEmpty {
            let interrupted = refused.filter(\.wasInterrupted).count
            let protected = refused.count - interrupted
            if interrupted > 0 {
                sentences.append("\(interrupted) \(interrupted == 1 ? "item was" : "items were") stopped before \(interrupted == 1 ? "it was" : "they were") removed.")
            }
            if protected > 0 {
                sentences.append("\(protected) \(protected == 1 ? "item" : "items") skipped for safety.")
            }
        } else if failed == 0 && trashed > 0 {
            sentences.append("You can put them back until you empty the Trash.")
        }

        var message = sentences.joined(separator: " ")
        if !refused.isEmpty {
            let limit = 5
            let shown = refused.prefix(limit).map { "• \($0.name): \($0.reason)" }
            let extra = refused.count - shown.count
            message += "\n\n" + shown.joined(separator: "\n")
            if extra > 0 {
                message += "\n• and \(extra) more."
            }
        }

        return Alert(
            title: Text(title),
            message: Text(message),
            dismissButton: .default(Text("OK")) { model.acknowledge() }
        )
    }

    // MARK: - Table

    private var sorted: [ScanCandidate] {
        model.candidates.sorted(using: sortOrder)
    }

    private var table: some View {
        Table(sorted, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { candidate in
                Toggle(isOn: Binding(get: { model.isSelected(candidate) }, set: { _ in model.toggle(candidate) })) {
                    Text(candidate.name)
                        .lineLimit(1)
                }
                .toggleStyle(.checkbox)
                .accessibilityLabel(candidate.name)
                .accessibilityValue(model.isSelected(candidate) ? "selected" : "not selected")
            }
            .width(min: 140, ideal: 200)
            // The project a build folder belongs to, or the folder an
            // installer sits in — more telling than a kind every row shares.
            TableColumn(model.kind == .artifacts ? "Project" : "Folder", value: \.container) { candidate in
                Text(candidate.container)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 150, max: 240)
            TableColumn("Modified", value: \.modified) { candidate in
                Text(candidate.modified, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    .foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 110, max: 140)
            TableColumn("Size", value: \.bytes) { candidate in
                Text(ByteString.format(candidate.bytes))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 84, max: 110)
            // Last and flexible, as in Finder: it takes the spare width and
            // truncates in the middle, so Size never scrolls out of view.
            TableColumn("Location", value: \.path) { candidate in
                Text(candidate.path.abbreviatingHome)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(candidate.path)
            }
            .width(min: 120)
        }
        .contextMenu(forSelectionType: ScanCandidate.ID.self) { ids in
            let chosen = model.candidates.filter { ids.contains($0.id) }
            if !chosen.isEmpty {
                Button(chosen.allSatisfy(model.isSelected) ? "Deselect" : "Select") { toggle(chosen) }
                Divider()
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(chosen.map(\.url))
                }
                Button(chosen.count == 1 ? "Copy Path" : "Copy Paths") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(chosen.map(\.path).joined(separator: "\n"), forType: .string)
                }
            }
        } primaryAction: { ids in
            NSWorkspace.shared.activateFileViewerSelecting(model.candidates.filter { ids.contains($0.id) }.map(\.url))
        }
        .onKeyPress(.space) {
            let chosen = model.candidates.filter { selection.contains($0.id) }
            guard !chosen.isEmpty else { return .ignored }
            toggle(chosen)
            return .handled
        }
    }

    /// Ticks them all if any is unticked, otherwise unticks them all.
    private func toggle(_ candidates: [ScanCandidate]) {
        let tick = !candidates.allSatisfy(model.isSelected)
        for candidate in candidates where model.isSelected(candidate) != tick {
            model.toggle(candidate)
        }
    }
}

// MARK: - Intro

private struct Intro: View {
    let kind: SweepModel.Kind
    let locations: [String]
    let scan: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(kind == .artifacts ? "Clear Out Build Artifacts" : "Clear Out Old Installers",
                  systemImage: kind == .artifacts ? "shippingbox" : "arrow.down.app")
        } description: {
            Text(kind.explanation + " Nothing is ticked until you choose it, and everything goes to the Trash.")
            if !locations.isEmpty {
                Text((kind == .artifacts ? "Searches your project folders: " : "Looks in: ")
                     + locations.joined(separator: ", "))
                    .font(.callout)
            }
        } actions: {
            Button("Scan", action: scan)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Search folders

/// `mo purge --paths`: the folders Mole searches for projects. Saved through
/// Mole's own `write_purge_config`, so the file stays one Mole's editor reads.
private struct PurgeFoldersSheet: View {
    let model: SweepModel
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [String] = []
    @State private var selected: String?
    @State private var loaded = false
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Purge Search Folders")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("dig looks inside these folders for projects and their build folders. With none chosen, it uses the defaults.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = model.folderError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }

            VStack(spacing: 0) {
                List(selection: $selected) {
                    if folders.isEmpty {
                        Section("Defaults") {
                            ForEach(model.folderConfig?.defaults ?? [], id: \.self) { folder in
                                Text(folder)
                                    .foregroundStyle(.secondary)
                                    .selectionDisabled()
                            }
                        }
                    } else {
                        ForEach(folders, id: \.self) { folder in
                            Label(folder, systemImage: "folder")
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .listStyle(.bordered)
                .alternatingRowBackgrounds()
                // Apple's square buttons: directly beneath the list they edit.
                HStack(spacing: 0) {
                    Button { addFolders() } label: {
                        Image(systemName: "plus").frame(width: 24, height: 20)
                    }
                    .accessibilityLabel("Add Folder")
                    Divider().frame(height: 16)
                    Button {
                        if let selected { folders.removeAll { $0 == selected } }
                        selected = nil
                    } label: {
                        Image(systemName: "minus").frame(width: 24, height: 20)
                    }
                    .accessibilityLabel("Remove Folder")
                    .disabled(selected == nil || folders.isEmpty)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 2)
            }
            .frame(height: 240)

            HStack {
                Button("Use Defaults") { folders = []; selected = nil }
                    .disabled(folders.isEmpty)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    saving = true
                    Task {
                        if await model.saveFolders(folders) { dismiss() }
                        saving = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!loaded || saving || folders == (model.folderConfig?.folders ?? []))
            }
        }
        .padding(20)
        .frame(width: 520)
        .task {
            await model.loadFolders()
            folders = model.folderConfig?.folders ?? []
            loaded = true
        }
    }

    private func addFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let home = NSHomeDirectory()
        for url in panel.urls {
            var path = url.path(percentEncoded: false)
            if path.count > 1, path.hasSuffix("/") { path.removeLast() }
            if path == home || path.hasPrefix(home + "/") { path = "~" + path.dropFirst(home.count) }
            if !folders.contains(path) { folders.append(path) }
        }
    }
}
