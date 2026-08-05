import Foundation
import Metal

/// What this Mac can comfortably afford, so dig can scale rather than assume.
///
/// dig is developed on a 32 GB M5 Air but must behave on an 8 GB M1. Rather than
/// scattering `if memory > X` through the codebase, hardware is measured once
/// and turned into a small set of policy answers that features consult.
///
/// Nothing here is a hard gate on *correctness* — every dig feature works at
/// every tier. What scales is fidelity and eagerness: how much continuous GPU
/// work is reasonable, how much a feature may keep in memory, and how willing
/// dig is to spend battery on background inference.
public struct DeviceCapability: Sendable, Equatable {

    public enum Tier: Int, Sendable, Comparable, CustomStringConvertible {
        /// 8 GB, or a base-model GPU. Correctness first, effects last.
        case efficient
        /// 16 GB. The common case.
        case balanced
        /// 24 GB+. Room for ambient GPU work and eager inference.
        case generous

        public static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }

        public var description: String {
            switch self {
            case .efficient: "efficient"
            case .balanced: "balanced"
            case .generous: "generous"
            }
        }
    }

    public let tier: Tier
    public let physicalMemory: Int
    public let topology: HardwareTopology
    public let gpuName: String
    /// How much the GPU can address without paging. On unified memory this
    /// tracks installed RAM (24 GB of a 32 GB M5).
    public let gpuWorkingSetBytes: Int
    public let hasUnifiedMemory: Bool
    /// Apple9 is M5-era. Older Apple Silicon reports a lower family.
    public let supportsModernGPUFamily: Bool

    public static let current = DeviceCapability()

    public init() {
        let memory = Int(ProcessInfo.processInfo.physicalMemory)
        let topology = HardwareTopology.current
        let device = MTLCreateSystemDefaultDevice()

        self.physicalMemory = memory
        self.topology = topology
        self.gpuName = device?.name ?? "unknown"
        self.gpuWorkingSetBytes = Int(device?.recommendedMaxWorkingSetSize ?? 0)
        self.hasUnifiedMemory = device?.hasUnifiedMemory ?? true
        self.supportsModernGPUFamily = device?.supportsFamily(.apple8) ?? false

        let gigabytes = memory / 1_073_741_824
        self.tier = switch gigabytes {
        case ..<12: .efficient
        case 12..<24: .balanced
        default: .generous
        }
    }

    // MARK: - Policy

    /// One-shot shader effects tied to a user action (a clean finishing, a
    /// treemap transition). Cheap, bounded, and worth it on any Apple Silicon.
    public var allowsShaderEffects: Bool { supportsModernGPUFamily }

    /// Continuously animating GPU work — soil grain, tunnel depth. This runs
    /// while the window is open, so it is reserved for machines with headroom
    /// and disabled on battery regardless (see ``allowsAmbientEffects(onBattery:)``).
    public var allowsAmbientShaders: Bool { tier >= .balanced && supportsModernGPUFamily }

    /// Ambient effects also stop on battery: a cleanup utility that costs
    /// runtime while idle has its priorities wrong.
    public func allowsAmbientEffects(onBattery: Bool) -> Bool {
        allowsAmbientShaders && !onBattery
    }

    /// How many rectangles the treemap will draw before it coalesces the tail
    /// into an "other" node. Beyond a few thousand, individual rects are below
    /// a pixel anyway.
    public var maxTreemapNodes: Int {
        switch tier {
        case .efficient: 1_500
        case .balanced: 4_000
        case .generous: 10_000
        }
    }

    /// Dashboard sampling interval. Slower on small machines, where waking the
    /// CLI twice a second is a real cost rather than a rounding error.
    public var statusInterval: Duration {
        switch tier {
        case .efficient: .seconds(4)
        case .balanced: .seconds(2)
        case .generous: .seconds(2)
        }
    }

    /// How many clean candidates dig will explain in one background pass.
    /// Explanations are a convenience, so they must never monopolise the
    /// machine the user is trying to clean.
    public var explanationBatchSize: Int {
        switch tier {
        case .efficient: 3
        case .balanced: 8
        case .generous: 16
        }
    }

    /// Whether to generate explanations ahead of being asked. On small machines
    /// dig waits for the user to open a row.
    public var prefetchesExplanations: Bool { tier >= .balanced }

    /// Human summary for the settings screen.
    public var summary: String {
        let gb = physicalMemory / 1_073_741_824
        return "\(topology.summary) · \(gb) GB · \(gpuName) · \(tier)"
    }
}
