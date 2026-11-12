import SwiftUI
import DigKit

/// The Clean review screen: everything Mole would remove, with a tick beside
/// each item, and an honest total at the bottom.
struct CleanView: View {
    let client: MoleClient
    @State private var model: CleanReviewModel
    @State private var expanded: Set<String> = []
    @State private var showingWhitelist = false
    @State private var confirmingClean = false

    init(model: CleanReviewModel, client: MoleClient) {
        self.client = client
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            switch model.phase {
            case .idle:
                IdleView(
                    scan: { Task { await model.scan(externalVolume: nil) } },
                    scanExternal: { volume in Task { await model.scan(externalVolume: volume) } }
                )
            case .scanning:
                BusyView(title: "Looking through the soil…", detail: "Nothing is being removed yet.")
            case .reviewing:
                reviewList
                footer
            case .cleaning:
                CleaningView(log: model.log) {
                    Task { await model.stop() }
                }
            case .stopped:
                StoppedView { model.reset() }
            case .finished(let result):
                FinishedView(result: result) { model.reset() }
            case .failed(let message):
                FailureView(message: message) { Task { await model.scan() } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
        .navigationTitle("Clean")
        .searchable(text: Binding(get: { model.search }, set: { model.search = $0 }), prompt: "Filter paths")
        .toolbar {
            ToolbarItem {
                Button {
                    let all = Set(model.list?.categories.map(\.id) ?? [])
                    expanded = expanded == all ? [] : all
                } label: {
                    let allOpen = expanded == Set(model.list?.categories.map(\.id) ?? [])
                    Label(allOpen ? "Collapse all" : "Expand all",
                          systemImage: allOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                }
                .help("Show or hide every item")
                .disabled(model.list == nil)
            }
            ToolbarItem {
                Button { showingWhitelist = true } label: {
                    Label("Protected paths", systemImage: "hand.raised")
                }
                .help("Choose caches Mole should never delete")
            }
        }
        .sheet(isPresented: $showingWhitelist) {
            WhitelistView(mode: .clean, client: client)
        }
        .confirmationDialog(
            "Permanently delete \(model.selectedCount) \(model.selectedCount == 1 ? "item" : "items") (\(ByteString.format(model.selectedBytes)))?",
            isPresented: $confirmingClean,
            titleVisibility: .visible
        ) {
            Button("Delete permanently", role: .destructive) {
                model.clean()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(cleanConfirmationMessage)
        }
    }

    /// Mole deletes cache paths outright — `mo clean` never routes them through
    /// the Trash — so the dialog says so in plain words rather than implying
    /// the run can be undone.
    private var cleanConfirmationMessage: String {
        var lines = ["Mole deletes these outright. They do not go to the Trash and cannot be restored; apps rebuild their caches as they need them."]
        if model.protectedCount > 0 {
            lines.append("The \(model.protectedCount) you unticked will be kept.")
        }
        if model.unreadableLineCount > 0 {
            lines.append("\(model.unreadableLineCount) entries dig could not read will be cleaned as Mole normally would.")
        }
        return lines.joined(separator: "\n\n")
    }

    // MARK: - Review

    private var reviewList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let volume = model.externalVolume {
                    Label("External drive \(volume.lastPathComponent): only Finder and macOS metadata files are listed.",
                          systemImage: "externaldrive")
                        .font(.callout)
                        .foregroundStyle(Color.digText)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .digCard(cornerRadius: 12)
                }
                if let notice = model.notice {
                    Label(notice, systemImage: "arrow.clockwise")
                        .font(.callout)
                        .foregroundStyle(Color.digText)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .digCard(cornerRadius: 12)
                }
                if model.unreadableLineCount > 0 {
                    IncompletePreviewNotice(count: model.unreadableLineCount)
                }

                if model.isFiltering, model.displayedCategories.isEmpty {
                    Text(model.showingKeptOnly && model.search.isEmpty
                         ? "Nothing is kept — every item will be cleaned."
                         : "No items match “\(model.search)”.")
                        .foregroundStyle(Color.digTextSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }

                ForEach(model.displayedCategories) { category in
                    CategorySection(
                        category: category,
                        model: model,
                        // While filtering, matches are the point: show them.
                        isExpanded: model.isFiltering || expanded.contains(category.id),
                        toggleExpanded: {
                            if expanded.contains(category.id) {
                                expanded.remove(category.id)
                            } else {
                                expanded.insert(category.id)
                            }
                        }
                    )
                }
            }
            .padding(20)
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.selectedCount) items · \(ByteString.format(model.selectedBytes))")
                    .font(.headline)
                    .contentTransition(.numericText())
                    .foregroundStyle(Color.digText)
                if model.protectedCount > 0 {
                    Button {
                        model.showingKeptOnly.toggle()
                    } label: {
                        Text(model.showingKeptOnly ? "\(model.protectedCount) kept · show all" : "\(model.protectedCount) kept · review")
                            .font(.caption)
                            .foregroundStyle(Color.digMoss)
                    }
                    .buttonStyle(.plain)
                    .help("Show only the items Mole will leave alone")
                }
            }

            Spacer()

            Button("Rescan") { Task { await model.scan() } }
                .buttonStyle(.glass)

            Button {
                if model.isPreviewStale {
                    Task { await model.refreshStalePreview() }
                } else {
                    confirmingClean = true
                }
            } label: {
                Label("Clean…", systemImage: "sparkles")
            }
            .buttonStyle(.glassProminent)
            .tint(.digClay)
            .disabled(!model.canClean)
        }
        .padding(16)
        .background(.bar)
    }
}

// MARK: - Category

private struct CategorySection: View {
    let category: CleanList.Category
    let model: CleanReviewModel
    let isExpanded: Bool
    let toggleExpanded: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                Divider().overlay(Color.digFur).padding(.vertical, 6)
                ForEach(category.candidates) { candidate in
                    CandidateRow(
                        candidate: candidate,
                        isSelected: model.isSelected(candidate),
                        keptBy: model.isKeptIndirectly(candidate) ? model.keeper(of: candidate) : nil,
                        cannotKeep: model.cannotKeepReason(candidate),
                        toggle: { model.toggle(candidate) }
                    )
                }
            }
        }
        .padding(14)
        .digCard()
    }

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

    private var header: some View {
        HStack(spacing: 12) {
            // `sources:` gives a real mixed state — drawn as a dash and read
            // by VoiceOver as "mixed" — when only some rows will be removed.
            Toggle(sources: rowBindings, isOn: \.self) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("Select all in \(category.name)")

            Button(action: toggleExpanded) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.digTextSecondary)
                    Text(category.name)
                        .font(.headline)
                        .foregroundStyle(Color.digText)
                    Spacer()
                    Text("\(category.candidates.count) · \(ByteString.format(category.bytes))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Color.digTextSecondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct CandidateRow: View {
    let candidate: CleanCandidate
    let isSelected: Bool
    /// The other row whose untick keeps this one, if that is why it is kept.
    let keptBy: String?
    /// Why Mole would ignore this path in a whitelist, so it cannot be kept.
    let cannotKeep: String?
    let toggle: () -> Void

    @State private var showingExplanation = false

    private var isLocked: Bool { keptBy != nil || (cannotKeep != nil && isSelected) }

    private var statusLine: String? {
        if let keptBy { return "kept with \(URL(filePath: keptBy).lastPathComponent)" }
        if !isSelected { return "kept" }
        if cannotKeep != nil { return "can’t be kept" }
        if let parent = candidate.coveredBy {
            return "inside \(URL(filePath: parent).lastPathComponent) — size counted there"
        }
        return nil
    }

    private var explanation: PathExplanation { PathKnowledge.explain(candidate.path) }

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { isSelected }, set: { _ in toggle() })) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(isLocked)
                .help(keptBy.map { "Kept because \($0) is kept — Mole keeps everything inside a kept folder, and every folder containing one." }
                      ?? cannotKeep
                      ?? "")

            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.path)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isSelected ? Color.digText : Color.digTextSecondary)
                    .help(candidate.path)
                if let statusLine {
                    Text(statusLine)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? Color.digTextSecondary : Color.digMoss)
                }
            }

            Spacer(minLength: 8)

            // Show the CLI's own string, not a reformatted number — dig's parse
            // of "103.4MB" is approximate and only used for totals.
            Text(candidate.sizeText ?? "—")
                .font(.callout.monospacedDigit())
                .foregroundStyle(Color.digTextSecondary)

            Button { showingExplanation.toggle() } label: {
                Image(systemName: explanation.confidence == .unknown
                      ? "questionmark.circle" : "info.circle")
                    .foregroundStyle(explanation.confidence == .unknown
                                     ? Color.digTextSecondary : Color.digClay)
            }
            .buttonStyle(.plain)
            .help("What is this?")
            .popover(isPresented: $showingExplanation, arrowEdge: .trailing) {
                ExplanationPopover(candidate: candidate, explanation: explanation)
            }
        }
        .padding(.vertical, 3)
        .contentShape(.rect)
        .onTapGesture { if !isLocked { toggle() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(candidate.path)
        .accessibilityValue(
            "\(isSelected ? "will be removed" : "kept")\(statusLine.map { ", \($0)" } ?? ""), \(candidate.sizeText ?? "unknown size"). \(explanation.summary)"
        )
        .accessibilityAddTraits(.isButton)
    }
}

/// What a candidate actually is.
///
/// Every line here comes from `PathKnowledge`, a reviewed table — never from a
/// language model. The confidence badge is not decoration: a user deciding what
/// to delete is entitled to know whether dig has checked this specific path or
/// is reasoning from where it sits in the filesystem.
private struct ExplanationPopover: View {
    let candidate: CleanCandidate
    let explanation: PathExplanation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(URL(filePath: candidate.path).lastPathComponent)
                    .font(.headline)
                    .foregroundStyle(Color.digText)
                Spacer(minLength: 8)
                confidenceBadge
            }

            Text(explanation.summary)
                .font(.callout)
                .foregroundStyle(Color.digText)
                .fixedSize(horizontal: false, vertical: true)

            if let after = explanation.afterEffect {
                VStack(alignment: .leading, spacing: 2) {
                    Text("After removing it")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.digTextSecondary)
                    Text(after)
                        .font(.callout)
                        .foregroundStyle(Color.digTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider().overlay(Color.digFur)

            Text(candidate.path)
                .font(.caption.monospaced())
                .foregroundStyle(Color.digTextSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 340)
    }

    @ViewBuilder
    private var confidenceBadge: some View {
        switch explanation.confidence {
        case .known:
            badge("checked", .digMoss)
        case .inferred:
            badge("from its location", .digCopper)
        case .unknown:
            badge("unrecognised", .digTextSecondary)
        }
    }

    private func badge(_ text: String, _ tint: Color) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.2), in: .capsule)
            .foregroundStyle(tint)
            .accessibilityLabel("Confidence: \(text)")
    }
}

// MARK: - States

private struct IdleView: View {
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
        VStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(Color.digNose)
            Text("See what dig would clear out")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text("dig runs a dry run first. You review every item, untick anything\nyou want to keep, and nothing is removed until you confirm.\nMole deletes caches permanently — they skip the Trash.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
            Button("Scan", action: scan)
                .buttonStyle(.glassProminent)
                .tint(.digClay)
            if !externalVolumes.isEmpty {
                Menu("Clean an external drive") {
                    ForEach(externalVolumes, id: \.self) { volume in
                        Button(volume.lastPathComponent) { scanExternal(volume) }
                    }
                }
                .menuStyle(.button)
                .fixedSize()
                .help("mo clean --external: removes only Finder and macOS metadata (.DS_Store, ._ files, .TemporaryItems) from the drive")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BusyView: View {
    let title: String
    let detail: String
    var stop: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.digText)
            Text(detail)
                .font(.callout)
                .foregroundStyle(Color.digTextSecondary)
            if let stop {
                Button("Stop", action: stop)
                    .buttonStyle(.glass)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StoppedView: View {
    let done: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "stop.circle")
                .font(.system(size: 44))
                .foregroundStyle(Color.digAmber)
            Text("Clean stopped")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text("Mole may have removed some items before it stopped — History shows exactly which.\nYour whitelist is back to how it was.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
            Button("Done", action: done)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FinishedView: View {
    let result: CleanResult
    let done: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(Color.digMoss)
            Text(result.isActual ? "Freed \(result.size)" : "Freed about \(result.size)")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text(detail)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
            Button("Done", action: done)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Mole's own counts when its history has them; otherwise the preview's
    /// estimate, labelled as one rather than passed off as the result.
    private var detail: String {
        guard result.isActual, let removed = result.removed else {
            return "About \(result.items) items, estimated from the preview — Mole did not report totals. History has the details."
        }
        var parts = ["\(removed) removed"]
        if let skipped = result.skipped, skipped > 0 { parts.append("\(skipped) skipped") }
        if let failed = result.failed, failed > 0 { parts.append("\(failed) failed") }
        return parts.joined(separator: " · ") + "\nAs reported by Mole. History has every path."
    }
}

/// `mo clean`'s own output while it runs, so a long clean is visibly doing
/// something — and visibly stoppable.
private struct CleaningView: View {
    let log: [String]
    let stop: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Mole is cleaning the items you kept ticked…")
                    .font(.headline)
                    .foregroundStyle(Color.digText)
                Spacer()
                Button("Stop", action: stop)
                    .buttonStyle(.glass)
            }
            .padding(16)
            Divider().overlay(Color.digFur)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(log.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Color.digTextSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(16)
                    .textSelection(.enabled)
                }
                .onChange(of: log.count) {
                    proxy.scrollTo(log.count - 1, anchor: .bottom)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cleaning in progress")
    }
}

private struct FailureView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(Color.digAmber)
            Text("That did not go through")
                .font(.headline)
                .foregroundStyle(Color.digText)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
                .frame(maxWidth: 460)
            Button("Scan again", action: retry)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

/// Mole can emit an entry dig cannot read — a path containing a newline splits
/// across two lines. Saying so is better than quietly showing a short list.
private struct IncompletePreviewNotice: View {
    let count: Int

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(count) \(count == 1 ? "entry" : "entries") could not be read")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.digText)
                Text("They are not listed here, and dig will not protect them. Cleaning proceeds as it normally would for those items.")
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)
            }
        } icon: {
            Image(systemName: "info.circle").foregroundStyle(Color.digAmber)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .digCard(cornerRadius: 12)
    }
}
