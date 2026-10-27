@testable import EchoNode
import Foundation
import Testing

@MainActor
struct HUDPillContentTests {
    private func resolve(_ configure: (inout HUDPillContent.Inputs) -> Void) -> HUDPillContent? {
        var inputs = HUDPillContent.Inputs()
        configure(&inputs)
        return HUDPillContent.resolve(inputs)
    }

    // MARK: - Precedence

    @Test func anIdlePillWithNothingToSayShowsNothing() {
        #expect(resolve { _ in } == nil)
    }

    @Test func whileIdleAFlashOutranksTheUndoOfferAndTheSuggestion() {
        let all = resolve {
            $0.flash = .noSpeech
            $0.undoOffered = true
            $0.suggestedLanguageName = "German"
        }
        #expect(all == .flash(.noSpeech))
        #expect(resolve { $0.undoOffered = true
            $0.suggestedLanguageName = "German"
        } == .undoOffer)
        #expect(resolve { $0.suggestedLanguageName = "German" } == .languageSuggestion(languageName: "German"))
    }

    @Test func offersAreNeverShownOverARunningPhase() {
        let running = resolve {
            $0.phase = .transcribing
            $0.flash = .noSpeech
            $0.undoOffered = true
            $0.suggestedLanguageName = "German"
        }
        #expect(running == .progress(.transcribing))
    }

    @Test func aPendingCancelOutranksTheSilentMicrophoneWarning() {
        let content = resolve {
            $0.phase = .recording
            $0.cancelConfirmationPending = true
            $0.inputIsSilent = true
        }
        #expect(content == .cancelConfirmation)
    }

    @Test func liveTextMeansTheMicrophoneIsWorkingSoNoSilentWarning() {
        let content = resolve {
            $0.phase = .recording
            $0.inputIsSilent = true
            $0.hasLiveTranscript = true
        }
        #expect(content == .recording(.dictation))
    }

    @Test func aSilentRecordingNamesTheDevice() {
        let content = resolve {
            $0.phase = .recording
            $0.mode = .command
            $0.inputIsSilent = true
            $0.inputDeviceName = "Studio Mic"
        }
        #expect(content == .silentInput(deviceName: "Studio Mic"))
    }

    @Test func theReviewPhasesAndTheUncertainMarkerHaveTheirOwnContent() {
        #expect(resolve { $0.phase = .reviewingLowConfidence } == .reviewLowConfidence)
        #expect(resolve { $0.phase = .reviewingVoiceMismatch } == .reviewVoiceMismatch)
        #expect(resolve { $0.phase = .inserting
            $0.flaggedLowConfidence = true
        } == .uncertainWords)
        #expect(resolve { $0.phase = .inserting } == .progress(.inserting))
    }

    // MARK: - What VoiceOver is told

    @Test func aFlashIsAnnouncedWithTheTextTheSightedUserSees() {
        for flash in [HUDFlash.noSpeech, .microphoneAccessNeeded, .insertionFailed, .undoCopiedToClipboard, .languageSwitched("German")] {
            #expect(HUDPillContent.flash(flash).announcement == flash.message)
        }
    }

    @Test func theSilentWarningIsAnnouncedWithTheFullDeviceName() {
        let name = "Alex’s AirPods Pro with Spatial Audio Edition"
        let spoken = HUDPillContent.silentInput(deviceName: name).announcement
        #expect(spoken == SilentInputWarning.message(deviceName: name))
        #expect(spoken?.contains(name) == true)
    }

    @Test func recordingStatesAreAnnouncedAndDistinct() throws {
        let dictation = try #require(HUDPillContent.recording(.dictation).announcement)
        let command = try #require(HUDPillContent.recording(.command).announcement)
        #expect(dictation != command)
        #expect(HUDPillContent.cancelConfirmation.announcement != nil)
    }

    @Test func offersAndReviewsAreAnnounced() {
        #expect(HUDPillContent.undoOffer.announcement != nil)
        #expect(HUDPillContent.reviewLowConfidence.announcement != nil)
        #expect(HUDPillContent.reviewVoiceMismatch.announcement != nil)
        #expect(HUDPillContent.uncertainWords.announcement != nil)
        let suggestion = HUDPillContent.languageSuggestion(languageName: "German").announcement
        #expect(suggestion?.contains("German") == true)
    }

    @Test func briefProgressPhasesAreNotAnnounced() {
        for phase in [AppPhase.transcribing, .inserting, .generating, .transcribingFile, .enrollingVoice, .recoveringRecording] {
            #expect(HUDPillContent.progress(phase).announcement == nil)
        }
    }

    // MARK: - Which alert offers which action

    @Test func onlyAlertsWithAFixCarryAButton() {
        #expect(HUDFlash.microphoneAccessNeeded.action == .openSystemSettings)
        #expect(HUDFlash.insertionFailed.action == .copyLastDictation)
        #expect(HUDFlash.pastedViaClipboard.action == .copyLastDictation)
        for flash in [
            HUDFlash.noSpeech, .cleanupUndone, .undoCopiedToClipboard, .languageSwitched("German"),
            .languageSuggestionsOff, .copiedToClipboard, .protectedFieldNotRead
        ] {
            #expect(flash.action == nil)
        }
    }

    @Test func anAlertWithAButtonStaysUpLongestSoItCanBeHit() {
        #expect(HUDFlash.microphoneAccessNeeded.duration > HUDFlash.undoCopiedToClipboard.duration)
        #expect(HUDFlash.undoCopiedToClipboard.duration > HUDFlash.noSpeech.duration)
    }

    @Test func everyActionHasAFullNameForItsTooltipAndAGlyphThatIsNotShared() {
        for action in [HUDFlashAction.openSystemSettings, .copyLastDictation] {
            #expect(!action.title.isEmpty)
            #expect(!action.symbol.isEmpty)
            #expect(!action.label.isEmpty)
        }
        #expect(HUDFlashAction.openSystemSettings.symbol != HUDFlashAction.copyLastDictation.symbol)
    }
}
