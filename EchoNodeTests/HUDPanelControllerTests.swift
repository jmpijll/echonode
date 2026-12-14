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
        let mouseBox: MouseBox
        private let suiteName: String
        private let defaults: UserDefaults
        private let tempDirectory: URL

        final class ScreenBox {
            var visibleFrame: NSRect?

            init(_ frame: NSRect?) {
                visibleFrame = frame
            }
        }

        final class MouseBox {
            var isPrimaryButtonDown = false
        }

        init(visibleFrame: NSRect) throws {
            suiteName = "HUDPanelControllerTests.\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.removePersistentDomain(forName: suiteName)
            settings = SettingsStore(defaults: defaults)
            appState = AppState()
            tempDirectory = FileManager.default.temporaryDirectory
                .appending(path: "HUDPanelControllerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            audio = AudioCaptureService(
                settings: settings,
                devices: AudioInputDeviceMonitor(listing: { [] }, defaultListing: { nil }),
                recovery: RecordingRecovery(baseDirectory: tempDirectory)
            )
            let screen = ScreenBox(visibleFrame)
            let mouse = MouseBox()
            screenBox = screen
            mouseBox = mouse
            hud = HUDPanelController(
                appState: appState, audio: audio, settings: settings,
                visibleFrame: { screen.visibleFrame },
                isPrimaryMouseButtonDown: { mouse.isPrimaryButtonDown }
            )
        }

        func cleanup() {
            hud.hide()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    private func makeHarness(visibleFrame: NSRect = primaryFrame) throws -> Harness {
        try Harness(visibleFrame: visibleFrame)
    }

    private func mouseEvent(_ type: NSEvent.EventType, windowNumber: Int, clickCount: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
            windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
        ))
    }

    // MARK: - Geometry & Drag Gate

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

    @Test func dragGateAcceptsOnlyHeldMovesAndDisarmsOnceButtonReleases() {
        var gate = HUDDragGate()
        let unarmedMove = gate.consumeMove(isPrimaryMouseButtonDown: true)
        #expect(!unarmedMove)

        gate.beginDrag()
        let heldMove = gate.consumeMove(isPrimaryMouseButtonDown: true)
        #expect(heldMove)
        #expect(gate.isAwaitingUserDrag)

        gate.handleScreenChange(isPrimaryMouseButtonDown: true)
        #expect(gate.isAwaitingUserDrag)

        // Once the primary mouse button is released (even without `mouseUp`),
        // a later move is rejected and disarms the gate.
        let postReleaseMove = gate.consumeMove(isPrimaryMouseButtonDown: false)
        #expect(!postReleaseMove)
        #expect(!gate.isAwaitingUserDrag)

        let laterHeldMoveWithoutDrag = gate.consumeMove(isPrimaryMouseButtonDown: true)
        #expect(!laterHeldMoveWithoutDrag)

        gate.beginDrag()
        gate.handleScreenChange(isPrimaryMouseButtonDown: false)
        #expect(!gate.isAwaitingUserDrag)
    }

    // MARK: - Drag-offset preservation

    @Test func edgeClampingDuringResizeDoesNotOverwriteSavedDragOffset() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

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

    @Test func asyncPerformDragPersistsHeldMovesAndIgnoresPostReleaseRelocationWithoutMouseUp() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.appState.transition(to: .recording)
        harness.hud.show()
        harness.hud.pillResized(to: CGSize(width: 220, height: 44))
        let panel = try #require(NSApp.windows.first { $0.delegate === harness.hud })

        // `performDrag(with:)` hands off to Window Server and returns before `windowDidMove` fires.
        harness.mouseBox.isPrimaryButtonDown = true
        harness.hud.beginUserDragForTesting()

        let midDragOrigin = NSPoint(x: 740, y: 80)
        panel.setFrameOrigin(midDragOrigin)
        let midExpected = HUDPanelGeometry.offset(for: midDragOrigin, size: panel.frame.size, in: Self.primaryFrame)
        #expect(harness.settings.hudOffsetX == Double(midExpected.x))
        #expect(harness.settings.hudOffsetY == Double(midExpected.y))

        let finalDragOrigin = NSPoint(x: 800, y: 120)
        panel.setFrameOrigin(finalDragOrigin)
        let finalExpected = HUDPanelGeometry.offset(for: finalDragOrigin, size: panel.frame.size, in: Self.primaryFrame)
        #expect(harness.settings.hudOffsetX == Double(finalExpected.x))
        #expect(harness.settings.hudOffsetY == Double(finalExpected.y))

        // Button releases with NO `.leftMouseUp` delivered; a later same-screen relocation
        // must not overwrite the saved offset and must disarm the gate.
        harness.mouseBox.isPrimaryButtonDown = false
        panel.setFrameOrigin(NSPoint(x: 100, y: 100))
        #expect(harness.settings.hudOffsetX == Double(finalExpected.x))
        #expect(harness.settings.hudOffsetY == Double(finalExpected.y))

        // Gate is now disarmed even if the button is later pressed without starting a new drag.
        harness.mouseBox.isPrimaryButtonDown = true
        panel.setFrameOrigin(NSPoint(x: 160, y: 160))
        #expect(harness.settings.hudOffsetX == Double(finalExpected.x))
        #expect(harness.settings.hudOffsetY == Double(finalExpected.y))
    }

    @Test func positionDisarmsDragGateEvenWhenNoScreenIsAvailable() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.settings.hudOffsetX = 320
        harness.settings.hudOffsetY = 48
        harness.appState.transition(to: .recording)
        harness.hud.show()
        harness.hud.pillResized(to: CGSize(width: 220, height: 44))
        let panel = try #require(NSApp.windows.first { $0.delegate === harness.hud })

        // Arm drag, drop the available screen so `visibleFrame()` returns `nil`, and trigger `position(_:size:)`.
        harness.hud.beginUserDragForTesting()
        harness.screenBox.visibleFrame = nil
        harness.hud.pillResized(to: CGSize(width: 280, height: 44))

        // Once a screen returns, the gate must already be disarmed so a non-user move does not persist.
        harness.screenBox.visibleFrame = Self.primaryFrame
        harness.mouseBox.isPrimaryButtonDown = true
        panel.setFrameOrigin(NSPoint(x: 90, y: 90))
        #expect(harness.settings.hudOffsetX == 320)
        #expect(harness.settings.hudOffsetY == 48)
    }

    @Test func plainClickAndScreenParameterChangeDoNotArmOffsetPersistence() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.settings.hudOffsetX = 420
        harness.settings.hudOffsetY = 60
        harness.appState.transition(to: .recording)
        harness.hud.show()
        harness.hud.pillResized(to: CGSize(width: 220, height: 44))
        let panel = try #require(NSApp.windows.first { $0.delegate === harness.hud })

        // Plain left click must not arm drag persistence for an unrelated move.
        try panel.sendEvent(mouseEvent(.leftMouseDown, windowNumber: panel.windowNumber))
        try panel.sendEvent(mouseEvent(.leftMouseUp, windowNumber: panel.windowNumber))
        panel.setFrameOrigin(NSPoint(x: 100, y: 100))
        #expect(harness.settings.hudOffsetX == 420)
        #expect(harness.settings.hudOffsetY == 60)

        // Screen-parameter changes disarm any armed drag and preserve the saved offset.
        harness.hud.beginUserDragForTesting()
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.setFrameOrigin(NSPoint(x: 140, y: 140))
        #expect(harness.settings.hudOffsetX == 420)
        #expect(harness.settings.hudOffsetY == 60)

        // Double-click resets offsets to 0 and does not arm drag persistence for a later move.
        try panel.sendEvent(mouseEvent(.leftMouseDown, windowNumber: panel.windowNumber, clickCount: 2))
        try panel.sendEvent(mouseEvent(.leftMouseUp, windowNumber: panel.windowNumber, clickCount: 2))
        #expect(harness.settings.hudOffsetX == 0)
        #expect(harness.settings.hudOffsetY == 0)
        panel.setFrameOrigin(NSPoint(x: 180, y: 180))
        #expect(harness.settings.hudOffsetX == 0)
        #expect(harness.settings.hudOffsetY == 0)
    }

    // MARK: - Pre-show sizing, display changes, and empty content

    @Test func showPositionsBeforeOrderFrontAndHonorsPreShowSizeAndDisplayChanges() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        var orderFrontFrames: [NSRect] = []
        harness.hud.onOrderFrontForTesting = { orderFrontFrames.append($0) }

        // Size measured before the panel has ever been shown must be remembered.
        harness.hud.pillResized(to: CGSize(width: 310, height: 44))
        harness.appState.transition(to: .recording)
        harness.hud.show()

        let expectedSize = CGSize(width: 314, height: 44)
        let firstExpected = HUDPanelGeometry.frame(for: expectedSize, in: Self.primaryFrame, offset: .zero)
        #expect(harness.hud.isPanelVisible)
        #expect(orderFrontFrames.last == firstExpected)
        #expect(harness.hud.panelFrame == firstExpected)

        // Hiding, updating size while hidden, and moving to another display positions cleanly before ordering front.
        harness.hud.hide()
        harness.hud.pillResized(to: CGSize(width: 260, height: 44))
        harness.screenBox.visibleFrame = Self.secondaryFrame
        harness.hud.show()

        let secondExpected = HUDPanelGeometry.frame(
            for: CGSize(width: 264, height: 44), in: Self.secondaryFrame, offset: .zero
        )
        #expect(harness.hud.isPanelVisible)
        #expect(orderFrontFrames.last == secondExpected)
        #expect(harness.hud.panelFrame == secondExpected)
    }

    @Test func zeroSizeKeepsVisibleForActiveContentAndOrdersOutWhenIdleEmpty() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        // Active recording
        harness.appState.transition(to: .recording)
        harness.hud.show()
        harness.hud.pillResized(to: .zero)
        #expect(harness.hud.isPanelVisible)

        // Active review card
        harness.appState.transition(to: .transcribing)
        harness.appState.transition(to: .reviewingLowConfidence)
        harness.hud.showReview()
        harness.hud.pillResized(to: .zero)
        #expect(harness.hud.isPanelVisible)

        // Active flash while idle
        harness.appState.transition(to: .idle)
        harness.hud.flash(.noSpeech)
        harness.hud.pillResized(to: .zero)
        #expect(harness.hud.isPanelVisible)

        // Active undo offer while idle
        harness.appState.requestCleanupUndo = {}
        harness.hud.showUndoOffer()
        harness.hud.pillResized(to: .zero)
        #expect(harness.hud.isPanelVisible)
        harness.appState.requestCleanupUndo = nil

        // Active language suggestion while idle
        harness.appState.languageSuggestion = LanguageSuggestionPrompt(
            languageName: "German", switchLanguage: {}, disableSuggestions: {}
        )
        harness.hud.showLanguageSuggestion()
        harness.hud.pillResized(to: .zero)
        #expect(harness.hud.isPanelVisible)

        // Once idle with no flash/offer (`HUDPillContent.resolve == nil`), `.zero` orders the panel out.
        harness.appState.languageSuggestion = nil
        harness.hud.pillResized(to: .zero)
        #expect(!harness.hud.isPanelVisible)
    }
}
