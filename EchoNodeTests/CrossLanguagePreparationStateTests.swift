@testable import EchoNode
import Foundation
import Testing
@preconcurrency import Translation

struct CrossLanguagePreparationStateTests {
    private let dutchToEnglish = CrossLanguagePair(sourceCode: "nl", targetCode: "en")
    private let germanToEnglish = CrossLanguagePair(sourceCode: "de", targetCode: "en")

    private struct DownloadError: Error {}

    @Test func staleStatusChecksForPreviousPairsAreIgnored() {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        state.selectPair(germanToEnglish)

        state.applyCheckedStatus(.installed, for: dutchToEnglish)
        #expect(state.status == nil)

        state.applyCheckedStatus(.supported, for: germanToEnglish)
        #expect(state.status == .supported)
    }

    @Test func switchingLanguagesMidPrepareIgnoresStaleCompletionAndFailure() {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        state.applyCheckedStatus(.supported, for: dutchToEnglish)
        let started = state.beginPreparation(for: dutchToEnglish)
        #expect(started)
        #expect(state.isPreparing)

        // User switches languages before the in-flight download finishes.
        state.selectPair(germanToEnglish)
        #expect(state.status == nil)
        #expect(!state.isPreparing)
        #expect(!state.failedToPrepare)

        // Late completion or failure for the previous pair must not touch the new pair.
        state.finishPreparation(.completed(.installed), for: dutchToEnglish)
        #expect(state.status == nil)
        #expect(!state.failedToPrepare)

        state.finishPreparation(.failed(.supported), for: dutchToEnglish)
        #expect(state.status == nil)
        #expect(!state.failedToPrepare)
    }

    @Test func failureShowsErrorWhileCancellationStaysQuiet() {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        state.applyCheckedStatus(.supported, for: dutchToEnglish)

        let firstStart = state.beginPreparation(for: dutchToEnglish)
        #expect(firstStart)
        state.finishPreparation(.failed(.supported), for: dutchToEnglish)
        #expect(!state.isPreparing)
        #expect(state.failedToPrepare)
        #expect(state.status == .supported)

        // Retry and cancel: cancellation clears preparing and does not flag an error.
        let secondStart = state.beginPreparation(for: dutchToEnglish)
        #expect(secondStart)
        #expect(!state.failedToPrepare)
        state.finishPreparation(.cancelled, for: dutchToEnglish)
        #expect(!state.isPreparing)
        #expect(!state.failedToPrepare)

        // Retry and succeed: marks ready with no error.
        let thirdStart = state.beginPreparation(for: dutchToEnglish)
        #expect(thirdStart)
        state.finishPreparation(.completed(.installed), for: dutchToEnglish)
        #expect(!state.isPreparing)
        #expect(!state.failedToPrepare)
        #expect(state.status == .installed)
    }

    @Test func preparationCannotBeginUnlessPairIsSupportedAndIdle() {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        let beforeCheck = state.beginPreparation(for: dutchToEnglish)
        #expect(!beforeCheck)

        state.applyCheckedStatus(.installed, for: dutchToEnglish)
        let alreadyInstalled = state.beginPreparation(for: dutchToEnglish)
        #expect(!alreadyInstalled)

        state.applyCheckedStatus(.supported, for: dutchToEnglish)
        let wrongPair = state.beginPreparation(for: germanToEnglish)
        #expect(!wrongPair)
        let validStart = state.beginPreparation(for: dutchToEnglish)
        #expect(validStart)
        // Already preparing: second tap is ignored.
        let duplicateTap = state.beginPreparation(for: dutchToEnglish)
        #expect(!duplicateTap)
    }

    @Test func cancellationClassifierDistinguishesCancellationFromErrors() {
        #expect(CrossLanguagePreparationState.isCancellation(CancellationError(), taskCancelled: false))
        #expect(CrossLanguagePreparationState.isCancellation(DownloadError(), taskCancelled: true))
        #expect(CrossLanguagePreparationState.isCancellation(
            NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError),
            taskCancelled: false
        ))
        #expect(CrossLanguagePreparationState.isCancellation(
            NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled),
            taskCancelled: false
        ))
        #expect(!CrossLanguagePreparationState.isCancellation(DownloadError(), taskCancelled: false))
    }
}
