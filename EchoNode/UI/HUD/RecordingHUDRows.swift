import AppKit
import SwiftUI

/// Recording-state pill row: glyph, centre (waveform, live text, cancel prompt
/// or the silent-input warning), elapsed timer, and cancel button. A streaming
/// dictation shows its live text instead of the waveform and leaves out the glyph.
struct HUDRecordingRow: View {
    let content: HUDPillContent
    let appState: AppState
    let waveformHistory: HUDWaveformHistory
    let elapsed: TimeInterval
    let isHovering: Bool
    let design: HUDDesign
    let onOpenMicrophoneSettings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLive = !appState.liveTranscript.isEmpty
        let silentPlan = silentRowPlan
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
    private var silentRowPlan: SilentRowLayout.Plan? {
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
    }

    /// Scrolling bar meter: each bar shows one recent level sample.
    private var waveform: some View {
        let levels = waveformHistory.levels(for: appState.recordingStartedAt)
        return HStack(alignment: .center, spacing: 2) {
            ForEach(levels.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(appState.hudMode == .command ? AnyShapeStyle(RecordingHUDMetrics.commandTint) : AnyShapeStyle(.tint))
                    .frame(width: 3, height: CGFloat(4 + levels[index] * 22))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: levels)
        .frame(maxWidth: .infinity)
        .id(appState.recordingStartedAt)
    }
}

/// Passive marker shown briefly after an insertion with uncertain words.
struct HUDUncertainWordsRow: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
        Text("Some words uncertain")
            .font(.callout)
    }
}

/// Progress indicator row for transcribing/inserting/recovering phases.
struct HUDProgressRow: View {
    let phase: AppPhase

    var body: some View {
        ProgressView()
            .controlSize(.small)
        Text(phase.displayName)
            .font(.callout)
    }
}

/// One message and at most one action button, in the same arrangement for
/// every alert and offer in the pill.
struct HUDAlertRow<Trailing: View>: View {
    let symbol: String
    let tint: Color
    let message: String
    let action: HUDPillAction?
    let actionStyle: HUDActionStyle
    @ViewBuilder let trailing: () -> Trailing

    init(
        symbol: String,
        tint: Color,
        message: String,
        action: HUDPillAction?,
        actionStyle: HUDActionStyle,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.symbol = symbol
        self.tint = tint
        self.message = message
        self.action = action
        self.actionStyle = actionStyle
        self.trailing = trailing
    }

    var body: some View {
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
                HUDActionButton(action: action, style: actionStyle)
            }
        }
    }
}

struct HUDFlashRow: View {
    let flash: HUDFlash
    let actionStyle: HUDActionStyle
    let onFlashAction: (HUDFlashAction) -> Void

    var body: some View {
        HUDAlertRow(
            symbol: flash.symbol,
            tint: flash.isProblem ? Color.orange : Color.secondary,
            message: flash.message,
            action: flash.action.map { flashAction in
                HUDPillAction(
                    title: flashAction.title, symbol: flashAction.symbol, label: flashAction.label,
                    perform: { onFlashAction(flashAction) }
                )
            },
            actionStyle: actionStyle
        )
    }
}

/// The one-click way to take back a cleanup right after insertion. Mouse
/// only, like the review buttons: the pill never becomes key, and the
/// recorded shortcut covers the keyboard.
struct HUDUndoOfferRow: View {
    let undo: () -> Void
    let actionStyle: HUDActionStyle

    var body: some View {
        HUDAlertRow(
            symbol: "sparkles",
            tint: .secondary,
            message: String(localized: "Text cleaned up"),
            action: HUDPillAction(
                title: String(localized: "Undo"), symbol: "arrow.uturn.backward",
                label: String(localized: "Undo cleanup"), perform: undo
            ),
            actionStyle: actionStyle
        )
    }
}

/// "Dictate in German?" Mouse-only for the same reason as the undo button;
/// "Don't suggest" is the persistent opt-out at the point of annoyance, with
/// Settings → Dictation to turn it back on.
struct HUDLanguageSuggestionRow: View {
    let languageName: String
    let suggestion: LanguageSuggestionPrompt
    let actionStyle: HUDActionStyle

    var body: some View {
        HUDAlertRow(
            symbol: "globe",
            tint: .secondary,
            message: String(localized: "Dictate in \(languageName)?"),
            action: HUDPillAction(
                title: String(localized: "Switch"), symbol: "arrow.left.arrow.right",
                label: String(localized: "Switch dictation language to \(languageName)"), perform: suggestion.switchLanguage
            ),
            actionStyle: actionStyle
        ) {
            Button("Don't suggest") {
                suggestion.disableSuggestions()
            }
            .buttonStyle(.plain)
            .font(.callout)
        }
    }
}
