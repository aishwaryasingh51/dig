import SwiftUI

/// dig's Liquid Glass conventions.
///
/// The API (`glassEffect(_:in:)`, `GlassEffectContainer`, `Glass.regular/.clear`,
/// `.tint(_:)`, `.interactive(_:)`) is macOS 26.0+. dig's deployment target is
/// 26.0, so none of it needs availability guards.
///
/// ## Rules
///
/// 1. **Tint sparingly.** Glass already refracts what is behind it; a saturated
///    tint turns that into mud. Only the primary action and the active nav item
///    are tinted — everything else is untinted `.regular`.
/// 2. **Group nearby glass.** Sibling glass surfaces must share a
///    `GlassEffectContainer` so they blend into one another instead of stacking
///    into a brighter, cloudier slab.
/// 3. **Never nest glass inside glass.** Layering multiplies the blur and
///    destroys legibility. A glass card holds flat content.
/// 4. **Always honour Reduce Transparency.** Every helper here falls back to a
///    solid surface, which is a correctness requirement, not a nicety.
extension View {

    /// A raised content card — the default surface for dashboard tiles.
    func digCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(DigGlassSurface(cornerRadius: cornerRadius, tint: nil, interactive: false))
    }

    /// A card that responds to pointer proximity. For rows the user can act on.
    func digInteractiveCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(DigGlassSurface(cornerRadius: cornerRadius, tint: nil, interactive: true))
    }

    /// The one accented surface on a screen. Reach for this at most once.
    func digAccentCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(DigGlassSurface(cornerRadius: cornerRadius, tint: .digClay, interactive: true))
    }
}

private struct DigGlassSurface: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    let interactive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if reduceTransparency {
            // Opaque equivalent: same geometry and tint weight, no refraction.
            content
                .background(tint?.opacity(0.18) ?? Color.digSurface, in: shape)
                .overlay(shape.strokeBorder(Color.digFur, lineWidth: 1))
        } else {
            content.glassEffect(
                .regular.tint(tint?.opacity(0.5)).interactive(interactive),
                in: shape
            )
        }
    }
}

/// Groups sibling glass surfaces so they merge rather than stack.
///
/// Wrap a row or grid of `digCard`s in this. Without it each card computes its
/// own backdrop and overlapping edges read as bright seams.
struct DigGlassGroup<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            content
        } else {
            GlassEffectContainer(spacing: spacing) { content }
        }
    }
}
