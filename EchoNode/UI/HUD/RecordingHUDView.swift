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

    private static let barCount = 24

    @State private var levelHistory = [Float](repeating: 0, count: barCount)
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
            levelHistory.removeFirst()
            levelHistory.append(newLevel)
        }
        .onChange(of: appState.recordingStartedAt) { _, startedAt in
            if startedAt != nil {
                levelHistory = [Float](repeating: 0, count: Self.barCount)
            }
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
            recordingRow(content)
        case .uncertainWords:
            // The passive marker — purely informational, never blocks
            // or delays anything beyond this brief flash (see
            // `DictationCoordinator.insertAndRecord`'s doc comment).
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Some words uncertain")
                .font(.callout)
        case let .progress(phase):
            ProgressView()
                .controlSize(.small)
            Text(phase.displayName)
                .font(.callout)
        case let .flash(flash):
            flashRow(flash)
        case .undoOffer:
            undoOfferRow
        case let .languageSuggestion(languageName):
            languageSuggestionRow(languageName)
        case .reviewLowConfidence, .reviewVoiceMismatch:
            EmptyView() // drawn as a card, not a pill
        }
    }

    // MARK: - Recording

    /// Glyph, the centre (waveform, live text, cancel prompt or the silent-input
    /// warning), the elapsed timer and the cancel button. A streaming dictation
    /// shows its live text instead of the waveform and leaves out the glyph.
    @ViewBuilder
    private func recordingRow(_ content: HUDPillContent) -> some View {
        let isLive = !appState.liveTranscript.isEmpty
        let silentPlan = silentRowPlan(for: content)
        let timer = silentPlan.map(\.timer) ?? design.timer
        if !isLive {
            recordingGlyph
        }
        if design.timer == .leadingClock {
            elapsedLabel(timer)
        }
        switch content {
        case .cancelConfirmation:
            cancelConfirmationPrompt
        case let .silentInput(deviceName):
            silentInputWarning(deviceName: deviceName, message: silentPlan?.message ?? "")
        default:
            if isLive {
                // `.truncationMode(.head)` keeps the *end* of a growing
                // transcript visible (the most recent words) with no
                // custom scrolling/truncation logic needed.
                Text(appState.liveTranscript)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.head)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                waveform
            }
        }
        if design.timer != .leadingClock {
            elapsedLabel(timer)
        }
        cancelButton
    }

    private var cancelConfirmationPrompt: some View {
        Text("Press Esc again to cancel")
            .font(.callout)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity)
    }

    /// The microphone has delivered nothing but silence since the recording
    /// began. The recording carries on; this only tells the user why nothing
    /// will come out of it, and offers the microphone settings. The device
    /// name is shortened in the middle when long; the tooltip and VoiceOver
    /// keep the whole name.
    private func silentInputWarning(deviceName: String?, message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.slash.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .help(SilentInputWarning.message(deviceName: deviceName))
                .accessibilityLabel(Text(SilentInputWarning.message(deviceName: deviceName)))
            Spacer(minLength: 8)
            HUDActionButton(
                action: HUDPillAction(
                    title: String(localized: "Microphone Settings…"), symbol: "gearshape",
                    label: String(localized: "Open microphone settings"), perform: onOpenMicrophoneSettings
                ),
                style: design.action
            )
        }
    }

    /// The silent-microphone row, fitted to the screen: what gives way when the name,
    /// the badge and the buttons together are wider than it allows is `SilentRowLayout`'s call.
    private func silentRowPlan(for content: HUDPillContent) -> SilentRowLayout.Plan? {
        guard case let .silentInput(deviceName) = content else { return nil }
        return SilentRowLayout.plan(
            deviceName: deviceName,
            context: SilentRowLayout.Context(
                mode: appState.hudMode, elapsed: elapsed, timerStyle: design.timer,
                screenWidth: NSScreen.main?.visibleFrame.width ?? 1440
            ),
            measure: HUDTextMetrics.calloutWidth
        )
    }

    /// Dictation shows the red microphone; Command Mode swaps in its own
    /// glyph and a label so the two pills are never mistaken for each other.
    @ViewBuilder
    private var recordingGlyph: some View {
        switch appState.hudMode {
        case .dictation:
            Image(systemName: "mic.fill")
                .foregroundStyle(.red)
        case .command:
            Image(systemName: "wand.and.sparkles")
                .foregroundStyle(RecordingHUDMetrics.commandTint)
            Text("Command")
                .font(.callout.weight(.semibold))
                .foregroundStyle(RecordingHUDMetrics.commandTint)
        }
    }

    /// Nothing for the first `RecordingElapsed.threshold` seconds.
    @ViewBuilder
    private func elapsedLabel(_ style: HUDTimerStyle?) -> some View {
        if let style, let text = RecordingElapsed.text(elapsed: elapsed, style: style) {
            Group {
                switch style {
                case .trailingClock:
                    Text(text)
                        .font(.callout.monospacedDigit())
                case .leadingClock:
                    Text(text)
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                case .trailingBadgeWords:
                    Text(text)
                        .font(.caption.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.12), in: Capsule())
                }
            }
            .lineLimit(1)
            .accessibilityLabel(Text("Recording time \(RecordingElapsed.spoken(elapsed: elapsed))"))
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

    // MARK: - Alerts and offers

    /// One message and at most one button, in the same arrangement for every
    /// alert and offer in the pill.
    private func alertRow(
        symbol: String, tint: Color, message: String, action: HUDPillAction?, @ViewBuilder trailing: () -> some View = { EmptyView() }
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
            Text(message)
                .font(.callout)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            trailing()
            if let action {
                HUDActionButton(action: action, style: design.action)
            }
        }
    }

    private func flashRow(_ flash: HUDFlash) -> some View {
        alertRow(
            symbol: flash.symbol, tint: flash.isProblem ? Color.orange : Color.secondary, message: flash.message,
            action: flash.action.map { flashAction in
                HUDPillAction(
                    title: flashAction.title, symbol: flashAction.symbol, label: flashAction.label,
                    perform: { onFlashAction(flashAction) }
                )
            }
        )
    }

    /// The one-click way to take back a cleanup right after insertion. Mouse
    /// only, like the review buttons: the pill never becomes key, and the
    /// recorded shortcut covers the keyboard.
    @ViewBuilder
    private var undoOfferRow: some View {
        if let undo = appState.requestCleanupUndo {
            alertRow(
                symbol: "sparkles", tint: .secondary, message: String(localized: "Text cleaned up"),
                action: HUDPillAction(
                    title: String(localized: "Undo"), symbol: "arrow.uturn.backward",
                    label: String(localized: "Undo cleanup"), perform: undo
                )
            )
        }
    }

    /// "Dictate in German?" Mouse-only for the same reason as the undo button;
    /// "Don't suggest" is the persistent opt-out at the point of annoyance, with
    /// Settings → Dictation to turn it back on.
    @ViewBuilder
    private func languageSuggestionRow(_ languageName: String) -> some View {
        if let suggestion = appState.languageSuggestion {
            alertRow(
                symbol: "globe", tint: .secondary, message: String(localized: "Dictate in \(languageName)?"),
                action: HUDPillAction(
                    title: String(localized: "Switch"), symbol: "arrow.left.arrow.right",
                    label: String(localized: "Switch dictation language to \(languageName)"), perform: suggestion.switchLanguage
                ),
                trailing: {
                    Button("Don't suggest") {
                        suggestion.disableSuggestions()
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                }
            )
        }
    }

    /// Takes up its space even while invisible so the pill never shifts when
    /// the pointer arrives. The panel never becomes key, so this is also the
    /// only way to cancel with the mouse.
    private var cancelButton: some View {
        Button {
            appState.requestRecordingCancel?()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .imageScale(.large)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(Text("Cancel recording"))
        .accessibilityLabel(Text("Cancel recording"))
        .opacity(isHovering || appState.cancelConfirmationPending ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    /// Scrolling bar meter: each bar shows one recent level sample.
    private var waveform: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(levelHistory.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(appState.hudMode == .command ? AnyShapeStyle(RecordingHUDMetrics.commandTint) : AnyShapeStyle(.tint))
                    .frame(width: 3, height: CGFloat(4 + levelHistory[index] * 22))
            }
        }
        .animation(.easeOut(duration: 0.08), value: levelHistory)
        .frame(maxWidth: .infinity)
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
