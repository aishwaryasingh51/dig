import SwiftUI
import DigKit

/// The Clean review: everything Mole would remove, as an outline of categories
/// and items, each with a checkbox. Unticking keeps an item.
struct CleanView: View {
    let client: MoleClient
    let openHistory: () -> Void
    @State private var model: CleanReviewModel
    @State private var expanded: Set<String> = []
    @State private var selection: Set<CleanRow.ID> = []
    @State private var showingWhitelist = false
    @State private var confirmingClean = false

    init(model: CleanReviewModel, client: MoleClient, openHistory: @escaping () -> Void) {
        self.client = client
        self.openHistory = openHistory
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                IdleState(
                    scan: { Task { await model.scan(externalVolume: nil) } },
                    scanExternal: { volume in Task { await model.scan(externalVolume: volume) } }
                )
            case .scanning:
                LoadingState(title: "Scanning", detail: "Listing what would be removed. Nothing is removed yet.")
            case .reviewing:
                review
            case .cleaning:
                CleaningLog(log: model.log)
            case .stopped:
                VStack(spacing: 0) {
                    if model.protectedListNeedsRepair { repairNotice }
                    ContentUnavailableView {
                        Label("Clean Stopped", systemImage: "stop.circle")
                    } description: {
                        Text(model.protectedListNeedsRepair
                             ? "Some items may have been removed before it stopped — History shows exactly which."
                             : "Some items may have been removed before it stopped — History shows exactly which. Your protected list is back to how it was.")
                    } actions: {
                        Button("Open History", action: openHistory)
                        Button("Done") { model.reset() }
                    }
                }
            case .finished(let result):
                VStack(spacing: 0) {
                    if model.protectedListNeedsRepair { repairNotice }
                    FinishedState(result: result, openHistory: openHistory) { model.reset() }
                }
            case .failed(let message):
                VStack(spacing: 0) {
                    if model.protectedListNeedsRepair { repairNotice }
                    FailureState(title: "Clean Didn’t Finish", message: message, retryTitle: "Scan Again") {
                        Task { await model.scan() }
                    }
                }
            }
        }
        .navigationTitle("Clean")
        .navigationSubtitle(subtitle)
        .searchable(
            text: Binding(get: { model.search }, set: { model.search = $0 }),
            placement: .toolbar,
            prompt: "Filter Items"
        )
        .toolbar { toolbar }
        .focusedSceneValue(\.sectionActions, actions)
        .sheet(isPresented: $showingWhitelist) {
            WhitelistView(mode: .clean, client: client)
        }
        .confirmationDialog(
            "Permanently delete \(model.selectedCount) \(model.selectedCount == 1 ? "item" : "items") (\(ByteString.format(model.selectedBytes)))?",
            isPresented: $confirmingClean,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) { model.clean() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(cleanConfirmationMessage)
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .reviewing:
            var parts = ["\(model.selectedCount) \(model.selectedCount == 1 ? "item" : "items") · \(ByteString.format(model.selectedBytes))"]
            if model.protectedCount > 0 { parts.append("\(model.protectedCount) kept") }
            if let volume = model.externalVolume { parts.append(volume.lastPathComponent) }
            return parts.joined(separator: " · ")
        case .cleaning: return "Cleaning…"
        default: return ""
        }
    }

    // MARK: - Toolbar

    /// The toolbar's commands, for the Actions menu.
    private var actions: [SectionAction] {
        let cleaning = model.phase == .cleaning
        let all = Set(model.list?.categories.map(\.id) ?? [])
        let allOpen = !expanded.isEmpty && expanded == all
        return [
            SectionAction(title: "Clean…", kind: .remove, isEnabled: model.canClean) { startClean() },
            cleaning
                ? SectionAction(title: "Stop Cleaning") { Task { await model.stop() } }
                : SectionAction(title: "Scan Again", kind: .refresh, isEnabled: model.phase != .scanning) {
                    Task { await model.scan() }
                },
            SectionAction(title: "Protected Paths…", isEnabled: !cleaning) { showingWhitelist = true },
            SectionAction(title: allOpen ? "Collapse All" : "Expand All",
                          isEnabled: model.phase == .reviewing && !all.isEmpty) {
                expanded = allOpen ? [] : all
            },
            SectionAction(title: model.showingKeptOnly ? "Show All Items" : "Show Only Kept Items",
                          isEnabled: model.phase == .reviewing && model.protectedCount > 0) {
                model.showingKeptOnly.toggle()
            },
        ]
    }

    private func startClean() {
        guard model.canClean else { return }
        if model.isPreviewStale {
            Task { await model.refreshStalePreview() }
        } else {
            confirmingClean = true
        }
    }

    /// Three groups, as Apple suggests: how the list is shown, what to do
    /// with it, then the one primary action.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                let all = Set(model.list?.categories.map(\.id) ?? [])
                expanded = expanded == all ? [] : all
            } label: {
                let allOpen = !expanded.isEmpty && expanded == Set(model.list?.categories.map(\.id) ?? [])
                Label(allOpen ? "Collapse All" : "Expand All",
                      systemImage: allOpen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .help("Show or hide every item")
            .disabled(model.phase != .reviewing)

            Toggle(isOn: Binding(get: { model.showingKeptOnly }, set: { model.showingKeptOnly = $0 })) {
                Label("Show Only Kept", systemImage: "line.3.horizontal.decrease")
            }
            .help("Show only the items that will be left alone")
            .disabled(model.phase != .reviewing || model.protectedCount == 0)
        }

        ToolbarSpacer(.fixed)

        ToolbarItemGroup {
            if model.phase == .cleaning {
                Button { Task { await model.stop() } } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Stop partway through")
            } else {
                Button { Task { await model.scan() } } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .help("Scan again for a fresh preview (⌘R)")
                .disabled(model.phase == .scanning)
            }

            Button { showingWhitelist = true } label: {
                Label("Protected Paths…", systemImage: "hand.raised")
            }
            .help("Choose caches that should never be deleted")
            .disabled(model.phase == .cleaning)
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .primaryAction) {
            Button("Clean…", action: startClean)
            .buttonStyle(.borderedProminent)
            .disabled(!model.canClean)
            .help("Permanently delete the ticked items")
        }
    }

    /// Mole deletes cache paths outright — `mo clean` never routes them through
    /// the Trash — so the dialog says so in plain words rather than implying
    /// the run can be undone.
    private var cleanConfirmationMessage: String {
        var lines = ["These are deleted outright. They don’t go to the Trash and can’t be restored; apps rebuild their caches as they need them."]
        if model.protectedCount > 0 {
            lines.append("The \(model.protectedCount) you unticked will be kept.")
        }
        let atRisk = model.unkeepableAtRisk
        if !atRisk.isEmpty {
            lines.append(UnkeepableText.confirmation(atRisk))
        }
        return lines.joined(separator: "\n\n")
    }

    // MARK: - Review

    private var repairNotice: some View {
        Notice(
            kind: .warning,
            title: CleanReviewModel.repairWarningTitle,
            message: CleanReviewModel.repairWarningMessage
        ) {
            Button("Try Repair Again") { model.tryRepair() }
        }
        .padding()
    }

    private var review: some View {
        VStack(spacing: 0) {
            // Clean stays locked after a failed put-back, so the way out stays here.
            if model.protectedListNeedsRepair { repairNotice }
            notices
            if model.isFiltering, model.displayedCategories.isEmpty {
                if model.showingKeptOnly && model.search.isEmpty {
                    ContentUnavailableView("Nothing Is Kept", systemImage: "checkmark.circle",
                                           description: Text("Every item will be cleaned."))
                } else {
                    ContentUnavailableView.search(text: model.search)
                }
            } else {
                table
            }
        }
    }

    @ViewBuilder
    private var notices: some View {
        let hasNotices = model.externalVolume != nil || model.notice != nil || !model.unkeepableAtRisk.isEmpty
        if hasNotices {
            VStack(spacing: 8) {
                if let volume = model.externalVolume {
                    Notice(kind: .info, title: "External drive \(volume.lastPathComponent)",
                           message: "Only Finder and macOS metadata files on the drive are listed.")
                }
                if let notice = model.notice {
                    Notice(kind: .info, title: notice)
                }
                if !model.unkeepableAtRisk.isEmpty {
                    UnkeepableNotice(items: model.unkeepableAtRisk)
                }
            }
            .padding(.horizontal, DigMetrics.pagePadding)
            .padding(.vertical, DigMetrics.spacing)
        }
    }

    private var table: some View {
        Table(of: CleanRow.self, selection: $selection) {
            TableColumn("Item") { row in
                switch row {
                case .category(let category):
                    CategoryCell(category: category, model: model)
                case .candidate(let candidate):
                    CandidateCell(candidate: candidate, model: model)
                }
            }
            TableColumn("Status") { row in
                if case .candidate(let candidate) = row {
                    StatusCell(candidate: candidate, model: model)
                }
            }
            .width(min: 90, ideal: 150, max: 240)
            TableColumn("Size") { row in
                Group {
                    switch row {
                    case .category(let category):
                        Text(ByteString.format(category.bytes))
                    case .candidate(let candidate):
                        // The CLI's own string, not dig's re-parse of it.
                        Text(candidate.sizeText ?? "—")
                    }
                }
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 84, max: 110)
            TableColumn("") { row in
                if case .candidate(let candidate) = row {
                    ExplanationButton(candidate: candidate)
                }
            }
            .width(24)
        } rows: {
            ForEach(model.displayedCategories) { category in
                DisclosureTableRow(.category(category), isExpanded: Binding(
                    // While filtering, matches are the point: show them.
                    get: { model.isFiltering || expanded.contains(category.id) },
                    set: { open in
                        if open { expanded.insert(category.id) } else { expanded.remove(category.id) }
                    }
                )) {
                    ForEach(category.candidates) { candidate in
                        TableRow(CleanRow.candidate(candidate))
                    }
                }
            }
        }
        .contextMenu(forSelectionType: CleanRow.ID.self) { ids in
            rowMenu(for: candidates(in: ids))
        }
        .onKeyPress(.space) {
            let chosen = candidates(in: selection)
            guard !chosen.isEmpty else { return .ignored }
            toggle(chosen)
            return .handled
        }
    }

    /// The items a set of row IDs names, expanding categories to their rows.
    private func candidates(in ids: Set<CleanRow.ID>) -> [CleanCandidate] {
        model.displayedCategories.flatMap { category in
            ids.contains(CleanRow.category(category).id)
                ? category.candidates
                : category.candidates.filter { ids.contains(CleanRow.candidate($0).id) }
        }
    }

    /// Ticks them all if any is unticked, otherwise unticks them all.
    private func toggle(_ candidates: [CleanCandidate]) {
        let tick = candidates.contains { !model.isSelected($0) }
        for candidate in candidates where model.isSelected(candidate) != tick {
            model.toggle(candidate)
        }
    }

    @ViewBuilder
    private func rowMenu(for candidates: [CleanCandidate]) -> some View {
        if !candidates.isEmpty {
            Button("Keep") {
                for candidate in candidates where model.isSelected(candidate) { model.toggle(candidate) }
            }
            .disabled(!candidates.contains { model.isSelected($0) && model.cannotKeepReason($0) == nil })
            Button("Clean") {
                for candidate in candidates where !model.isSelected(candidate) && !model.isKeptIndirectly(candidate) {
                    model.toggle(candidate)
                }
            }
            .disabled(!candidates.contains { !model.isSelected($0) && !model.isKeptIndirectly($0) })
            Divider()
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(candidates.map { URL(filePath: $0.path) })
            }
            Button(candidates.count == 1 ? "Copy Path" : "Copy Paths") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(candidates.map(\.path).joined(separator: "\n"), forType: .string)
            }
        }
    }
}

// MARK: - Rows

/// One row of the outline: a category, or one item inside it.
enum CleanRow: Identifiable, Hashable {
    case category(CleanList.Category)
    case candidate(CleanCandidate)

    var id: String {
        switch self {
        case .category(let category): "category:" + category.id
        case .candidate(let candidate): candidate.path
        }
    }
}

private struct CategoryCell: View {
    let category: CleanList.Category
    let model: CleanReviewModel

    /// One binding per row; setting it toggles only rows not already there,
    /// and rows kept by another row's untick stay as Mole will treat them.
    private var rowBindings: [Binding<Bool>] {
        category.candidates.map { candidate in
            Binding(
                get: { model.isSelected(candidate) },
                set: { want in
                    if want != model.isSelected(candidate) { model.toggle(candidate) }
                }
            )
        }
    }

    var body: some View {
        // `sources:` gives a real mixed state — drawn as a dash and read by
        // VoiceOver as "mixed" — when only some rows will be removed.
        Toggle(sources: rowBindings, isOn: \.self) {
            HStack(spacing: 6) {
                Text(category.name)
                    .fontWeight(.semibold)
                Text("\(category.candidates.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .accessibilityLabel("\(category.name), \(category.candidates.count) items")
    }
}

private struct CandidateCell: View {
    let candidate: CleanCandidate
    let model: CleanReviewModel

    private var isSelected: Bool { model.isSelected(candidate) }
    private var isLocked: Bool {
        model.isKeptIndirectly(candidate) || (model.cannotKeepReason(candidate) != nil && isSelected)
    }

    var body: some View {
        Toggle(isOn: Binding(get: { isSelected }, set: { _ in model.toggle(candidate) })) {
            Text(candidate.path.abbreviatingHome)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .help(candidate.path)
        }
        .toggleStyle(.checkbox)
        .disabled(isLocked)
        .accessibilityLabel(candidate.path)
        .accessibilityValue("\(isSelected ? "will be removed" : "kept"), \(candidate.sizeText ?? "unknown size")")
    }
}

/// What Mole will do with an item, when it isn't simply "removed".
private struct StatusCell: View {
    let candidate: CleanCandidate
    let model: CleanReviewModel

    var body: some View {
        if let keeper = model.isKeptIndirectly(candidate) ? model.keeper(of: candidate) : nil {
            Label("Kept with \(URL(filePath: keeper).lastPathComponent)", systemImage: "lock")
                .foregroundStyle(Color.secondary)
                .help("Kept because \(keeper) is kept — everything inside a kept folder is kept, and so is every folder containing one.")
        } else if !model.isSelected(candidate) {
            Label("Kept", systemImage: "hand.raised.fill")
                .foregroundStyle(.green)
        } else if let reason = model.cannotKeepReason(candidate) {
            CannotKeepButton(path: candidate.path, reason: reason)
        } else if let parent = candidate.coveredBy {
            Text("Counted in \(URL(filePath: parent).lastPathComponent)")
                .foregroundStyle(.secondary)
                .help("Inside \(parent); its size is counted there")
        }
    }
}

/// The items with no row: which, why, and what to do about each.
private struct UnkeepableNotice: View {
    let items: [UnkeepableItem]
    @State private var showingRest = false
    private static let limit = UnkeepableText.dialogLimit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Notice(kind: .warning, title: UnkeepableText.title(items), message: UnkeepableText.message(items)) {
                if items.count == 1, let url = items.first?.url { show(url) }
            }
            if items.count > 1 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(items.prefix(Self.limit)) { row($0) }
                        if items.count > Self.limit {
                            DisclosureGroup("and \(items.count - Self.limit) more", isExpanded: $showingRest) {
                                LazyVStack(alignment: .leading, spacing: 4) {
                                    ForEach(items.dropFirst(Self.limit)) { row($0) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(maxHeight: 140)
                .fixedSize(horizontal: false, vertical: !showingRest)
            }
        }
    }

    private func row(_ item: UnkeepableItem) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(UnkeepableText.row(item))
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let url = item.url { show(url).controlSize(.small) }
        }
    }

    private func show(_ url: URL) -> some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

/// Why a row can't be unticked, on click and to VoiceOver, not only on hover.
private struct CannotKeepButton: View {
    let path: String
    let reason: String
    @State private var showing = false

    private var explanation: String {
        "“\(URL(filePath: path).lastPathComponent)” can’t be kept. \(reason) It will be deleted with everything else."
    }

    var body: some View {
        Button { showing.toggle() } label: {
            Label("Can’t be kept", systemImage: "exclamationmark.circle")
                .foregroundStyle(.orange)
        }
        .buttonStyle(.borderless)
        .help(reason)
        .accessibilityHint(explanation)
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 8) {
                Text(explanation)
                    .fixedSize(horizontal: false, vertical: true)
                Text(path.abbreviatingHome)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
                }
            }
            .padding(16)
            .frame(width: 320)
        }
    }
}

/// "What is this?" for one item.
///
/// Every line comes from `PathKnowledge`, a reviewed table — never from a
/// language model. The confidence label is not decoration: a person deciding
/// what to delete is entitled to know whether dig has checked this specific
/// path or is reasoning from where it sits.
private struct ExplanationButton: View {
    let candidate: CleanCandidate
    @State private var showing = false

    private var explanation: PathExplanation { PathKnowledge.explain(candidate.path) }

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: explanation.confidence == .unknown ? "questionmark.circle" : "info.circle")
        }
        .buttonStyle(.borderless)
        .help("What is this?")
        .accessibilityLabel("What is \(URL(filePath: candidate.path).lastPathComponent)?")
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            ExplanationPopover(candidate: candidate, explanation: explanation)
        }
    }
}

private struct ExplanationPopover: View {
    let candidate: CleanCandidate
    let explanation: PathExplanation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(URL(filePath: candidate.path).lastPathComponent)
                .font(.headline)
            confidence
            Text(explanation.summary)
                .fixedSize(horizontal: false, vertical: true)
            if let after = explanation.afterEffect {
                VStack(alignment: .leading, spacing: 2) {
                    Text("After Removing It")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(after)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            Text(candidate.path)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 340)
    }

    private var confidence: some View {
        let (text, symbol, color): (String, String, Color) = switch explanation.confidence {
        case .known: ("dig has checked this path", "checkmark.seal.fill", .green)
        case .inferred: ("Described from its location", "location.fill", .orange)
        case .unknown: ("dig doesn’t recognise this one", "questionmark.circle.fill", .secondary)
        }
        return Label(text, systemImage: symbol)
            .font(.subheadline)
            .foregroundStyle(color)
    }
}

// MARK: - States

private struct IdleState: View {
    let scan: () -> Void
    let scanExternal: (URL) -> Void

    /// Mounted external drives. Mole itself decides which it will accept
    /// (local, non-network, one level under /Volumes) and says why it refuses.
    private var externalVolumes: [URL] {
        let keys: [URLResourceKey] = [.volumeIsInternalKey, .volumeIsLocalKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [])
            .filter { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return values?.volumeIsInternal == false && url.path(percentEncoded: false).hasPrefix("/Volumes/")
            }
    }

    var body: some View {
        ContentUnavailableView {
            Label("Clean Caches and Logs", systemImage: "sparkles")
        } description: {
            Text("dig lists everything it would remove first. You review every item and untick anything you want to keep. Nothing is removed until you confirm, and removed items skip the Trash.")
        } actions: {
            Button("Scan", action: scan)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            if !externalVolumes.isEmpty {
                Menu("Clean an External Drive") {
                    ForEach(externalVolumes, id: \.self) { volume in
                        Button(volume.lastPathComponent) { scanExternal(volume) }
                    }
                }
                .fixedSize()
                .help("Removes only Finder and macOS metadata (.DS_Store, ._ files, .TemporaryItems) from the drive")
            }
        }
    }
}

private struct FinishedState: View {
    let result: CleanResult
    let openHistory: () -> Void
    let done: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(result.isActual ? "Freed \(result.size)" : "Freed About \(result.size)", systemImage: "checkmark.circle")
        } description: {
            Text(detail)
        } actions: {
            Button("Open History", action: openHistory)
            Button("Done", action: done)
                .keyboardShortcut(.defaultAction)
        }
    }

    /// Mole's own counts when its history has them; otherwise the preview's
    /// estimate, labelled as one rather than passed off as the result.
    private var detail: String {
        guard result.isActual, let removed = result.removed else {
            return "About \(result.items) items, estimated from the preview — no totals were reported. History has the details."
        }
        var parts = ["\(removed) removed"]
        if let skipped = result.skipped, skipped > 0 { parts.append("\(skipped) skipped") }
        if let failed = result.failed, failed > 0 { parts.append("\(failed) failed") }
        return parts.joined(separator: " · ") + ". History lists every path."
    }
}

/// `mo clean`'s own output while it runs, so a long clean is visibly doing
/// something. Stop lives in the toolbar.
private struct CleaningLog: View {
    let log: [String]

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(log.enumerated()), id: \.offset) { index, line in
                    Text(line)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .id(index)
                }
            }
            .listStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
            .onChange(of: log.count) {
                proxy.scrollTo(log.count - 1, anchor: .bottom)
            }
        }
        .accessibilityLabel("Cleaning in progress")
    }
}
