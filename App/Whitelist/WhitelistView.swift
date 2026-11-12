import SwiftUI
import DigKit

/// `mo clean --whitelist` and `mo optimize --whitelist`.
@Observable
@MainActor
final class WhitelistModel {

    enum Phase: Equatable {
        case loading
        case ready
        case saving
        case blocked
        case failed(String)
    }

    let mode: MoleWhitelist.Mode
    private(set) var phase: Phase = .loading
    private(set) var items: [MoleWhitelist.Item] = []
    /// Patterns saved in Mole's config that are not in its offered list —
    /// hand-edited entries, or ones from a newer CLI. Shown, never silently
    /// dropped, because saving rewrites the whole file.
    private(set) var custom: [String] = []
    private(set) var selected: Set<String> = []
    private var original: Set<String> = []

    private let whitelist: MoleWhitelist

    init(mode: MoleWhitelist.Mode, client: MoleClient) {
        self.mode = mode
        self.whitelist = MoleWhitelist(executable: client.executable, home: client.home)
    }

    var isDirty: Bool { selected != original }

    var grouped: [(category: String, items: [MoleWhitelist.Item])] {
        Dictionary(grouping: items, by: \.categoryTitle)
            .map { (category: $0.key, items: $0.value) }
            .sorted { $0.category < $1.category }
    }

    func isSelected(_ pattern: String) -> Bool { selected.contains(pattern) }

    func toggle(_ pattern: String) {
        if selected.contains(pattern) { selected.remove(pattern) } else { selected.insert(pattern) }
    }

    func load() async {
        // dig applies a temporary block to this same file during a clean.
        // Editing now would drop it mid-run, and would also present those
        // temporary entries as the user's own.
        if mode == .clean, MoleWhitelist.isCleanSessionActive() {
            phase = .blocked
            return
        }
        phase = .loading
        do {
            items = try await whitelist.availableItems(mode)
            let saved = Set(try await whitelist.saved(mode))
            let offered = Set(items.map(\.pattern))
            custom = saved.subtracting(offered).sorted()
            selected = saved
            original = saved
            phase = .ready
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    func save() async {
        guard phase == .ready else { return }
        // Checked again here, not only on open: a clean could have started
        // since, and a save now would drop its temporary block mid-run.
        if mode == .clean, MoleWhitelist.isCleanSessionActive() {
            phase = .blocked
            return
        }
        phase = .saving
        do {
            // Mole rewrites the file wholesale, so custom entries must be
            // passed back or they would be silently deleted.
            try await whitelist.save(Array(selected), mode: mode)
            original = selected
            phase = .ready
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    func revert() { selected = original }
}

struct WhitelistView: View {
    let client: MoleClient
    @State private var model: WhitelistModel
    @Environment(\.dismiss) private var dismiss

    init(mode: MoleWhitelist.Mode, client: MoleClient) {
        self.client = client
        _model = State(initialValue: WhitelistModel(mode: mode, client: client))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.digFur)

            switch model.phase {
            case .loading:
                busy("Reading Mole's whitelist…")
            case .saving:
                busy("Saving…")
            case .blocked:
                blocked
            case .failed(let message):
                failure(message)
            case .ready:
                list
                footer
            }
        }
        .frame(width: 620, height: 560)
        .background(Color.digBackground)
        .task { await model.load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.mode.title)
                .font(.headline)
                .foregroundStyle(Color.digText)
            Text(model.mode.explanation)
                .font(.callout)
                .foregroundStyle(Color.digTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !model.custom.isEmpty {
                    section("Added outside dig") {
                        ForEach(model.custom, id: \.self) { pattern in
                            row(name: pattern, pattern: pattern, monospaced: true)
                        }
                    }
                }
                ForEach(model.grouped, id: \.category) { group in
                    section(group.category) {
                        ForEach(group.items) { item in
                            row(name: item.name, pattern: item.pattern, monospaced: false)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.digTextSecondary)
            VStack(spacing: 4) { content() }
        }
    }

    private func row(name: String, pattern: String, monospaced: Bool) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { model.isSelected(pattern) },
                set: { _ in model.toggle(pattern) }
            )) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(monospaced ? .callout.monospaced() : .callout)
                    .foregroundStyle(Color.digText)
                    .lineLimit(1)
                if !monospaced {
                    Text(pattern)
                        .font(.caption.monospaced())
                        .foregroundStyle(Color.digTextSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 8)
        .contentShape(.rect)
        .onTapGesture { model.toggle(pattern) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(model.isSelected(pattern) ? "protected" : "not protected")
        .accessibilityAddTraits(.isButton)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("\(model.selected.count) protected")
                .font(.callout)
                .foregroundStyle(Color.digTextSecondary)
            Spacer(minLength: 8)
            if model.isDirty {
                Button("Revert") { model.revert() }
                    .buttonStyle(.glass)
            }
            Button("Close") { dismiss() }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
            Button("Save") { Task { await model.save() } }
                .buttonStyle(.glassProminent)
                .tint(.digClay)
                .disabled(!model.isDirty)
        }
        .padding(14)
        .background(.bar)
    }

    private func busy(_ title: String) -> some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(title).foregroundStyle(Color.digTextSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var blocked: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock")
                .font(.system(size: 38))
                .foregroundStyle(Color.digAmber)
            Text("A cleanup is running")
                .font(.headline)
                .foregroundStyle(Color.digText)
            Text("dig is holding temporary protections in this same file while it cleans.\nEditing now would drop them partway through.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
            Button("Close") { dismiss() }
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 38))
                .foregroundStyle(Color.digAmber)
            Text("Could not reach Mole's whitelist")
                .font(.headline)
                .foregroundStyle(Color.digText)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.digTextSecondary)
                .frame(maxWidth: 460)
            Button("Try again") { Task { await model.load() } }
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
