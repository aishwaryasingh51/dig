import Foundation
import CoreGraphics
import Testing
@testable import DigKit

/// A treemap can look plausible in a screenshot while being quietly wrong —
/// rectangles that overlap by a pixel, areas that drift from the sizes they
/// represent, slivers too thin to click. These check the geometry directly.
@Suite("TreemapLayout")
struct TreemapLayoutTests {

    private let canvas = CGRect(x: 0, y: 0, width: 800, height: 600)

    // MARK: - Correctness

    @Test("every placement stays inside the canvas")
    func staysInBounds() {
        let placements = TreemapLayout.squarify(
            values: [500, 300, 200, 120, 90, 60, 40, 25, 10, 5], in: canvas
        )
        for placement in placements {
            #expect(placement.rect.minX >= -0.001)
            #expect(placement.rect.minY >= -0.001)
            #expect(placement.rect.maxX <= canvas.width + 0.001)
            #expect(placement.rect.maxY <= canvas.height + 0.001)
        }
    }

    @Test("placements do not overlap")
    func noOverlap() {
        let placements = TreemapLayout.squarify(
            values: [500, 300, 200, 120, 90, 60, 40, 25, 10, 5], in: canvas
        )
        for (i, a) in placements.enumerated() {
            for b in placements[(i + 1)...] {
                let overlap = a.rect.intersection(b.rect)
                let area = overlap.isNull ? 0 : overlap.width * overlap.height
                #expect(area < 0.01, "\(a.rect) overlaps \(b.rect)")
            }
        }
    }

    @Test("the layout fills the canvas")
    func fillsCanvas() {
        let placements = TreemapLayout.squarify(values: [40, 30, 20, 10], in: canvas)
        let covered = placements.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        let expected = Double(canvas.width * canvas.height)
        #expect(abs(covered - expected) / expected < 0.001)
    }

    /// The property that makes a treemap meaningful at all: a folder twice the
    /// size gets twice the area.
    @Test("area is proportional to value")
    func areaIsProportional() {
        let values: [Double] = [400, 300, 200, 100]
        let placements = TreemapLayout.squarify(values: values, in: canvas)
        let total = Double(canvas.width * canvas.height)

        for placement in placements {
            let area = Double(placement.rect.width * placement.rect.height)
            let expected = values[placement.index] / values.reduce(0, +) * total
            #expect(abs(area - expected) / expected < 0.001)
        }
    }

    @Test("placements carry the index of their original value")
    func preservesIndices() {
        let placements = TreemapLayout.squarify(values: [10, 90, 50], in: canvas)
        #expect(Set(placements.map(\.index)) == [0, 1, 2])

        // 90 is at index 1 and must get the largest rect.
        let largest = placements.max { area($0) < area($1) }
        #expect(largest?.index == 1)
    }

    // MARK: - Why squarified rather than slice-and-dice

    @Test("rectangles stay reasonably square rather than degenerating to slivers")
    func aspectRatiosAreUsable() {
        let values = (1...40).map { Double(41 - $0) * 10 }
        let placements = TreemapLayout.squarify(values: values, in: canvas)

        // Slice-and-dice would produce ratios in the hundreds here. Anything
        // under ~20 stays clickable and labelable.
        for placement in placements where area(placement) > 50 {
            let ratio = max(
                placement.rect.width / max(placement.rect.height, 0.001),
                placement.rect.height / max(placement.rect.width, 0.001)
            )
            #expect(ratio < 20, "sliver: \(placement.rect)")
        }
    }

    @Test("one dominant child does not crush the rest")
    func dominantChild() {
        let placements = TreemapLayout.squarify(values: [10_000, 5, 4, 3], in: canvas)
        #expect(placements.count == 4)
        for placement in placements {
            #expect(placement.rect.width > 0)
            #expect(placement.rect.height > 0)
        }
    }

    // MARK: - Degenerate input

    @Test("non-positive values are dropped, not given zero-area rects")
    func dropsNonPositive() {
        let placements = TreemapLayout.squarify(values: [100, 0, 50, -10], in: canvas)
        #expect(placements.count == 2)
        #expect(Set(placements.map(\.index)) == [0, 2])
    }

    @Test("empty and all-zero input yield nothing")
    func emptyInput() {
        #expect(TreemapLayout.squarify(values: [], in: canvas).isEmpty)
        #expect(TreemapLayout.squarify(values: [0, 0], in: canvas).isEmpty)
    }

    @Test("a zero-sized canvas yields nothing rather than NaNs")
    func zeroCanvas() {
        let placements = TreemapLayout.squarify(
            values: [1, 2], in: CGRect(x: 0, y: 0, width: 0, height: 100)
        )
        #expect(placements.isEmpty)
    }

    @Test("a single value takes the whole canvas")
    func singleValue() {
        let placements = TreemapLayout.squarify(values: [42], in: canvas)
        #expect(placements.count == 1)

        // Compared with tolerance rather than `==`: the layout divides and
        // re-multiplies areas, so a full-canvas rect lands on 800.0000000000001
        // rather than 800. That is a sub-nanometre error on screen, not a bug
        // worth distorting the algorithm to remove.
        let rect = placements[0].rect
        #expect(abs(rect.minX - canvas.minX) < 0.001)
        #expect(abs(rect.minY - canvas.minY) < 0.001)
        #expect(abs(rect.width - canvas.width) < 0.001)
        #expect(abs(rect.height - canvas.height) < 0.001)
    }

    @Test("layout is deterministic")
    func deterministic() {
        let values: [Double] = [30, 90, 15, 60, 45]
        let a = TreemapLayout.squarify(values: values, in: canvas)
        let b = TreemapLayout.squarify(values: values, in: canvas)
        #expect(a == b)
    }

    @Test("works in tall and wide canvases alike", arguments: [
        CGRect(x: 0, y: 0, width: 1600, height: 200),
        CGRect(x: 0, y: 0, width: 200, height: 1600),
        CGRect(x: 40, y: 25, width: 333, height: 333),
    ])
    func variousCanvases(rect: CGRect) {
        let placements = TreemapLayout.squarify(values: [50, 30, 20, 10, 5], in: rect)
        #expect(placements.count == 5)

        let covered = placements.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        #expect(abs(covered - Double(rect.width * rect.height)) / Double(rect.width * rect.height) < 0.001)

        for placement in placements {
            #expect(placement.rect.minX >= rect.minX - 0.001)
            #expect(placement.rect.minY >= rect.minY - 0.001)
        }
    }

    private func area(_ p: TreemapLayout.Placement) -> CGFloat {
        p.rect.width * p.rect.height
    }
}
