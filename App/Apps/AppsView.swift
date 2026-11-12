import SwiftUI
import DigKit

/// Installed applications, with Mole's uninstaller behind a mandatory preview.
struct AppsView: View {
    let client: MoleClient
    @State private var model: AppsModel

    init(client: MoleClient) {
        self.client = client
        _model = State(initialValue: AppsModel(client: client))
    }

    private let columns = [GridItem(.adaptive(minimum: 260), spacing: 12)]

    var body: some View {
        Group {
            switch model.phase {
            case .idle, .loading:
                Busy()
            case .failed(let message):
                Failure(message: message) { Task { await model.load() } }
            case .ready:
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
        .navigationTitle("Apps")
        .task { if model.phase == .idle { await model.load() } }
        .sheet(isPresented: showingRemoval) {
            RemovalSheet(model: model)
        }
    }

    private var showingRemoval: Binding<Bool> {
        Binding(
            get: { model.removal != .none },
            set: { if !$0 { model.cancelRemoval() } }
        )
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.digTextSecondary)
                TextField("Search apps", text: Binding(
                    get: { model.search }, set: { model.search = $0 }
                ))
                .textFieldStyle(.plain)
                Spacer(minLength: 8)
                Text("\(model.filtered.count) apps · \(ByteString.format(model.totalBytes))")
                    .font(.callout)
                    .foregroundStyle(Color.digTextSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            ScrollView {
                DigGlassGroup(spacing: 12) {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(model.filtered) { app in
                            AppCard(app: app, icon: model.icon(for: app)) {
                                Task { await model.preview(app) }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }
}

private struct AppCard: View {
    let app: AppInventoryItem
    let icon: NSImage?
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app.dashed")
                        .resizable()
                        .foregroundStyle(Color.digFur)
                }
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.digText)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(app.size)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.digTextSecondary)
                    if app.isHomebrew {
                        Text("Homebrew")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.digCopper.opacity(0.25), in: .capsule)
                            .foregroundStyle(Color.digCopper)
                    }
                }
            }

            Spacer(minLength: 4)

            Button(action: remove) {
                Image(systemName: "trash")
            }
            .buttonStyle(.glass)
            .help("Preview what removing \(app.name) would delete")
        }
        .padding(12)
        .digInteractiveCard(cornerRadius: 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(app.name)
        .accessibilityValue("\(app.size)\(app.isHomebrew ? ", Homebrew" : "")")
    }
}

/// The uninstall flow. A preview is not skippable: Mole removes leftovers
/// scattered well outside the bundle, and this is the only place the user sees
/// what those are before agreeing.
private struct RemovalSheet: View {
    let model: AppsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.removal {
            case .previewing:
                header("Checking what would be removed…")
                ProgressView().frame(maxWidth: .infinity)

            case .preview(let output):
                header("Removing \(model.selected?.name ?? "this app") would delete:")
                ScrollView {
                    Text(output.isEmpty ? "Mole reported nothing to remove." : output)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Color.digText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 280)
                .padding(10)
                .digCard(cornerRadius: 10)

                Text("Mole moves the app and these leftovers to the Trash, so you can put them back until you empty it. Anything Mole cannot move is left in place and reported.")
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)

                HStack {
                    Button("Cancel") { model.cancelRemoval() }
                        .buttonStyle(.glass)
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Move to Trash") { Task { await model.confirmRemoval() } }
                        .buttonStyle(.glassProminent)
                        .tint(.digRust)
                }

            case .removing:
                header("Removing…")
                ProgressView().frame(maxWidth: .infinity)

            case .removed(let name):
                header("\(name) removed")
                Text("Check History for exactly what went.")
                    .font(.callout)
                    .foregroundStyle(Color.digTextSecondary)
                HStack {
                    Spacer()
                    Button("Done") { model.cancelRemoval() }
                        .buttonStyle(.glassProminent)
                        .tint(.digClay)
                }

            case .failed(let message):
                header("That did not go through")
                Text(message)
                    .font(.callout)
                    .foregroundStyle(Color.digTextSecondary)
                HStack {
                    Spacer()
                    Button("Close") { model.cancelRemoval() }
                        .buttonStyle(.glass)
                }

            case .none:
                EmptyView()
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(Color.digBackground)
    }

    private func header(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Color.digText)
    }
}

private struct Busy: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("Taking stock of what is installed…")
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
            Text("Could not list your apps")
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
