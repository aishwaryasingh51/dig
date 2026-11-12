import SwiftUI
import DigKit

/// Runs `mo optimize` and streams its report.
///
/// Optimize works without privileges: the system-level steps are simply skipped
/// when there is no sudo session, exactly as `clean` degrades. That is why this
/// ships before the privileged helper — a partial optimize is useful, and the
/// screen says plainly which parts need more access.
@Observable
@MainActor
final class OptimizeModel {

    enum Phase: Equatable {
        case idle
        case running(dryRun: Bool)
        case finished(dryRun: Bool)
        /// Stopped by the user partway through. Steps already run stay run.
        case stopped(dryRun: Bool)
        case failed(String)
    }

    struct Line: Identifiable, Sendable {
        let id = UUID()
        let text: String
        /// `➤` section, `→` step, `◎` needs attention, `✓` already fine,
        /// `○` unchanged or skipped (Mole 1.71), `✗` failed.
        let marker: Character?

        init(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            marker = "➤→◎✓✗○".contains(trimmed.first ?? " ") ? trimmed.first : nil
            text = marker == nil ? trimmed : String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var lines: [Line] = []

    private let client: MoleClient
    let gate: OperationGate
    private var watch: MoleWatch<String>?
    private var pump: Task<Void, Never>?

    init(client: MoleClient, gate: OperationGate) {
        self.client = client
        self.gate = gate
    }

    /// A dry run changes nothing, so only a real run holds the gate.
    func canRun(dryRun: Bool) -> Bool {
        !isRunning && (dryRun || gate.isAvailable(to: .optimize))
    }

    func run(dryRun: Bool) {
        guard canRun(dryRun: dryRun) else { return }
        if !dryRun, !gate.claim(.optimize, onCancel: { [weak self] in self?.stop() }) { return }
        stop()
        lines = []
        phase = .running(dryRun: dryRun)

        var arguments = ["optimize"]
        if dryRun { arguments.append("--dry-run") }
        arguments += MoleOptions.debugArguments

        let watch = MoleStream.lines(
            MoleInvocation(
                executable: client.executable,
                arguments: arguments,
                environmentOverrides: ["HOME": client.home.path(percentEncoded: false)]
            )
        )
        self.watch = watch

        pump = Task { [weak self] in
            do {
                for try await raw in watch.stream {
                    guard !Task.isCancelled else { break }
                    let clean = raw.strippingANSI()
                    let visible = clean.trimmingCharacters(in: .whitespaces)
                    // Blank lines and Mole's ===== rules are terminal layout.
                    guard !visible.isEmpty, !visible.allSatisfy({ "=-─━".contains($0) }) else { continue }
                    self?.lines.append(Line(clean))
                }
                // stop() already reset state and released the gate; a
                // cancelled pump must not do either again, or it could free
                // the claim of a run started after it.
                guard !Task.isCancelled else { return }
                self?.phase = .finished(dryRun: dryRun)
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(ErrorText.describe(error))
            }
            if !dryRun { self?.gate.release(.optimize) }
        }
    }

    func stop() {
        if isRunning, case .running(let dryRun) = phase {
            if !dryRun { gate.release(.optimize) }
            phase = .stopped(dryRun: dryRun)
        }
        pump?.cancel()
        pump = nil
        watch?.stop()
        watch = nil
    }

    var isRunning: Bool { if case .running = phase { true } else { false } }

    private(set) var handoffError: String?

    /// The full optimize, system steps included. Mole asks for the admin
    /// password itself, which needs a real terminal; dig has no privileged
    /// helper, so it opens Terminal on `mo optimize`.
    func runWithAdminInTerminal() {
        handoffError = nil
        Task {
            do {
                try await TerminalHandoff.open(
                    executable: client.executable, arguments: ["optimize"], title: "Optimize with administrator access"
                )
            } catch {
                handoffError = ErrorText.describe(error)
            }
        }
    }
}


struct OptimizeView: View {
    let client: MoleClient
    @State private var model: OptimizeModel
    @State private var showingWhitelist = false

    init(model: OptimizeModel, client: MoleClient) {
        self.client = client
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                intro
            case .failed(let message) where model.lines.isEmpty:
                FailureState(title: "Optimize Didn’t Run", message: message) { model.run(dryRun: true) }
            default:
                log
            }
        }
        .navigationTitle("Optimize")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .focusedSceneValue(\.sectionActions, [
            model.isRunning
                ? SectionAction(title: "Stop") { model.stop() }
                : SectionAction(title: "Optimize", isEnabled: model.canRun(dryRun: false)) { model.run(dryRun: false) },
            SectionAction(title: "Preview", kind: .refresh, isEnabled: !model.isRunning) { model.run(dryRun: true) },
            SectionAction(title: "Skipped Steps…") { showingWhitelist = true },
            SectionAction(title: "Run in Terminal with Administrator Access…") { model.runWithAdminInTerminal() },
        ])
        .sheet(isPresented: $showingWhitelist) {
            WhitelistView(mode: .optimize, client: client)
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .idle: ""
        case .running(let dryRun): dryRun ? "Previewing…" : "Optimizing…"
        case .finished(let dryRun): dryRun ? "Preview complete — nothing was changed" : "Finished"
        case .stopped(let dryRun): dryRun ? "Preview stopped" : "Stopped — steps already run stay applied"
        case .failed: "Stopped with an error"
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button { showingWhitelist = true } label: {
                Label("Skipped Steps…", systemImage: "hand.raised")
            }
            .help("Choose maintenance steps Mole should skip")
        }

        ToolbarItem {
            Button { model.runWithAdminInTerminal() } label: {
                Label("Run in Terminal with Administrator Access…", systemImage: "terminal")
            }
            .help("Opens Terminal running “mo optimize”, which asks for your password and includes the system steps")
        }

        ToolbarSpacer(.fixed)

        if model.isRunning {
            ToolbarItem(placement: .primaryAction) {
                Button("Stop") { model.stop() }
                    .help("Stop partway through")
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Preview") { model.run(dryRun: true) }
                    .help("Show what Optimize would do, without changing anything")
                Button("Optimize") { model.run(dryRun: false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canRun(dryRun: false))
                    .help("Run the steps that don’t need administrator access")
            }
        }
    }

    private var intro: some View {
        ContentUnavailableView {
            Label("Refresh Caches and Services", systemImage: "wand.and.stars")
        } description: {
            Text("Flushes DNS, rebuilds icon and Quick Look caches, repairs file associations and optimizes system databases.")
            Text("Here, steps that need administrator access are skipped. To include them, run it in Terminal, where Mole asks for your password.")
                .font(.callout)
            if let error = model.handoffError {
                Text(error).font(.callout).foregroundStyle(.red)
            }
        } actions: {
            Button("Preview") { model.run(dryRun: true) }
            Button("Optimize") { model.run(dryRun: false) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canRun(dryRun: false))
        }
    }

    private var log: some View {
        ScrollViewReader { proxy in
            List {
                if case .failed(let message) = model.phase {
                    Notice(kind: .warning, title: "Optimize stopped with an error", message: message)
                        .listRowSeparator(.hidden)
                }
                ForEach(model.lines) { line in
                    LogRow(line: line)
                        .id(line.id)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.inset)
            .onChange(of: model.lines.count) {
                if let last = model.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }
}

/// One line of Mole's report. `➤` opens a section; `→` is a step; `✓`
/// already fine; `◎` needs attention; `✗` failed.
private struct LogRow: View {
    let line: OptimizeModel.Line

    var body: some View {
        if line.marker == "➤" {
            Text(line.text)
                .font(.headline)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
        } else {
            Label {
                Text(line.text)
                    .foregroundStyle(line.marker == nil ? .secondary : .primary)
                    .textSelection(.enabled)
            } icon: {
                icon
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch line.marker {
        case "✓":
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case "◎":
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        case "✗":
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        // `Color.secondary`, not `.secondary`: a List tints label icons with
        // the accent, and the hierarchical style would come out clay.
        case "→":
            Image(systemName: "arrow.right.circle").foregroundStyle(Color.secondary)
        case "○":
            Image(systemName: "minus.circle").foregroundStyle(Color.secondary)
        default:
            Image(systemName: "circle").hidden()
        }
    }
}
