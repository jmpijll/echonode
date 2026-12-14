import Foundation

extension DictationCoordinator {
    func completeDictation(
        outcome: CaptureOutcome, trimmedSamples: [Float]?, samples: [Float], destination: InsertionDestination
    ) async {
        let bundleID = destination.bundleID
        let url = destination.url
        appState.lastInsertionFlaggedLowConfidence = false
        var flash = outcome.hudFlash
        var undo: PendingCleanupUndo?
        var suggestion: LanguageSuggestion?
        if case let .transcribed(capture) = outcome, !capture.transcript.isEmpty || capture.shouldPressEnter {
            let hasLowConfidence = ConfidenceHighlighter.hasLowConfidenceWord(in: capture.tokenTimings)
            // `trimmedSamples` — voice lock verifies against the
            // VAD-trimmed audio when it's available (batch path), falling
            // back to the raw recording only for streaming, which never
            // trims. See `DictationOutcomeBuilder.transcribeOutcome`'s doc
            // comment for the real accuracy cost untrimmed audio had.
            let shouldInsert: Bool
            do {
                #if DEBUG
                    let interval = LatencySignposts.begin(.review)
                    defer { LatencySignposts.end(.review, interval) }
                #endif
                shouldInsert = await resolveShouldInsert(
                    capture: capture, samples: trimmedSamples ?? samples, hasLowConfidence: hasLowConfidence
                )
            }

            if shouldInsert {
                appState.transition(to: .inserting)
                let report = await insertAndRecord(capture, to: destination, audio: trimmedSamples ?? samples)
                flash = report.flash
                undo = report.undo
                suggestion = await makeLanguageSuggestion(
                    for: capture, bundleID: bundleID, url: url, delivered: report.delivered
                )
                if settings.uncertainWordsMode.flagsAfterInserting, hasLowConfidence {
                    await confidenceReviewGate.showMarkerBriefly()
                }
            } else {
                // Discarded: skip insertion, but the transcript still lands
                // in History so it isn't lost — same reasoning as an
                // insertion-failure path already uses.
                recordOnly(capture, targeting: bundleID)
                if !capture.transcript.isEmpty, !history.lastSaveSucceeded {
                    flash = .historySaveFailed
                }
            }
        }

        // Hide before the phase transition — see the same note on
        // `abortIfActive()`.
        hud.hide()
        appState.transition(to: .idle)
        appState.lastInsertionFlaggedLowConfidence = false
        isDictating = false
        dictationID = nil
        presentPostInsertion(undo: undo, flash: flash, suggestion: suggestion)
    }
}
