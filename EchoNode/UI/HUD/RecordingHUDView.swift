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
            case .recording:
                Image(systemName: "mic.fill")
                    .foregroundStyle(.red)
                waveform
            case .idle, .transcribing, .inserting:
                ProgressView()
                    .controlSize(.small)
                Text(appState.phase.displayName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: RecordingHUDMetrics.size.width, height: RecordingHUDMetrics.size.height)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .onChange(of: audio.level) { _, newLevel in
            levelHistory.removeFirst()
            levelHistory.append(newLevel)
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
}
