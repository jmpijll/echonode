import SwiftUI

/// Content of the floating recording pill: a live level waveform while
/// recording, and a small progress state for the later pipeline phases.
///
/// Takes its observable dependencies directly (not via `@Environment`)
/// because the view is hosted in a bare `NSPanel`, outside any scene.
struct RecordingHUDView: View {
    let appState: AppState
    let audio: AudioCaptureService
    /// Opens Settings → General's microphone section; the warning is a button.
    var onOpenMicrophoneSettings: () -> Void = {}

    private static let barCount = 24

    @State private var levelHistory = [Float](repeating: 0, count: barCount)
    @State private var isHovering = false

    var body: some View {
        Group {
            if appState.phase == .reviewingLowConfidence || appState.phase == .reviewingVoiceMismatch {
                // A taller panel with real controls reads better as a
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
                .hudSurface(in: RoundedRectangle(cornerRadius: 16))
            } else {
                pillContent
                    .padding(.horizontal, 14)
                    .frame(width: currentSize.width, height: currentSize.height)
                    .hudSurface(in: Capsule())
                    .onHover { isHovering = $0 }
            }
        }
        .onChange(of: audio.level) { _, newLevel in
            levelHistory.removeFirst()
            levelHistory.append(newLevel)
        }
    }

    private var pillContent: some View {
        HStack(spacing: 8) {
            if let flash = appState.hudFlash, appState.phase == .idle {
                flashContent(flash)
            } else if let undo = appState.requestCleanupUndo, appState.phase == .idle {
                undoCleanupButton(undo)
            } else if let suggestion = appState.languageSuggestion, appState.phase == .idle {
                languageSuggestionContent(suggestion)
            } else {
                phaseContent
            }
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch appState.phase {
        case .recording where !appState.liveTranscript.isEmpty:
            // Live streaming text (Nemotron, Apple Speech — empty for every
            // other engine, so this branch never affects the normal waveform
            // recording pill below).
            // `.truncationMode(.head)` keeps the *end* of a growing
            // transcript visible (the most recent words) with no
            // custom scrolling/truncation logic needed. A pending cancel
            // confirmation takes the text's place so it is never hidden.
            if appState.cancelConfirmationPending {
                cancelConfirmationPrompt
            } else {
                Text(appState.liveTranscript)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.head)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            cancelButton
        case .recording:
            recordingGlyph
            if appState.cancelConfirmationPending {
                cancelConfirmationPrompt
            } else if audio.inputIsSilent {
                silentInputWarning
            } else {
                waveform
            }
            cancelButton
        case .inserting where appState.lastInsertionFlaggedLowConfidence:
            // The passive marker — purely informational, never blocks
            // or delays anything beyond this brief flash (see
            // `DictationCoordinator.insertAndRecord`'s doc comment).
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Some words uncertain")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .idle, .transcribing, .inserting, .generating, .transcribingFile, .reviewingLowConfidence, .reviewingVoiceMismatch,
             .enrollingVoice, .recoveringRecording:
            // `.generating` (Transforms), `.transcribingFile`,
            // `.reviewingLowConfidence`, and
            // `.reviewingVoiceMismatch` — the latter two handled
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

    private var cancelConfirmationPrompt: some View {
        Text("Press Esc again to cancel")
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
    }

    /// The microphone has delivered nothing but silence since the recording
    /// began. The recording carries on; this only tells the user why nothing
    /// will come out of it, and a click opens the microphone settings.
    private var silentInputWarning: some View {
        Button(action: onOpenMicrophoneSettings) {
            Label {
                Text(SilentInputWarning.message(deviceName: audio.inputDeviceName))
                    .font(.callout)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } icon: {
                Image(systemName: "mic.slash.fill")
                    .foregroundStyle(.orange)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .help(Text("Open microphone settings"))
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

    @ViewBuilder
    private func flashContent(_ flash: HUDFlash) -> some View {
        Image(systemName: flash.symbol)
            .foregroundStyle(flash.isProblem ? Color.orange : Color.secondary)
        Text(flash.message)
            .font(.callout)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    /// The one-click way to take back a cleanup right after insertion. Mouse
    /// only, like the review buttons: the pill never becomes key, and the
    /// recorded shortcut covers the keyboard.
    private func undoCleanupButton(_ undo: @escaping () -> Void) -> some View {
        Button(action: undo) {
            Label("Undo cleanup", systemImage: "arrow.uturn.backward")
                .font(.callout)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text("Put the original wording back"))
    }

    /// "Sounded like German — switch?" Mouse-only for the same reason as the
    /// undo button; "Don't suggest" is the persistent opt-out at the point of
    /// annoyance, with Settings → Dictation to turn it back on.
    private func languageSuggestionContent(_ suggestion: LanguageSuggestionPrompt) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "globe")
                .foregroundStyle(.secondary)
            Text("Sounded like \(suggestion.languageName)")
                .font(.callout)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Switch") {
                suggestion.switchLanguage()
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.semibold))
            .foregroundStyle(.tint)
            .accessibilityLabel(Text("Switch dictation language to \(suggestion.languageName)"))
            .help(Text("Use this language for dictation from now on"))
            Button("Don't suggest") {
                suggestion.disableSuggestions()
            }
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(.secondary)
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

    /// The raw transcript with uncertain words highlighted (the same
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

    /// No per-word highlight (there's nothing wrong with the words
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
        if appState.phase == .idle, appState.languageSuggestion != nil {
            RecordingHUDMetrics.suggestionSize
        } else if appState.phase == .idle, appState.hudFlash != nil || appState.requestCleanupUndo != nil {
            RecordingHUDMetrics.flashSize
        } else if appState.phase == .recording, !appState.liveTranscript.isEmpty {
            RecordingHUDMetrics.expandedSize
        } else if appState.phase == .recording, audio.inputIsSilent {
            RecordingHUDMetrics.silentInputSize(for: appState.hudMode)
        } else if appState.hudMode == .command {
            RecordingHUDMetrics.commandSize
        } else {
            RecordingHUDMetrics.size
        }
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

/// Fixed pill dimensions shared with the hosting panel.
nonisolated enum RecordingHUDMetrics {
    static let size = CGSize(width: 230, height: 44)
    /// Used only while a streaming dictation is showing live text —
    /// two lines of text need meaningfully more room than the waveform's
    /// fixed 44pt height. `HUDPanelController.show(expanded:)` picks this
    /// size once, at the start of a streaming dictation; it's a fixed cap,
    /// not something that grows further as the live transcript lengthens
    /// (the text itself scrolls via `.truncationMode(.head)` instead).
    static let expandedSize = CGSize(width: 380, height: 64)
    /// Outcome messages are longer than the waveform pill allows in Dutch.
    static let flashSize = CGSize(width: 320, height: 44)
    /// The language suggestion carries a sentence plus two buttons, so it needs
    /// more room than an outcome message ("Klonk als Duits — Wisselen / Niet
    /// meer voorstellen").
    static let suggestionSize = CGSize(width: 400, height: 44)
    /// Command Mode's pill carries a text label, so it is wider than dictation's.
    static let commandSize = CGSize(width: 290, height: 44)
    static let commandTint = Color.indigo
    /// Wide enough for "No sound from <microphone name>" next to the glyph
    /// (Command Mode's label makes its pill wider again).
    static func silentInputSize(for mode: HUDMode) -> CGSize {
        switch mode {
        case .dictation: CGSize(width: 340, height: 44)
        case .command: CGSize(width: 400, height: 44)
        }
    }

    /// The low-confidence review state — room for a few lines of
    /// highlighted transcript plus the Insert/Discard buttons.
    static let reviewSize = CGSize(width: 380, height: 180)
}
