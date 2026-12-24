import SwiftUI
import DigKit

/// Sections of the app, in sidebar order. ⌘1–⌘9 follow this order.
enum DigSection: String, CaseIterable, Identifiable {
    case burrow, clean, purge, installers, apps, analyze, history, optimize, mole

    var id: String { rawValue }

    var title: String {
        switch self {
        case .burrow: "Burrow"
        case .clean: "Clean"
        case .purge: "Purge"
        case .installers: "Installers"
        case .apps: "Apps"
        case .analyze: "Analyze"
        case .history: "History"
        case .optimize: "Optimize"
        case .mole: "Maintenance"
        }
    }

    var symbol: String {
        switch self {
        case .burrow: "gauge.with.dots.needle.67percent"
        case .clean: "sparkles"
        case .purge: "shippingbox"
        case .installers: "arrow.down.app"
        case .apps: "square.grid.3x3"
        case .analyze: "chart.pie"
        case .history: "clock.arrow.circlepath"
        case .optimize: "wand.and.stars"
        case .mole: "wrench.and.screwdriver"
        }
    }

    /// Sidebar groups. Apple: no more than two levels, succinct labels.
    enum Group: CaseIterable {
        case overview, freeUpSpace, inspect, maintain

        var title: String? {
            switch self {
            case .overview: nil
            case .freeUpSpace: "Free Up Space"
            case .inspect: "Inspect"
            case .maintain: "Maintain"
            }
        }

        var sections: [DigSection] {
            DigSection.allCases.filter { $0.group == self }
        }
    }

    var group: Group {
        switch self {
        case .burrow: .overview
        case .clean, .purge, .installers, .apps: .freeUpSpace
        case .analyze, .history: .inspect
        case .optimize, .mole: .maintain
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
            List(selection: Binding(
                get: { models.selection },
                set: { if let new = $0 { models.selection = new } }
            )) {
                ForEach(DigSection.Group.allCases, id: \.self) { group in
                    if let title = group.title {
                        Section(title) { rows(group.sections) }
                    } else {
                        rows(group.sections)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 280)
        } detail: {
            detail
                .frame(minWidth: 640, minHeight: 480)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        if let recovery = models.recovery {
                            RecoveryBanner(recovery: recovery, dismiss: { models.dismissRecovery() }, repair: { models.repairRecovery() })
                        }
                        if models.isUntestedVersion, let version = models.cliVersion {
                            UntestedVersionNotice(version: version)
                        }
                    }
                }
        }
    }

    private func rows(_ sections: [DigSection]) -> some View {
        ForEach(sections) { section in
            Label {
                HStack {
                    Text(section.title)
                    Spacer(minLength: 4)
                    // The section doing work keeps showing it from anywhere.
                    if models.gate.active == section {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityLabel("Running")
                    }
                }
            } icon: {
                Image(systemName: section.symbol)
            }
            .badge(models.badge(for: section).map { Text($0) })
            .tag(section)
        }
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
            CleanView(model: models.clean, client: client) { models.selection = .history }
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
private struct UntestedVersionNotice: View {
    let version: String

    var body: some View {
        Notice(
            kind: .warning,
            title: "This cleanup engine (\(version)) hasn’t been tested with dig",
            message: "dig is tested with versions \(MoleCompatibility.testedSeries.map { $0 + ".x" }.joined(separator: ", ")). Review carefully before removing anything."
        )
        .padding(.horizontal, DigMetrics.pagePadding)
        .padding(.top, DigMetrics.spacing)
    }
}

/// After a crash mid-clean, what dig did about the person's protected list.
/// A failure blocks Clean until a repair succeeds.
private struct RecoveryBanner: View {
    let recovery: RecoveryNotice
    let dismiss: () -> Void
    let repair: () -> Void

    var body: some View {
        Notice(
            kind: recovery.isFailure ? .warning : .info,
            title: recovery.isFailure ? "Your protected list needs checking" : "Your protected list was restored",
            message: recovery.text
        ) {
            if recovery.isFailure {
                Button("Try Repair Again", action: repair)
            } else {
                Button("OK", action: dismiss)
            }
        }
        .padding(.horizontal, DigMetrics.pagePadding)
        .padding(.top, DigMetrics.spacing)
    }
}
