import SwiftUI
import AppKit

/// dig's colour, after the move to system colours.
///
/// Text, fills, separators and status all use the system's semantic colours,
/// so vibrancy, Increase Contrast, Dark Mode and the macOS 27 Liquid Glass
/// transparency setting apply without dig doing anything. The brand lives in
/// one place: the app's accent colour (clay), defined in the asset catalog so
/// the sidebar, prominent buttons and checkboxes pick it up — and so a person
/// who sets a system accent colour sees theirs instead, as Apple asks.
///
/// The only fixed hues left are for data, where colour *is* the content: the
/// disk map's directory/file ramps.
extension Color {

    // MARK: - Data

    /// Directories in the disk map. The accent's own hue, so the map reads as
    /// part of the app; fixed so a person's system accent can't make it clash
    /// with the file ramp.
    static let digClay = Color(dynamic: (light: 0x9E4F2D, dark: 0xB5623C))
    /// Files in the disk map.
    static let digCopper = Color(dynamic: (light: 0x7D5236, dark: 0x9C6644))
    /// Labels drawn on top of the disk map's saturated fills, in both
    /// appearances — dark ink on clay would fail contrast.
    static let digBone = Color(nsColor: NSColor(hex: 0xF7F2EB))

    // MARK: - Status

    /// A 0–100 health score: green, orange, red. System colours, so they adapt
    /// to Increase Contrast. Always shown beside the number they colour.
    static func digHealth(_ score: Int) -> Color {
        switch score {
        case 80...: .green
        case 50..<80: .orange
        default: .red
        }
    }

    /// A 0–1 utilisation fraction. Same ramp, inverted sense.
    static func digLoad(_ fraction: Double) -> Color {
        switch fraction {
        case ..<0.6: .green
        case 0.6..<0.85: .orange
        default: .red
        }
    }
}

private extension Color {
    /// Builds an appearance-aware colour from a pair of sRGB hex values.
    init(dynamic pair: (light: UInt32, dark: UInt32)) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? pair.dark : pair.light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
