import SwiftUI
import DigKit

/// Shared screen for Purge and Installers.
struct SweepView: View {
    @State private var model: SweepModel
    @State private var confirming = false

    init(model: SweepModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            switch model.phase {
            case .idle:
                Intro(kind: model.kind, locations: model.locations) { Task { await model.scan() } }
            case .scanning:
                Busy(title: "Looking through your folders…")
            case .removing:
                Busy(title: "Moving to the Trash…")
            case .failed(let message):
                Failure(message: message) { Task { await model.scan() } }
            case .ready, .done:
                if model.candidates.isEmpty {
                    Empty(kind: model.kind) { Task { await model.scan() } }
                } else {
                    list
                    footer
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
        .navigationTitle(model.kind.title)
        .task { await model.loadLocations() }
        .alert(isPresented: doneAlert) { doneAlertContent }
        .confirmationDialog(
            "Move \(model.selectedCandidates.count) \(model.selectedCandidates.count == 1 ? "item" : "items") (\(ByteString.format(model.selectedBytes))) to the Trash?",
            isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                model.removeSelected()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Mole moves them to the Trash, so you can put them back until you empty it. If the Trash is unavailable, Mole refuses rather than deleting.")
        }
    }

    private var doneAlert: Binding<Bool> {
        Binding(
            get: { if case .done = model.phase { true } else { false } },
            set: { if !$0 { model.acknowledge() } }
        )
    }

    private var doneAlertContent: Alert {
        guard case .done(let trashed, let bytes, let failed) = model.phase else {
            return Alert(title: Text(""))
        }
        let recovered = "Moved \(trashed) \(trashed == 1 ? "item" : "items") to the Trash, freeing \(ByteString.format(bytes))."
        return Alert(
            title: Text(failed == 0 ? "Done" : "Partly done"),
            message: Text(
                failed == 0
                    ? "\(recovered)\n\nStill recoverable from the Trash until you empty it."
                    : "\(recovered)\n\n\(failed) could not be moved and are still selected."
            ),
            dismissButton: .default(Text("OK")) { model.acknowledge() }
        )
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(model.candidates) { candidate in
                    SweepRow(
                        candidate: candidate,
                        isSelected: model.isSelected(candidate),
                        toggle: { model.toggle(candidate) }
                    )
                }
            }
            .padding(16)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Select all") { model.selectAll() }
                .buttonStyle(.glass)
                .disabled(model.candidates.isEmpty)
            Button("None") { model.selectNone() }
                .buttonStyle(.glass)
                .disabled(model.selected.isEmpty)

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 1) {
                Text("\(model.selectedCandidates.count) of \(model.candidates.count) selected")
                    .font(.callout)
                    .foregroundStyle(Color.digText)
                Text("\(ByteString.format(model.selectedBytes)) of \(ByteString.format(model.totalBytes))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.digTextSecondary)
            }

            Button("Rescan") { Task { await model.scan() } }
                .buttonStyle(.glass)

            Button {
                confirming = true
            } label: {
                Label("Move to Trash…", systemImage: "trash")
            }
            .buttonStyle(.glassProminent)
            .tint(.digClay)
            .disabled(!model.canRemove)
        }
        .padding(14)
        .background(.bar)
    }
}

private struct SweepRow: View {
    let candidate: ScanCandidate
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { isSelected }, set: { _ in toggle() })) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(candidate.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.digText)
                    Text(candidate.kind)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.digCopper.opacity(0.25), in: .capsule)
                        .foregroundStyle(Color.digCopper)
                }
                Text(candidate.path)
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(candidate.path)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(ByteString.format(candidate.bytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Color.digText)
                Text("\(candidate.ageInDays)d old")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.digTextSecondary)
            }

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([candidate.url])
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.glass)
            .help("Show in Finder")
        }
        .padding(12)
        .digInteractiveCard(cornerRadius: 12)
        .contentShape(.rect)
        .onTapGesture(perform: toggle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(candidate.name), \(candidate.kind), in \(candidate.container)")
        .accessibilityValue(
            "\(ByteString.format(candidate.bytes)), \(candidate.ageInDays) days old, \(isSelected ? "selected" : "not selected")"
        )
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - States

private struct Intro: View {
    let kind: SweepModel.Kind
    let locations: [String]
    let scan: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: kind == .artifacts ? "shippingbox" : "arrow.down.app")
                .font(.system(size: 44))
                .foregroundStyle(Color.digNose)
            Text(kind == .artifacts ? "Clear out old build artifacts" : "Clear out leftover installers")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text(kind.explanation)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
            if !locations.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind == .artifacts ? "Mole looks in your project folders:" : "Mole looks in:")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.digTextSecondary)
                    ForEach(locations, id: \.self) { location in
                        Text(location)
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.digTextSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(12)
                .frame(maxWidth: 460, alignment: .leading)
                .digCard(cornerRadius: 10)
            }
            Text("Nothing is selected until you pick it, and everything goes to the Trash.")
                .font(.caption)
                .foregroundStyle(Color.digMoss)
            Button("Scan", action: scan)
                .buttonStyle(.glassProminent)
                .tint(.digClay)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

private struct Empty: View {
    let kind: SweepModel.Kind
    let rescan: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 42))
                .foregroundStyle(Color.digMoss)
            Text(kind.emptyMessage)
                .font(.headline)
                .foregroundStyle(Color.digText)
            Button("Scan again", action: rescan)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Busy: View {
    let title: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(title).foregroundStyle(Color.digTextSecondary)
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
            Text("That scan did not finish")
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
