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
    /// Mole's mandatory set: applied whatever is saved, so shown locked.
    private(set) var mandatory: [String] = []
    /// No saved file yet: what is ticked is Mole's defaults, and saving any
    /// change replaces them with exactly the saved set.
    private(set) var usingDefaults = false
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
            mandatory = try await whitelist.alwaysProtected(mode)
            let saved = Set(try await whitelist.saved(mode))
            let offered = Set(items.map(\.pattern))
            custom = saved.subtracting(offered).sorted()
            usingDefaults = !whitelist.hasSavedFile(mode)
            selected = saved
            original = saved
            phase = .ready
        } catch {
            phase = .failed(ErrorText.describe(error))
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
            usingDefaults = false
            phase = .ready
        } catch {
            phase = .failed(ErrorText.describe(error))
        }
    }

    /// Mole stores Finder-metadata and .DS_Store protection as sentinel words, not paths.
    static func displayName(for pattern: String) -> String {
        switch pattern {
        case "FINDER_METADATA": "Finder metadata (._*)"
        case "DS_STORE": ".DS_Store files"
        default: pattern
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
            VStack(alignment: .leading, spacing: 4) {
                Text(model.mode.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(model.mode.explanation)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)

            Group {
                switch model.phase {
                case .loading:
                    LoadingState(title: "Reading the List")
                case .saving:
                    LoadingState(title: "Saving")
                case .blocked:
                    ContentUnavailableView {
                        Label("A Clean Is Running", systemImage: "lock")
                    } description: {
                        Text("dig is holding temporary protections in this same file while it cleans. Editing now would drop them partway through.")
                    }
                case .failed(let message):
                    FailureState(title: "Can’t Read the List", message: message) { Task { await model.load() } }
                case .ready:
                    form
                }
            }
            .frame(maxHeight: .infinity)

            Divider()
            HStack {
                if model.phase == .ready {
                    Text("\(model.selected.count) protected")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.isDirty {
                    Button("Revert") { model.revert() }
                }
                Button(model.isDirty ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if model.phase == .ready {
                    Button("Save") { Task { await model.save() } }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.isDirty)
                }
            }
            .padding(16)
        }
        .frame(width: 600, height: 580)
        .task { await model.load() }
    }

    private var form: some View {
        Form {
            if model.usingDefaults, model.mode == .clean {
                Section {
                    Notice(
                        kind: .info,
                        title: "The defaults are in force",
                        message: "You haven’t saved a list yet, so what’s ticked is the defaults. Saving any change makes your saved list the complete set, replacing the defaults."
                    )
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if !model.custom.isEmpty {
                Section("Added Outside dig") {
                    ForEach(model.custom, id: \.self) { pattern in
                        row(name: WhitelistModel.displayName(for: pattern), pattern: nil, toggling: pattern)
                    }
                }
            }
            if !model.mandatory.isEmpty {
                Section {
                    ForEach(model.mandatory, id: \.self) { pattern in
                        LabeledContent {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        } label: {
                            Text(WhitelistModel.displayName(for: pattern))
                                .font(.callout.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .help("Always protected, whatever you save.")
                        .accessibilityValue("always protected")
                    }
                } header: {
                    Text("Always Protected")
                } footer: {
                    Text("These apply whatever you save.")
                }
            }
            ForEach(model.grouped, id: \.category) { group in
                Section(group.category) {
                    ForEach(group.items) { item in
                        row(name: item.name, pattern: item.pattern, toggling: item.pattern)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(name: String, pattern: String?, toggling key: String) -> some View {
        Toggle(isOn: Binding(get: { model.isSelected(key) }, set: { _ in model.toggle(key) })) {
            Text(name)
                .font(pattern == nil ? .body.monospaced() : .body)
                .lineLimit(1)
                .truncationMode(.middle)
            if let pattern {
                Text(pattern)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .accessibilityValue(model.isSelected(key) ? "protected" : "not protected")
    }
}
