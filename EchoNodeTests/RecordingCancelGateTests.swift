@testable import EchoNode
import Foundation
import Testing

@MainActor
private final class FakeEscapeMonitor: EscapeKeyMonitoring {
    var onEscape: (() -> Void)?
    var canStart = true
    private(set) var isRunning = false

    func start() -> Bool {
        isRunning = canStart
        return canStart
    }

    func stop() {
        isRunning = false
    }

    func press() {
        if isRunning {
            onEscape?()
        }
    }
}

@MainActor
private final class GateHarness {
    let appState = AppState()
    let monitor = FakeEscapeMonitor()
    let clock = ManualClock()
    var recordedFor = Duration.zero
    private(set) var cancelCount = 0
    /// What a coordinator's teardown does inside the accepted request.
    var onCancelAction: (() -> Void)?
    private let start = ContinuousClock.now
    private(set) var gate: RecordingCancelGate!

    init(recording: Bool = true) {
        if recording {
            appState.transition(to: .recording)
        }
        gate = RecordingCancelGate(appState: appState, escapeMonitor: monitor, clock: clock, now: { [unowned self] in
            start.advanced(by: recordedFor)
        })
        gate.begin { [unowned self] in
            cancelCount += 1
            onCancelAction?()
        }
    }

    func settle() async {
        for _ in 0 ..< 5 {
            await Task.yield()
        }
    }

    func waitForConfirmationSleeper() async {
        while !clock.hasSleepers {
            await Task.yield()
        }
    }
}

@MainActor
struct RecordingCancelGateTests {
    // MARK: - Policy

    @Test func aShortRecordingCancelsOnTheFirstRequest() {
        let decision = RecordingCancelPolicy.decision(recordedFor: .seconds(1), confirmationPending: false)
        #expect(decision == .cancelNow)
    }

    @Test func aLongRecordingAsksForConfirmationFirst() {
        let limit = RecordingCancelPolicy.immediateCancelLimit
        #expect(RecordingCancelPolicy.decision(recordedFor: limit, confirmationPending: false) == .askConfirmation)
        #expect(RecordingCancelPolicy.decision(recordedFor: limit + .seconds(60), confirmationPending: false) == .askConfirmation)
    }

    @Test func aPendingConfirmationCancelsRegardlessOfLength() {
        let decision = RecordingCancelPolicy.decision(recordedFor: .seconds(600), confirmationPending: true)
        #expect(decision == .cancelNow)
    }

    // MARK: - Gate

    @Test func escOnAShortRecordingCancelsImmediately() async {
        let harness = GateHarness()
        harness.recordedFor = .seconds(1)

        harness.monitor.press()
        await harness.settle()

        #expect(harness.cancelCount == 1)
        #expect(!harness.appState.cancelConfirmationPending)
        #expect(!harness.monitor.isRunning, "the key tap is released as soon as the cancel is accepted")
        #expect(harness.appState.requestRecordingCancel == nil)
    }

    /// The coordinators guard their stop path on "I still own an active
    /// recording" (`isDictating` / `isRunning`) plus the phase; the teardown
    /// clears the first inside the request, so a stop that follows at once —
    /// a hotkey release or the auto-stop deadline — has nothing to end.
    @Test func anAcceptedCancelClaimsTheRecordingBeforeAnyStopCanRun() {
        let harness = GateHarness()
        harness.recordedFor = .seconds(1)
        var recordingIsActive = true
        var transcriptions = 0
        harness.onCancelAction = { recordingIsActive = false }
        let stop = {
            guard recordingIsActive, harness.appState.phase == .recording else { return }
            transcriptions += 1
        }

        harness.monitor.press()
        stop()

        #expect(harness.cancelCount == 1, "the teardown ran inside the request, not in a later task")
        #expect(transcriptions == 0)
    }

    @Test func escOnALongRecordingOnlyAsksFirst() async {
        let harness = GateHarness()
        harness.recordedFor = .seconds(30)

        harness.monitor.press()
        await harness.settle()

        #expect(harness.cancelCount == 0)
        #expect(harness.appState.cancelConfirmationPending)
        #expect(harness.monitor.isRunning, "still listening for the confirming press")
    }

    @Test func aSecondEscWhileConfirmingCancels() async {
        let harness = GateHarness()
        harness.recordedFor = .seconds(30)

        harness.monitor.press()
        harness.monitor.press()
        await harness.settle()

        #expect(harness.cancelCount == 1)
        #expect(!harness.appState.cancelConfirmationPending)
    }

    @Test func theConfirmationLapsesAndTheNextEscAsksAgain() async {
        let harness = GateHarness()
        harness.recordedFor = .seconds(30)

        harness.monitor.press()
        await harness.waitForConfirmationSleeper()
        harness.clock.advance(by: RecordingCancelPolicy.confirmationWindow)
        await harness.settle()
        #expect(!harness.appState.cancelConfirmationPending)

        harness.monitor.press()
        await harness.settle()
        #expect(harness.cancelCount == 0)
        #expect(harness.appState.cancelConfirmationPending)
    }

    @Test func theCloseButtonFollowsTheSameRule() async {
        let harness = GateHarness()
        harness.recordedFor = .seconds(30)

        harness.appState.requestRecordingCancel?()
        #expect(harness.appState.cancelConfirmationPending)
        harness.appState.requestRecordingCancel?()
        await harness.settle()

        #expect(harness.cancelCount == 1)
    }

    @Test func requestsOutsideTheRecordingPhaseAreIgnored() async {
        let harness = GateHarness()
        harness.appState.transition(to: .transcribing)

        harness.monitor.press()
        harness.appState.requestRecordingCancel?()
        await harness.settle()

        #expect(harness.cancelCount == 0)
        #expect(!harness.appState.cancelConfirmationPending)
    }

    @Test func endingTheGateStopsListeningAndClearsPendingState() {
        let harness = GateHarness()
        harness.recordedFor = .seconds(30)
        harness.monitor.press()
        #expect(harness.appState.cancelConfirmationPending)

        harness.gate.end()
        harness.gate.end()

        #expect(!harness.monitor.isRunning)
        #expect(!harness.appState.cancelConfirmationPending)
        #expect(harness.appState.requestRecordingCancel == nil)
    }

    @Test func theCloseButtonStillWorksWhenTheKeyTapCannotStart() async {
        let appState = AppState()
        appState.transition(to: .recording)
        let monitor = FakeEscapeMonitor()
        monitor.canStart = false
        var cancelled = 0
        let gate = RecordingCancelGate(appState: appState, escapeMonitor: monitor, now: { .now })
        gate.begin { cancelled += 1 }

        appState.requestRecordingCancel?()
        for _ in 0 ..< 5 {
            await Task.yield()
        }

        #expect(cancelled == 1)
    }
}
