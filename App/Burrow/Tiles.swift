import SwiftUI
import Charts
import DigKit

/// The headline number every metric tile leads with.
private struct TileValue: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.title.weight(.semibold))
            .monospacedDigit()
            .contentTransition(.numericText())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// The overall score, as a capacity gauge beside its number.
struct HealthTile: View {
    let score: Int
    let caption: String

    var body: some View {
        Tile(title: "Health", symbol: "heart.text.square") {
            HStack(spacing: 14) {
                HealthGauge(score: score)
                VStack(alignment: .leading, spacing: 2) {
                    TileValue(text: "\(score)")
                    Text(caption.isEmpty ? "out of 100" : caption)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("System health")
        .accessibilityValue("\(score) out of 100\(caption.isEmpty ? "" : ", \(caption)")")
    }
}

/// Mole's 0–100 health score as the system's circular capacity gauge.
struct HealthGauge: View {
    let score: Int

    var body: some View {
        Gauge(value: Double(max(0, min(100, score))), in: 0...100) {
            EmptyView()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(Color.digHealth(score))
        .animation(.smooth(duration: 0.6), value: score)
        .accessibilityHidden(true)
    }
}

/// A reading over a recent trend.
struct MetricTile: View {
    let title: String
    let symbol: String
    let value: String
    var detail: String? = nil
    var series: [Double] = []

    /// Spoken stand-in for the sparkline, which is hidden from VoiceOver.
    private var trend: String? {
        guard series.count > 1, let first = series.first, let last = series.last else { return nil }
        let change = last - first
        if abs(change) < 0.05 { return "trend steady" }
        return change > 0 ? "trend rising" : "trend falling"
    }

    var body: some View {
        Tile(title: title, symbol: symbol) {
            TileValue(text: value)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if series.count > 1 {
                Spacer(minLength: 4)
                Sparkline(values: series)
                    .frame(height: 30)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue([value, detail, trend].compactMap(\.self).joined(separator: ", "))
    }
}

/// A 0–1 series as a filled line, in the app's accent colour.
struct Sparkline: View {
    let values: [Double]

    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                AreaMark(x: .value("Sample", index), y: .value("Value", value))
                    .foregroundStyle(.linearGradient(
                        colors: [Color.accentColor.opacity(0.3), Color.accentColor.opacity(0.02)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Sample", index), y: .value("Value", value))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .interpolationMethod(.monotone)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...1)
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }
}

/// Per-core load as a bar chart. Topology comes from sysctl, not the CLI:
/// Mole misses the M5's high-power cores because it matches on the name
/// "Performance" and the M5 calls that tier "Super".
struct CoresTile: View {
    let perCore: [Double]
    let estimated: Bool

    private var summary: String {
        guard !perCore.isEmpty else { return "no data" }
        let average = perCore.reduce(0, +) / Double(perCore.count)
        let busiest = perCore.max() ?? 0
        return "\(perCore.count) cores, average \(Int(average.rounded())) percent, busiest \(Int(busiest.rounded())) percent"
    }

    var body: some View {
        Tile(title: "Cores", symbol: "square.grid.3x3.topleft.filled") {
            Chart {
                ForEach(Array(perCore.enumerated()), id: \.offset) { index, load in
                    // The full-height track, so a quiet core reads as "low
                    // out of 100" rather than as missing.
                    BarMark(
                        x: .value("Core", "\(index)"),
                        yStart: .value("Load", 0),
                        yEnd: .value("Load", 100),
                        width: .ratio(0.7)
                    )
                    // An explicit gray: inside a chart, `.quaternary` is
                    // relative to the accent and comes out brown.
                    .foregroundStyle(Color.primary.opacity(0.08))
                    .clipShape(.rect(cornerRadius: 2))
                    // A string x makes the axis categorical: one bar per
                    // core, evenly spaced. An Int axis is continuous and the
                    // width ratio then draws nothing.
                    BarMark(
                        x: .value("Core", "\(index)"),
                        y: .value("Load", max(load, 2)),
                        width: .ratio(0.7)
                    )
                    .foregroundStyle(Color.digLoad(load / 100))
                    .clipShape(.rect(cornerRadius: 2))
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: 0...100)
            .animation(.smooth(duration: 0.5), value: perCore)
            .frame(maxHeight: .infinity)
            Text(HardwareTopology.current.summary + (estimated ? " · estimated" : ""))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Per-core load")
        .accessibilityValue(summary)
    }
}

/// Charge over the same capacity gauge Storage uses.
struct BatteryTile: View {
    let battery: SystemStatus.Battery
    let symbol: String

    private var detail: String {
        [battery.status, battery.health, "\(battery.cycleCount) cycles"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        Tile(title: "Battery", symbol: symbol) {
            TileValue(text: "\(battery.percent)%")
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Gauge(value: Double(min(max(battery.percent, 0), 100)), in: 0...100) { EmptyView() }
                .gaugeStyle(.linearCapacity)
                .tint(battery.percent <= 20 ? Color.red : Color.green)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue("\(battery.percent) percent, \(detail)")
    }
}

/// Free space on the startup disk, over a capacity gauge.
struct StorageTile: View {
    let disk: SystemStatus.Disk

    var body: some View {
        Tile(title: disk.mount == "/" ? "Startup Disk" : disk.mount, symbol: "internaldrive") {
            TileValue(text: ByteString.format(disk.free))
            Text("free of \(ByteString.format(disk.total))")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Gauge(value: min(max(disk.usedPercent, 0), 100), in: 0...100) { EmptyView() }
                .gaugeStyle(.linearCapacity)
                .tint(Color.digLoad(disk.usedPercent / 100))
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(disk.mount == "/" ? "Startup disk" : "Disk \(disk.mount)")
        .accessibilityValue("\(ByteString.format(disk.free)) free of \(ByteString.format(disk.total)), \(Int(disk.usedPercent.rounded())) percent used")
    }
}

/// The busiest processes right now — the things doing the digging.
struct ProcessesTile: View {
    let processes: [SystemStatus.TopProcess]

    var body: some View {
        Tile(title: "Busiest Processes", symbol: "list.bullet") {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                ForEach(processes.prefix(4)) { process in
                    GridRow {
                        Text(process.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(process.cpu, specifier: "%.1f")%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(process.name)
                    .accessibilityValue("\(process.cpu.formatted(.number.precision(.fractionLength(1)))) percent processor")
                }
            }
            .padding(.top, 2)
        }
    }
}
