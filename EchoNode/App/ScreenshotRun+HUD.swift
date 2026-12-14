#if DEBUG
    import AppKit
    import FluidAudio
    import SwiftUI

    extension ScreenshotRun {
        /// The HUD pill in each state it can show, over a fake text document so the
        /// glass has something to sample, as the real panel is at the bottom of the screen.
        func captureHUD() async throws {
            let settings = dependencies.settings
            settings.hudOffsetX = 0
            settings.hudOffsetY = 0
            let shooter = HUDShooter(
                run: self, appState: dependencies.appState, audio: dependencies.audioCapture, backdrop: makeBackdrop(),
                hud: HUDPanelController(appState: dependencies.appState, audio: dependencies.audioCapture, settings: settings)
            )
            try await pause(0.8)
            try await shootRecordingStates(shooter)
            try await shootWarningAndUndo(shooter)
            try await shootProgressStates(shooter)
            try await shootOutcomeStates(shooter)
            shooter.hud.hide()
            shooter.backdrop.orderOut(nil)
        }

        private func shootRecordingStates(_ shooter: HUDShooter) async throws {
            let appState = shooter.appState
            try await shooter.shoot("hud-recording.png") { appState.transition(to: .recording) }
            try await shooter.shoot("hud-recording-command.png") {
                appState.hudMode = .command
                appState.transition(to: .recording)
            }
            try await shooter.shoot("hud-recording-live.png") {
                appState.transition(to: .recording)
                appState.liveTranscript = "Hi Priya, thanks for sending the report over. I'll read it this afternoon and send my comments"
            }
            try await shooter.shoot("hud-cancel-confirm.png") {
                appState.transition(to: .recording)
                appState.cancelConfirmationPending = true
            }
            try await shooter.shoot("hud-cancel-confirm-live.png") {
                appState.transition(to: .recording)
                appState.liveTranscript = "Hi Priya, thanks for sending the report over."
                appState.cancelConfirmationPending = true
            }
        }

        /// The silent-microphone warning (three widths) and the Undo cleanup offer.
        private func shootWarningAndUndo(_ shooter: HUDShooter) async throws {
            let appState = shooter.appState
            let audio = shooter.audio
            for (name, device, command) in [
                ("hud-silent-input", "MacBook Pro Microphone", false),
                ("hud-silent-input-long-name", "Alex\u{2019}s AirPods Pro with Spatial Audio", false),
                ("hud-silent-input-command", "MacBook Pro Microphone", true),
                (
                    "hud-silent-input-emoji-name",
                    String(repeating: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}", count: 28),
                    false
                )
            ] {
                try await shooter.shoot(
                    "\(name).png",
                    afterShow: { audio.setSilentInputForScreenshot(true, deviceName: device) },
                    setup: {
                        appState.hudMode = command ? .command : .dictation
                        appState.transition(to: .recording)
                    }
                )
            }
            try await shooter.shoot("hud-undo-offer.png", presenting: .undoOffer) {
                appState.requestCleanupUndo = {}
            }
            try await shooter.shoot("hud-language-suggestion.png", presenting: .languageSuggestion) {
                shooter.suggestGerman()
            }
        }

        private func shootProgressStates(_ shooter: HUDShooter) async throws {
            let appState = shooter.appState
            for (name, phase) in [
                ("hud-transcribing", AppPhase.transcribing), ("hud-generating", .generating), ("hud-file", .transcribingFile),
                ("hud-enrolling", .enrollingVoice), ("hud-recovering", .recoveringRecording)
            ] {
                try await shooter.shoot("\(name).png") {
                    if phase == .transcribing {
                        appState.transition(to: .recording)
                    }
                    appState.transition(to: phase)
                }
            }
            for (name, flagged) in [("hud-typing", false), ("hud-typing-uncertain", true)] {
                try await shooter.shoot("\(name).png") {
                    appState.transition(to: .recording)
                    appState.transition(to: .transcribing)
                    appState.transition(to: .inserting)
                    appState.lastInsertionFlaggedLowConfidence = flagged
                }
            }
        }

        private func shootOutcomeStates(_ shooter: HUDShooter) async throws {
            let appState = shooter.appState
            for flash in [
                HUDFlash.noSpeech, .pastedViaClipboard, .microphoneAccessNeeded, .insertionFailed, .cleanupUndone, .undoCopiedToClipboard,
                .copiedToClipboard
            ] {
                try await shooter.shootFlash("hud-flash-\(Self.slug(flash)).png", flash)
            }
            try await shooter.shoot("hud-review-low-confidence.png", presenting: .review) {
                appState.transition(to: .recording)
                appState.transition(to: .transcribing)
                let words = ["Please", "send", "the", "invoice", "to", "Okonkwo", "by", "Friday", "afternoon"]
                appState.reviewRawTranscript = words.joined(separator: " ")
                appState.reviewTokenTimings = words.enumerated().map { index, word in
                    TokenTiming(
                        token: word, tokenId: index, startTime: Double(index) * 0.4, endTime: Double(index) * 0.4 + 0.35,
                        confidence: word == "Okonkwo" || word == "invoice" ? 0.55 : 0.95
                    )
                }
                appState.transition(to: .reviewingLowConfidence)
            }
            try await shooter.shoot("hud-review-voice-mismatch.png", presenting: .review) {
                appState.transition(to: .recording)
                appState.transition(to: .transcribing)
                appState.voiceMismatchTranscript = "Please send the invoice to Okonkwo by Friday afternoon."
                appState.transition(to: .reviewingVoiceMismatch)
            }
        }

        static func slug(_ flash: HUDFlash) -> String {
            let map: [HUDFlash: String] = [
                .noSpeech: "no-speech",
                .pastedViaClipboard: "pasted",
                .microphoneAccessNeeded: "microphone-access",
                .insertionFailed: "insertion-failed",
                .historySaveFailed: "history-save-failed",
                .insertionAndHistorySaveFailed: "insertion-and-history-save-failed",
                .cleanupUndone: "cleanup-undone",
                .undoCopiedToClipboard: "undo-copied",
                .languageSuggestionsOff: "language-suggestions-off",
                .protectedFieldNotRead: "protected-field",
                .copiedToClipboard: "copied"
            ]
            if let value = map[flash] {
                return value
            }
            return "language-switched"
        }

        /// Puts the pill in a state, shows it and photographs it.
        struct HUDShooter {
            let run: ScreenshotRun
            let appState: AppState
            let audio: AudioCaptureService
            let backdrop: NSWindow
            let hud: HUDPanelController

            /// Back to a quiet, idle HUD, so one shot's state never leaks into the next.
            func reset() {
                hud.hide()
                if appState.phase != .idle {
                    appState.transition(to: .idle)
                }
                appState.hudMode = .dictation
                appState.liveTranscript = ""
                appState.cancelConfirmationPending = false
                appState.lastInsertionFlaggedLowConfidence = false
                appState.hudFlash = nil
                appState.requestCleanupUndo = nil
                appState.languageSuggestion = nil
                audio.setSilentInputForScreenshot(false, deviceName: nil)
            }

            func suggestGerman() {
                appState.languageSuggestion = LanguageSuggestionPrompt(
                    languageName: Locale.current.localizedString(forLanguageCode: "de") ?? "German",
                    switchLanguage: {}, disableSuggestions: {}
                )
            }

            enum Presentation {
                case recording
                case review
                case undoOffer
                case languageSuggestion
            }

            /// Flashes `flash` while idle and photographs it.
            func shootFlash(_ name: String, _ flash: HUDFlash) async throws {
                reset()
                hud.flash(flash)
                try await run.pause(0.6)
                try run.writeHUD(hud: backdrop, as: name)
            }

            func shoot(
                _ name: String, presenting: Presentation = .recording, afterShow: (() -> Void)? = nil, setup: () -> Void
            ) async throws {
                reset()
                setup()
                switch presenting {
                case .review: hud.showReview()
                case .undoOffer: hud.showUndoOffer()
                case .languageSuggestion: hud.showLanguageSuggestion()
                case .recording: hud.show()
                }
                // Applied once the pill is up, as in use: the warning arrives a second into a recording.
                afterShow?()
                try await run.pause(0.3)
                try await run.pulseLevels(count: appState.phase == .recording ? 30 : 0)
                // The glass morphs for a moment when the pill changes width (the warning, the timer).
                try await run.pause(1.1)
                try run.writeHUD(hud: backdrop, as: name)
            }
        }

        /// A level pattern with the swing of speech, so the bars have different heights.
        func pulseLevels(count: Int) async throws {
            for index in 0 ..< count {
                let swing = abs(sin(Double(index) * 0.55)) * 0.7 + abs(sin(Double(index) * 1.7)) * 0.25
                dependencies.audioCapture.setLevelForScreenshot(Float(min(1, swing)))
                try await pause(0.04)
            }
        }

        func makeBackdrop() -> NSWindow {
            let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            let size = NSSize(width: 640, height: 300)
            let window = NSWindow(
                contentRect: NSRect(x: visible.midX - size.width / 2, y: visible.minY, width: size.width, height: size.height),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            window.contentView = NSHostingView(rootView: HUDBackdrop())
            window.isReleasedWhenClosed = false
            window.orderFrontRegardless()
            return window
        }

        /// The panel and a margin of the document around it.
        func writeHUD(hud backdrop: NSWindow, as name: String) throws {
            let isHUD = { (window: NSWindow) in window is NSPanel && String(describing: type(of: window)).contains("HUD") }
            guard let panel = NSApp.windows.first(where: { isHUD($0) && $0.isVisible }) else {
                let windows = NSApp.windows.map { "\(type(of: $0)) level=\($0.level.rawValue) visible=\($0.isVisible)" }
                fail("No HUD panel among: \(windows.joined(separator: "; "))")
            }
            let region = panel.frame.insetBy(dx: -28, dy: -22).intersection(backdrop.frame)
            let primaryHeight = NSScreen.screens[0].frame.height
            let flipped = CGRect(x: region.minX, y: primaryHeight - region.maxY, width: region.width, height: region.height)
            let onScreenOnly: UInt32 = 1 << 0
            let excludeDesktop: UInt32 = 1 << 4
            let bestResolution: UInt32 = 1 << 3
            try save(
                compositedImage(of: flipped, listOption: onScreenOnly | excludeDesktop, windowID: 0, imageOption: bestResolution),
                as: name
            )
        }
    }

    /// A stand-in for the text field the user is dictating into.
    private struct HUDBackdrop: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("Re: Friday's release").font(.headline)
                Text(
                    "Hi Priya, thanks for sending the report over. I'll read it this afternoon and send my comments before the standup."
                )
                Text("Remember to rotate the database credentials before Friday's release, and check the Grafana dashboard once more.")
                Text("Kind regards, Alex")
                Spacer()
            }
            .font(.body)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
#endif
