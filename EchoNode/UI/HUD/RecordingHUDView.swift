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
        Group {
            if appState.phase == .reviewingLowConfidence || appState.phase == .reviewingVoiceMismatch {
                // A taller panel with real controls (M49) reads better as a
                // rounded rectangle than the pill's usual capsule — a
                // capsule at this height/width would look like an odd oval,
                // not a natural container for two buttons.
                Group {
                    if appState.phase == .reviewingVoiceMismatch {
                        voiceMismatchContent
                    } else {
                        reviewContent
                    }
                }
                .padding(14)
                .frame(width: RecordingHUDMetrics.reviewSize.width, height: RecordingHUDMetrics.reviewSize.height)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator, lineWidth: 0.5))
            } else {
                pillContent
                    .padding(.horizontal, 14)
                    .frame(width: currentSize.width, height: currentSize.height)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
            }
        }
        .onChange(of: audio.level) { _, newLevel in
            levelHistory.removeFirst()
            levelHistory.append(newLevel)
        }
    }

    private var pillContent: some View {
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
            case .inserting where appState.lastInsertionFlaggedLowConfidence:
                // M49's passive marker — purely informational, never blocks
                // or delays anything beyond this brief flash (see
                // `DictationCoordinator.insertAndRecord`'s doc comment).
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Some words uncertain")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .idle, .transcribing, .inserting, .generating, .transcribingFile, .reviewingLowConfidence, .reviewingVoiceMismatch,
                 .enrollingVoice, .recoveringRecording:
                // `.generating` (M16, Transforms), `.transcribingFile` (M17,
                // file transcription), `.reviewingLowConfidence` (M49), and
                // `.reviewingVoiceMismatch` (M51) — the latter two handled
                // by `reviewContent`/`voiceMismatchContent` above — never
                // actually reach this branch in practice, but the switch
                // must stay exhaustive.
                ProgressView()
                    .controlSize(.small)
                Text(appState.phase.displayName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// M49: the raw transcript with uncertain words highlighted (the same
    /// highlight History already uses), plus an explicit Insert/Discard
    /// choice. Mouse-only by design — this panel deliberately never becomes
    /// key (see `HUDPanelController.showReview`'s doc comment), so there's
    /// no reliable way to wire a keyboard shortcut here without risking the
    /// exact focus-stealing this app's HUD is built to avoid.
    private var reviewContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Some words may be wrong — review before inserting")
                    .font(.callout)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            ScrollView {
                Text(ConfidenceHighlighter.highlighted(appState.reviewRawTranscript, tokenTimings: appState.reviewTokenTimings))
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Discard") {
                    appState.reviewDecisionHandler?(false)
                }
                Button("Insert Anyway") {
                    appState.reviewDecisionHandler?(true)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    /// M51: no per-word highlight (there's nothing wrong with the words
    /// themselves), just a warning that this dictation's voice doesn't
    /// match the enrolled speaker, a preview of what would be inserted, and
    /// the same explicit Insert Anyway/Discard choice `reviewContent` uses
    /// — same mouse-only reasoning (see that property's own doc comment).
    private var voiceMismatchContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("This doesn't sound like your enrolled voice")
                    .font(.callout)
            } icon: {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .foregroundStyle(.orange)
            }
            ScrollView {
                Text(appState.voiceMismatchTranscript)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Discard") {
                    appState.reviewDecisionHandler?(false)
                }
                Button("Insert Anyway") {
                    appState.reviewDecisionHandler?(true)
                }
                .buttonStyle(.borderedProminent)
            }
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
    /// M49's low-confidence review state — room for a few lines of
    /// highlighted transcript plus the Insert/Discard buttons.
    static let reviewSize = CGSize(width: 380, height: 180)
}
