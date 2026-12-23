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

    /// Runs that did something. Previews, and lookups like dig's app listing,
    /// are logged as sessions too; they stay hidden unless asked for.
    func visibleSessions(_ log: HistoryLog) -> [HistoryLog.Session] {
        showingPreviews ? log.sessions : log.sessions.filter { !$0.isPreview && !$0.isLookup }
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
    @State private var showing: Page = .sessions
    @State private var selectedDeletions: Set<HistoryLog.Deletion.ID> = []

    enum Page: String, CaseIterable {
        case sessions = "Sessions"
        case removed = "Removed Files"
    }

    init(model: HistoryModel, client: MoleClient) {
        self.client = client
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                LoadingState(title: "Reading History")
            case .failed(let message):
                FailureState(title: "Can’t Read the History", message: message) { Task { await model.load() } }
            case .ready:
                content
            }
        }
        .navigationTitle("History")
        .navigationSubtitle(subtitle)
        .task { await model.load() }
        .onChange(of: showing) { selectedDeletions.removeAll() }
        .onChange(of: model.phase) { if model.phase == .loading { selectedDeletions.removeAll() } }
        .toolbar { toolbar }
        .focusedSceneValue(\.sectionActions, [
            SectionAction(title: "Refresh", kind: .refresh, isEnabled: model.phase != .loading) {
                Task { await model.load() }
            },
            SectionAction(title: showing == .sessions ? "Show Removed Files" : "Show Sessions") {
                showing = showing == .sessions ? .removed : .sessions
            },
            SectionAction(title: model.showingPreviews ? "Hide Previews and Lookups" : "Show Previews and Lookups") {
                model.showingPreviews.toggle()
            },
        ])
    }

    /// These are Mole's latest entries, not lifetime totals — the subtitle
    /// says how many it looked at.
    private var subtitle: String {
        guard model.phase == .ready, let log = model.log else { return "" }
        let window = log.limit > 0 ? "Latest \(log.limit) entries" : "Latest entries"
        return "\(window) · \(log.deletions.count) removed · \(ByteString.format(model.reclaimedBytes))"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Show", selection: $showing) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }

        ToolbarItemGroup {
            Menu {
                Picker("Entries", selection: Binding(
                    get: { model.limit ?? 0 },
                    set: { model.limit = $0 == 0 ? nil : $0; Task { await model.load() } }
                )) {
                    Text("Default").tag(0)
                    ForEach(HistoryModel.limits, id: \.self) { Text("Latest \($0)").tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Show Previews and Lookups", isOn: Binding(
                    get: { model.showingPreviews }, set: { model.showingPreviews = $0 }
                ))
            } label: {
                Label("View Options", systemImage: "line.3.horizontal.decrease")
            }
            .help("How many entries to show, and whether to list dry runs")

            Button { Task { await model.load() } } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Read the history again (⌘R)")
            .disabled(model.phase == .loading)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let log = model.log, !log.sessions.isEmpty || !log.deletions.isEmpty {
            switch showing {
            case .sessions: sessions(log)
            case .removed: removed(log)
            }
        } else {
            ContentUnavailableView {
                Label("Nothing Removed Yet", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("When you clean or uninstall something, it shows up here.")
            }
        }
    }

    @ViewBuilder
    private func sessions(_ log: HistoryLog) -> some View {
        let rows = model.visibleSessions(log)
        if rows.isEmpty {
            ContentUnavailableView {
                Label("No Sessions", systemImage: "clock")
            } description: {
                Text("These entries are only previews and lookups that changed nothing. Turn on Show Previews and Lookups in View Options to list them.")
            }
        } else {
            Table(rows) {
                TableColumn("Command") { session in
                    Label {
                        Text(session.displayName)
                    } icon: {
                        Image(systemName: Self.symbol(for: session.command))
                            .foregroundStyle(Color.secondary)
                    }
                }
                .width(min: 140, ideal: 200)
                TableColumn("Started") { session in
                    Group {
                        if let date = Self.date(session.startedAt) {
                            Text(date, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                        } else {
                            Text(session.startedAt)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                .width(min: 130, ideal: 160)
                TableColumn("Result") { session in
                    if session.isComplete {
                        Text("Completed").foregroundStyle(.secondary)
                    } else {
                        Label("Interrupted", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                .width(min: 90, ideal: 110)
                TableColumn("Items") { session in
                    Text("\(session.items)")
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 50, ideal: 60, max: 80)
                TableColumn("Size") { session in
                    Text(ByteString.parse(session.size).map(ByteString.format) ?? (session.size.isEmpty ? "—" : session.size))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 84, max: 110)
            }
        }
    }

    /// Every removal says whether it can still be put back — this is the only
    /// place a person can find that out.
    private func removed(_ log: HistoryLog) -> some View {
        Table(log.deletions, selection: $selectedDeletions) {
            TableColumn("Name") { deletion in
                Text(URL(filePath: deletion.path).lastPathComponent)
                    .lineLimit(1)
            }
            .width(min: 140, ideal: 200)
            TableColumn("Recoverable") { deletion in
                if deletion.isRecoverable {
                    Label("In the Trash", systemImage: "trash")
                        .foregroundStyle(.green)
                } else {
                    Label("Deleted", systemImage: "xmark.bin")
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 100, ideal: 120)
            TableColumn("Status") { deletion in
                Text(deletion.status.isEmpty || deletion.status == "ok" ? "" : deletion.status)
                    .foregroundStyle(.orange)
            }
            .width(min: 50, ideal: 70, max: 120)
            TableColumn("Size") { deletion in
                Text(ByteString.format(deletion.bytes))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 84, max: 110)
            // Last and flexible, as in Finder: it takes the spare width and
            // truncates in the middle, so Size never scrolls out of view.
            TableColumn("Location") { deletion in
                Text(deletion.path.abbreviatingHome)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(deletion.path)
            }
            .width(min: 120)
        }
        .contextMenu(forSelectionType: HistoryLog.Deletion.ID.self) { ids in
            let chosen = log.deletions.filter { ids.contains($0.id) }
            if !chosen.isEmpty {
                let existing = chosen.map(\.path).filter { FileManager.default.fileExists(atPath: $0) }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(existing.map { URL(filePath: $0) })
                }
                .disabled(existing.isEmpty)
                Button(chosen.count == 1 ? "Copy Path" : "Copy Paths") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(chosen.map(\.path).joined(separator: "\n"), forType: .string)
                }
            }
        } primaryAction: { ids in
            let existing = log.deletions
                .filter { ids.contains($0.id) && FileManager.default.fileExists(atPath: $0.path) }
                .map { URL(filePath: $0.path) }
            if !existing.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(existing)
            }
        }
    }

    /// Mole writes local wall-clock times, "2026-11-12 14:04:38".
    private static let moleTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func date(_ text: String) -> Date? { moleTime.date(from: text) }

    static func symbol(for command: String) -> String {
        switch command {
        case let c where c.hasPrefix("clean"): "sparkles"
        case let c where c.hasPrefix("uninstall"): "square.grid.3x3"
        case let c where c.hasPrefix("optimize"): "wand.and.stars"
        case let c where c.hasPrefix("purge"): "shippingbox"
        case let c where c.hasPrefix("installer"): "arrow.down.app"
        default: "clock"
        }
    }
}
