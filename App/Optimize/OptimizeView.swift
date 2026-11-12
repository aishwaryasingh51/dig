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
        /// `➤` section, `→` step, `◎` needs attention, `✓` already fine.
        let marker: Character?

        init(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            marker = "➤→◎✓✗".contains(trimmed.first ?? " ") ? trimmed.first : nil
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
                    guard !clean.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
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
        VStack(spacing: 0) {
            if case .idle = model.phase {
                intro
            } else {
                log
                footer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
        .navigationTitle("Optimize")
        .toolbar {
            ToolbarItem {
                Button { showingWhitelist = true } label: {
                    Label("Skipped steps", systemImage: "hand.raised")
                }
                .help("Choose maintenance steps Mole should skip")
            }
        }
        .sheet(isPresented: $showingWhitelist) {
            WhitelistView(mode: .optimize, client: client)
        }
    }

    private var intro: some View {
        VStack(spacing: 14) {
            Image(systemName: "speedometer")
                .font(.system(size: 44))
                .foregroundStyle(Color.digNose)
            Text("Refresh caches and services")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text("Flushes DNS, rebuilds icon and QuickLook caches, repairs file\nassociations and optimises system databases.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
            Text("Run here, steps that need administrator access are skipped. To include them, run it in Terminal, where Mole asks for your password.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digAmber)
                .frame(maxWidth: 440)
            Button("Run with administrator access in Terminal…") { model.runWithAdminInTerminal() }
                .buttonStyle(.link)
                .help("Opens Terminal running “mo optimize”")
            if let error = model.handoffError {
                Text(error).font(.caption).foregroundStyle(Color.digRust)
            }

            HStack(spacing: 10) {
                Button("Preview") { model.run(dryRun: true) }
                    .buttonStyle(.glass)
                Button("Optimize") { model.run(dryRun: false) }
                    .buttonStyle(.glassProminent)
                    .tint(.digClay)
                    .disabled(!model.canRun(dryRun: false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var log: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(model.lines) { line in
                        LogRow(line: line).id(line.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .onChange(of: model.lines.count) {
                if let last = model.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            switch model.phase {
            case .running(let dryRun):
                ProgressView().controlSize(.small)
                Text(dryRun ? "Previewing…" : "Optimizing…")
                    .foregroundStyle(Color.digTextSecondary)
            case .finished(let dryRun):
                Image(systemName: "checkmark.circle").foregroundStyle(Color.digMoss)
                Text(dryRun ? "Preview complete — nothing was changed" : "Finished")
                    .foregroundStyle(Color.digText)
            case .stopped(let dryRun):
                Image(systemName: "stop.circle").foregroundStyle(Color.digAmber)
                Text(dryRun ? "Preview stopped" : "Stopped — steps already run stay applied")
                    .foregroundStyle(Color.digText)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.digAmber)
                Text(message)
                    .foregroundStyle(Color.digTextSecondary)
                    .lineLimit(2)
            case .idle:
                EmptyView()
            }

            Spacer(minLength: 8)

            if model.isRunning {
                Button("Stop") { model.stop() }
                    .buttonStyle(.glass)
            } else {
                Button("Preview") { model.run(dryRun: true) }
                    .buttonStyle(.glass)
                Button("Optimize") { model.run(dryRun: false) }
                    .buttonStyle(.glassProminent)
                    .tint(.digClay)
                    .disabled(!model.canRun(dryRun: false))
            }
        }
        .padding(14)
        .background(.bar)
    }
}

private struct LogRow: View {
    let line: OptimizeModel.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch line.marker {
            case "➤":
                Image(systemName: "chevron.right.circle.fill").foregroundStyle(Color.digClay)
            case "✓":
                Image(systemName: "checkmark").foregroundStyle(Color.digMoss)
            case "◎":
                Image(systemName: "info.circle").foregroundStyle(Color.digAmber)
            case "✗":
                Image(systemName: "xmark").foregroundStyle(Color.digRust)
            case "→":
                Image(systemName: "arrow.right").foregroundStyle(Color.digTextSecondary)
            default:
                Image(systemName: "circle.fill").foregroundStyle(.clear).frame(width: 1)
            }

            Text(line.text)
                .font(line.marker == "➤" ? .callout.weight(.semibold) : .callout)
                .foregroundStyle(line.marker == "➤" ? Color.digText : Color.digTextSecondary)
                .textSelection(.enabled)
        }
        .font(.caption)
        .padding(.leading, line.marker == "➤" ? 0 : 14)
        .accessibilityElement(children: .combine)
    }
}
