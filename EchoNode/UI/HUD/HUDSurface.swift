import SwiftUI

/// How the HUD paints its floating surface.
nonisolated enum HUDSurfaceStyle: Equatable {
    case glass
    /// Opaque fill, for Reduce Transparency.
    case solid
    /// Opaque fill with a strong edge, for Increase Contrast.
    case highContrast

    static func resolve(reduceTransparency: Bool, contrast: ColorSchemeContrast) -> HUDSurfaceStyle {
        if contrast == .increased {
            .highContrast
        } else if reduceTransparency {
            .solid
        } else {
            .glass
        }
    }
}

extension View {
    /// The HUD's floating surface: Liquid Glass, or a solid fill when
    /// Reduce Transparency or Increase Contrast is on.
    func hudSurface(in shape: some InsettableShape) -> some View {
        modifier(HUDSurface(shape: shape))
    }
}

private struct HUDSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        switch HUDSurfaceStyle.resolve(reduceTransparency: reduceTransparency, contrast: contrast) {
        case .glass:
            content.glassEffect(.regular, in: shape)
        case .solid:
            content
                .background(.background, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.25), lineWidth: 1))
        case .highContrast:
            content
                .background(.background, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.7), lineWidth: 1.5))
        }
    }
}
