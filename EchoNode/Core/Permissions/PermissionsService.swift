import AppKit
import ApplicationServices
import AVFoundation
import Foundation
import Observation

/// Tracks the TCC permissions EchoNode needs (Microphone, Accessibility).
///
/// States are re-checkable on demand: ad-hoc signed binaries lose their TCC
/// grants whenever the binary changes, so onboarding can be re-run from the
/// menu bar at any time and views poll `refresh()` while waiting for the user
/// to flip a System Settings toggle.
@MainActor @Observable final class PermissionsService {
    private(set) var microphone: PermissionStatus = .notDetermined
    private(set) var accessibility: PermissionStatus = .denied

    var allGranted: Bool {
        microphone.isGranted && accessibility.isGranted
    }

    /// Where `refresh()` reads the current states from: the live TCC state by
    /// default, a fake in tests (which must not depend on real grants).
    typealias StatusReader = @MainActor () -> (microphone: PermissionStatus, accessibility: PermissionStatus)

    private let readStatus: StatusReader

    init(readStatus: @escaping StatusReader = PermissionsService.readSystemStatus) {
        self.readStatus = readStatus
        refresh()
    }

    /// Re-reads both permission states.
    func refresh() {
        (microphone, accessibility) = readStatus()
    }

    static func readSystemStatus() -> (microphone: PermissionStatus, accessibility: PermissionStatus) {
        (
            PermissionStatus(microphone: AVCaptureDevice.authorizationStatus(for: .audio)),
            PermissionStatus(accessibilityTrusted: AXIsProcessTrusted())
        )
    }

    /// Shows the system microphone prompt (only effective while `.notDetermined`).
    func requestMicrophoneAccess() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
        Log.app.info("Microphone permission after request: \(String(describing: self.microphone), privacy: .public)")
    }

    /// Asks the system to prompt for Accessibility trust. macOS shows the prompt
    /// only once per (signature, TCC reset) — afterwards the user must use the
    /// System Settings pane, so callers should offer `openAccessibilitySettings()` too.
    func requestAccessibilityAccess() {
        // Literal value of kAXTrustedCheckOptionPrompt — the C global itself is
        // rejected by Swift 6 strict concurrency (shared mutable state).
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    /// Deep-links into System Settings → Privacy & Security panes.
    nonisolated static let microphoneSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
    nonisolated static let accessibilitySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    func openMicrophoneSettings() {
        NSWorkspace.shared.open(Self.microphoneSettingsURL)
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(Self.accessibilitySettingsURL)
    }
}
