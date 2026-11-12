import SwiftUI
import DigKit

/// Sections of the app, in the order a tunnel gets dug: look around, clear the
/// way, then survey what is left.
enum DigSection: String, CaseIterable, Identifiable {
    case burrow, clean, analyze, apps, purge, installers, optimize, history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .burrow: "Burrow"
        case .clean: "Clean"
        case .analyze: "Analyze"
        case .apps: "Apps"
        case .purge: "Purge"
        case .installers: "Installers"
        case .optimize: "Optimize"
        case .history: "History"
        }
    }

    var symbol: String {
        switch self {
        case .burrow: "chart.bar.xaxis.ascending"
        case .clean: "sparkles"
        case .analyze: "chart.pie"
        case .apps: "square.grid.3x3"
        case .purge: "shippingbox"
        case .installers: "arrow.down.app"
        case .optimize: "speedometer"
        case .history: "clock.arrow.circlepath"
        }
    }

    /// Sections that can delete things, flagged so the UI can mark them.
    var isDestructive: Bool {
        switch self {
        case .clean, .apps, .purge, .installers: true
        case .burrow, .analyze, .optimize, .history: false
        }
    }
}

struct RootView: View {
    let client: MoleClient
    @State private var selection: DigSection = .burrow
    /// Created once. Section views come and go with the selection; their
    /// models must not, or state and running work die on every navigation.
    @State private var models: AppModels

    init(client: MoleClient) {
        self.client = client
        _models = State(initialValue: AppModels(client: client))
    }

    var body: some View {
        NavigationSplitView {
            List(DigSection.allCases, selection: $selection) { section in
                NavigationLink(value: section) {
                    HStack {
                        Label(section.title, systemImage: section.symbol)
                        Spacer(minLength: 4)
                        if models.gate.active == section {
                            ProgressView()
                                .controlSize(.mini)
                                .accessibilityLabel("Running")
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .listStyle(.sidebar)
            .tint(.digClay)
        } detail: {
            detail
                .frame(minWidth: 620, minHeight: 460)
        }
        .tint(.digClay)
    }

    /// Exhaustive on purpose — no `default`. Adding a section to `DigSection`
    /// then has to fail the build rather than silently render a placeholder,
    /// which is how four sections sat in the sidebar doing nothing.
    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .burrow:
            BurrowView(client: client)
        case .clean:
            CleanView(model: models.clean, client: client)
        case .analyze:
            AnalyzeView(model: models.analyze, client: client)
        case .apps:
            AppsView(model: models.apps, client: client)
        case .purge:
            SweepView(model: models.purge)
        case .installers:
            SweepView(model: models.installers)
        case .optimize:
            OptimizeView(model: models.optimize, client: client)
        case .history:
            HistoryView(model: models.history, client: client)
        }
    }
}
