import Foundation
import Testing
@testable import DigKit

@Suite("HardwareTopology")
struct HardwareTopologyTests {

    @Test("reads perf levels from the running machine")
    func readsLevels() {
        let topology = HardwareTopology.current

        #expect(!topology.levels.isEmpty, "Apple Silicon always exposes perf levels")
        #expect(topology.physicalCores > 0)
        #expect(topology.logicalCores > 0)
        #expect(topology.levels.allSatisfy { !$0.name.isEmpty })
    }

    @Test("core counts across levels add up to the physical total")
    func levelsSumToTotal() {
        let topology = HardwareTopology.current
        let summed = topology.levels.reduce(0) { $0 + $1.physicalCores }
        #expect(summed == topology.physicalCores)
    }

    /// The reason this type exists. Mole reports `p_core_count: 0` on an M5
    /// because the level is named "Super" rather than "Performance"; reading
    /// level 0 by position rather than by name is what makes dig correct.
    @Test("finds high-power cores regardless of what the chip calls them")
    func highPowerCoresAreFoundByPositionNotName() {
        let topology = HardwareTopology.current

        #expect(topology.highPowerCores > 0, "level 0 must always report cores")
        #expect(
            topology.highPowerCores + topology.efficiencyCores == topology.physicalCores,
            "no core may go uncounted, whatever its tier is named"
        )
    }

    @Test("summary uses the chip's own vocabulary")
    func summaryWording() {
        let topology = HardwareTopology.current
        let summary = topology.summary

        #expect(!summary.isEmpty)
        for level in topology.levels where level.physicalCores > 0 {
            #expect(summary.contains(level.name))
        }
    }
}
