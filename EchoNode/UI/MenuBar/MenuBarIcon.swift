import AppKit
import SwiftUI

/// What the menu bar icon communicates. Each state has its own silhouette,
/// not just a color or an animation, so they stay distinguishable in a
/// monochrome menu bar and for people who reduce motion.
nonisolated enum MenuBarIconState: Equatable {
    case idle
    case recording
    case processing
    /// Idle, but a permission is missing and dictation can't work yet.
    case needsAttention

    init(phase: AppPhase, permissionsGranted: Bool) {
        switch phase {
        // Voice enrollment holds the live microphone for its whole phase. The
        // short embedding step after capture shares that phase (the recorder's
        // own state isn't visible to the menu bar), so it reads as recording.
        case .recording, .enrollingVoice: self = .recording
        case .idle: self = permissionsGranted ? .idle : .needsAttention
        case .transcribing, .reviewingLowConfidence, .reviewingVoiceMismatch, .inserting, .generating, .transcribingFile,
             .recoveringRecording, .installingUpdate:
            self = .processing
        }
    }

    var symbolName: String {
        switch self {
        case .idle: "waveform"
        case .recording: "waveform.circle.fill"
        case .processing: "ellipsis.circle"
        case .needsAttention: "exclamationmark.triangle"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .idle: String(localized: "EchoNode")
        case .recording: String(localized: "EchoNode, recording")
        case .processing: String(localized: "EchoNode, processing")
        case .needsAttention: String(localized: "EchoNode, needs permission")
        }
    }
}

/// The menu bar's own icon: a normal template glyph (never a custom color)
/// that changes shape with `MenuBarIconState`.
struct MenuBarIcon: View {
    @Environment(\.openSettings) private var openSettings
    let appState: AppState
    let permissions: PermissionsService

    private var state: MenuBarIconState {
        MenuBarIconState(phase: appState.phase, permissionsGranted: permissions.allGranted)
    }

    var body: some View {
        Image(systemName: state.symbolName)
            .symbolEffect(.pulse, isActive: state == .recording || state == .processing)
            .accessibilityLabel(state.accessibilityLabel)
            .onReceive(NotificationCenter.default.publisher(for: .echoNodeReopenRequested)) { _ in
                openSettings()
                NSApp.activate()
                WindowActivation.activateNewestWindow()
            }
    }
}
