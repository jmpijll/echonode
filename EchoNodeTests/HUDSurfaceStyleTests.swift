@testable import EchoNode
import SwiftUI
import Testing

struct HUDSurfaceStyleTests {
    @Test func glassIsTheDefault() {
        #expect(HUDSurfaceStyle.resolve(reduceTransparency: false, contrast: .standard) == .glass)
    }

    @Test func reduceTransparencyFallsBackToASolidSurface() {
        #expect(HUDSurfaceStyle.resolve(reduceTransparency: true, contrast: .standard) == .solid)
    }

    @Test func increaseContrastWinsOverEverythingElse() {
        #expect(HUDSurfaceStyle.resolve(reduceTransparency: false, contrast: .increased) == .highContrast)
        #expect(HUDSurfaceStyle.resolve(reduceTransparency: true, contrast: .increased) == .highContrast)
    }
}
