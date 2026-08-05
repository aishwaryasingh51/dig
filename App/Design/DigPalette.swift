import SwiftUI
import AppKit

/// dig's colour system: a mole's-eye view of earth.
///
/// Light mode reads as freshly turned soil seen from above — warm sand, dark
/// umber text. Dark mode is the tunnel: near-black earth lit by a lamp. Every
/// colour is defined for both, so Liquid Glass tints track the appearance
/// automatically.
///
/// Colours are declared in code rather than an asset catalog so the values, and
/// the reasoning about contrast below, live in one reviewable place.
extension Color {

    // MARK: - Ground

    /// Window base. The deepest ground.
    static let digBackground = Color(dynamic: (light: 0xFAF4EC, dark: 0x17110D))
    /// Raised surfaces: cards, sidebars, popovers.
    static let digSurface = Color(dynamic: (light: 0xFFFBF6, dark: 0x2B1F17))
    /// Hairlines and inactive chrome. Mole-fur slate.
    static let digFur = Color(dynamic: (light: 0xD9CDBF, dark: 0x3E3A36))

    // MARK: - Ink

    static let digText = Color(dynamic: (light: 0x2B1F17, dark: 0xF2E9DE))
    static let digTextSecondary = Color(dynamic: (light: 0x6B5A4A, dark: 0xB3A594))

    // MARK: - Accents

    /// Primary accent — terracotta. Selection, primary actions, active nav.
    /// Darkened in light mode so it holds contrast against sand.
    static let digClay = Color(dynamic: (light: 0x9E4F2D, dark: 0xB5623C))
    /// Lamplight. Progress and the "digging" state.
    static let digAmber = Color(dynamic: (light: 0xB87A1E, dark: 0xE8A33D))
    /// Tool metal, secondary accent.
    static let digCopper = Color(dynamic: (light: 0x7D5236, dark: 0x9C6644))
    /// Healthy, safe, space reclaimed.
    static let digMoss = Color(dynamic: (light: 0x4F7042, dark: 0x6B8F5E))
    /// Destructive. A burnt red — never pure red.
    static let digRust = Color(dynamic: (light: 0x8C3721, dark: 0xA4442E))
    /// The mole's nose. Rare, playful — empty states and the mascot only.
    static let digNose = Color(dynamic: (light: 0xC07E77, dark: 0xD89A94))

    /// Warm off-white for text and strokes drawn *on top of* a saturated fill —
    /// treemap labels, chart annotations.
    ///
    /// Deliberately not appearance-aware: the surface underneath is clay or
    /// copper in both light and dark, so flipping this to dark ink in light mode
    /// would put dark text on a dark-enough fill and fail contrast.
    static let digBone = Color(nsColor: NSColor(hex: 0xF2E9DE))

    // MARK: - Semantic

    /// Maps a 0–100 health score onto the earth palette.
    static func digHealth(_ score: Int) -> Color {
        switch score {
        case 80...: .digMoss
        case 50..<80: .digAmber
        default: .digRust
        }
    }

    /// Maps a 0–1 utilisation fraction. Same ramp, inverted sense.
    static func digLoad(_ fraction: Double) -> Color {
        switch fraction {
        case ..<0.6: .digMoss
        case 0.6..<0.85: .digAmber
        default: .digRust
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
