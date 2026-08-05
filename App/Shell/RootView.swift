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

    var body: some View {
        NavigationSplitView {
            List(DigSection.allCases, selection: $selection) { section in
                NavigationLink(value: section) {
                    Label(section.title, systemImage: section.symbol)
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

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .burrow:
            BurrowView(client: client)
        case .clean:
            CleanView(client: client)
        case .analyze:
            AnalyzeView(client: client)
        case .apps:
            AppsView(client: client)
        default:
            ComingSoonView(section: selection)
        }
    }
}

/// Honest placeholder — dig ships sections as they are finished rather than
/// showing dead controls that do nothing.
private struct ComingSoonView: View {
    let section: DigSection

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: section.symbol)
                .font(.system(size: 42))
                .foregroundStyle(Color.digNose)
            Text(section.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.digText)
            Text("Not dug out yet.")
                .foregroundStyle(Color.digTextSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.digBackground)
        .navigationTitle(section.title)
    }
}
