import SwiftUI

/// Content of the floating recording pill: a live level waveform while
/// recording, and a small progress state for the later pipeline phases.
///
/// Takes its observable dependencies directly (not via `@Environment`)
/// because the view is hosted in a bare `NSPanel`, outside any scene.
struct RecordingHUDView: View {
    let appState: AppState
    let audio: AudioCaptureService

    private static let barCount = 24

    @State private var levelHistory = [Float](repeating: 0, count: barCount)

    var body: some View {
        HStack(spacing: 8) {
            switch appState.phase {
            case .recording where !appState.liveTranscript.isEmpty:
                // Live streaming text (v1.2 Nemotron; M39 Apple Speech
                // Streaming — empty for every other engine, so this branch
                // never affects the normal waveform recording pill below).
                // `.truncationMode(.head)` keeps the *end* of a growing
                // transcript visible (the most recent words) with no
                // custom scrolling/truncation logic needed.
                Text(appState.liveTranscript)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.head)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .recording:
                Image(systemName: "mic.fill")
                    .foregroundStyle(.red)
                waveform
            case .idle, .transcribing, .inserting, .generating, .transcribingFile:
                // `.generating` (M16, Transforms) and `.transcribingFile`
                // (M17, file transcription) never actually reach this view in
                // practice — the HUD panel is never shown for either — but
                // the switch must stay exhaustive.
                ProgressView()
                    .controlSize(.small)
                Text(appState.phase.displayName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: currentSize.width, height: currentSize.height)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .onChange(of: audio.level) { _, newLevel in
            levelHistory.removeFirst()
            levelHistory.append(newLevel)
        }
    }

    /// Matches whichever size `HUDPanelController.show(expanded:)` chose
    /// for the actual NSPanel — decided once per dictation (not
    /// continuously as live text grows), so this doesn't need to track
    /// `liveTranscript`'s length, only whether it's non-empty.
    private var currentSize: CGSize {
        if appState.phase == .recording, !appState.liveTranscript.isEmpty {
            RecordingHUDMetrics.expandedSize
        } else {
            RecordingHUDMetrics.size
        }
    }

    /// Scrolling bar meter: each bar shows one recent level sample.
    private var waveform: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(levelHistory.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(.tint)
                    .frame(width: 3, height: CGFloat(4 + levelHistory[index] * 22))
            }
        }
        .animation(.easeOut(duration: 0.08), value: levelHistory)
        .frame(maxWidth: .infinity)
    }
}

/// Fixed pill dimensions shared with the hosting panel.
nonisolated enum RecordingHUDMetrics {
    static let size = CGSize(width: 230, height: 44)
    /// Used only while a streaming (v1.2) dictation is showing live text —
    /// two lines of text need meaningfully more room than the waveform's
    /// fixed 44pt height. `HUDPanelController.show(expanded:)` picks this
    /// size once, at the start of a streaming dictation; it's a fixed cap,
    /// not something that grows further as the live transcript lengthens
    /// (the text itself scrolls via `.truncationMode(.head)` instead).
    static let expandedSize = CGSize(width: 380, height: 64)
}
