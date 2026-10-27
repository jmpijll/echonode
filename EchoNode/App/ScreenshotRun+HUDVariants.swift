#if DEBUG
    import AppKit
    import SwiftUI

    extension ScreenshotRun {
        /// Every drawn alternative of the two taste choices in the pill (the button style
        /// and the elapsed timer), each in the states it has to work in, so they can be
        /// compared side by side. `HUDDesign.standard` is the one that ships.
        func captureHUDVariants() async throws {
            let settings = dependencies.settings
            settings.hudOffsetX = 0
            settings.hudOffsetY = 0
            let backdrop = makeBackdrop()
            let appState = dependencies.appState
            let audio = dependencies.audioCapture
            try await pause(0.8)
            for style in HUDActionStyle.allCases {
                let design = HUDDesign(action: style, timer: HUDDesign.standard.timer)
                let shooter = HUDShooter(
                    run: self, appState: appState, audio: audio, backdrop: backdrop,
                    hud: HUDPanelController(appState: appState, audio: audio, settings: settings, design: design)
                )
                try await shootActions(shooter, prefix: "hud-action-\(style.rawValue)")
            }
            for style in HUDTimerStyle.allCases {
                let design = HUDDesign(action: HUDDesign.standard.action, timer: style)
                let shooter = HUDShooter(
                    run: self, appState: appState, audio: audio, backdrop: backdrop,
                    hud: HUDPanelController(appState: appState, audio: audio, settings: settings, design: design)
                )
                try await shootTimers(shooter, prefix: "hud-timer-\(style.rawValue)")
                shooter.hud.hide()
            }
            backdrop.orderOut(nil)
        }

        private func shootActions(_ shooter: HUDShooter, prefix: String) async throws {
            let appState = shooter.appState
            let devices = [
                ("silent", "MacBook Pro Microphone"),
                ("silent-long-name", "Alex\u{2019}s AirPods Pro with Spatial Audio")
            ]
            for (name, device) in devices {
                try await shooter.shoot(
                    "\(prefix)-\(name).png",
                    afterShow: { shooter.audio.setSilentInputForScreenshot(true, deviceName: device) },
                    setup: { appState.transition(to: .recording) }
                )
            }
            try await shooter.shootFlash("\(prefix)-microphone-access.png", .microphoneAccessNeeded)
            try await shooter.shootFlash("\(prefix)-insertion-failed.png", .insertionFailed)
            try await shooter.shoot("\(prefix)-undo.png", presenting: .undoOffer) { appState.requestCleanupUndo = {} }
            try await shooter.shoot("\(prefix)-language.png", presenting: .languageSuggestion) { shooter.suggestGerman() }
            shooter.hud.hide()
        }

        private func shootTimers(_ shooter: HUDShooter, prefix: String) async throws {
            let appState = shooter.appState
            struct Case {
                let name: String
                let seconds: TimeInterval
                var command = false
                var live = false
                var silent = false
            }
            let cases = [
                Case(name: "under-10s", seconds: 6), Case(name: "47s", seconds: 47), Case(name: "1m05", seconds: 65),
                Case(name: "command", seconds: 47, command: true), Case(name: "live", seconds: 47, live: true),
                Case(name: "silent", seconds: 47, silent: true),
                Case(name: "silent-command", seconds: 47, command: true, silent: true)
            ]
            for item in cases {
                try await shooter.shoot(
                    "\(prefix)-\(item.name).png",
                    afterShow: {
                        appState.setRecordingStartForScreenshot(secondsAgo: item.seconds)
                        if item.silent {
                            shooter.audio.setSilentInputForScreenshot(true, deviceName: "MacBook Pro Microphone")
                        }
                    },
                    setup: {
                        appState.hudMode = item.command ? .command : .dictation
                        appState.transition(to: .recording)
                        if item.live {
                            appState.liveTranscript = "Hi Priya, thanks for sending the report over. I'll read it this afternoon"
                        }
                    }
                )
            }
        }
    }
#endif
