import SwiftUI
import DigKit

/// The disk map: a squarified treemap where area is size, with the selected
/// item's details in the inspector.
struct AnalyzeView: View {
    let client: MoleClient
    @State private var model: AnalyzeModel
    @State private var hovered: Int?
    @State private var showingInspector = true

    init(model: AnalyzeModel, client: MoleClient) {
        self.client = client
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            if model.showingOverview {
                OverviewTable(model: model)
            } else {
                switch model.phase {
                case .idle:
                    IdleState(start: { model.start(at: $0) }, overview: { model.openOverview() })
                case .scanning where model.result == nil:
                    LoadingState(title: "Measuring \(model.current?.lastPathComponent ?? "")")
                case .failed(let message):
                    FailureState(title: "Can’t Measure That Folder", message: message) { model.rescan() }
                case .scanning, .ready:
                    map
                }
            }
        }
        .navigationTitle("Analyze")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .focusedSceneValue(\.sectionActions, [
            SectionAction(title: "Measure Again", kind: .refresh,
                          isEnabled: model.showingOverview ? !model.isLoadingOverview : model.current != nil) {
                if model.showingOverview { model.reloadOverview() } else { model.rescan() }
            },
            SectionAction(title: "Enclosing Folder", isEnabled: !model.showingOverview && model.canGoUp) { model.goUp() },
            SectionAction(title: "Back to Overview", isEnabled: !model.showingOverview && model.cameFromOverview) {
                model.backToOverview()
            },
            SectionAction(title: "Measure Whole Mac") { model.openOverview() },
            SectionAction(title: "Measure Home Folder") { model.start(at: URL(filePath: NSHomeDirectory())) },
            SectionAction(title: "Measure Folder…") { LocationMenu.chooseFolder { model.start(at: $0) } },
            SectionAction(title: showingInspector ? "Hide Inspector" : "Show Inspector", isEnabled: hasMap) {
                showingInspector.toggle()
            },
        ])
        .inspector(isPresented: inspectorBinding) {
            Inspector(model: model)
                .inspectorColumnWidth(min: 220, ideal: 260, max: 340)
        }
    }

    /// The inspector exists only beside the map; the overview and the idle
    /// screen have nothing to inspect.
    private var hasMap: Bool {
        !model.showingOverview && model.result != nil
    }

    private var inspectorBinding: Binding<Bool> {
        Binding(get: { hasMap && showingInspector }, set: { showingInspector = $0 })
    }

    private var subtitle: String {
        if model.showingOverview {
            return model.overview.map { "Whole Mac · \(ByteString.format($0.totalSize))" } ?? "Whole Mac"
        }
        guard let current = model.current else { return "" }
        return current.path(percentEncoded: false).abbreviatingHome
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.backToOverview() } label: {
                Label("Back to Overview", systemImage: "chevron.backward")
            }
            .help("Back to the whole-Mac overview")
            .disabled(model.showingOverview || !model.cameFromOverview)

            Button { model.goUp() } label: {
                Label("Enclosing Folder", systemImage: "chevron.up")
            }
            .help("Go up one level (⌘↑)")
            .keyboardShortcut(.upArrow, modifiers: .command)
            // Shown in the Actions menu too; the shortcut stays on the button
            // so it works while the toolbar is visible, as Finder's does.
            .disabled(model.showingOverview || !model.canGoUp)
        }

        ToolbarItemGroup {
            if model.phase == .scanning || model.isLoadingOverview {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Measuring")
            }

            LocationMenu(start: { model.start(at: $0) }, overview: { model.openOverview() })

            Button {
                if model.showingOverview { model.reloadOverview() } else { model.rescan() }
            } label: {
                Label("Measure Again", systemImage: "arrow.clockwise")
            }
            .help("Measure this location again (⌘R)")
            .disabled(model.showingOverview ? model.isLoadingOverview : model.current == nil)
        }

        ToolbarItem {
            Button { showingInspector.toggle() } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help(showingInspector ? "Hide Inspector" : "Show Inspector")
            .disabled(!hasMap)
        }
    }

    // MARK: - Map

    private var map: some View {
        VStack(spacing: 0) {
            if model.result?.isPartial == true {
                PartialNotice()
                    .padding(.horizontal, DigMetrics.pagePadding)
                    .padding(.top, DigMetrics.spacing)
            }
            treemap
                .padding(DigMetrics.spacing)
        }
    }

    private var treemap: some View {
        GeometryReader { geometry in
            let entries = model.drawable
            let placements = TreemapLayout.squarify(
                values: entries.map { Double($0.size) },
                in: CGRect(origin: .zero, size: geometry.size)
            )

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for placement in placements {
                        let entry = entries[placement.index]
                        let inset = placement.rect.insetBy(dx: 1, dy: 1)
                        guard inset.width > 0, inset.height > 0 else { continue }

                        let shape = Path(
                            roundedRect: inset,
                            cornerRadius: min(6, min(inset.width, inset.height) / 4),
                            style: .continuous
                        )
                        context.fill(shape, with: .color(tint(for: entry, index: placement.index)))

                        if model.selection?.id == entry.id {
                            context.stroke(shape, with: .color(.digBone), lineWidth: 3)
                        } else if hovered == placement.index {
                            context.stroke(shape, with: .color(.digBone.opacity(0.7)), lineWidth: 1.5)
                        }

                        // Only label rectangles with room for a legible label.
                        guard inset.width > 74, inset.height > 34 else { continue }
                        let maxWidth = max(0, inset.width - 16)
                        // Directories end in a slash: colour alone must not
                        // be what tells a folder from a file.
                        let name = resolvedLabel(
                            entry.isDir ? entry.name + "/" : entry.name,
                            font: .callout.weight(.medium),
                            color: .digBone,
                            maxWidth: maxWidth,
                            in: context
                        )
                        let size = resolvedLabel(
                            ByteString.format(entry.size),
                            font: .caption,
                            color: .digBone.opacity(0.8),
                            maxWidth: maxWidth,
                            in: context
                        )
                        context.draw(name, at: CGPoint(x: inset.minX + 8, y: inset.minY + 14), anchor: .leading)
                        context.draw(size, at: CGPoint(x: inset.minX + 8, y: inset.minY + 31), anchor: .leading)
                    }
                }
                .accessibilityHidden(true)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        hovered = placements.first { $0.rect.contains(point) }?.index
                    case .ended:
                        hovered = nil
                    }
                }

                // Hit targets sit above the Canvas: drawing is cheap in one
                // pass, but clicks and focus need real views.
                ForEach(placements, id: \.index) { placement in
                    let entry = entries[placement.index]
                    Color.clear
                        .frame(width: placement.rect.width, height: placement.rect.height)
                        .offset(x: placement.rect.minX, y: placement.rect.minY)
                        .contentShape(.rect)
                        .onTapGesture(count: 2) { model.drill(into: entry) }
                        .onTapGesture { model.select(entry) }
                        .help("\(entry.name) — \(ByteString.format(entry.size))")
                        .contextMenu { entryMenu(entry) }
                        .focusable()
                        .onKeyPress(.space) { model.select(entry); return .handled }
                        .onKeyPress(.return) {
                            if entry.isDir { model.drill(into: entry) } else { model.select(entry) }
                            return .handled
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(entry.name)
                        .accessibilityValue(
                            "\(entry.isDir ? "Folder" : "File"), \(ByteString.format(entry.size))"
                                + (model.selection?.id == entry.id ? ", selected" : "")
                        )
                        .accessibilityHint(entry.isDir ? "Select, or use the Open action to go inside." : "Select")
                        .accessibilityAddTraits(model.selection?.id == entry.id ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { model.select(entry) }
                        .accessibilityAction(named: "Open") { if entry.isDir { model.drill(into: entry) } }
                }
            }
            .clipShape(.rect(cornerRadius: DigMetrics.cornerRadius, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Disk map, largest first")
        }
    }

    @ViewBuilder
    private func entryMenu(_ entry: AnalyzeResult.Entry) -> some View {
        if entry.isDir {
            Button("Open") { model.drill(into: entry) }
        }
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: entry.path)])
        }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.path, forType: .string)
        }
    }

    /// Resolves single-line text, truncating with an ellipsis so it stays
    /// within `maxWidth` inside a treemap tile.
    private func resolvedLabel(
        _ string: String,
        font: Font,
        color: Color,
        maxWidth: CGFloat,
        in context: GraphicsContext
    ) -> GraphicsContext.ResolvedText {
        let make: (String) -> GraphicsContext.ResolvedText = { candidate in
            context.resolve(Text(candidate).font(font).foregroundStyle(color))
        }
        let full = make(string)
        let unconstrained = CGSize(width: CGFloat.greatestFiniteMagnitude, height: 100)
        guard maxWidth > 0, full.measure(in: unconstrained).width > maxWidth else {
            return full
        }
        let ellipsis = "…"
        let characters = Array(string)
        var low = 0
        var high = characters.count
        var best = make(ellipsis)
        while low <= high {
            let mid = (low + high) / 2
            let candidate = make(String(characters.prefix(mid)) + ellipsis)
            if candidate.measure(in: unconstrained).width <= maxWidth {
                best = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }

    /// Directories take the clay ramp, files the copper one, shaded by rank so
    /// neighbouring rectangles stay distinguishable without a legend.
    private func tint(for entry: AnalyzeResult.Entry, index: Int) -> Color {
        let depth = Double(index % 5) * 0.07
        let base: Color = entry.isDir ? .digClay : .digCopper
        return base.opacity(0.95 - depth)
    }
}

// MARK: - Inspector

private struct Inspector: View {
    let model: AnalyzeModel

    var body: some View {
        if let entry = model.selection {
            Form {
                Section {
                    LabeledContent("Kind", value: entry.isDir ? "Folder" : "File")
                    LabeledContent("Size", value: ByteString.format(entry.size))
                    if let total = model.result?.totalSize, total > 0 {
                        LabeledContent("Share of Folder") {
                            Text(Double(entry.size) / Double(total), format: .percent.precision(.fractionLength(0)))
                        }
                    }
                } header: {
                    Label(entry.name, systemImage: entry.isDir ? "folder" : "doc")
                        .font(.headline)
                        .lineLimit(2)
                }
                Section("Location") {
                    Text(entry.path.abbreviatingHome)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Section {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: entry.path)])
                    }
                    if entry.isDir {
                        Button("Open in Map") { model.drill(into: entry) }
                    }
                }
            }
            .formStyle(.grouped)
        } else if let result = model.result {
            ContentUnavailableView {
                Label("No Selection", systemImage: "cursorarrow.click")
            } description: {
                Text("\(result.entries.count) items · \(ByteString.format(result.totalSize)) · \(result.totalFiles) files\n\nClick to select, double-click a folder to open it. Space selects; Return opens.")
            }
        }
    }
}

// MARK: - Location

/// Where to measure. The same choices as the idle screen, always to hand.
private struct LocationMenu: View {
    let start: (URL) -> Void
    let overview: () -> Void

    var body: some View {
        Menu {
            Button("Whole Mac", action: overview)
            Button("Home") { start(URL(filePath: NSHomeDirectory())) }
            let volumes = Self.volumes
            if !volumes.isEmpty {
                Section("Volumes") {
                    ForEach(volumes, id: \.self) { volume in
                        Button(volume.lastPathComponent) { start(volume) }
                    }
                }
            }
            Divider()
            Button("Choose Folder…") { Self.chooseFolder(then: start) }
        } label: {
            Label("Location", systemImage: "folder")
        }
        .help("Choose what to measure")
    }

    /// Mounted volumes other than the startup disk — `mo analyze` takes any
    /// path, external drives included.
    static var volumes: [URL] {
        (FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey], options: [.skipHiddenVolumes]
        ) ?? []).filter { $0.path(percentEncoded: false) != "/" }
    }

    static func chooseFolder(then start: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Measure"
        if panel.runModal() == .OK, let url = panel.url { start(url) }
    }
}

// MARK: - States

private struct IdleState: View {
    let start: (URL) -> Void
    let overview: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("See What’s Taking Up Space", systemImage: "chart.pie")
        } description: {
            Text("A map where area is size. Double-click a folder to look inside it.")
        } actions: {
            Button("Whole Mac", action: overview)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .help("An overview of the biggest places on this Mac")
            Button("Home Folder") { start(URL(filePath: NSHomeDirectory())) }
            Button("Choose Folder…") { LocationMenu.chooseFolder(then: start) }
        }
    }
}

/// Mole couldn't read part of the tree — usually a permission — so sizes are
/// a lower bound, and the screen says so instead of implying a full count.
private struct PartialNotice: View {
    var body: some View {
        Notice(
            kind: .info,
            title: "Some folders couldn’t be read",
            message: "Sizes are a lower bound. Give dig Full Disk Access to see everything."
        ) {
            Button("Open Privacy Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
            .help("Opens Privacy & Security › Full Disk Access, where you can add dig")
        }
    }
}

/// Mole's machine-wide overview as a ranked table. Not a treemap: its entries
/// overlap (Home contains Downloads), so areas would double-count.
private struct OverviewTable: View {
    let model: AnalyzeModel
    @State private var selection: AnalyzeResult.Entry.ID?
    @State private var sortOrder = [KeyPathComparator(\AnalyzeResult.Entry.size, order: .reverse)]

    var body: some View {
        if let error = model.overviewError {
            FailureState(title: "Can’t Measure This Mac", message: error) { model.reloadOverview() }
        } else if let overview = model.overview {
            VStack(spacing: 0) {
                if overview.isPartial {
                    PartialNotice()
                        .padding(.horizontal, DigMetrics.pagePadding)
                        .padding(.vertical, DigMetrics.spacing)
                }
                table(overview)
            }
        } else {
            LoadingState(title: "Measuring This Mac", detail: "Sizing the biggest places on this Mac. This takes about half a minute.")
        }
    }

    private func table(_ overview: AnalyzeResult) -> some View {
        let biggest = Double(max(overview.entries.map(\.size).max() ?? 1, 1))
        return Table(overview.entries.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { entry in
                HStack(spacing: 6) {
                    Text(entry.name)
                    if entry.isInsight {
                        Image(systemName: "lightbulb.fill")
                            .foregroundStyle(.orange)
                            .help("Worth a look")
                            .accessibilityLabel("Worth a look")
                    }
                }
            }
            .width(min: 160, ideal: 220)
            TableColumn("Share") { entry in
                Gauge(value: Double(entry.size), in: 0...biggest) { EmptyView() }
                    .gaugeStyle(.linearCapacity)
                    .accessibilityHidden(true)
            }
            .width(min: 60, ideal: 120, max: 200)
            TableColumn("Size", value: \.size) { entry in
                Text(ByteString.format(entry.size))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 84, max: 110)
            // Last and flexible, as in Finder: it takes the spare width and
            // truncates in the middle, so Size never scrolls out of view.
            TableColumn("Location", value: \.path) { entry in
                Text(entry.path.abbreviatingHome)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
            }
            .width(min: 120)
        }
        .contextMenu(forSelectionType: AnalyzeResult.Entry.ID.self) { ids in
            if let entry = overview.entries.first(where: { ids.contains($0.id) }) {
                Button("Open in Map") { model.explore(entry) }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: entry.path)])
                }
            }
        } primaryAction: { ids in
            if let entry = overview.entries.first(where: { ids.contains($0.id) }) { model.explore(entry) }
        }
    }
}
