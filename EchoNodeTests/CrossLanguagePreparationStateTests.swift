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

    @Test func switchingLanguagesMidPrepareIgnoresStaleCompletionAndFailure() throws {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        state.applyCheckedStatus(.supported, for: dutchToEnglish)
        let startedAttempt = state.beginPreparation(for: dutchToEnglish)
        let attempt = try #require(startedAttempt)
        #expect(state.isPreparing)

        // User switches languages before the in-flight download finishes.
        state.selectPair(germanToEnglish)
        #expect(state.status == nil)
        #expect(!state.isPreparing)
        #expect(!state.failedToPrepare)

        // Late completion or failure for the previous pair must not touch the new pair.
        let appliedComplete = state.finishPreparation(.completed(.installed), for: attempt)
        #expect(!appliedComplete)
        #expect(state.status == nil)
        #expect(!state.failedToPrepare)

        let appliedFailure = state.finishPreparation(.failed(.supported), for: attempt)
        #expect(!appliedFailure)
        #expect(state.status == nil)
        #expect(!state.failedToPrepare)
    }

    @Test func olderAttemptForTheSamePairCannotClobberANewerAttempt() throws {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        state.applyCheckedStatus(.supported, for: dutchToEnglish)
        let rawAttempt1 = state.beginPreparation(for: dutchToEnglish)
        let attempt1 = try #require(rawAttempt1)

        // Switch away to B, then back to A, and start attempt 2 for the same pair A.
        state.selectPair(germanToEnglish)
        state.selectPair(dutchToEnglish)
        state.applyCheckedStatus(.supported, for: dutchToEnglish)
        let rawAttempt2 = state.beginPreparation(for: dutchToEnglish)
        let attempt2 = try #require(rawAttempt2)
        #expect(attempt1.id != attempt2.id)
        #expect(state.activeAttempt == attempt2)

        // Attempt 1 finishing, cancelling, or failing late must be strictly ignored.
        let staleCancelled = state.finishPreparation(.cancelled, for: attempt1)
        #expect(!staleCancelled)
        #expect(state.activeAttempt == attempt2)
        #expect(state.isPreparing)
        #expect(!state.failedToPrepare)

        let staleFailed = state.finishPreparation(.failed(.supported), for: attempt1)
        #expect(!staleFailed)
        #expect(state.activeAttempt == attempt2)
        #expect(state.isPreparing)
        #expect(!state.failedToPrepare)

        let staleCompleted = state.finishPreparation(.completed(.installed), for: attempt1)
        #expect(!staleCompleted)
        #expect(state.activeAttempt == attempt2)
        #expect(state.isPreparing)
        #expect(state.status == .supported)

        // Attempt 2 completes cleanly.
        let currentCompleted = state.finishPreparation(.completed(.installed), for: attempt2)
        #expect(currentCompleted)
        #expect(state.activeAttempt == nil)
        #expect(!state.isPreparing)
        #expect(!state.failedToPrepare)
        #expect(state.status == .installed)
    }

    @Test func failureShowsErrorWhileCancellationStaysQuiet() throws {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        state.applyCheckedStatus(.supported, for: dutchToEnglish)

        let rawFirst = state.beginPreparation(for: dutchToEnglish)
        let firstAttempt = try #require(rawFirst)
        let firstApplied = state.finishPreparation(.failed(.supported), for: firstAttempt)
        #expect(firstApplied)
        #expect(!state.isPreparing)
        #expect(state.failedToPrepare)
        #expect(state.status == .supported)

        // Retry and cancel: cancellation clears preparing and does not flag an error.
        let rawSecond = state.beginPreparation(for: dutchToEnglish)
        let secondAttempt = try #require(rawSecond)
        #expect(!state.failedToPrepare)
        let secondApplied = state.finishPreparation(.cancelled, for: secondAttempt)
        #expect(secondApplied)
        #expect(!state.isPreparing)
        #expect(!state.failedToPrepare)

        // Retry and succeed: marks ready with no error.
        let rawThird = state.beginPreparation(for: dutchToEnglish)
        let thirdAttempt = try #require(rawThird)
        let thirdApplied = state.finishPreparation(.completed(.installed), for: thirdAttempt)
        #expect(thirdApplied)
        #expect(!state.isPreparing)
        #expect(!state.failedToPrepare)
        #expect(state.status == .installed)
    }

    @Test func preparationCannotBeginUnlessPairIsSupportedAndIdle() {
        var state = CrossLanguagePreparationState(currentPair: dutchToEnglish)
        let beforeCheck = state.beginPreparation(for: dutchToEnglish)
        #expect(beforeCheck == nil)

        state.applyCheckedStatus(.installed, for: dutchToEnglish)
        let alreadyInstalled = state.beginPreparation(for: dutchToEnglish)
        #expect(alreadyInstalled == nil)

        state.applyCheckedStatus(.supported, for: dutchToEnglish)
        let wrongPair = state.beginPreparation(for: germanToEnglish)
        #expect(wrongPair == nil)
        let validStart = state.beginPreparation(for: dutchToEnglish)
        #expect(validStart != nil)
        // Already preparing: second tap is ignored.
        let duplicateTap = state.beginPreparation(for: dutchToEnglish)
        #expect(duplicateTap == nil)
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
