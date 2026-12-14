import AppKit
import SwiftUI

/// Content of the floating recording pill: a live level waveform while
/// recording, and a small progress state for the later pipeline phases.
///
/// Takes its observable dependencies directly (not via `@Environment`)
/// because the view is hosted in a bare `NSPanel`, outside any scene.
///
/// The pill is as wide as what it says: nothing here is scaled down or wrapped
/// to fit a fixed width. The view reports its size through `onSizeChange` and
/// the panel follows it.
struct RecordingHUDView: View {
    let appState: AppState
    let audio: AudioCaptureService
    var design: HUDDesign = .standard
    /// Opens Settings → General's microphone section; the silent-input warning offers it.
    var onOpenMicrophoneSettings: () -> Void = {}
    var onFlashAction: (HUDFlashAction) -> Void = { _ in }
    var onSizeChange: (CGSize) -> Void = { _ in }

    @State private var waveformHistory = HUDWaveformHistory()
    @State private var isHovering = false
    @State private var elapsed: TimeInterval = 0

    private var content: HUDPillContent? {
        HUDPillContent.resolve(HUDPillContent.Inputs(
            phase: appState.phase, mode: appState.hudMode, cancelConfirmationPending: appState.cancelConfirmationPending,
            hasLiveTranscript: !appState.liveTranscript.isEmpty, inputIsSilent: audio.inputIsSilent,
            inputDeviceName: audio.inputDeviceName, flaggedLowConfidence: appState.lastInsertionFlaggedLowConfidence,
            flash: appState.hudFlash, undoOffered: appState.requestCleanupUndo != nil,
            suggestedLanguageName: appState.languageSuggestion?.languageName
        ))
    }

    var body: some View {
        Group {
            switch content {
            case .reviewLowConfidence:
                reviewCard { HUDReviewContent(appState: appState, kind: .lowConfidence) }
            case .reviewVoiceMismatch:
                reviewCard { HUDReviewContent(appState: appState, kind: .voiceMismatch) }
            case let content?:
                pill(content)
            case nil:
                EmptyView()
            }
        }
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size) { onSizeChange($0) }
        .onChange(of: audio.level) { _, newLevel in
            waveformHistory.append(newLevel, for: appState.recordingStartedAt)
        }
        .task(id: appState.recordingStartedAt) { await trackElapsed() }
    }

    /// A taller panel with real controls reads better as a rounded rectangle
    /// than the pill's usual capsule — a capsule at this height/width would
    /// look like an odd oval, not a natural container for two buttons.
    private func reviewCard(@ViewBuilder _ body: () -> some View) -> some View {
        body()
            .padding(14)
            .frame(width: RecordingHUDMetrics.reviewSize.width, height: RecordingHUDMetrics.reviewSize.height)
            .hudSurface(in: RoundedRectangle(cornerRadius: 16))
    }

    private func pill(_ content: HUDPillContent) -> some View {
        let isLive = appState.phase == .recording && !appState.liveTranscript.isEmpty
        return HStack(spacing: 8) { pillRow(content) }
            .padding(.horizontal, 14)
            .frame(minWidth: isLive ? RecordingHUDMetrics.expandedSize.width : RecordingHUDMetrics.minimumWidth)
            .frame(width: isLive ? RecordingHUDMetrics.expandedSize.width : nil)
            .frame(height: isLive ? RecordingHUDMetrics.expandedSize.height : RecordingHUDMetrics.height)
            .hudSurface(in: Capsule())
            .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private func pillRow(_ content: HUDPillContent) -> some View {
        switch content {
        case .recording, .cancelConfirmation, .silentInput:
            HUDRecordingRow(
                content: content,
                appState: appState,
                waveformHistory: waveformHistory,
                elapsed: elapsed,
                isHovering: isHovering,
                design: design,
                onOpenMicrophoneSettings: onOpenMicrophoneSettings
            )
        case .uncertainWords:
            HUDUncertainWordsRow()
        case let .progress(phase):
            HUDProgressRow(phase: phase)
        case let .flash(flash):
            HUDFlashRow(flash: flash, actionStyle: design.action, onFlashAction: onFlashAction)
        case .undoOffer:
            if let undo = appState.requestCleanupUndo {
                HUDUndoOfferRow(undo: undo, actionStyle: design.action)
            }
        case let .languageSuggestion(languageName):
            if let suggestion = appState.languageSuggestion {
                HUDLanguageSuggestionRow(languageName: languageName, suggestion: suggestion, actionStyle: design.action)
            }
        case .reviewLowConfidence, .reviewVoiceMismatch:
            EmptyView() // drawn as a card, not a pill
        }
    }

    /// Ticks the elapsed time once a second while a recording runs, on the
    /// second boundaries so the label never lags.
    private func trackElapsed() async {
        guard let start = appState.recordingStartedAt else {
            elapsed = 0
            return
        }
        while !Task.isCancelled {
            elapsed = Date().timeIntervalSince(start)
            let untilNextSecond = 1 - elapsed.truncatingRemainder(dividingBy: 1)
            try? await Task.sleep(for: .seconds(untilNextSecond + 0.02))
        }
    }
}

/// Pill dimensions that are not decided by the content: the height, the narrowest
/// pill, and the two shapes that are fixed boxes (live text, review card).
nonisolated enum RecordingHUDMetrics {
    static let height: CGFloat = 44
    static let minimumWidth: CGFloat = 220
    /// The widest a pill may be, and how much of the screen's width it always leaves free.
    static let maximumWidth: CGFloat = 620
    static let screenMargin: CGFloat = 48
    /// The round action button; the system's smallest comfortable pointer target is 24 pt.
    static let actionIconDiameter: CGFloat = 28
    /// Used only while a streaming dictation is showing live text — two lines of
    /// text need more room than the waveform's 44pt height, and the text itself
    /// scrolls (`.truncationMode(.head)`) rather than growing the pill further.
    static let expandedSize = CGSize(width: 380, height: 64)
    static let commandTint = Color.indigo

    /// The low-confidence review state — room for a few lines of
    /// highlighted transcript plus the Insert/Discard buttons.
    static let reviewSize = CGSize(width: 380, height: 180)
}

/// Measures text the way the pill draws it.
nonisolated enum HUDTextMetrics {
    static func calloutWidth(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .callout)]).width.rounded(.up)
    }
}
