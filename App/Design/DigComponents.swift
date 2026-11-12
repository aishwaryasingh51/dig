import SwiftUI

/// The handful of building blocks every screen is made from.
///
/// Liquid Glass belongs to the navigation and control layer — sidebar, toolbar,
/// controls, sheets — which the system draws. Content is never glass (Apple:
/// "Don't use Liquid Glass in the content layer"). So the content layer here is
/// native containers (`List`, `Table`, `Form`, `ContentUnavailableView`) plus
/// two flat pieces for what those don't cover: a `Tile` and a `Notice`. Both
/// use the system's fill colours, which adapt to appearance, Increase Contrast
/// and the Liquid Glass transparency setting on their own.
enum DigMetrics {
    /// Inset of a scrolling page's content from the window edges.
    static let pagePadding: CGFloat = 20
    /// Gap between tiles, notices and other blocks on a page.
    static let spacing: CGFloat = 12
    /// One radius for every flat content surface, concentric enough with the
    /// window's own corners at the page inset.
    static let cornerRadius: CGFloat = 12
    /// Every dashboard tile is this tall, whatever it holds.
    static let tileHeight: CGFloat = 150
    /// Narrowest a dashboard column gets before the grid drops a column.
    static let tileMinWidth: CGFloat = 220
}

// MARK: - Surfaces

extension View {
    /// A flat, rounded content surface — the content-layer counterpart of
    /// glass. Used by `Tile` and `Notice`; reach for those first.
    func digSurface() -> some View {
        background(.fill.quaternary, in: .rect(cornerRadius: DigMetrics.cornerRadius, style: .continuous))
    }
}

/// A fixed-size dashboard tile: a caption, then whatever it shows.
///
/// The height is fixed (`DigMetrics.tileHeight`) so a grid of tiles stays a
/// grid: every row lines up whatever each tile holds. Content that would not
/// fit belongs in a different tile, not a taller one.
struct Tile<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            content
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: DigMetrics.tileHeight, maxHeight: DigMetrics.tileHeight, alignment: .topLeading)
        .digSurface()
    }
}

/// An inline message above a screen's content: something the person should
/// know before acting, never something decorative.
struct Notice<Actions: View>: View {
    enum Kind {
        case info, warning

        var symbol: String {
            switch self {
            case .info: "info.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            }
        }

        var color: Color {
            switch self {
            case .info: .secondary
            case .warning: .orange
            }
        }
    }

    let kind: Kind
    let title: String
    var message: String? = nil
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: kind.symbol)
                .foregroundStyle(kind.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                if let message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            actions
                .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .digSurface()
        .accessibilityElement(children: .combine)
    }
}

extension Notice where Actions == EmptyView {
    init(kind: Kind, title: String, message: String? = nil) {
        self.init(kind: kind, title: title, message: message) { EmptyView() }
    }
}

// MARK: - Whole-screen states

/// Work in progress with no known duration.
struct LoadingState: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        ContentUnavailableView {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text(title)
                    .font(.title3.weight(.semibold))
            }
        } description: {
            if let detail { Text(detail) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Something failed. Says what, and offers the one thing that might fix it.
struct FailureState: View {
    let title: String
    let message: String
    var retryTitle = "Try Again"
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
                .textSelection(.enabled)
        } actions: {
            Button(retryTitle, action: retry)
        }
    }
}
