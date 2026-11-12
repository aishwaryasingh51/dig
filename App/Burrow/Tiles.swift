import SwiftUI
import DigKit

/// The burrow entrance: a ring that fills as the system stays healthy.
struct HealthRing: View {
    let score: Int
    let caption: String

    private var fraction: Double { Double(max(0, min(100, score))) / 100 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.digFur.opacity(0.35), lineWidth: 10)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    Color.digHealth(score),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.6), value: fraction)

            VStack(spacing: 2) {
                Text("\(score)")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                    .foregroundStyle(Color.digText)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)
            }
        }
        .frame(width: 132, height: 132)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("System health")
        .accessibilityValue("\(score) out of 100, \(caption)")
    }
}

/// A cross-section of turned earth: the series fills from below.
struct Sparkline: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(values.count - 1)

            var line = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(
                    x: CGFloat(index) * step,
                    y: size.height * (1 - CGFloat(value))
                )
                index == 0 ? line.move(to: point) : line.addLine(to: point)
            }

            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()

            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.35), tint.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.stroke(line, with: .color(tint), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

/// The standard dashboard tile: a headline number over a trend.
struct MetricTile: View {
    let title: String
    let symbol: String
    let value: String
    var detail: String?
    var series: [Double] = []
    var tint: Color = .digClay

    /// Spoken stand-in for the sparkline, which is hidden from VoiceOver.
    private var trend: String? {
        guard series.count > 1, let first = series.first, let last = series.last else { return nil }
        let change = last - first
        if abs(change) < 0.05 { return "trend steady" }
        return change > 0 ? "trend rising" : "trend falling"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.digTextSecondary)
                .labelStyle(.titleAndIcon)

            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .contentTransition(.numericText())
                .foregroundStyle(Color.digText)

            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.digTextSecondary)
            }

            if series.count > 1 {
                Sparkline(values: series, tint: tint)
                    .frame(height: 34)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .digCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue([value, detail, trend].compactMap(\.self).joined(separator: ", "))
    }
}

/// Per-core load, drawn as columns of soil.
struct CoreBars: View {
    let perCore: [Double]

    private var summary: String {
        guard !perCore.isEmpty else { return "no data" }
        let average = perCore.reduce(0, +) / Double(perCore.count)
        let busiest = perCore.max() ?? 0
        return "\(perCore.count) cores, average \(Int(average.rounded())) percent, busiest \(Int(busiest.rounded())) percent"
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(perCore.enumerated()), id: \.offset) { _, load in
                let fraction = min(max(load / 100, 0.02), 1)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.digLoad(load / 100))
                    .frame(height: 30 * fraction)
                    .frame(maxHeight: 30, alignment: .bottom)
                    .animation(.smooth(duration: 0.5), value: fraction)
            }
        }
        .frame(height: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Per-core load")
        .accessibilityValue(summary)
    }
}

/// Storage as a stratum: used earth over free space.
struct DiskTile: View {
    let disk: SystemStatus.Disk

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(disk.mount, systemImage: "internaldrive")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.digTextSecondary)

            Text(ByteString.format(disk.free))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.digText)
            Text("free of \(ByteString.format(disk.total))")
                .font(.caption)
                .foregroundStyle(Color.digTextSecondary)

            GeometryReader { geometry in
                let fraction = min(max(disk.usedPercent / 100, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.digFur.opacity(0.35))
                    Capsule()
                        .fill(Color.digLoad(fraction))
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .digCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Disk \(disk.mount)")
        .accessibilityValue("\(ByteString.format(disk.free)) free of \(ByteString.format(disk.total)), \(Int(disk.usedPercent.rounded())) percent used")
    }
}

/// Busiest processes — the things doing the digging.
struct ProcessTable: View {
    let processes: [SystemStatus.TopProcess]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Busiest processes", systemImage: "list.bullet.indent")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.digTextSecondary)
                .accessibilityAddTraits(.isHeader)

            ForEach(processes.prefix(5)) { process in
                HStack(spacing: 12) {
                    Text(process.name)
                        .font(.callout)
                        .foregroundStyle(Color.digText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 8)

                    // A proportional bar makes the ranking readable at a glance
                    // instead of forcing a number comparison.
                    Capsule()
                        .fill(Color.digLoad(process.cpu / 100).opacity(0.7))
                        .frame(width: max(2, min(60, 60 * process.cpu / 100)), height: 4)
                        .frame(width: 60, alignment: .leading)
                        .accessibilityHidden(true)

                    // One Text, not a number plus a detached "%" — the HStack
                    // spacing between them read as a stray gap. Fixed width so
                    // the column stays aligned as values change.
                    Text("\(process.cpu, specifier: "%.1f")%")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Color.digLoad(process.cpu / 100))
                        .frame(width: 56, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(process.name)
                .accessibilityValue("\(process.cpu.formatted(.number.precision(.fractionLength(1)))) percent processor")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .digCard()
    }
}
