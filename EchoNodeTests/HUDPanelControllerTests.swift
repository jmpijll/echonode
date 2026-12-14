import AppKit
@testable import EchoNode
import Foundation
import Testing

@MainActor
struct HUDPanelControllerTests {
    private static let primaryFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private static let secondaryFrame = NSRect(x: 1440, y: 0, width: 1920, height: 1080)

    private struct Harness {
        let appState: AppState
        let settings: SettingsStore
        let audio: AudioCaptureService
        let hud: HUDPanelController
        let screenBox: ScreenBox

        final class ScreenBox {
            var visibleFrame: NSRect?

            init(_ frame: NSRect?) {
                visibleFrame = frame
            }
        }
    }

    private func makeHarness(visibleFrame: NSRect = primaryFrame) throws -> Harness {
        let suiteName = "HUDPanelControllerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults)
        let appState = AppState()
        let audio = AudioCaptureService(settings: settings)
        let box = Harness.ScreenBox(visibleFrame)
        let hud = HUDPanelController(
            appState: appState, audio: audio, settings: settings, visibleFrame: { box.visibleFrame }
        )
        return Harness(appState: appState, settings: settings, audio: audio, hud: hud, screenBox: box)
    }

    // MARK: - Geometry

    @Test func defaultOriginCentersNearBottomOfVisibleFrame() {
        let size = CGSize(width: 224, height: 44)
        let origin = HUDPanelGeometry.defaultOrigin(in: Self.primaryFrame, size: size)
        #expect(origin == NSPoint(x: 608, y: 24))
    }

    @Test func frameClampsToAllVisibleEdgesAndRoundTripsUnclampedOffset() {
        let size = CGSize(width: 224, height: 44)
        let rightClamped = HUDPanelGeometry.frame(for: size, in: Self.primaryFrame, offset: CGPoint(x: 900, y: 0))
        #expect(rightClamped.origin == NSPoint(x: 1440 - 224, y: 24))

        let leftClamped = HUDPanelGeometry.frame(for: size, in: Self.primaryFrame, offset: CGPoint(x: -900, y: -200))
        #expect(leftClamped.origin == NSPoint(x: 0, y: 0))

        let topClamped = HUDPanelGeometry.frame(for: size, in: Self.primaryFrame, offset: CGPoint(x: 0, y: 2000))
        #expect(topClamped.origin == NSPoint(x: 608, y: 900 - 44))

        let interiorOffset = CGPoint(x: 180, y: 95)
        let placed = HUDPanelGeometry.frame(for: size, in: Self.primaryFrame, offset: interiorOffset)
        #expect(HUDPanelGeometry.offset(for: placed.origin, size: size, in: Self.primaryFrame) == interiorOffset)
    }

    // MARK: - Drag-offset preservation

    @Test func edgeClampingDuringResizeDoesNotOverwriteSavedDragOffset() throws {
        let harness = try makeHarness()
        defer { harness.hud.hide() }

        harness.settings.hudOffsetX = 592
        harness.settings.hudOffsetY = 0
        harness.appState.transition(to: .recording)
        harness.hud.show()

        // Narrow pill sits near the right edge without clamping: default x = 608, +592 = 1200.
        harness.hud.pillResized(to: CGSize(width: 220, height: 44))
        let narrowFrame = try #require(harness.hud.panelFrame)
        #expect(narrowFrame.origin == NSPoint(x: 1200, y: 24))
        #expect(harness.settings.hudOffsetX == 592)

        // Wider pill clamps to the right edge (1440 - 504 = 936), but must not clobber the saved offset.
        harness.hud.pillResized(to: CGSize(width: 500, height: 44))
        let wideFrame = try #require(harness.hud.panelFrame)
        #expect(wideFrame.origin == NSPoint(x: 1440 - 504, y: 24))
        #expect(harness.settings.hudOffsetX == 592)
        #expect(harness.settings.hudOffsetY == 0)

        // Shrinking back restores the user's original dragged position.
        harness.hud.pillResized(to: CGSize(width: 220, height: 44))
        #expect(harness.hud.panelFrame?.origin == NSPoint(x: 1200, y: 24))
    }

    @Test func genuineUserDragUpdatesSavedOffset() throws {
        let harness = try makeHarness()
        defer { harness.hud.hide() }

        harness.appState.transition(to: .recording)
        harness.hud.show()
        harness.hud.pillResized(to: CGSize(width: 220, height: 44))

        // Simulate a user drag moving the window outside `position(_:size:)`.
        let draggedOrigin = NSPoint(x: 800, y: 120)
        let panel = try #require(NSApp.windows.first { $0.delegate === harness.hud })
        panel.setFrameOrigin(draggedOrigin)

        let expected = HUDPanelGeometry.offset(for: draggedOrigin, size: panel.frame.size, in: Self.primaryFrame)
        #expect(harness.settings.hudOffsetX == Double(expected.x))
        #expect(harness.settings.hudOffsetY == Double(expected.y))
    }

    // MARK: - Pre-show sizing, display changes, and empty content

    @Test func showPositionsBeforeOrderingFrontAndHonorsPreShowSizeAndDisplayChanges() throws {
        let harness = try makeHarness()
        defer { harness.hud.hide() }

        // Size measured before the panel has ever been shown must be remembered.
        harness.hud.pillResized(to: CGSize(width: 310, height: 44))
        harness.appState.transition(to: .recording)
        harness.hud.show()

        let expectedSize = CGSize(width: 314, height: 44)
        let firstExpected = HUDPanelGeometry.frame(for: expectedSize, in: Self.primaryFrame, offset: .zero)
        #expect(harness.hud.isPanelVisible)
        #expect(harness.hud.panelFrame == firstExpected)

        // Hiding, updating size while hidden, and moving to another display positions cleanly on next show.
        harness.hud.hide()
        harness.hud.pillResized(to: CGSize(width: 260, height: 44))
        harness.screenBox.visibleFrame = Self.secondaryFrame
        harness.hud.show()

        let secondExpected = HUDPanelGeometry.frame(
            for: CGSize(width: 264, height: 44), in: Self.secondaryFrame, offset: .zero
        )
        #expect(harness.hud.isPanelVisible)
        #expect(harness.hud.panelFrame == secondExpected)
    }

    @Test func zeroSizeOrdersOutOnlyWhenNothingIsDisplayed() throws {
        let harness = try makeHarness()
        defer { harness.hud.hide() }

        // While recording (non-empty resolved content), a transient `.zero` measurement keeps the panel up.
        harness.appState.transition(to: .recording)
        harness.hud.show()
        #expect(harness.hud.isPanelVisible)

        harness.hud.pillResized(to: .zero)
        #expect(harness.hud.isPanelVisible)

        // Once idle with no flash/offer (`HUDPillContent.resolve == nil`), `.zero` orders the panel out.
        harness.appState.transition(to: .idle)
        harness.hud.pillResized(to: .zero)
        #expect(!harness.hud.isPanelVisible)
    }
}
