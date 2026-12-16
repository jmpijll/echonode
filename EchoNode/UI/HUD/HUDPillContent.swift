import Foundation

/// What the pill is saying right now, decided in one place so the drawn pill and
/// what VoiceOver is told can never disagree about precedence.
nonisolated enum HUDPillContent: Equatable {
    case recording(HUDMode)
    case cancelConfirmation
    case silentInput(deviceName: String?)
    case reviewLowConfidence
    case reviewVoiceMismatch
    case uncertainWords
    case progress(AppPhase)
    case flash(HUDFlash)
    case undoOffer
    case languageSuggestion(languageName: String)

    /// The facts that decide it. A plain value, so the precedence is testable
    /// without an `AppState` or a microphone.
    struct Inputs {
        var phase: AppPhase = .idle
        var mode: HUDMode = .dictation
        var cancelConfirmationPending = false
        var hasLiveTranscript = false
        var inputIsSilent = false
        var inputDeviceName: String?
        var flaggedLowConfidence = false
        var flash: HUDFlash?
        var undoOffered = false
        var suggestedLanguageName: String?
    }

    /// `nil` when the pill has nothing to show (idle, no message).
    ///
    /// Idle shows, in order: an outcome flash, the undo offer, the language
    /// suggestion. While recording, a pending cancel confirmation outranks the
    /// silent-microphone warning, which a live transcript never shows (text is
    /// already coming out).
    static func resolve(_ inputs: Inputs) -> HUDPillContent? {
        switch inputs.phase {
        case .idle: idleContent(inputs)
        case .recording: recordingContent(inputs)
        case .reviewingLowConfidence: .reviewLowConfidence
        case .reviewingVoiceMismatch: .reviewVoiceMismatch
        case .inserting where inputs.flaggedLowConfidence: .uncertainWords
        case .transcribing, .inserting, .generating, .transcribingFile, .enrollingVoice, .recoveringRecording,
             .installingUpdate:
            .progress(inputs.phase)
        }
    }

    private static func idleContent(_ inputs: Inputs) -> HUDPillContent? {
        if let flash = inputs.flash {
            return .flash(flash)
        }
        if inputs.undoOffered {
            return .undoOffer
        }
        return inputs.suggestedLanguageName.map { .languageSuggestion(languageName: $0) }
    }

    private static func recordingContent(_ inputs: Inputs) -> HUDPillContent {
        if inputs.cancelConfirmationPending {
            return .cancelConfirmation
        }
        if inputs.inputIsSilent, !inputs.hasLiveTranscript {
            return .silentInput(deviceName: inputs.inputDeviceName)
        }
        return .recording(inputs.mode)
    }

    /// What VoiceOver is told when this appears, or `nil` for the brief progress
    /// states, which would only be noise. It is the text the pill draws, except
    /// that a microphone's name is read in full where the pill shortens it.
    var announcement: String? {
        switch self {
        case let .recording(mode):
            switch mode {
            case .dictation: AppPhase.recording.displayName
            case .command: String(localized: "Recording a command…")
            }
        case .cancelConfirmation: String(localized: "Press Esc again to cancel")
        case let .silentInput(deviceName): SilentInputWarning.message(deviceName: deviceName)
        case .reviewLowConfidence: String(localized: "Some words may be wrong — review before inserting")
        case .reviewVoiceMismatch: String(localized: "This doesn't sound like your enrolled voice")
        case .uncertainWords: String(localized: "Some words uncertain")
        case .progress: nil
        case let .flash(flash): flash.message
        case .undoOffer: String(localized: "Text cleaned up")
        case let .languageSuggestion(name): String(localized: "Dictate in \(name)?")
        }
    }
}
