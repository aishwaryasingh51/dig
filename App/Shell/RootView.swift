import SwiftUI
import DigKit

/// Sections of the app, in the order a tunnel gets dug: look around, clear the
/// way, then survey what is left.
enum DigSection: String, CaseIterable, Identifiable {
    case burrow, clean, analyze, apps, purge, installers, optimize, history, mole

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
        case .mole: "Mole"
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
        case .mole: "wrench.and.screwdriver"
        }
    }

    /// Sections that can delete things, flagged so the UI can mark them.
    var isDestructive: Bool {
        switch self {
        case .clean, .apps, .purge, .installers: true
        case .burrow, .analyze, .optimize, .history, .mole: false
        }
    }
}

struct RootView: View {
    /// Created once, by `RuntimeState`. Section views come and go with the
    /// selection; their models must not, or state and running work die on
    /// every navigation.
    let models: AppModels

    private var client: MoleClient { models.client }

    var body: some View {
        NavigationSplitView {
            List(DigSection.allCases, selection: Binding(
                get: { models.selection },
                set: { if let new = $0 { models.selection = new } }
            )) { section in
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
                .badge(models.badge(for: section).map { Text($0) })
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .listStyle(.sidebar)
            .tint(.digClay)
        } detail: {
            detail
                .frame(minWidth: 620, minHeight: 460)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if models.isUntestedVersion, let version = models.cliVersion {
                        UntestedVersionBanner(version: version)
                    }
                }
        }
        .tint(.digClay)
    }

    /// Exhaustive on purpose — no `default`. Adding a section to `DigSection`
    /// then has to fail the build rather than silently render a placeholder,
    /// which is how four sections sat in the sidebar doing nothing.
    @ViewBuilder
    private var detail: some View {
        switch models.selection {
        case .burrow:
            BurrowView(status: models.status)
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
        case .mole:
            MaintenanceView(model: models.maintenance)
        }
    }
}

/// Mole changed its contract several times between releases dig was built
/// against. On an unverified release dig keeps working but says so.
private struct UntestedVersionBanner: View {
    let version: String

    var body: some View {
        Label {
            Text("Mole \(version) hasn’t been tested with dig (tested: \(MoleCompatibility.testedSeries.map { $0 + ".x" }.joined(separator: ", "))). Previews still come from Mole, but review carefully before removing anything.")
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.digAmber)
        }
        .font(.callout)
        .foregroundStyle(Color.digText)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}
