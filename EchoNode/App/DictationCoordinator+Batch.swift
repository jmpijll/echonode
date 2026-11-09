import AppKit
import Foundation

extension DictationCoordinator {
    func destinationAtRelease() -> InsertionDestination {
        #if DEBUG
            let interval = LatencySignposts.begin(.destination)
            defer { LatencySignposts.end(.destination, interval) }
        #endif
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = appOverrides.resolutionURL(forBundleID: bundleID)
        let focused = ownAppDestination == nil ? FocusedAXElement.current() : nil
        return InsertionDestination(bundleID: bundleID, url: url, element: focused, ownApp: ownAppDestination)
    }

    func beginBatchCapture(engine: TranscriptionEngineKind, bundleID: String?, url: String?) {
        let language = appOverrides.language(forBundleID: bundleID, url: url, fallback: settings.dictationLanguage)
        let intensity = appOverrides.cleanupIntensity(forBundleID: bundleID, url: url, fallback: settings.cleanupIntensity)
        let sink = transcriber.beginRecordingPreview(engine: engine, language: language, intensity: intensity, bundleID: bundleID)
        do {
            try audio.start(onSamples: sink)
            if sink != nil {
                transcriber.pinRecordingContext(InsertionDestination(
                    bundleID: bundleID, url: url, element: ownAppDestination == nil ? FocusedAXElement.current() : nil,
                    ownApp: ownAppDestination
                ))
            }
            hud.show()
            soundFeedback.playStart()
            systemAudioMuter.mute()
            scheduleAutoStop()
            armCancel()
        } catch {
            handleBeginCaptureFailure(error)
        }
    }
}
