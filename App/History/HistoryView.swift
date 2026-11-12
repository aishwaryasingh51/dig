import SwiftUI
import DigKit

/// What dig and the CLI have actually removed, and whether it can be got back.
@Observable
@MainActor
final class HistoryModel {

    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var log: HistoryLog?

    private let client: MoleClient
    /// `mo history --limit N`, 1–200. Nil leaves Mole's default.
    var limit: Int? = nil
    /// Dry runs are logged as sessions too; dig makes one for every preview.
    var showingPreviews = false

    func visibleSessions(_ log: HistoryLog) -> [HistoryLog.Session] {
        showingPreviews ? log.sessions : log.sessions.filter { !$0.isPreview }
    }
    static let limits = [20, 50, 100, 200]

    init(client: MoleClient) {
        self.client = client
    }

    func load() async {
        phase = .loading
        do {
            log = try await client.history(limit: limit)
            phase = .ready
        } catch {
            phase = .failed(ErrorText.describe(error))
        }
    }

    var reclaimedBytes: Int {
        (log?.deletions ?? []).reduce(0) { $0 + $1.bytes }
    }

    /// Deletions that went to the Trash and can still be restored.
    var recoverableCount: Int {
        (log?.deletions ?? []).count { $0.isRecoverable }
    }
}

struct HistoryView: View {
    let client: MoleClient
    @State private var model: HistoryModel

    init(model: HistoryModel, client: MoleClient) {
        self.client = client
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                Busy()
            case .failed(let message):
                Failure(message: message) { Task { await model.load() } }
            case .ready:
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
        .navigationTitle("History")
        .task { await model.load() }
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: Binding(
                    get: { model.limit ?? 0 },
                    set: { model.limit = $0 == 0 ? nil : $0; Task { await model.load() } }
                )) {
                    Text("Mole’s default").tag(0)
                    ForEach(HistoryModel.limits, id: \.self) { Text("Last \($0)").tag($0) }
                }
                .help("How many recent entries Mole returns (mo history --limit)")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let log = model.log, !log.sessions.isEmpty || !log.deletions.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    summary(log)
                    if !log.sessions.isEmpty { sessions(log) }
                    if !log.deletions.isEmpty { deletions(log) }
                }
                .padding(20)
            }
        } else {
            NothingYet { Task { await model.load() } }
        }
    }

    private func summary(_ log: HistoryLog) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DigGlassGroup(spacing: 16) {
                HStack(spacing: 16) {
                    Stat(title: "Sessions", value: "\(model.visibleSessions(log).count)", tint: .digClay)
                    Stat(title: "Items removed", value: "\(log.deletions.count)", tint: .digCopper)
                    Stat(
                        title: "Recoverable",
                        value: "\(model.recoverableCount)",
                        detail: "sent to the Trash",
                        tint: .digMoss
                    )
                }
            }
            // These are Mole's most recent entries, not lifetime totals.
            Text("From Mole’s latest \(log.limit > 0 ? "\(log.limit)" : "") entries — choose how many with Show in the toolbar.")
                .font(.caption)
                .foregroundStyle(Color.digTextSecondary)
        }
    }

    private func sessions(_ log: HistoryLog) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Sessions")
                    .font(.headline)
                    .foregroundStyle(Color.digText)
                Spacer()
                let previews = log.sessions.count { $0.isPreview }
                if previews > 0 {
                    Toggle("Show \(previews) previews", isOn: Binding(
                        get: { model.showingPreviews }, set: { model.showingPreviews = $0 }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("Dry runs Mole logged — dig runs one for every preview it shows")
                }
            }
                .accessibilityAddTraits(.isHeader)

            DigGlassGroup(spacing: 8) {
                VStack(spacing: 8) {
                    ForEach(model.visibleSessions(log)) { session in
                        HStack(spacing: 12) {
                            Image(systemName: symbol(for: session.command))
                                .foregroundStyle(Color.digClay)
                                .frame(width: 20)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(session.displayName)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(Color.digText)
                                Text(session.startedAt)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Color.digTextSecondary)
                            }

                            Spacer(minLength: 8)

                            if !session.isComplete {
                                Text("interrupted")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.digAmber.opacity(0.2), in: .capsule)
                                    .foregroundStyle(Color.digAmber)
                            }

                            VStack(alignment: .trailing, spacing: 1) {
                                Text(session.size.isEmpty ? "—" : session.size)
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(Color.digText)
                                Text("\(session.items) items")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Color.digTextSecondary)
                            }
                        }
                        .padding(12)
                        .digCard(cornerRadius: 12)
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(session.isComplete ? "completed" : "interrupted")
                    }
                }
            }
        }
    }

    private func deletions(_ log: HistoryLog) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Removed files")
                    .font(.headline)
                    .foregroundStyle(Color.digText)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(ByteString.format(model.reclaimedBytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Color.digTextSecondary)
            }

            VStack(spacing: 6) {
                ForEach(log.deletions) { deletion in
                    HStack(spacing: 10) {
                        Image(systemName: deletion.isRecoverable ? "trash" : "xmark.bin")
                            .foregroundStyle(deletion.isRecoverable ? Color.digMoss : Color.digRust)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                            .help(deletion.isRecoverable
                                  ? "Moved to the Trash — recoverable"
                                  : "Removed permanently")

                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(filePath: deletion.path).lastPathComponent)
                                .font(.callout)
                                .foregroundStyle(Color.digText)
                                .lineLimit(1)
                            Text(deletion.path)
                                .font(.caption)
                                .foregroundStyle(Color.digTextSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 8)

                        if deletion.status != "ok" && !deletion.status.isEmpty {
                            Text(deletion.status)
                                .font(.caption2)
                                .foregroundStyle(Color.digAmber)
                        }
                        Text(ByteString.format(deletion.bytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.digTextSecondary)
                    }
                    .padding(10)
                    .digCard(cornerRadius: 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(deletion.isRecoverable ? "recoverable from Trash" : "permanently removed")
                }
            }
        }
    }

    private func symbol(for command: String) -> String {
        switch command {
        case "clean": "sparkles"
        case "uninstall": "square.grid.3x3"
        case "optimize": "speedometer"
        case "purge": "shippingbox"
        default: "clock"
        }
    }
}

private struct Stat: View {
    let title: String
    let value: String
    var detail: String?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.digTextSecondary)
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Color.digTextSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .digCard()
        .accessibilityElement(children: .combine)
    }
}

private struct NothingYet: View {
    let reload: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 42))
                .foregroundStyle(Color.digNose)
                .accessibilityHidden(true)
            Text("Nothing removed yet")
                .font(.headline)
                .foregroundStyle(Color.digText)
            Text("Once you clean or uninstall something, it shows up here.")
                .foregroundStyle(Color.digTextSecondary)
            Button("Refresh", action: reload)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Busy: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("Reading the log…").foregroundStyle(Color.digTextSecondary)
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
            Text("Could not read the history")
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
