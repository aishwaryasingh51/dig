import SwiftUI
import DigKit

/// The disk map: a squarified treemap where area is size.
struct AnalyzeView: View {
    let client: MoleClient
    @State private var model: AnalyzeModel
    @State private var hovered: Int?

    init(model: AnalyzeModel, client: MoleClient) {
        self.client = client
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.showingOverview {
                OverviewList(model: model)
            } else {
                tree
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
        .navigationTitle("Analyze")
    }

    @ViewBuilder
    private var tree: some View {
        VStack(spacing: 0) {
            switch model.phase {
            case .idle:
                IdlePicker(start: { model.start(at: $0) }, overview: { model.openOverview() })
            case .scanning where model.result == nil:
                Busy(path: model.current)
            case .failed(let message):
                Failure(message: message) { model.rescan() }
            case .scanning, .ready:
                breadcrumb
                if model.result?.isPartial == true {
                    PartialNotice()
                }
                treemap
                footer
            }
        }
    }

    // MARK: - Breadcrumb

    private var breadcrumb: some View {
        HStack(spacing: 6) {
            if model.cameFromOverview {
                Button { model.backToOverview() } label: {
                    Label("Overview", systemImage: "list.bullet")
                }
                .buttonStyle(.glass)
                .help("Back to the whole-Mac overview")
            }
            Button { model.goUp() } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Go up one level")
            .disabled(!model.canGoUp)
            .help("Go up one level")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(model.trail.enumerated()), id: \.offset) { index, url in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(Color.digTextSecondary)
                                .accessibilityHidden(true)
                        }
                        Button {
                            model.jump(to: index)
                        } label: {
                            Text(url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent)
                                .font(.callout)
                                .foregroundStyle(
                                    index == model.trail.count - 1
                                        ? Color.digText : Color.digTextSecondary
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(index == model.trail.count - 1 ? "Current folder" : "Go to this folder")
                    }
                }
            }

            Spacer(minLength: 8)

            if model.phase == .scanning {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Scanning")
            }
            Button("Rescan") { model.rescan() }
                .buttonStyle(.glass)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Map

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
                            cornerRadius: min(6, min(inset.width, inset.height) / 4)
                        )
                        context.fill(shape, with: .color(tint(for: entry, index: placement.index)))

                        if hovered == placement.index || model.selection?.id == entry.id {
                            context.stroke(shape, with: .color(.digBone), lineWidth: 2)
                        }

                        // Only label rectangles with room for a legible label.
                        guard inset.width > 74, inset.height > 34 else { continue }
                        // Directories end in a slash: colour alone must not
                        // be what tells a folder from a file.
                        let name = Text(entry.isDir ? entry.name + "/" : entry.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.digBone)
                        let size = Text(ByteString.format(entry.size))
                            .font(.caption2)
                            .foregroundStyle(Color.digBone.opacity(0.75))
                        context.draw(name, at: CGPoint(x: inset.minX + 8, y: inset.minY + 14), anchor: .leading)
                        context.draw(size, at: CGPoint(x: inset.minX + 8, y: inset.minY + 30), anchor: .leading)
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
                // pass, but taps need real views to carry gestures.
                ForEach(placements, id: \.index) { placement in
                    let entry = entries[placement.index]
                    Color.clear
                        .frame(width: placement.rect.width, height: placement.rect.height)
                        .offset(x: placement.rect.minX, y: placement.rect.minY)
                        .contentShape(.rect)
                        .onTapGesture { model.select(entry) }
                        .onTapGesture(count: 2) { model.drill(into: entry) }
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
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Disk map, largest first")
        }
        .padding(12)
    }

    /// Directories take the clay ramp, files the copper one, shaded by rank so
    /// neighbouring rectangles stay distinguishable without a legend.
    private func tint(for entry: AnalyzeResult.Entry, index: Int) -> Color {
        let depth = Double(index % 5) * 0.07
        let base: Color = entry.isDir ? .digClay : .digCopper
        return base.opacity(0.9 - depth)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 14) {
            if let selection = model.selection {
                Image(systemName: selection.isDir ? "folder" : "doc")
                    .foregroundStyle(Color.digTextSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(selection.name)
                        .font(.headline)
                        .foregroundStyle(Color.digText)
                    Text(selection.path)
                        .font(.caption)
                        .foregroundStyle(Color.digTextSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Selected \(selection.isDir ? "folder" : "file") \(selection.name)")
                .accessibilityValue(selection.path)
                Spacer(minLength: 8)
                Text(ByteString.format(selection.size))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Color.digText)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: selection.path)])
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                .buttonStyle(.glass)
                if selection.isDir {
                    Button("Open") { model.drill(into: selection) }
                        .buttonStyle(.glassProminent)
                        .tint(.digClay)
                }
            } else if let result = model.result {
                Text("\(result.entries.count) items · \(ByteString.format(result.totalSize)) · \(result.totalFiles) files")
                    .font(.callout)
                    .foregroundStyle(Color.digTextSecondary)
                Spacer(minLength: 8)
                Text("Click to select · double-click to open · Space selects, Return opens")
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)
            }
        }
        .padding(14)
        .background(.bar)
    }
}

// MARK: - States

private struct IdlePicker: View {
    let start: (URL) -> Void
    let overview: () -> Void

    /// Mounted volumes other than the startup disk — `mo analyze` takes any
    /// path, external drives included.
    private var volumes: [URL] {
        (FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey], options: [.skipHiddenVolumes]
        ) ?? []).filter { $0.path(percentEncoded: false) != "/" }
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.pie")
                .font(.system(size: 44))
                .foregroundStyle(Color.digNose)
                .accessibilityHidden(true)
            Text("See what is taking up room")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text("Area is size. Double-click a folder to dig into it.")
                .foregroundStyle(Color.digTextSecondary)

            HStack(spacing: 10) {
                Button("Whole Mac") { overview() }
                    .buttonStyle(.glassProminent)
                    .tint(.digClay)
                    .help("Mole’s overview of the biggest places on this Mac")
                Button("Home") { start(URL(filePath: NSHomeDirectory())) }
                    .buttonStyle(.glass)
                if !volumes.isEmpty {
                    Menu("Volume") {
                        ForEach(volumes, id: \.self) { volume in
                            Button(volume.lastPathComponent) { start(volume) }
                        }
                    }
                    .menuStyle(.button)
                    .fixedSize()
                }
                Button("Choose folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url { start(url) }
                }
                .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Busy: View {
    let path: URL?

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("Measuring \(path?.lastPathComponent ?? "")…")
                .foregroundStyle(Color.digTextSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Failure: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(Color.digAmber)
                .accessibilityHidden(true)
            Text("Could not measure that folder")
                .font(.headline)
                .foregroundStyle(Color.digText)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
                .frame(maxWidth: 460)
            Button("Try again", action: retry)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

/// Mole could not read part of the tree — usually a permission — so sizes
/// are a lower bound, and the screen says so instead of implying a full count.
private struct PartialNotice: View {
    var body: some View {
        HStack(spacing: 8) {
            Label("Some folders here couldn’t be read, so sizes are a lower bound. Granting dig Full Disk Access lets Mole see everything.",
                  systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(Color.digTextSecondary)
            Spacer(minLength: 8)
            Button("Open Settings") {
                // Privacy & Security › Full Disk Access.
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.link)
            .font(.caption)
            .help("Opens Privacy & Security › Full Disk Access, where you can add dig")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Mole's machine-wide overview as a ranked list. Not a treemap: its entries
/// overlap (Home contains Downloads), so areas would double-count.
private struct OverviewList: View {
    let model: AnalyzeModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Whole Mac")
                    .font(.headline)
                    .foregroundStyle(Color.digText)
                if let total = model.overview?.totalSize, total > 0 {
                    Text(ByteString.format(total))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Color.digTextSecondary)
                }
                Spacer()
                if model.isLoadingOverview { ProgressView().controlSize(.small) }
                Button("Rescan") { model.reloadOverview() }
                    .buttonStyle(.glass)
                    .disabled(model.isLoadingOverview)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            if let error = model.overviewError {
                Text(error)
                    .foregroundStyle(Color.digTextSecondary)
                    .padding(24)
                Spacer()
            } else if let overview = model.overview {
                if overview.isPartial { PartialNotice() }
                list(overview)
            } else {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text("Mole is measuring the whole Mac — this takes about half a minute.")
                        .foregroundStyle(Color.digTextSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func list(_ overview: AnalyzeResult) -> some View {
        let biggest = max(overview.entries.map(\.size).max() ?? 1, 1)
        return ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(overview.entries) { entry in
                    Button { model.explore(entry) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(entry.name)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(Color.digText)
                                if entry.isInsight {
                                    Text("worth a look")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.digAmber.opacity(0.2), in: .capsule)
                                        .foregroundStyle(Color.digAmber)
                                }
                                Spacer()
                                Text(ByteString.format(entry.size))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(Color.digTextSecondary)
                            }
                            GeometryReader { geo in
                                Capsule()
                                    .fill(Color.digClay.opacity(0.55))
                                    .frame(width: max(4, geo.size.width * Double(entry.size) / Double(biggest)))
                            }
                            .frame(height: 5)
                            .accessibilityHidden(true)
                            Text(entry.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(Color.digTextSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .digInteractiveCard(cornerRadius: 12)
                    .help("Explore \(entry.path)")
                    .accessibilityLabel(entry.name)
                    .accessibilityValue("\(ByteString.format(entry.size))\(entry.isInsight ? ", worth a look" : ""), \(entry.path)")
                    .accessibilityHint("Opens it in the disk map")
                }
            }
            .padding(16)
        }
    }
}
