import Foundation
import CoreGraphics

/// Squarified treemap layout (Bruls, Huizing & van Wijk, 2000).
///
/// Lives in DigKit rather than the view layer because the algorithm is the part
/// that can be wrong in ways a screenshot will not reveal — overlapping rects,
/// areas that drift from their values, slivers with unusable aspect ratios. It
/// is pure geometry with no SwiftUI dependency, so it can be tested directly.
///
/// "Squarified" means it prefers rectangles close to square over the naive
/// slice-and-dice alternative, which degenerates into unreadable slivers as soon
/// as one child dominates — exactly the case a disk map hits constantly.
public enum TreemapLayout {

    public struct Placement: Sendable, Equatable {
        public let index: Int
        public let rect: CGRect
    }

    /// Lays `values` out inside `rect`, largest first.
    ///
    /// Values are treated as areas and normalised to fill the rect exactly.
    /// Non-positive values are dropped rather than given a zero-area rect, so
    /// callers never receive a placement they cannot draw or hit-test.
    public static func squarify(values: [Double], in rect: CGRect) -> [Placement] {
        guard rect.width > 0, rect.height > 0 else { return [] }

        let indexed = values.enumerated()
            .filter { $0.element > 0 }
            .sorted { $0.element > $1.element }
        guard !indexed.isEmpty else { return [] }

        let total = indexed.reduce(0) { $0 + $1.element }
        guard total > 0 else { return [] }

        // Work in area units matching the destination rect.
        let scale = Double(rect.width * rect.height) / total
        var remaining = indexed.map { (index: $0.offset, area: $0.element * scale) }

        var placements: [Placement] = []
        var free = rect
        var row: [(index: Int, area: Double)] = []

        while !remaining.isEmpty {
            let next = remaining[0]
            let side = Double(min(free.width, free.height))

            if row.isEmpty || worst(row + [next], side: side) <= worst(row, side: side) {
                row.append(next)
                remaining.removeFirst()
            } else {
                placements += layoutRow(row, in: &free)
                row = []
            }
        }
        if !row.isEmpty {
            placements += layoutRow(row, in: &free)
        }
        return placements
    }

    /// The worst (largest) aspect ratio in a candidate row. Lower is squarer.
    private static func worst(_ row: [(index: Int, area: Double)], side: Double) -> Double {
        guard !row.isEmpty, side > 0 else { return .infinity }
        let sum = row.reduce(0) { $0 + $1.area }
        guard sum > 0 else { return .infinity }

        let maxArea = row.map(\.area).max() ?? 0
        let minArea = row.map(\.area).min() ?? 0
        let side2 = side * side
        let sum2 = sum * sum

        return max(side2 * maxArea / sum2, sum2 / (side2 * minArea))
    }

    /// Places one row along the shorter edge of `free` and shrinks it.
    private static func layoutRow(
        _ row: [(index: Int, area: Double)],
        in free: inout CGRect
    ) -> [Placement] {
        let sum = row.reduce(0) { $0 + $1.area }
        guard sum > 0 else { return [] }

        var placements: [Placement] = []
        let horizontal = free.width >= free.height

        if horizontal {
            // Row occupies a full-height column of width `thickness`.
            let thickness = CGFloat(sum) / free.height
            var y = free.minY
            for item in row {
                let height = CGFloat(item.area) / thickness
                placements.append(
                    Placement(
                        index: item.index,
                        rect: CGRect(x: free.minX, y: y, width: thickness, height: height)
                    )
                )
                y += height
            }
            free = CGRect(
                x: free.minX + thickness, y: free.minY,
                width: max(0, free.width - thickness), height: free.height
            )
        } else {
            // Row occupies a full-width band of height `thickness`.
            let thickness = CGFloat(sum) / free.width
            var x = free.minX
            for item in row {
                let width = CGFloat(item.area) / thickness
                placements.append(
                    Placement(
                        index: item.index,
                        rect: CGRect(x: x, y: free.minY, width: width, height: thickness)
                    )
                )
                x += width
            }
            free = CGRect(
                x: free.minX, y: free.minY + thickness,
                width: free.width, height: max(0, free.height - thickness)
            )
        }
        return placements
    }
}
