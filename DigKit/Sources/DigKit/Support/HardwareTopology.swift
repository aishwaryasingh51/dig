import Foundation

/// CPU core topology read straight from `sysctl`.
///
/// ## Why dig does not trust the CLI here
///
/// Mole reports `p_core_count: 0` on an M5. It classifies cores by performance
/// level name and expects "Performance"; the M5 names its high-power level
/// **"Super"**, so those cores are counted as neither performance nor
/// efficiency and simply vanish from the total:
///
/// ```
/// Mole:   core_count 10, p_core_count 0, e_core_count 6   <- 4 cores missing
/// sysctl: 4 Super + 6 Efficiency = 10
/// ```
///
/// The kernel exposes perf levels generically — `hw.perflevel<N>.name` and
/// `.physicalcpu` — so reading them directly is both correct today and immune to
/// whatever Apple names the next tier. dig shows the kernel's answer and keeps
/// the CLI's number only for total core count, which is right.
public struct HardwareTopology: Sendable, Equatable {

    public struct Level: Sendable, Equatable, Identifiable {
        public var id: Int { index }
        public let index: Int
        /// "Super", "Performance", "Efficiency" — whatever this chip calls it.
        public let name: String
        public let physicalCores: Int
        public let logicalCores: Int

        /// Level 0 is always the highest-power tier, whatever its name.
        public var isHighPower: Bool { index == 0 }
    }

    public let levels: [Level]
    public let physicalCores: Int
    public let logicalCores: Int

    public static let current = HardwareTopology()

    public init() {
        var levels: [Level] = []
        let count = Self.int("hw.nperflevels") ?? 0
        for index in 0..<max(count, 0) {
            guard let name = Self.string("hw.perflevel\(index).name") else { continue }
            levels.append(
                Level(
                    index: index,
                    name: name,
                    physicalCores: Self.int("hw.perflevel\(index).physicalcpu") ?? 0,
                    logicalCores: Self.int("hw.perflevel\(index).logicalcpu") ?? 0
                )
            )
        }
        self.levels = levels
        self.physicalCores = Self.int("hw.physicalcpu") ?? levels.reduce(0) { $0 + $1.physicalCores }
        self.logicalCores = Self.int("hw.ncpu") ?? 0
    }

    /// Cores in the highest-power tier, whatever the chip calls it.
    public var highPowerCores: Int {
        levels.first(where: \.isHighPower)?.physicalCores ?? 0
    }

    public var efficiencyCores: Int {
        levels.filter { !$0.isHighPower }.reduce(0) { $0 + $1.physicalCores }
    }

    /// "4 Super + 6 Efficiency", using the chip's own vocabulary.
    public var summary: String {
        guard !levels.isEmpty else { return "\(physicalCores) cores" }
        return levels
            .filter { $0.physicalCores > 0 }
            .map { "\($0.physicalCores) \($0.name)" }
            .joined(separator: " + ")
    }

    // MARK: - sysctl

    private static func int(_ name: String) -> Int? {
        var value: Int = 0
        var size = MemoryLayout<Int>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }

    private static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
